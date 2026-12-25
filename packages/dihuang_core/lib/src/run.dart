import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'chat.dart';
import 'connection.dart';
import 'graph.dart';
import 'host_node.dart';
import 'key.dart';
import 'mcp_box.dart';
import 'model_list.dart' show ReadEnvironment, offMessage;
import 'model_setting.dart';
import 'node_type.dart';
import 'problem.dart';
import 'run_memory.dart';
import 'settings.dart';
import 'subgraph.dart';
import 'tool_loop.dart';
import 'tool_server.dart';
import 'tool_step.dart';

const promptNodeTypeId = 'core.prompt';
const agentNodeTypeId = 'core.agent';
const outputNodeTypeId = 'core.output';

/// The Prompt node: text you type, sent to an agent.
NodeType promptNodeType() => NodeType(
  typeId: promptNodeTypeId,
  title: 'Prompt',
  category: 'Agents',
  description: 'Text you type, such as a question, to send to an agent.',
  outputs: const [SocketSpec('text', 'text')],
  settings: const [
    SettingSpec('text', SettingKind.multiline, label: 'Text', defaultValue: ''),
  ],
);

/// The Agent's inputs that take tools.
const agentToolSockets = ['tools', 'tools_2'];

/// The Agent node: sends its prompt to the model behind its connection and
/// streams the reply out.
NodeType agentNodeType() => NodeType(
  typeId: agentNodeTypeId,
  title: 'Agent',
  category: 'Agents',
  description:
      'Asks the model behind its connection and streams the reply. '
      'Instructions say how it should answer. Link an MCP server into tools '
      'to let it use some.',
  inputs: const [
    SocketSpec('connection', 'connection', required: true),
    SocketSpec('prompt', 'text', required: true),
    SocketSpec('tools', toolsSocketType),
    // Two boxes at most: a model picks worse from a longer list of tools.
    SocketSpec('tools_2', toolsSocketType, label: 'more tools'),
  ],
  outputs: const [SocketSpec('reply', 'text')],
  settings: const [
    SettingSpec(
      'instructions',
      SettingKind.multiline,
      label: 'Instructions',
      defaultValue: '',
    ),
  ],
);

/// The Output node: shows the text linked into it, as it streams in.
NodeType outputNodeType() => NodeType(
  typeId: outputNodeTypeId,
  title: 'Output',
  category: 'Agents',
  description: 'Shows the text linked into it, such as an agent\'s reply.',
  inputs: const [SocketSpec('text', 'text', required: true)],
  showsResult: true,
);

/// The node types a run understands, apart from Connection.
List<NodeType> agentNodeTypes({bool servers = true}) => [
  promptNodeType(),
  agentNodeType(),
  outputNodeType(),
  mcpBoxNodeType(hidden: !servers),
  mcpToolNodeType(hidden: !servers),
];

/// Runs and what they may do (stage 3). Read them with [RunLimits.of].
const runSettings = [
  SettingDef.number(
    'runs.call_seconds',
    group: SettingGroup.ordinary,
    defaultValue: 300,
    min: 10,
    max: 3600,
    description:
        'Longest one agent call may take, in seconds, reply included. A '
        'call that takes longer is stopped.',
  ),
  SettingDef.number(
    'runs.retries',
    group: SettingGroup.ordinary,
    defaultValue: 2,
    min: 0,
    max: 10,
    description:
        'Times to try a call again when the server is busy or fails before '
        'any reply arrives.',
  ),
  SettingDef.number(
    'runs.max_output_tokens',
    group: SettingGroup.safety,
    defaultValue: 4096,
    min: 16,
    max: 393216,
    description:
        'Most tokens one agent call may write, for a connection without a '
        'longest reply of its own. A bigger number can cost more on a paid '
        'service.',
  ),
  SettingDef.choice(
    'runs.cost_ask',
    group: SettingGroup.safety,
    defaultValue: 'every_run',
    choices: ['every_run', 'once_per_session'],
    description:
        'When to ask before a run uses a service that may cost money: every '
        'run, or once per connection each time the app is open.',
  ),
  SettingDef.choice(
    'runs.data_ask',
    group: SettingGroup.safety,
    defaultValue: 'first_time',
    choices: ['every_run', 'first_time'],
    description:
        'When to ask before a run sends your text off this PC: every run, or '
        'the first time for each connection each time the app is open.',
  ),
  SettingDef.choice(
    'runs.unlabelled_label',
    group: SettingGroup.safety,
    defaultValue: 'private',
    choices: ['secret', 'private', 'public'],
    description:
        'How private to count text that a host app\'s node brings into a run '
        'without saying. A connection only gets text up to its own data '
        'label.',
  ),
];

/// The limits a run works within, from settings.
class RunLimits {
  const RunLimits({
    this.callSeconds = 300,
    this.retries = 2,
    this.maxOutputTokens = 4096,
    this.costAsk = 'every_run',
    this.dataAsk = 'first_time',
    this.localAnyHost = false,
    this.subgraphDepth = 8,
    this.unlabelled = DataLabel.private,
  });

