import 'dart:convert';

import 'connection.dart' show DataLabel;
import 'key_shape.dart';
import 'shallow_json.dart';
import 'unseen.dart';

/// How far one use of a tool got.
enum StepStatus {
  /// The owner was asked and hasn't answered yet. Nothing was sent.
  asking,

  /// It was sent, and the answer isn't there yet.
  running,

  /// The tool gave an answer.
  done,

  /// The tool or its server says that it didn't work.
  failed,

  /// Nothing was sent: a rule, the owner or a stop kept it back.
  notRun,

  /// It was sent and may have changed something, but no answer came.
  unknown;

  bool get isOpen => this == asking || this == running;
}

/// What the owner said when asked about one use of a tool.
enum StepAnswer { notAsked, yes, no }

/// Hears of each step as it changes: the same [ToolStep.id] comes again with
/// more in it. A step is told as [StepStatus.running] before its tool is
/// used, and the tool waits for what this gives back, so a host can have the
/// step on disk first.
typedef OnToolStep = Future<void>? Function(ToolStep step);

/// The record of one use of a tool: what was sent, what came back and how it
/// went. It never holds what looks like a key.
class ToolStep {
  ToolStep({
    required this.id,
    required this.round,
    required this.name,
    required this.at,
    this.server = '',
    String tool = '',
    String note = '',
    String sent = '',
    String returned = '',
    this.label = DataLabel.public,
    this.status = StepStatus.running,
    this.answer = StepAnswer.notAsked,
    this.code,
    this.took,
    this.changes = false,
    this.online = false,
    this.contentsKept = true,
  }) : tool = tool.isEmpty ? name : tool,
       note = withoutKeys(note),
       sent = withoutKeys(sent),
       returned = withoutKeys(returned);

  const ToolStep._({
    required this.id,
    required this.round,
    required this.name,
    required this.at,
    required this.server,
    required this.tool,
    required this.note,
    required this.sent,
    required this.returned,
    required this.label,
    required this.status,
    required this.answer,
    required this.code,
    required this.took,
    required this.changes,
    required this.online,
    required this.contentsKept,
  });

  /// Which step of its run this is: the first is 1.
  final int id;

  /// The call to the model that asked for it; the first is 1. Steps of one
  /// round were asked for together.
  final int round;

  /// The name the model knows the tool by.
  final String name;

  /// The server's name and the tool's own name on it. No server when the
  /// model asked for a tool that isn't there.
  final String server, tool;

  /// What the model said before it asked for the tools of this round; only
  /// on the first step of a round.
  final String note;

  /// The arguments as JSON text, and what came back or why nothing did.
  final String sent, returned;

  /// How private [note], [sent] and [returned] are.
  final DataLabel label;
  final StepStatus status;
  final StepAnswer answer;

  /// A short stable name for what went wrong, such as `refused`.
  final String? code;
  final DateTime at;

  /// How long the tool took; not the time the owner took to answer.
  final Duration? took;

  /// True when the tool isn't marked as only reading.
  final bool changes;

  /// True when what is sent leaves for the internet.
  final bool online;

  /// False when [note], [sent] and [returned] were left out on purpose.
  final bool contentsKept;

  /// True when something may be different now because of this step.
  bool get mayHaveChanged =>
      changes &&
      switch (status) {
        StepStatus.running ||
        StepStatus.done ||
        StepStatus.failed ||
        StepStatus.unknown => true,
        StepStatus.asking || StepStatus.notRun => false,
      };

  ToolStep copyWith({
    StepStatus? status,
    StepAnswer? answer,
    String? code,
    String? returned,
    DataLabel? label,
    Duration? took,
    bool? online,
  }) => ToolStep._(
    id: id,
    round: round,
    name: name,
    at: at,
    server: server,
    tool: tool,
    note: note,
    sent: sent,
    returned: returned == null ? this.returned : withoutKeys(returned),
    label: label ?? this.label,
    status: status ?? this.status,
    answer: answer ?? this.answer,
    code: code ?? this.code,
    took: took ?? this.took,
    changes: changes,
    online: online ?? this.online,
    contentsKept: contentsKept,
  );

