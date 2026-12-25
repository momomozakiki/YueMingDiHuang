import 'dart:convert';
import 'dart:math' show max;

import 'agent_tools.dart';
import 'author.dart';
import 'chat.dart';
import 'commands.dart';
import 'connection.dart';
import 'editor.dart';
import 'graph.dart';
import 'graph_file.dart';
import 'key.dart';
import 'mcp_box.dart' show ServerAccess;
import 'model_list.dart' show ReadEnvironment;
import 'model_setting.dart';
import 'node_type.dart';
import 'problem.dart';
import 'run.dart';
import 'settings.dart';
import 'subgraph.dart';
import 'tool_loop.dart';
import 'tools.dart';

const builderNodeTypeId = 'core.builder';

/// Node types that count as agent nodes for the builder caps.
const agentLikeTypeIds = {agentNodeTypeId, builderNodeTypeId};

/// The Builder node: given a request in plain words and a connection, it
/// asks the model to build or change the graph with the canvas tools. Its
/// edits come back as a plan the owner looks at before anything changes.
NodeType builderNodeType() => NodeType(
  typeId: builderNodeTypeId,
  title: 'Builder',
  category: 'Agents',
  description:
      'Builds or changes this graph from a request in plain words. You see '
      'its plan before anything changes.',
  inputs: const [SocketSpec('connection', 'connection', required: true)],
  settings: const [
    SettingSpec(
      'request',
      SettingKind.multiline,
      label: 'Request',
      defaultValue: '',
    ),
    SettingSpec(
      'instructions',
      SettingKind.multiline,
      label: 'Instructions',
      defaultValue: '',
    ),
  ],
  showsResult: true,
);

/// What builders may do (stage 5). Read them with [BuilderLimits.of].
const builderSettings = [
  SettingDef.number(
    'builder.rounds',
    group: SettingGroup.safety,
    defaultValue: 20,
    min: 1,
    max: 200,
    description:
        'Most times a builder may ask its model in one build. Each time is '
        'one call, so a bigger number can cost more on a paid service.',
  ),
  SettingDef.number(
    'builder.agent_nodes_per_build',
    group: SettingGroup.safety,
    defaultValue: 10,
    min: 1,
    max: 100,
    description: 'Most Agent and Builder nodes a builder may add in one build.',
  ),
  SettingDef.number(
    'builder.nodes_per_build',
    group: SettingGroup.safety,
    defaultValue: 40,
    min: 1,
    max: 500,
    description: 'Most nodes of any kind a builder may add in one build.',
  ),
  SettingDef.number(
    'builder.agent_nodes_per_graph',
    group: SettingGroup.safety,
    defaultValue: 50,
    min: 1,
    max: 1000,
    description:
        'Most Agent and Builder nodes a builder may leave in the graph.',
  ),
  SettingDef.toggle(
    'builder.make_builders',
    group: SettingGroup.safety,
    defaultValue: false,
    description: 'Lets a builder add Builder nodes.',
  ),
  SettingDef.choice(
    'builder.apply',
    group: SettingGroup.safety,
    defaultValue: 'after_owner_ok',
    choices: ['after_owner_ok', 'within_caps'],
    description:
        'When a builder\'s plan changes the graph: after you press Apply, or '
        'at once when it stays within the caps (you can still undo it). A '
        'plan made after reading private text always waits for you.',
  ),
  SettingDef.toggle(
    'builder.may_run',
    group: SettingGroup.safety,
    defaultValue: false,
    description:
        'Lets a builder ask to run the graph. Every run it asks for still '
        'asks you first, and the cost and data questions still apply.',
  ),
];

/// The builder settings as they are now.
class BuilderLimits {
  const BuilderLimits({
    this.rounds = 20,
    this.agentNodesPerBuild = 10,
    this.nodesPerBuild = 40,
    this.agentNodesPerGraph = 50,
    this.makeBuilders = false,
    this.autoApply = false,
    this.mayRun = false,
    this.subgraphDepth = 8,
  });

  factory BuilderLimits.of(SettingsStore s) {
    int n(String key) => (s.value(key) as num).toInt();
    return BuilderLimits(
      rounds: n('builder.rounds'),
      agentNodesPerBuild: n('builder.agent_nodes_per_build'),
      nodesPerBuild: n('builder.nodes_per_build'),
      agentNodesPerGraph: n('builder.agent_nodes_per_graph'),
      makeBuilders: s.value('builder.make_builders') == true,
      autoApply: s.value('builder.apply') == 'within_caps',
      mayRun: s.value('builder.may_run') == true,
      subgraphDepth: n('graph.subgraph_depth'),
    );
  }