  factory RunLimits.of(SettingsStore s) => RunLimits(
    callSeconds: s.value('runs.call_seconds') as int,
    retries: s.value('runs.retries') as int,
    maxOutputTokens: s.value('runs.max_output_tokens') as int,
    costAsk: s.value('runs.cost_ask') as String,
    dataAsk: s.value('runs.data_ask') as String,
    localAnyHost: s.value('connections.local_any_host') as bool,
    subgraphDepth: s.value('graph.subgraph_depth') as int,
    unlabelled: DataLabel.byName(s.value('runs.unlabelled_label'))!,
  );

  final int callSeconds;
  final int retries;
  final int maxOutputTokens;
  final String costAsk;
  final String dataAsk;
  final bool localAnyHost;

  /// Most levels of subgraphs a run goes through.
  final int subgraphDepth;

  /// How private text from a host node counts when it doesn't say.
  final DataLabel unlabelled;
}

/// Why a run must ask before it uses a connection.
enum AskReason {
  /// A hosted service, which may charge for each call.
  costsMoney,

  /// The text leaves this PC.
  leavesPc,
}

/// One connection or MCP server a run wants to use, and why it asks first.
class ApprovalAsk {
  const ApprovalAsk(this.who, this.reasons, {this.calls = 1});

  /// The most calls to its model that one yes can lead to; more than one when
  /// tools are in use.
  final int calls;
  final KeyUser who;
  final Set<AskReason> reasons;

  /// The model connection, or null for an MCP server.
  Connection? get connection => switch (who) {
    final Connection c => c,
    _ => null,
  };

  /// Its address, for a person to read.
  String get address => switch (who) {
    Connection(:final baseUrl) => baseUrl,
    ToolServer(:final place) => place,
    _ => '${who.uri}',
  };
}

/// Asks the owner; true means go ahead. Only the app asks, never an agent.
typedef Approve = Future<bool> Function(List<ApprovalAsk> asks);

/// What the owner said yes to while the app is open. Nothing here is saved,
/// so each time the app opens it asks again.
class RunApprovals {
  final _costs = <String>{};
  final _data = <String>{};

  /// A service on the internet may charge, so it counts as costing money.
  static bool costsMoney(Connection c) => c.onInternet;

  /// Text sent to a hosted service or another computer leaves this PC.
  static bool leavesPc(Connection c) =>
      c.onInternet || !Connection.isThisMachine(c.uri?.host ?? '');

  /// A yes is for this connection at this address; a changed address asks
  /// again.
  static String _key(KeyUser c) => switch (c) {
    ToolServer(:final id, :final address) => 'server $id ${address.trim()}',
    Connection(:final id, :final baseUrl) => '$id ${baseUrl.trim()}',
    _ => '${c.kindName} ${c.id} ${c.uri}',
  };

  /// What must be asked before [connections] and [servers] are used under
  /// [limits].
  List<ApprovalAsk> needed(
    Iterable<Connection> connections,
    RunLimits limits, {
    Iterable<ToolServer> servers = const [],
  }) {
    final asks = <ApprovalAsk>[];
    final seen = <String>{};
    for (final c in connections) {
      if (!seen.add(_key(c))) continue;
      final reasons = <AskReason>{
        if (costsMoney(c) &&
            (limits.costAsk != 'once_per_session' || !_costs.contains(_key(c))))
          AskReason.costsMoney,
        if (leavesPc(c) &&
            (limits.dataAsk != 'first_time' || !_data.contains(_key(c))))
          AskReason.leavesPc,
      };
      if (reasons.isNotEmpty) asks.add(ApprovalAsk(c, reasons));
    }
    for (final s in servers) {
      if (!s.hosted || !seen.add(_key(s))) continue;
      if (limits.dataAsk != 'first_time' || !_data.contains(_key(s))) {
        asks.add(ApprovalAsk(s, const {AskReason.leavesPc}));
      }
    }
    return asks;
  }

  /// Remembers a yes to [asks].
  void grant(List<ApprovalAsk> asks) {
    for (final a in asks) {
      final key = _key(a.who);
      if (a.reasons.contains(AskReason.costsMoney)) _costs.add(key);
      if (a.reasons.contains(AskReason.leavesPc)) _data.add(key);
    }
  }

  /// Forgets every yes.
  void clear() {
    _costs.clear();
    _data.clear();
  }
}

/// Where one node is in a run.
enum NodeRunStatus { waiting, running, done, failed, skipped, stopped }

/// What a node shows during and after a run. [text] and [thinking] are
/// the whole text so far, not only the newest piece.
class NodeRunState {
  const NodeRunState(
    this.status, {
    this.text = '',
    this.thinking = '',
    this.message = '',
    this.outputTokens,
    this.label,
    this.steps = const [],
  });

  final NodeRunStatus status;
  final String text;
  final String thinking;

  /// Tokens an agent wrote, once it is done and its server said.
  final int? outputTokens;

