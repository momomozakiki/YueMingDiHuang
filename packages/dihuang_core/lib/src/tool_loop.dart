import 'dart:convert';

import 'chat.dart';
import 'connection.dart';
import 'host_node.dart' show higherLabel;
import 'model_list.dart' show ReadEnvironment;
import 'model_setting.dart';
import 'run.dart';
import 'saved_chat.dart' show guessTokens;
import 'shallow_json.dart';

enum ToolLoopOutcome {
  /// The model answered without calling another tool.
  answered,
  stopped,

  /// A call to the model failed, or it may not be sent what is there now.
  failed,

  /// The model was still calling tools when the rounds ran out.
  roundsUsed,

  /// What carries out the calls ended it.
  halted,
}

class ToolLoopResult {
  const ToolLoopResult(
    this.outcome, {
    this.reply,
    this.message = '',
    this.thinking = '',
    this.rounds = 0,
    this.outputTokens,
    this.counts = const [],
    this.sent = DataLabel.public,
    this.redacted = 0,
  });

  final ToolLoopOutcome outcome;

  /// The model's last reply, if any.
  final ChatResult? reply;

  /// Why it ended, when it didn't end with an answer.
  final String message;

  /// The thinking of every round.
  final String thinking;

  /// Calls made to the model, and the tokens written over all of them; null
  /// when a server didn't say.
  final int rounds;
  final int? outputTokens;

  /// What the server counted for each round, in order.
  final List<ReplyCounts> counts;

  /// The highest label of what the model was sent, and how many messages were
  /// left out for it.
  final DataLabel sent;
  final int redacted;
}

/// Carries out one tool call. [args] is null when the model wrote no JSON
/// object, and [cutOff] says that the reply's limit is why. [known] is the
/// highest label of what the model has been sent so far, and [note] what the
/// model said before the calls of this round, on the first of them only. Gives
/// back what to
/// tell the model and how private that is, or null to end the loop.
typedef CarryOut = Future<(String, DataLabel)?> Function(
  ChatToolCall call,
  Map<String, Object?>? args, {
  required int round,
  required bool cutOff,
  required DataLabel known,
  required String note,
});

/// Asks a model with tools until it answers: each round is one call to the
/// model, and what its tool calls give back goes into the next. The one loop
/// for Builders and agents.
///
/// [labels] says how private each of [messages] is. Before each round they
/// are checked against what [c] may get, so what a tool read can't reach a
/// model that may not have it.
///
/// With [room], about the most tokens that may be sent at once, the oldest
/// answers of tools are left out when a round would be longer. Those of the
/// newest round always stay.
Future<ToolLoopResult> toolLoop({
  required Connection connection,
  required List<ChatMessage> messages,
  required List<DataLabel> labels,
  required List<ChatTool> tools,
  required int maxRounds,
  required CarryOut carryOut,
  required RunLimits limits,
  required ChatCall chat,
  required RetryWait wait,
  required void Function(NodeRunState) tell,
  ReadEnvironment? readEnvironment,
  StopSignal? stop,
  int? room,
}) async {
  final c = connection;
  final talk = [...messages], marks = [...labels];
  final thinking = StringBuffer();
  var rounds = 0;
  int? tokens = 0;
  final counts = <ReplyCounts>[];
  var sent = DataLabel.public;
  var redacted = 0;
  ChatResult? last;
  ToolLoopResult end(ToolLoopOutcome o, [String message = '']) =>
      ToolLoopResult(
        o,
        reply: last,
        message: message,
        thinking: '$thinking',
        rounds: rounds,
        outputTokens: tokens,
        counts: List.unmodifiable(counts),
        sent: sent,
        redacted: redacted,
      );

  while (true) {
    if (stop?.stopped ?? false) return end(ToolLoopOutcome.stopped, 'Stopped.');
    if (rounds >= maxRounds) return end(ToolLoopOutcome.roundsUsed);
    if (room != null) _makeRoom(talk, tools, room);
    final gate = gateLabels(c, talk, marks);
    if (gate.blocked != null) {
      return end(ToolLoopOutcome.failed, gate.blocked!);
    }
    sent = higherLabel(sent, gate.sent);
    redacted = gate.redacted;
    rounds++;
    // What a server says of a refused call can repeat what it was sent.
    final label = sent;
    void tellLabelled(NodeRunState s) => tell(
      NodeRunState(
        s.status,
        text: s.text,
        thinking: s.thinking,
        message: s.message,
        outputTokens: s.outputTokens,
        label: label,
      ),
    );
    final r = last = await chatWithRetries(
      c,
      ChatRequest(
        messages: gate.messages,
        maxTokens: longestReplyOf(c, limits.maxOutputTokens),
        tools: tools,
      ),
      limits,
      readEnvironment,
      stop,
      wait,
      chat,
      tellLabelled,
    );
    counts.add(r.counts);
    if (r.thinking.trim().isNotEmpty) {
      if (thinking.isNotEmpty) thinking.write('\n\n');
      thinking.write(r.thinking.trim());
    }
    if (!r.ok) {
      return end(
        r.code == 'stopped' ? ToolLoopOutcome.stopped : ToolLoopOutcome.failed,
        r.message ?? 'The call failed.',
      );
    }
    final out = r.outputTokens;
    tokens = out == null || tokens == null ? null : tokens + out;
    if (r.toolCalls.isEmpty) return end(ToolLoopOutcome.answered);

    talk.add(
      ChatMessage.assistant(
        r.content,
        toolCalls: r.toolCalls,
        thinking: r.thinking,
      ),
    );
    marks.add(sent);
    for (final (i, call) in r.toolCalls.indexed) {
      if (stop?.stopped ?? false) {
        return end(ToolLoopOutcome.stopped, 'Stopped.');
      }
      final answer = await carryOut(
        call,
        toolArguments(call.arguments),
        round: rounds,
        cutOff: r.finishReason == 'length' && i == r.toolCalls.length - 1,
        known: sent,
        note: i == 0 ? r.content : '',
      );
      if (answer == null) return end(ToolLoopOutcome.halted);
      talk.add(ChatMessage.tool(call.id, answer.$1));
      marks.add(answer.$2);
    }
  }
}

/// The arguments of a tool call, or null when they are no JSON object, or one
/// that is nested too deeply.
Map<String, Object?>? toolArguments(String text) {
  if (text.trim().isEmpty) return const {};
  try {
    final v = decodeShallow(text);
    return v is Map ? v.cast<String, Object?>() : null;
  } on FormatException {
    return null;
  }
}

/// What stands in for a tool's answer that was left out.
const answerLeftOut =
    '[Left out to make room. If you still need this, use the tool again, unless '
    'it changes something.]';

void _makeRoom(List<ChatMessage> talk, List<ChatTool> tools, int room) {
  int size(ChatMessage m) => [
    m.content,
    for (final c in m.toolCalls) c.arguments,
  ].fold(4, (a, t) => a + guessTokens(t));
  var used = [
    for (final m in talk) size(m),
    for (final t in tools) guessTokens(jsonEncode(t.toJson())),
  ].fold(0, (a, b) => a + b);
  final newest = talk.lastIndexWhere((m) => m.toolCalls.isNotEmpty);
  for (var i = 0; i < newest && used > room; i++) {
    final m = talk[i];
    if (m.toolCallId == null || m.content.length <= answerLeftOut.length) {
      continue;
    }
    talk[i] = ChatMessage.tool(m.toolCallId!, answerLeftOut);
    used += size(talk[i]) - size(m);
  }
}