  /// This step without what was sent and what came back.
  ToolStep withoutContents() => ToolStep._(
    id: id,
    round: round,
    name: name,
    at: at,
    server: server,
    tool: tool,
    note: '',
    sent: '',
    returned: '',
    label: label,
    status: status,
    answer: answer,
    code: code,
    took: took,
    changes: changes,
    online: online,
    contentsKept: false,
  );

  /// This step as it stands when nothing will finish it any more, as after
  /// the app was closed in the middle.
  ToolStep settled() => switch (status) {
    StepStatus.asking => copyWith(
      status: StepStatus.notRun,
      code: 'cut_off',
      returned: 'It ended before you answered, so nothing was sent.',
    ),
    StepStatus.running when changes => copyWith(
      status: StepStatus.unknown,
      code: 'cut_off',
      returned:
          'It ended before an answer came. It may or may not have been '
          'done.',
    ),
    StepStatus.running => copyWith(
      status: StepStatus.failed,
      code: 'cut_off',
      returned: 'It ended before an answer came.',
    ),
    _ => this,
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'round': round,
    'name': name,
    if (server.isNotEmpty) 'server': server,
    if (tool != name) 'tool': tool,
    if (note.isNotEmpty) 'note': note,
    if (sent.isNotEmpty) 'sent': sent,
    if (returned.isNotEmpty) 'returned': returned,
    'label': label.name,
    'status': status.name,
    if (answer != StepAnswer.notAsked) 'answer': answer.name,
    'code': ?code,
    'at': at.toUtc().toIso8601String(),
    'took_ms': ?took?.inMilliseconds,
    if (changes) 'changes': true,
    if (online) 'online': true,
    if (!contentsKept) 'contents_kept': false,
  };

  /// Reads a step as [toJson] wrote it. Throws a [FormatException] when it is
  /// damaged. One that was still open is [settled].
  static ToolStep fromJson(Object? json) {
    if (json is! Map<String, Object?>) throw const FormatException('a step');
    T read<T extends Object>(String key, [T? or]) => switch (json[key]) {
      final T v => v,
      null when or != null => or,
      _ => throw FormatException('a step\'s "$key"'),
    };
    E pick<E extends Enum>(List<E> all, String key, [E? or]) {
      final name = read<String>(key, or?.name);
      return all.where((e) => e.name == name).firstOrNull ??
          (throw FormatException('a step\'s "$key"'));
    }

    final at = DateTime.tryParse(read('at'))?.toLocal();
    if (at == null) throw const FormatException('a step\'s "at"');
    final took = read('took_ms', -1);
    final name = read<String>('name');
    return ToolStep(
      id: read('id'),
      round: read('round'),
      name: name,
      at: at,
      server: read('server', ''),
      tool: read('tool', name),
      note: read('note', ''),
      sent: read('sent', ''),
      returned: read('returned', ''),
      label: pick(DataLabel.values, 'label'),
      status: pick(StepStatus.values, 'status'),
      answer: pick(StepAnswer.values, 'answer', StepAnswer.notAsked),
      code: json['code'] == null ? null : read('code'),
      took: took < 0 ? null : Duration(milliseconds: took),
      changes: read('changes', false),
      online: read('online', false),
      contentsKept: read('contents_kept', true),
    ).settled();
  }

  @override
  String toString() => '$id $tool: ${status.name}';
}

/// [args] as text that a person can read, with nothing in them unseen.
String argumentsText(Object? args) =>
    showUnseen(const JsonEncoder.withIndent('  ').convert(args));

/// Reads what [argumentsText] wrote. Throws a [FormatException] when [text] is
/// something else, was cut short or is nested too deeply.
Object? readArguments(String text) => decodeShallow(
  // JSON has no `\u{e0041}`. A backslash before it is taken along, so that
  // text which only looks like such a code stays text.
  text.replaceAllMapped(_escape, (m) {
    final code = m[1];
    if (code == null) return m[0]!;
    return [
      for (final unit in String.fromCharCode(
        int.parse(code, radix: 16),
      ).codeUnits)
        '\\u${unit.toRadixString(16).padLeft(4, '0')}',
    ].join();
  }),
);

final _escape = RegExp(r'\\u\{(10[0-9a-f]{4}|[1-9a-f][0-9a-f]{4})\}|\\.');