  /// How private the node's text and message are: the highest data label of
  /// what went into them. Null when nothing said so, as before it starts.
  final DataLabel? label;

  /// A plain sentence: a problem, a retry, or a note such as "stopped at the
  /// output token limit".
  final String message;

  /// Every use of a tool so far, in order; on an agent with tools only. Each
  /// says itself how private it is.
  final List<ToolStep> steps;

  /// This state with [steps].
  NodeRunState withSteps(List<ToolStep> steps) => NodeRunState(
    status,
    text: text,
    thinking: thinking,
    message: message,
    outputTokens: outputTokens,
    label: label,
    steps: steps,
  );

  @override
  String toString() => '${status.name}: $message';
}

/// How a run ended.
enum RunOutcome {
  /// Every needed node ran.
  done,

  /// The graph can't run as it is; [RunResult.problems] say why. Nothing
  /// was sent.
  cantRun,

  /// The owner said no when asked. Nothing was sent.
  refused,

  /// A node failed.
  failed,

  /// Stopped by the owner.
  stopped,
}

class RunResult {
  const RunResult(
    this.outcome, {
    this.problems = const [],
    this.message = '',
    this.outputTokens,
  });
  final RunOutcome outcome;
  final List<GraphProblem> problems;
  final String message;

  /// Tokens written by all agents, when every server reported them.
  final int? outputTokens;
}

/// Waits before a retry; tests pass one that doesn't wait.
typedef RetryWait = Future<void> Function(Duration delay);

/// Makes one chat call; [streamChat] unless a test or host puts in its own.
typedef ChatCall = Future<ChatResult> Function(
  Connection c,
  ChatRequest request, {
  ChatLimits limits,
  ReadEnvironment? readEnvironment,
  void Function(ChatPiece piece)? onPiece,
  StopSignal? stop,
});

/// Waits for real; the default [RetryWait].
Future<void> realRetryWait(Duration d) => Future<void>.delayed(d);

/// The wait before retry [attempt] (1, 2, ...): 1 s, 2 s, 4 s, up to 30 s.
Duration retryDelay(int attempt) =>
    Duration(seconds: min(30, 1 << (attempt - 1)));