  final int rounds, agentNodesPerBuild, nodesPerBuild, agentNodesPerGraph;
  final bool makeBuilders, autoApply, mayRun;

  /// Most levels of subgraphs, counted from the main graph.
  final int subgraphDepth;
}

/// A builder's edits, gathered on a copy of the graph and not yet applied.
class BuildPlan {
  const BuildPlan({
    required this.builderId,
    required this.baseSequence,
    required this.commands,
    required this.lines,
    this.added = const [],
  });

  /// The Builder node that made it.
  final String builderId;

  /// The editor's sequence when the build started; the plan applies only
  /// while the graph is unchanged since.
  final int baseSequence;

  /// The edits in order, in their JSON form.
  final List<Map<String, Object?>> commands;

  /// What the plan changes, one plain line each, for the owner to read.
  final List<String> lines;

  /// Ids of the nodes it adds, in order.
  final List<String> added;

  bool get isEmpty => commands.isEmpty;
}

enum BuildOutcome {
  /// A plan waits for Apply or Discard.
  planned,

  /// The plan was applied at once ("builder.apply" is "within_caps").
  applied,

  /// The model finished without changing anything.
  nothingToDo,

  /// Something in the graph or settings stops the build before it starts.
  cantBuild,

  /// The owner said no to the cost or data question.
  refused,

  /// A call failed.
  failed,

  /// The owner pressed Stop.
  stopped,

  /// An edit went over a cap; the plan up to it is kept.
  capReached,

  /// The model was still calling tools when the rounds ran out; the plan
  /// so far is kept.
  roundsUsed,
}

class BuildResult {
  const BuildResult(
    this.outcome, {
    this.message = '',
    this.report = '',
    this.plan,
    this.problems = const [],
    this.rounds = 0,
    this.outputTokens,
    this.label,
  });

  final BuildOutcome outcome;

  /// How the build ended, in plain words. Empty for a plan, unless the owner
  /// must know something of it first.
  final String message;

  /// The model's own summary of what it did.
  final String report;

  /// The edits to review; null or empty when there are none.
  final BuildPlan? plan;
  final List<GraphProblem> problems;

  /// Calls made to the model.
  final int rounds;

  /// Tokens written over all calls; null when the server didn't say.
  final int? outputTokens;

  /// How private [message] and [report] are: the highest label of what the
  /// model was sent. Null when nothing was.
  final DataLabel? label;
}

