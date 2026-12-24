import 'author.dart';
import 'builder.dart';
import 'connection.dart' show DataLabel;
import 'editor.dart';
import 'graph.dart';
import 'host_node.dart' show redactionMarker;
import 'node_type.dart';
import 'run.dart';
import 'settings.dart';
import 'subgraph.dart';

/// The Dashboard's settings (stage 7).
const dashboardSettings = [
  SettingDef.number(
    'dashboard.changes_kept',
    group: SettingGroup.ordinary,
    defaultValue: 50,
    min: 5,
    max: 1000,
    description:
        'How many recent changes the Dashboard lists, newest first, with who '
        'made each. Older ones drop off the list (undo is not affected).',
  ),
  SettingDef.toggle(
    'dashboard.show',
    group: SettingGroup.ordinary,
    defaultValue: false,
    description:
        'Show the Dashboard beside the canvas: how many agents the file has, '
        'how far a run or build got, and who changed what. The Dashboard '
        'button under the canvas turns it on and off too.',
  ),
  SettingDef.number(
    'dashboard.width',
    group: SettingGroup.ordinary,
    defaultValue: 260,
    min: 200,
    max: 600,
    description:
        'Width of the Dashboard beside the canvas. Drag its edge to change '
        'it; double-click the edge for the normal width.',
  ),
];

/// Changes kept when no setting says otherwise.
const dashboardChangesKeptDefault = 50;

/// The two kinds of agent node the Dashboard counts.
enum AgentNodeKind { agent, builder }

/// One Agent or Builder node in the file, with how far it got in the
/// current or last run or build.
class DashboardAgent {
  const DashboardAgent({
    required this.id,
    required this.title,
    required this.kind,
    this.status,
    this.outputTokens,
    this.took,
    this.message = '',
    this.label,
  });

  /// Its id in the whole file: "n3" at the top, "n5/n2" for n2 inside
  /// Subgraph n5.
  final String id;
  final String title;
  final AgentNodeKind kind;

  /// Null when it has not run since the graph was opened or the last run
  /// was cleared.
  final NodeRunStatus? status;
  final int? outputTokens;

  /// How long it worked, once it stopped working.
  final Duration? took;
  final String message;

  /// How private [message] is, or null when the app wrote it before any text
  /// was sent.
  final DataLabel? label;

  /// The Subgraph node ids it is inside, from the top.
  List<String> get path {
    final parts = id.split('/');
    return parts.sublist(0, parts.length - 1);
  }

  /// 0 at the top, 1 inside a Subgraph, 2 inside one inside that, …
  int get level => path.length;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'level': level,
    'status': status?.name ?? 'not_run',
    if (outputTokens != null) 'output_tokens': outputTokens,
    if (took != null) 'seconds': took!.inMilliseconds / 1000,
    // This goes to agents. While a node works or when it failed, its message
    // can hold a server's own words, which may repeat the text it was sent.
    if (message.isNotEmpty)
      'message': switch (label) {
        final l? when l != DataLabel.public && status != NodeRunStatus.done =>
          redactionMarker(l),
        _ => message,
      },
  };
}

/// One change to the file, with who made it.
class DashboardChange {
  const DashboardChange({
    required this.sequence,
    required this.kind,
    required this.author,
    required this.label,
    required this.at,
    this.path = const [],
    this.nodes = const [],
  });

  final int sequence;
  final GraphEventKind kind;
  final Author author;
  final String label;
  final DateTime at;

  /// The Subgraph it was made in (ids from the top); empty at the top.
  final List<String> path;

  /// The node ids it touched at [path], as ids in the whole file.
  final List<String> nodes;

  /// Who made it, in a few words: "You", "Builder n4", "Claude Code".
  String get who => authorName(author);

  /// What happened: the change's label, with "Undo" or "Redo" in front.
  String get what => switch (kind) {
    GraphEventKind.edit => label,
    GraphEventKind.undo => 'Undo: $label',
    GraphEventKind.redo => 'Redo: $label',
  };

  Map<String, Object?> toJson() => {
    'sequence': sequence,
    'kind': kind.name,
    'author': author.toJson(),
    'who': who,
    'label': label,
    'at': at.toUtc().toIso8601String(),
    if (path.isNotEmpty) 'path': path.join('/'),
    'nodes': nodes,
  };
}

/// An author's name for people: the owner is "You".
String authorName(Author a) => switch (a.kind) {
  AuthorKind.owner => 'You',
  AuthorKind.builder => a.name.isEmpty ? 'A Builder' : 'Builder ${a.name}',
  AuthorKind.mcp => a.name.isEmpty ? 'An MCP agent' : a.name,
  AuthorKind.system => 'The studio',
};

/// What the Dashboard shows, at one moment.
class DashboardSummary {
  const DashboardSummary({
    required this.agents,
    required this.statusCounts,
    required this.runNodes,
    required this.outputTokens,
    required this.changes,
  });

  /// Every Agent and Builder node in the file, inside Subgraphs too, in
  /// file order (a Subgraph's inside right after it).
  final List<DashboardAgent> agents;

  /// How many nodes of the current or last run or build are in each state.
  final Map<NodeRunStatus, int> statusCounts;

  /// How many nodes the current or last run or build has.
  final int runNodes;

  /// Tokens all agents wrote in it, counting only those whose server said.
  final int outputTokens;

  /// Recent changes, newest first.
  final List<DashboardChange> changes;

  int get agentCount =>
      agents.where((a) => a.kind == AgentNodeKind.agent).length;
  int get builderCount =>
      agents.where((a) => a.kind == AgentNodeKind.builder).length;