/// Runs the part of [graph] that feeds its Output nodes, one node at a time.
///
/// Before anything is sent the whole graph is checked, and a run that would
/// use a service that may cost money or send text off this PC asks first
/// through [approve], as the settings in [limits] say. [onNode] hears every
/// change of a node's state, including each streamed piece of a reply.
Future<RunResult> runGraph({
  required Graph graph,
  required NodeTypeRegistry types,
  required Connection? Function(String id) connectionById,
  required RunApprovals approvals,
  required Approve approve,
  RunLimits limits = const RunLimits(),
  void Function(String nodeId, NodeRunState state)? onNode,
  ReadEnvironment? readEnvironment,
  StoredKeyCheck? keyCheck,
  StopSignal? stop,
  RetryWait wait = realRetryWait,
  ChatCall chat = streamChat,
  Map<String, HostNodeRun> hostNodes = const {},
  ServerAccess? servers,
  ToolLimits toolLimits = const ToolLimits(),
}) async {
  final plan = planRun(
    graph,
    types,
    connectionById,
    limits: limits,
    readEnvironment: readEnvironment,
    keyCheck: keyCheck,
    hostTypes: hostNodes.keys.toSet(),
    servers: servers,
  );
  if (plan.problems.isNotEmpty) {
    return RunResult(
      RunOutcome.cantRun,
      problems: plan.problems,
      message: plan.problems.first.message,
    );
  }
  final asks = approvals.needed(
    plan.connections.values,
    limits,
    servers: [for (final b in plan.boxes.values) b.server],
  );
  if (asks.isNotEmpty) {
    if (!await approve(asks)) {
      return const RunResult(
        RunOutcome.refused,
        message: 'Not run: you said no, so nothing was sent.',
      );
    }
    approvals.grant(asks);
  }
  void tell(String id, NodeRunState s) => onNode?.call(id, s);
  final g = plan.graph;
  for (final id in plan.order) {
    tell(id, const NodeRunState(NodeRunStatus.waiting));
  }

  // One for all agents and tool nodes of this run, and for no other run.
  final memory = RunMemory();
  final values = <SocketRef, String>{};
  // How private each value is; text the owner typed is public.
  final labels = <SocketRef, DataLabel>{};
  int? tokens = 0;
  String? failedNode;
  final showsFailure = <String>{}; // Output nodes already showing it
  var stopped = false;
  for (final id in plan.order) {
    final node = g.nodes[id]!;
    String input(String key) {
      final link = g.linkInto(SocketRef(id, key));
      return link == null ? '' : values[link.from] ?? '';
    }

    DataLabel labelOf(String key) {
      final link = g.linkInto(SocketRef(id, key));
      return link == null
          ? DataLabel.public
          : labels[link.from] ?? DataLabel.public;
    }

    if (failedNode != null || stopped) {
      if (showsFailure.contains(id)) continue;
      tell(
        id,
        NodeRunState(
          stopped ? NodeRunStatus.stopped : NodeRunStatus.skipped,
          message: stopped
              ? 'Stopped before it ran.'
              : 'Didn\'t run, because $failedNode failed.',
        ),
      );
      continue;
    }
    if (stop?.stopped ?? false) {
      stopped = true;
      tell(
        id,
        const NodeRunState(
          NodeRunStatus.stopped,
          message: 'Stopped before it ran.',
        ),
      );
      continue;
    }
    switch (node.typeId) {
      case promptNodeTypeId:
        final text = _setting(node, types, 'text');
        values[SocketRef(id, 'text')] = text;
        tell(id, NodeRunState(NodeRunStatus.done, text: text));
      case connectionNodeTypeId:
        values[SocketRef(id, 'connection')] = _setting(
          node,
          types,
          'connection',
        );
        tell(id, const NodeRunState(NodeRunStatus.done));
      case mcpBoxNodeTypeId:
        // It waits until an agent uses it.
        values[SocketRef(id, 'tools')] = id;
      case mcpToolNodeTypeId:
        final box = plan.boxes[id]!;
        ToolUse? use;
        ToolBelt? belt;
        try {
          belt = await ToolBelt.open(
            servers!,
            [box],
            limits: toolLimits,
            agent: id,
            run: memory,
            tell: tell,
            stop: stop,
          );
          use = await belt.useOnly(
            (tool) => textArguments(
              tool,
              field: _setting(node, types, 'field'),
              text: input('text'),
              more: jsonObject(_setting(node, types, 'more'))!,
            ),
            known: labelOf('text'),
          );
        } on ServerProblem catch (e) {
          use = e.code == 'stopped' ? null : ToolUse.no(e.code, e.message);
        }
        await belt?.close(NodeRunStatus.done);
        if (use == null || (stop?.stopped ?? false)) {
          stopped = true;
          tell(
            id,
            NodeRunState(
              NodeRunStatus.stopped,
              message: belt?.cutOffText ?? 'Stopped.',
            ),
          );
          continue;
        }
        if (!use.ok) {
          failedNode = '${box.server.name} in $id';
          tell(
            id,
            NodeRunState(
              NodeRunStatus.failed,
              message: use.code == 'refused'
                  ? 'You said no, so nothing was sent.'
                  : use.text,
            ),
          );
          continue;
        }
        final label = higherLabel(labelOf('text'), use.label);
        values[SocketRef(id, 'text')] = use.text;
        labels[SocketRef(id, 'text')] = label;
        tell(
          id,
          NodeRunState(NodeRunStatus.done, text: use.text, label: label),
        );
      case passNodeTypeId:
        final link = g.linkInto(SocketRef(id, 'in'));
        values[SocketRef(id, 'value')] = input('in');
        labels[SocketRef(id, 'value')] = labelOf('in');
        final thought = link == null ? null : plan.thinking[link.from];
        if (thought != null) plan.thinking[SocketRef(id, 'value')] = thought;
        tell(id, const NodeRunState(NodeRunStatus.done));
      case outputNodeTypeId:
        final link = g.linkInto(SocketRef(id, 'text'));
        final from = link == null ? null : plan.thinking[link.from];
        tell(
          id,
          NodeRunState(
            NodeRunStatus.done,
            text: input('text'),
            thinking: from ?? '',
            label: labelOf('text'),
          ),
        );
      case agentNodeTypeId:
        final c = plan.connections[input('connection')]!;
        final outputs = _outputsFed(g, SocketRef(id, 'reply'));
        ToolBelt? belt;
        NodeRunState? shown;
        // Every state of the agent carries the tools it used so far.
        void show(NodeRunState s) {
          shown = s;
          tell(id, s.withSteps(belt?.steps ?? const []));
        }

        void fail(NodeRunState s) {
          failedNode = '${c.name} in $id';
          show(s);
          // Show the failure where the reply would have been too.
          for (final o in outputs) {
            showsFailure.add(o);
            tell(o, s);
          }
        }

        final boxes = {
          for (final key in agentToolSockets) ?plan.boxes[input(key)],
        }.toList();
        if (boxes.isNotEmpty) {
          show(
            const NodeRunState(
              NodeRunStatus.running,
              message: 'Connecting to its tools…',
            ),
          );
          try {
            belt = await ToolBelt.open(
              servers!,
              boxes,
              limits: toolLimits,
              agent: id,
              run: memory,
              tell: tell,
              stop: stop,
              onStep: (_) {
                if (shown case final s?) show(s);
                return null;
              },
            );
          } on ServerProblem catch (e) {
            for (final b in boxes) {
              tell(
                b.nodeId,
                NodeRunState(
                  e.code == 'stopped'
                      ? NodeRunStatus.stopped
                      : NodeRunStatus.failed,
                  message: e.message,
                ),
              );
            }
            if (e.code == 'stopped') {
              stopped = true;
              show(
                const NodeRunState(NodeRunStatus.stopped, message: 'Stopped.'),
              );
            } else {
              fail(NodeRunState(NodeRunStatus.failed, message: e.message));
            }
            continue;
          }
        }
        final messages = _messages(
          [
            _setting(node, types, 'instructions').trim(),
            if (belt != null) toolRules,
          ].where((t) => t.isNotEmpty).join('\n\n'),
          input('prompt'),
        );
        final r = await toolLoop(
          connection: c,
          messages: messages,
          // The instructions are typed by the owner; the prompt may come
          // from a tool.
          labels: [
            for (final m in messages)
              m.role == 'user' ? labelOf('prompt') : DataLabel.public,
          ],
          tools: belt?.tools ?? const [],
          maxRounds: belt == null ? 1 : toolLimits.rounds,
          carryOut:
              (
                call,
                args, {
                required round,
                required cutOff,
                required known,
                required note,
              }) {
                show(
                  NodeRunState(
                    NodeRunStatus.running,
                    message: 'Round $round: ${call.name}',
                    // The model writes the name, and may put in it what it read.
                    label: known,
                  ),
                );
                return belt == null
                    ? Future.value()
                    : belt.call(
                        call,
                        args,
                        cutOff: cutOff,
                        known: known,
                        round: round,
                        note: note,
                      );
              },
          limits: limits,
          readEnvironment: readEnvironment,
          stop: stop,
          wait: wait,
          chat: chat,
          tell: (s) {
            show(s);
            if (s.status == NodeRunStatus.running) {
              for (final o in outputs) {
                tell(o, s);
              }
            }
          },
        );
        final reply = r.reply;
        final text = reply?.content ?? '';
        final byStop =
            r.outcome == ToolLoopOutcome.stopped || (stop?.stopped ?? false);
        // Without tools a model can still ask for one; its words are the
        // answer then, as before.
        final answered =
            r.outcome == ToolLoopOutcome.answered ||
            (belt == null && r.outcome == ToolLoopOutcome.halted && !byStop);
        await belt?.close(
          answered
              ? NodeRunStatus.done
              : byStop
              ? NodeRunStatus.stopped
              : NodeRunStatus.done,
        );
        if (!answered) {
          final s = NodeRunState(
            byStop ? NodeRunStatus.stopped : NodeRunStatus.failed,
            text: text,
            thinking: r.thinking,
            // Half a reply is as private as a whole one.
            label: r.sent,
            message: byStop
                ? belt?.cutOffText ?? 'Stopped.'
                : r.outcome == ToolLoopOutcome.roundsUsed
                ? 'The agent used all ${toolLimits.rounds} of its rounds and '
                      'was still using tools. You can raise "Rounds" under '
                      'Tools in Settings.'
                : r.message,
          );
          if (byStop) {
            stopped = true;
            show(s);
          } else {
            fail(s);
          }
          continue;
        }
        values[SocketRef(id, 'reply')] = text;
        labels[SocketRef(id, 'reply')] = r.sent;
        plan.thinking[SocketRef(id, 'reply')] = r.thinking;
        final out = r.outputTokens;
        tokens = out == null || tokens == null ? null : tokens + out;
        show(
          NodeRunState(
            NodeRunStatus.done,
            text: text,
            thinking: r.thinking,
            outputTokens: out,
            label: r.sent,
            message: [
              if (belt?.usedText case final used? when used.isNotEmpty) used,
              if (reply!.hitLimit)
                'Stopped at the output token limit '
                    '(${longestReplyOf(c, limits.maxOutputTokens)}). '
                    '${longestReplyAdvice(c)}'
              else if (r.redacted > 0)
                'Sent with ${r.redacted} part(s) left out, as '
                    '${c.name} only takes ${c.maxLabel.name} text.',
            ].join(' '),
          ),
        );
      default:
        final runHost = hostNodes[node.typeId];
        if (runHost == null) continue; // planRun only lets known types in
        final type = types.typeOf(node)!;
        var inLabel = DataLabel.public;
        for (final i in type.inputs) {
          inLabel = higherLabel(inLabel, labelOf(i.key));
        }
        tell(id, const NodeRunState(NodeRunStatus.running));
        HostNodeResult r;
        try {
          r = await runHost(
            HostNodeCall(
              nodeId: id,
              inputs: {for (final i in type.inputs) i.key: input(i.key)},
              settings: {
                for (final s in type.settings)
                  s.key: node.settings[s.key] ?? s.defaultValue,
              },
              inputLabel: inLabel,
              progress: (m) =>
                  tell(id, NodeRunState(NodeRunStatus.running, message: m)),
              stop: stop,
            ),
          );
        } on Object catch (e) {
          r = HostNodeResult.failed('${type.title} $id broke: $e');
        }
        if (stop?.stopped ?? false) {
          stopped = true;
          tell(
            id,
            const NodeRunState(NodeRunStatus.stopped, message: 'Stopped.'),
          );
          continue;
        }
        if (!r.ok) {
          failedNode = '${type.title} $id';
          tell(id, NodeRunState(NodeRunStatus.failed, message: r.error!));
          continue;
        }
        // Text a tool brings in is at least as private as what went in.
        final label = higherLabel(inLabel, r.label ?? limits.unlabelled);
        // Private text asks by itself; the public kind can hold orders too.
        label == DataLabel.public
            ? memory.heard('node $id', label)
            : memory.heardPrivate('node $id', label);
        for (final o in type.outputs) {
          values[SocketRef(id, o.key)] = r.outputs[o.key] ?? '';
          labels[SocketRef(id, o.key)] = label;
        }
        tell(
          id,
          NodeRunState(
            NodeRunStatus.done,
            text: type.outputs.length == 1
                ? r.outputs[type.outputs.single.key] ?? ''
                : '',
            label: label,
            message: r.message,
          ),
        );
    }
  }
  if (stopped) {
    return const RunResult(RunOutcome.stopped, message: 'Stopped.');
  }
  if (failedNode != null) {
    return RunResult(RunOutcome.failed, message: '$failedNode failed.');
  }
  return RunResult(RunOutcome.done, outputTokens: tokens);
}