/// Runs the Builder node [builderId]: the model calls the canvas tools on a
/// copy of the graph as `Author.builder(builderId)`, and its edits come back
/// as a [BuildPlan]. The graph itself changes only through [applyBuildPlan],
/// or at once when "builder.apply" is "within_caps".
Future<BuildResult> runBuild({
  required GraphEditor editor,
  required String builderId,
  required List<Connection> Function() connections,
  required SettingsStore settings,
  required RunApprovals approvals,
  required Approve approve,
  RunRequest? run,
  ReadEnvironment? readEnvironment,
  StoredKeyCheck? keyCheck,
  ServerAccess? servers,
  StopSignal? stop,
  RetryWait wait = realRetryWait,
  ChatCall chat = streamChat,
  void Function(NodeRunState state)? onState,
}) async {
  final limits = RunLimits.of(settings);
  final caps = BuilderLimits.of(settings);
  void tell(NodeRunState s) => onState?.call(s);
  BuildResult cant(List<GraphProblem> problems) => BuildResult(
    BuildOutcome.cantBuild,
    problems: problems,
    message: problems.first.message,
  );

  final node = editor.graph.nodes[builderId];
  if (node == null || node.typeId != builderNodeTypeId) {
    return cant([
      GraphProblem('no_node', 'There is no Builder node $builderId.'),
    ]);
  }
  String setting(String key) {
    final v = node.settings[key];
    return v is String ? v : '';
  }

  final request = setting('request').trim();
  final problems = <GraphProblem>[
    if (request.isEmpty)
      GraphProblem(
        'empty_request',
        'Builder $builderId has no request. Type what to build.',
        ids: [builderId],
      ),
  ];
  Connection? c;
  final link = editor.graph.linkInto(SocketRef(builderId, 'connection'));
  final from = link == null ? null : editor.graph.nodes[link.from.node];
  if (from == null || from.typeId != connectionNodeTypeId) {
    problems.add(
      GraphProblem(
        'missing_input',
        'Builder $builderId needs a link into "connection".',
        ids: [builderId, 'connection'],
      ),
    );
  } else {
    final cid = from.settings['connection'];
    final (found, more) = checkConnectionNode(
      from.id,
      cid is String ? cid : '',
      (id) => connections().where((x) => x.id == id).firstOrNull,
      limits: limits,
      readEnvironment: readEnvironment,
      keyCheck: keyCheck,
    );
    c = found;
    problems.addAll(more);
  }
  if (problems.isNotEmpty) return cant(problems);
  final connection = c!;

  final asks = approvals.needed([connection], limits);
  if (asks.isNotEmpty) {
    if (!await approve(asks)) {
      return const BuildResult(
        BuildOutcome.refused,
        message: 'Not built: you said no, so nothing was sent.',
      );
    }
    approvals.grant(asks);
  }

  // The builder works on a copy; its edits are gathered, not applied.
  final baseSequence = editor.sequence;
  final base = editor.graph;
  final copy = graphFromJson(graphToJson(base), editor.types).graph;
  final scratch = GraphEditor(copy, editor.types, historyLimit: undoHistoryMax);
  final author = Author.builder(builderId);
  // Each edit step the builder makes on the copy, so an undone step drops out.
  final steps = <List<Map<String, Object?>>>[];
  final listening = scratch.events.listen((e) {
    switch (e.kind) {
      case GraphEventKind.edit:
        steps.add(e.commands);
      case GraphEventKind.undo:
        steps.removeLast();
      case GraphEventKind.redo:
        steps.add(e.commands);
    }
  });
  final tools = CanvasTools(
    editor: () => scratch,
    connections: connections,
    run: caps.mayRun ? run : null,
    readEnvironment: readEnvironment,
    keyCheck: keyCheck,
    servers: servers,
  );
  final specs = tools.specs();
  final chatTools = [
    for (final s in specs) ChatTool(s.name, s.description, s.inputSchema),
  ];

  final messages = <ChatMessage>[
    ChatMessage('system', _systemText(caps, setting('instructions'))),
    ChatMessage('user', request),
  ];
  var rounds = 0;
  int? tokens = 0;
  DataLabel? label;
  BuildPlan plan() => BuildPlan(
    builderId: builderId,
    baseSequence: baseSequence,
    commands: [for (final step in steps) ...step],
    lines: describePlan(base, copy, editor.types),
    added: [
      for (final n in copy.nodesInOrder)
        if (!base.nodes.containsKey(n.id)) n.id,
    ],
  );
  BuildResult end(BuildOutcome outcome, String message, {String report = ''}) {
    listening.cancel();
    final p = plan();
    // Settings count as public, so the owner must know when private text may
    // have got into one.
    final warns =
        outcome != BuildOutcome.failed && !p.isEmpty && _readPrivate(label);
    return BuildResult(
      outcome,
      message: [
        if (message.isNotEmpty) message.trimRight(),
        if (warns) _privatePlan,
      ].join(' '),
      report: report,
      plan: p.isEmpty ? null : p,
      rounds: rounds,
      outputTokens: tokens,
      label: label,
    );
  }

  String? over;
  final r = await toolLoop(
    connection: connection,
    messages: messages,
    labels: [for (final _ in messages) DataLabel.public],
    tools: chatTools,
    maxRounds: caps.rounds,
    limits: limits,
    readEnvironment: readEnvironment,
    stop: stop,
    wait: wait,
    chat: chat,
    tell: tell,
    carryOut:
        (call, args, {required round, required cutOff, required known}) async {
          tell(
            NodeRunState(
              NodeRunStatus.running,
              message: 'Round $round: ${call.name}',
              // The model writes the name, and may put in it what it read.
              label: known,
            ),
          );
          final ToolResult result;
          if (args == null) {
            result = ToolResult.error(
              'bad_arguments',
              cutOff
                  ? 'The arguments were cut off by the output token limit. '
                        'Make smaller edits, a few at a time.'
                  : 'The arguments are not a JSON object.',
            );
          } else {
            final before = scratch.sequence;
            result = await tools.call(call.name, args, author: author);
            if (scratch.sequence != before) {
              over = _overCap(base, copy, caps, editor);
              if (over != null) {
                // As the app: it may put ticks back that the edit took away.
                scratch.undo(author: Author.system);
                return null;
              }
            }
          }
          return (jsonEncode(result.toJson()), result.label);
        },
  );
  rounds = r.rounds;
  tokens = r.outputTokens;
  label = r.sent;
  switch (r.outcome) {
    case ToolLoopOutcome.stopped:
      return end(BuildOutcome.stopped, 'Stopped.');
    case ToolLoopOutcome.failed:
      return end(BuildOutcome.failed, r.message);
    case ToolLoopOutcome.halted:
      return end(
        BuildOutcome.capReached,
        '$over The build stopped; its plan up to that edit is kept.',
      );
    case ToolLoopOutcome.roundsUsed:
      return end(
        BuildOutcome.roundsUsed,
        'The builder used all ${caps.rounds} of its rounds and was still '
        'working. Its plan so far is kept. You can raise "builder.rounds" '
        'in Settings.',
      );
    case ToolLoopOutcome.answered:
      break;
  }
  final reply = r.reply!;
  final cut = reply.finishReason == 'length'
      ? 'The reply stopped at the output token limit '
            '(${longestReplyOf(connection, limits.maxOutputTokens)}). '
      : '';
  if (plan().isEmpty) {
    return end(
      BuildOutcome.nothingToDo,
      '${cut}The builder made no changes.',
      report: reply.content,
    );
  }
  final planned = end(BuildOutcome.planned, cut, report: reply.content);
  if (!caps.autoApply || _readPrivate(label)) return planned;
  final applied = applyBuildPlan(editor, planned.plan!);
  final done = applied != null && applied.applied;
  return BuildResult(
    done ? BuildOutcome.applied : BuildOutcome.planned,
    message: done
        ? '${cut}Applied. Undo takes it back in one step.'
        : '${cut}The graph changed while the builder worked, so its plan was '
              'not applied. Look it over, or build again.',
    report: reply.content,
    plan: planned.plan,
    rounds: rounds,
    outputTokens: tokens,
    label: label,
  );
}