  /// Agent and Builder nodes at each level: 0 is the top.
  Map<int, int> get byLevel {
    final counts = <int, int>{};
    for (final a in agents) {
      counts[a.level] = (counts[a.level] ?? 0) + 1;
    }
    return Map.fromEntries(
      counts.entries.toList()..sort((x, y) => x.key.compareTo(y.key)),
    );
  }

  int count(NodeRunStatus s) => statusCounts[s] ?? 0;

  /// True while some node is running or waiting.
  bool get working =>
      count(NodeRunStatus.running) > 0 || count(NodeRunStatus.waiting) > 0;

  Map<String, Object?> toJson() => {
    'agents': agentCount,
    'builders': builderCount,
    'by_level': {for (final e in byLevel.entries) '${e.key}': e.value},
    'run': {
      'nodes': runNodes,
      'working': working,
      for (final s in NodeRunStatus.values) s.name: count(s),
      'output_tokens': outputTokens,
    },
    'agent_nodes': [for (final a in agents) a.toJson()],
    'changes': [for (final c in changes) c.toJson()],
  };
}

class _Timing {
  DateTime? started;
  Duration? took;
}

/// Keeps what the Dashboard needs: the run states as they come in, when
/// each node started and stopped, and the recent changes with their
/// authors. Fed by the editor's events and the run's state calls, so it
/// never has to ask (no polling). [summary] reads it against the graph.
class DashboardTracker {
  DashboardTracker({
    int changesKept = dashboardChangesKeptDefault,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    this.changesKept = changesKept;
  }

  final DateTime Function() _clock;
  int _changesKept = dashboardChangesKeptDefault;
  final _changes = <DashboardChange>[];
  final _states = <String, NodeRunState>{};
  final _timing = <String, _Timing>{};

  /// How many changes are kept; lowering it drops the oldest.
  int get changesKept => _changesKept;
  set changesKept(int value) {
    _changesKept = value < 1 ? 1 : value;
    _trim();
  }

  /// The run states by id in the whole file.
  Map<String, NodeRunState> get states => Map.unmodifiable(_states);

  /// Records one change from the whole file's editor.
  void record(GraphEvent e) {
    final prefix = e.path.isEmpty ? '' : '${e.path.join('/')}/';
    final ids = e.path.isEmpty ? e.touched : e.inside;
    _changes.add(
      DashboardChange(
        sequence: e.sequence,
        kind: e.kind,
        author: e.author,
        label: e.label,
        at: _clock(),
        path: e.path,
        nodes: [
          for (final id in ids)
            if (id.startsWith('n')) '$prefix$id',
        ],
      ),
    );
    _trim();
  }

  void _trim() {
    while (_changes.length > _changesKept) {
      _changes.removeAt(0);
    }
  }

  /// Forgets the changes, as when another file is opened.
  void clearChanges() => _changes.clear();

  /// A node's new state ([id] in the whole file). Times when it starts
  /// running and when it stops.
  void nodeState(String id, NodeRunState s) {
    final t = _timing[id] ??= _Timing();
    final now = _clock();
    switch (s.status) {
      case NodeRunStatus.waiting:
        t
          ..started = null
          ..took = null;
      case NodeRunStatus.running:
        t.started ??= now;
        t.took = null;
      case NodeRunStatus.done:
      case NodeRunStatus.failed:
      case NodeRunStatus.stopped:
        final start = t.started;
        if (start != null && t.took == null) t.took = now.difference(start);
      case NodeRunStatus.skipped:
        break;
    }
    _states[id] = s;
  }

  /// Forgets the run states, as when a new run starts.
  void clearRun() {
    _states.clear();
    _timing.clear();
  }

  // The agent nodes found by the last walk, kept while the file is the same.
  Graph? _walked;
  int? _walkedVersion;
  List<(String, String, AgentNodeKind)> _found = const [];

  /// The summary of [root] (the whole file) as things are now. Pass the
  /// editor's [version] (its sequence) so the file is only walked again
  /// after it changed; while a run streams, the states change many times a
  /// second and the file does not.
  DashboardSummary summary(Graph root, NodeTypeRegistry types, {int? version}) {
    if (version == null ||
        !identical(root, _walked) ||
        version != _walkedVersion) {
      _found = _walk(root, types);
      _walked = root;
      _walkedVersion = version;
    }
    final agents = [
      for (final (id, title, kind) in _found)
        DashboardAgent(
          id: id,
          title: title,
          kind: kind,
          status: _states[id]?.status,
          outputTokens: _states[id]?.outputTokens,
          took: _timing[id]?.took,
          message: _states[id]?.message ?? '',
          label: _states[id]?.label,
        ),
    ];
    final counts = <NodeRunStatus, int>{};
    var tokens = 0;
    for (final s in _states.values) {
      counts[s.status] = (counts[s.status] ?? 0) + 1;
      tokens += s.outputTokens ?? 0;
    }
    return DashboardSummary(
      agents: agents,
      statusCounts: counts,
      runNodes: _states.length,
      outputTokens: tokens,
      changes: _changes.reversed.toList(),
    );
  }

  static List<(String, String, AgentNodeKind)> _walk(
    Graph root,
    NodeTypeRegistry types,
  ) {
    final found = <(String, String, AgentNodeKind)>[];
    void walk(Graph g, String prefix) {
      for (final n in g.nodesInOrder) {
        final kind = switch (n.typeId) {
          agentNodeTypeId => AgentNodeKind.agent,
          builderNodeTypeId => AgentNodeKind.builder,
          _ => null,
        };
        final id = '$prefix${n.id}';
        if (kind != null) {
          found.add((id, n.title ?? types.typeOf(n)?.title ?? n.typeId, kind));
        }
        if (n.typeId == subgraphNodeTypeId) walk(innerGraph(n, types), '$id/');
      }
    }

    walk(root, '');
    return found;
  }
}