/// The Output nodes [from] feeds, straight or through subgraph sockets.
List<String> _outputsFed(Graph graph, SocketRef from) {
  final found = <String>[];
  void follow(SocketRef s) {
    for (final l in graph.linksInOrder) {
      if (l.from != s) continue;
      final to = graph.nodes[l.to.node];
      if (to?.typeId == outputNodeTypeId) found.add(l.to.node);
      if (to?.typeId == passNodeTypeId) follow(SocketRef(to!.id, 'value'));
    }
  }

  follow(from);
  return found;
}

/// The messages a connection may get, by their labels.
class LabelGate {
  const LabelGate(this.messages, this.sent, this.redacted, this.blocked);

  /// What to send; empty when [blocked].
  final List<ChatMessage> messages;

  /// The highest label actually sent; markers carry none.
  final DataLabel sent;

  /// How many messages were replaced by a marker.
  final int redacted;

  /// Why nothing may be sent, or null.
  final String? blocked;
}

/// Checks [messages], labelled [labels] (same order), against [c]'s data
/// label: above it, a message stops the call (block) or is replaced by a
/// marker (redact). The owner allows more by raising the connection's data
/// label on the Connections page.
LabelGate gateLabels(
  Connection c,
  List<ChatMessage> messages,
  List<DataLabel> labels,
) {
  final out = <ChatMessage>[];
  var sent = DataLabel.public;
  var redacted = 0;
  for (final (i, m) in messages.indexed) {
    final label = labels[i];
    if (label.index <= c.maxLabel.index) {
      out.add(m);
      sent = higherLabel(sent, label);
      continue;
    }
    if (c.onExceed == OnExceed.block) {
      return LabelGate(
        const [],
        DataLabel.public,
        0,
        'Not sent to ${c.name}: the text is marked ${label.name}, and '
        '${c.name} only takes ${c.maxLabel.name} text. To send it, raise '
        'its data label on the Connections page.',
      );
    }
    redacted++;
    final marker = redactionMarker(label);
    out.add(
      m.toolCallId == null
          ? m.toolCalls.isEmpty
                ? ChatMessage(m.role, marker)
                // Its calls stay, or the answers to them would hang loose; what
                // they say is left out.
                : ChatMessage.assistant(
                    marker,
                    toolCalls: [
                      for (final t in m.toolCalls)
                        ChatToolCall(t.id, t.name, '{}'),
                    ],
                  )
          : ChatMessage.tool(m.toolCallId!, marker),
    );
  }
  return LabelGate(List.unmodifiable(out), sent, redacted, null);
}