bool _readPrivate(DataLabel? label) =>
    label != null && label != DataLabel.public;

const _privatePlan =
    'The builder read private text, so a setting in this plan may hold some '
    'of it, and agents can read settings. Look the plan over before you apply '
    'it.';

/// Applies [plan] to the graph as one undo step made by its builder. Refused
/// when the graph changed since the build started.
EditResult? applyBuildPlan(GraphEditor editor, BuildPlan plan) {
  if (editor.sequence != plan.baseSequence) return null;
  return editor.apply(
    [for (final c in plan.commands) GraphCommand.fromJson(c)],
    author: Author.builder(plan.builderId),
    label: 'Builder ${plan.builderId}',
  );
}

/// How many nodes of each type [g] holds, those inside its subgraphs too.
Map<String, int> _typeCounts(Graph g, NodeTypeRegistry types) {
  final counts = <String, int>{};
  void count(Graph g) {
    for (final n in g.nodes.values) {
      counts[n.typeId] = (counts[n.typeId] ?? 0) + 1;
      if (n.typeId == subgraphNodeTypeId) count(innerGraph(n, types));
    }
  }

  count(g);
  return counts;
}

int _agents(Map<String, int> counts) =>
    [for (final t in agentLikeTypeIds) counts[t] ?? 0].fold(0, (a, b) => a + b);

/// Null when the copy is within the caps, else which cap it broke. Nodes
/// inside subgraphs count too, so a builder can't get round a cap by
/// putting nodes in a Subgraph; moving nodes into or out of one adds none.
/// [editor] is the level the build works on: inside a subgraph, the agents
/// in the rest of the file and the levels above count as well.
String? _overCap(
  Graph base,
  Graph copy,
  BuilderLimits caps,
  GraphEditor editor,
) {
  final types = editor.types;
  final before = _typeCounts(base, types), after = _typeCounts(copy, types);
  int grew(String type) => max(0, (after[type] ?? 0) - (before[type] ?? 0));
  // New ids on this level count too, so swapping a node for a new one of
  // the same type is still a new node.
  final fresh = [
    for (final n in copy.nodes.values)
      if (!base.nodes.containsKey(n.id)) n.typeId,
  ];
  int added(String type) =>
      max(grew(type), fresh.where((t) => t == type).length);
  final addedAll = max(
    {...before.keys, ...after.keys}.map(grew).fold(0, (a, b) => a + b),
    fresh.length,
  );
  final addedAgents = max(
    agentLikeTypeIds.map(grew).fold(0, (a, b) => a + b),
    fresh.where(agentLikeTypeIds.contains).length,
  );
  if (!caps.makeBuilders && added(builderNodeTypeId) > 0) {
    return 'Builders may not add Builder nodes ("builder.make_builders" is '
        'off).';
  }
  if (addedAll > caps.nodesPerBuild) {
    return 'It went over the cap of ${caps.nodesPerBuild} nodes per build '
        '("builder.nodes_per_build").';
  }
  if (addedAgents > caps.agentNodesPerBuild) {
    return 'It went over the cap of ${caps.agentNodesPerBuild} Agent and '
        'Builder nodes per build ("builder.agent_nodes_per_build").';
  }
  final root = editor is SubgraphEditor ? editor.root.graph : base;
  final outside = _agents(_typeCounts(root, types)) - _agents(before);
  final agentsNow = outside + _agents(after);
  final agentsBefore = outside + _agents(before);
  if (agentsNow > caps.agentNodesPerGraph && agentsNow > agentsBefore) {
    return 'It went over the cap of ${caps.agentNodesPerGraph} Agent and '
        'Builder nodes in the graph ("builder.agent_nodes_per_graph").';
  }
  final above = editor is SubgraphEditor ? editor.path.length : 0;
  final depthNow = above + subgraphDepth(copy, types);
  if (depthNow > caps.subgraphDepth &&
      depthNow > above + subgraphDepth(base, types)) {
    return 'It went over the cap of ${caps.subgraphDepth} levels of '
        'subgraphs ("graph.subgraph_depth").';
  }
  return null;
}