List<ChatMessage> _messages(String instructions, String prompt) => [
  if (instructions.trim().isNotEmpty) ChatMessage('system', instructions),
  ChatMessage('user', prompt),
];

String _setting(Node node, NodeTypeRegistry types, String key) {
  final v =
      node.settings[key] ?? types.typeOf(node)?.setting(key)?.defaultValue;
  return v is String ? v : '';
}

/// Makes one chat call, trying again as [RunLimits.retries] allows when the
/// server is busy or fails before any reply arrives. [tell] hears each step
/// and each streamed piece, as a running node's state.
Future<ChatResult> chatWithRetries(
  Connection c,
  ChatRequest request,
  RunLimits limits,
  ReadEnvironment? readEnvironment,
  StopSignal? stop,
  RetryWait wait,
  ChatCall chat,
  void Function(NodeRunState) tell,
) async {
  for (var attempt = 0; ; attempt++) {
    final content = StringBuffer(), thinking = StringBuffer();
    tell(
      NodeRunState(
        NodeRunStatus.running,
        message: attempt == 0
            ? 'Asking ${c.name}…'
            : 'Trying again ($attempt of ${limits.retries})…',
      ),
    );
    final r = await chat(
      c,
      request,
      limits: ChatLimits(
        seconds: limits.callSeconds,
        localAnyHost: limits.localAnyHost,
      ),
      readEnvironment: readEnvironment,
      stop: stop,
      onPiece: (p) {
        content.write(p.content);
        thinking.write(p.thinking);
        tell(
          NodeRunState(
            NodeRunStatus.running,
            text: content.toString(),
            thinking: thinking.toString(),
            message: 'Answering…',
          ),
        );
      },
    );
    if (r.ok || !r.retryable || attempt >= limits.retries) return r;
    if (stop?.stopped ?? false) return r;
    final delay = retryDelay(attempt + 1);
    tell(
      NodeRunState(
        NodeRunStatus.running,
        message:
            '${r.message} Trying again in ${delay.inSeconds} s '
            '(${attempt + 1} of ${limits.retries}).',
      ),
    );
    await Future.any([wait(delay), if (stop != null) stop.whenStopped]);
    if (stop?.stopped ?? false) {
      return const ChatResult.failed('stopped', 'Stopped.');
    }
  }
}

/// What a run will do, worked out before anything is sent: the nodes in the
/// order they run, the connections the agents use, or the problems that
/// stop the run.
class RunPlan {
  RunPlan(
    this.order,
    this.connections,
    this.problems, {
    Graph? graph,
    this.boxes = const {},
  }) : graph = graph ?? Graph(id: 'empty');
  final List<String> order;

  /// The graph that runs: the one planned, with every Subgraph node
  /// replaced by the nodes inside it (ids like "n5/n2").
  final Graph graph;

  /// By connection id.
  final Map<String, Connection> connections;
  final List<GraphProblem> problems;

  /// The MCP boxes that agents use, by node id.
  final Map<String, McpBox> boxes;

  /// Thinking of each agent's reply, passed to the Output nodes it feeds.
  final thinking = <SocketRef, String>{};
}

/// Checks [graph] and orders the nodes that feed its Output nodes. Every
/// problem is found, not only the first, so the owner can fix them in one go.
RunPlan planRun(
  Graph planned,
  NodeTypeRegistry types,
  Connection? Function(String id) connectionById, {
  RunLimits limits = const RunLimits(),
  ReadEnvironment? readEnvironment,
  StoredKeyCheck? keyCheck,
  Set<String> hostTypes = const {},
  ServerAccess? servers,
}) {
  final env = readEnvironment ?? (String name) => Platform.environment[name];
  final (flat, deep) = flattenGraph(
    planned,
    types,
    maxDepth: limits.subgraphDepth,
  );
  final graph = flat;
  final problems = <GraphProblem>[...deep];
  void p(String code, String message, List<String> ids) =>
      problems.add(GraphProblem(code, message, ids: ids));

  final targets = [
    for (final n in graph.nodesInOrder)
      if (n.typeId == outputNodeTypeId) n.id,
  ];
  if (targets.isEmpty) {
    p(
      'no_output',
      'Nothing to run: add an Output node and link an agent\'s reply into it.',
      const [],
    );
    return RunPlan(const [], const {}, problems, graph: graph);
  }

  const runnable = {
    promptNodeTypeId,
    agentNodeTypeId,
    outputNodeTypeId,
    connectionNodeTypeId,
    mcpBoxNodeTypeId,
    mcpToolNodeTypeId,
    passNodeTypeId,
  };
  final order = <String>[];
  final done = <String>{}, visiting = <String>{};
  void visit(String id) {
    if (done.contains(id)) return;
    if (!visiting.add(id)) {
      p('loop', 'Node $id is part of a loop, so it can\'t run.', [id]);
      return;
    }
    final node = graph.nodes[id]!;
    final type = types.typeOf(node);
    if (node.typeId == graphInputTypeId || node.typeId == graphOutputTypeId) {
      p(
        'outside_subgraph',
        '${type?.title ?? node.typeId} $id only works inside a subgraph.',
        [id],
      );
    } else if (type == null ||
        !(runnable.contains(node.typeId) || hostTypes.contains(node.typeId))) {
      p(
        'cant_run_node',
        'Node $id (${type?.title ?? node.typeId}) can\'t run yet: only '
            'Prompt, Agent, Output, Connection and MCP nodes run in this '
            'version.',
        [id],
      );
    } else {
      for (final input in type.inputs) {
        final link = graph.linkInto(SocketRef(id, input.key));
        if (link == null) {
          if (node.typeId == passNodeTypeId) {
            final sub = _setting(node, types, 'subgraph');
            final name = _setting(node, types, 'name');
            final isInput = _setting(node, types, 'role') == 'input';
            p(
              'missing_input',
              isInput
                  ? 'Subgraph $sub needs a link into its "$name" input.'
                  : 'Inside subgraph $sub, Graph output "$name" has nothing '
                        'linked into it.',
              [sub, id],
            );
          } else if (input.required) {
            p(
              'missing_input',
              '${type.title} $id needs a link into "${input.label}".',
              [id, input.key],
            );
          }
        } else {
          visit(link.from.node);
        }
      }
    }
    visiting.remove(id);
    done.add(id);
    order.add(id);
  }

  for (final t in targets) {
    visit(t);
  }

  final connections = <String, Connection>{};
  final boxes = <String, McpBox>{};
  for (final id in order) {
    final node = graph.nodes[id]!;
    switch (node.typeId) {
      case promptNodeTypeId:
        if (_setting(node, types, 'text').trim().isEmpty) {
          p('empty_prompt', 'Prompt $id is empty. Type what to ask.', [id]);
        }
      case connectionNodeTypeId:
        final cid = _setting(node, types, 'connection');
        if (connections.containsKey(cid)) continue;
        final (c, found) = checkConnectionNode(
          id,
          cid,
          connectionById,
          limits: limits,
          readEnvironment: env,
          keyCheck: keyCheck,
        );
        problems.addAll(found);
        if (c == null) continue;
        connections[cid] = c;
      case mcpBoxNodeTypeId || mcpToolNodeTypeId:
        final (box, found) = readMcpBox(id, node.settings, servers);
        if (node.typeId == mcpToolNodeTypeId) {
          if (box != null && box.picks.length > 1) {
            p('mcp_server', 'MCP tool $id takes one tool. Tick only one.', [
              id,
            ]);
          }
          if (jsonObject(_setting(node, types, 'more')) == null) {
            p(
              'mcp_server',
              'What MCP tool $id has under "More for the tool" is not a JSON '
                  'object, such as {"count": 5}.',
              [id],
            );
          }
        }
        for (final why in found) {
          p('mcp_server', why, [id]);
        }
        if (box != null) boxes[id] = box;
    }
  }

  // The node a value comes from, through the sockets of subgraphs.
  Node? source(String id, String key) {
    var link = graph.linkInto(SocketRef(id, key));
    while (link != null) {
      final from = graph.nodes[link.from.node];
      if (from?.typeId != passNodeTypeId) return from;
      link = graph.linkInto(SocketRef(from!.id, 'in'));
    }
    return null;
  }

  // What a box reads goes to its agent's model, so a pair that can't work is
  // said now, before anything is sent or paid for.
  for (final id in order) {
    if (graph.nodes[id]!.typeId != agentNodeTypeId) continue;
    final from = source(id, 'connection');
    final c = from == null
        ? null
        : connections[_setting(from, types, 'connection')];
    if (c == null || c.onExceed != OnExceed.block) continue;
    for (final key in agentToolSockets) {
      final box = boxes[source(id, key)?.id];
      if (box == null || box.server.label.index <= c.maxLabel.index) continue;
      p(
        'too_private',
        'What ${box.server.name} reads counts as ${box.server.label.name}, and '
            '${c.name} only takes ${c.maxLabel.name} text. Link agent $id to '
            'another connection, or change one of the two on the Connections '
            'page.',
        [id, key],
      );
    }
  }
  return RunPlan(order, connections, problems, graph: graph, boxes: boxes);
}