String _systemText(BuilderLimits caps, String instructions) {
  final text = StringBuffer()
    ..writeln(
      'You build and change graphs in a node canvas for AI agents, only by '
      'calling the tools. Start by reading the graph (get_graph) and the '
      'node types (list_node_types). Your edits are gathered into a plan '
      'that the owner looks at before anything changes, so make every '
      'change the request needs, then stop calling tools and reply with a '
      'short summary of what you changed.',
    )
    ..writeln(
      'Use edit_graph to make several edits in one call. Connections are '
      'listed by name and id; you never see keys, and you can\'t change '
      'settings.',
    )
    ..writeln(
      'Caps for this build: at most ${caps.nodesPerBuild} new nodes, at '
      'most ${caps.agentNodesPerBuild} new Agent or Builder nodes, and at '
      'most ${caps.agentNodesPerGraph} Agent or Builder nodes in the graph. '
      'Going over a cap stops the build.',
    );
  if (!caps.makeBuilders) text.writeln('You may not add Builder nodes.');
  if (instructions.trim().isNotEmpty) {
    text
      ..writeln()
      ..writeln(instructions.trim());
  }
  return text.toString().trim();
}

/// What changes from [before] to [after], one plain line each: nodes added
/// and removed, links made and taken away, settings and titles changed and
/// how many nodes moved.
List<String> describePlan(Graph before, Graph after, NodeTypeRegistry types) {
  String name(Node n) {
    final type = types.typeOf(n)?.title ?? n.typeId;
    final title = n.title;
    return title == null || title.isEmpty
        ? '$type ${n.id}'
        : '$type ${n.id} "$title"';
  }

  String short(Object? v) {
    final s = v is String ? '"$v"' : jsonEncode(v);
    final one = s.replaceAll('\n', ' ');
    return one.length > 60 ? '${one.substring(0, 57)}…' : one;
  }

  String linkText(Link l) =>
      '${l.from.node}.${l.from.socket} → ${l.to.node}.${l.to.socket}';

  final lines = <String>[];
  for (final n in after.nodesInOrder) {
    if (!before.nodes.containsKey(n.id)) {
      lines.add('Add ${name(n)}');
      for (final s in n.settings.entries) {
        lines.add('  ${s.key}: ${short(s.value)}');
      }
    }
  }
  for (final n in before.nodesInOrder) {
    if (!after.nodes.containsKey(n.id)) lines.add('Remove ${name(n)}');
  }
  final beforeLinks = {for (final l in before.links.values) linkText(l)};
  final afterLinks = {for (final l in after.links.values) linkText(l)};
  for (final l in after.linksInOrder) {
    if (!beforeLinks.contains(linkText(l))) lines.add('Link ${linkText(l)}');
  }
  for (final l in before.linksInOrder) {
    if (!afterLinks.contains(linkText(l))) lines.add('Unlink ${linkText(l)}');
  }
  var moved = 0;
  for (final n in after.nodesInOrder) {
    final old = before.nodes[n.id];
    if (old == null) continue;
    if (old.title != n.title) {
      lines.add('Rename ${old.id} to ${short(n.title ?? '')}');
    }
    final keys = {...old.settings.keys, ...n.settings.keys};
    for (final k in keys) {
      final a = old.settings[k], b = n.settings[k];
      if (jsonEncode(a) != jsonEncode(b)) {
        lines.add(
          'Set $k on ${n.id}: '
          '${b == null ? 'default' : short(b)}',
        );
      }
    }
    if (old.position != n.position) moved++;
  }
  if (moved > 0) lines.add('Move $moved node${moved == 1 ? '' : 's'}');
  return lines;
}