/// Checks the connection [cid] picked on Connection node [nodeId]: that one
/// is picked, that it is in the library and switched on, that its address and
/// model are set and that its key is there (in the environment, or by
/// [keyCheck] in the app's own key store). Gives the
/// connection (null when it can't be used at all) and every problem found.
(Connection?, List<GraphProblem>) checkConnectionNode(
  String nodeId,
  String cid,
  Connection? Function(String id) connectionById, {
  RunLimits limits = const RunLimits(),
  ReadEnvironment? readEnvironment,
  StoredKeyCheck? keyCheck,
}) {
  final env = readEnvironment ?? (String name) => Platform.environment[name];
  final problems = <GraphProblem>[];
  void p(String code, String message, List<String> ids) =>
      problems.add(GraphProblem(code, message, ids: ids));
  if (cid.isEmpty) {
    p(
      'no_connection',
      'Connection $nodeId has none picked. Pick one on the node.',
      [nodeId],
    );
    return (null, problems);
  }
  final c = connectionById(cid);
  if (c == null) {
    p(
      'missing_connection',
      'Connection $nodeId uses "$cid", which is not in your connections. '
          'Add it on the Connections page or pick another.',
      [nodeId, cid],
    );
    return (null, problems);
  }
  if (!c.enabled) {
    p('off', offMessage(c), [nodeId, cid]);
    return (c, problems);
  }
  for (final f in c.check(localAnyHost: limits.localAnyHost)) {
    p(f.code, '${c.name}: ${f.message}', [nodeId, cid]);
  }
  if (c.model.trim().isEmpty) {
    p(
      'no_model',
      '${c.name} has no model picked. Pick one on the Connections page.',
      [nodeId, cid],
    );
  }
  final ref = c.credentialRef;
  if (ref != null) {
    final key = env(ref);
    if (key == null || key.trim().isEmpty) {
      p('key_missing', noKeyMessage(c), [nodeId, cid]);
    }
  } else if (c.keyStored) {
    final why = keyCheck == null ? noKeyMessage(c) : keyCheck(c);
    if (why != null) p('key_missing', why, [nodeId, cid]);
  }
  return (c, problems);
}
