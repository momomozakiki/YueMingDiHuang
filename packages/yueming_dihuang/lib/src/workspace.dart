import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart';

/// Asks the owner before an agent runs the graph; true means run.
typedef AskAgentRun = Future<bool> Function(Author agent);

/// Asks the owner before the text of the Output nodes [nodeIds], which is
/// marked private, goes to [agent] and so to the model it uses; true sends it.
typedef AskAgentOutput = Future<bool> Function(
  Author agent,
  List<String> nodeIds,
);

/// What the host app gives the canvas: its settings, its connections, how
/// to ask the owner, its engine call and its own node types. The canvas
/// keeps nothing on disk: the host saves the graph, the settings and the
/// connections where it likes.
class DihuangHost {
  const DihuangHost({
    required this.settings,
    required this.connections,
    required this.approve,
    this.askAgentRun,
    this.askAgentOutput,
    this.askTicks,
    this.chat = streamChat,
    this.readEnvironment,
    this.keyCheck,
    this.servers,
    this.nodes = const [],
    this.coreNodes = true,
  });

  /// Every setting in [coreSettings]; the host shows and keeps them.
  final SettingsStore settings;

  /// The connections a Connection node can pick from.
  final ConnectionLibrary connections;

  /// The one question before a run that may cost money or sends text off
  /// the PC. Only a yes from the owner lets the run go on.
  final Approve approve;

  /// Asks the owner before a Builder or an outside agent runs the graph;
  /// null says no to every such run.
  final AskAgentRun? askAgentRun;

  /// Asks the owner before an outside agent gets private text of a run it
  /// asked for; null keeps all such text back.
  final AskAgentOutput? askAgentOutput;

  /// Asks the owner whether nodes copied elsewhere may keep their ticked
  /// tools; null pastes them with nothing ticked.
  final AskTicks? askTicks;

  /// Makes a run's chat calls: the host's own engine call, or [streamChat].
  final ChatCall chat;

  /// Reads environment variables (API keys) at call time; null reads the
  /// real ones.
  final ReadEnvironment? readEnvironment;

  /// Says why a key the host keeps itself ([Connection.keyStored]) can't be
  /// used, or null when it can; asked before a run. A host that keeps keys
  /// also gives them to its [chat] call.
  final StoredKeyCheck? keyCheck;

  /// The MCP servers a box on the canvas can use and how to reach them;
  /// null keeps the MCP server node out of the list to add.
  final ServerAccess? servers;

  /// The host's own node types, such as its tools, and the code that runs
  /// them.
  final List<HostNode> nodes;

  /// Also offer the Connection, Agent, Builder and Subgraph nodes.
  final bool coreNodes;
}

/// Every node type of the canvas, without the host's.
///
/// Without [servers] the MCP server node can't be added, but a file that has
/// one still opens.
NodeTypeRegistry coreNodeTypes({bool servers = true}) {
  final types = NodeTypeRegistry()..register(connectionNodeType());
  for (final t in agentNodeTypes(servers: servers)) {
    types.register(t);
  }
  types.register(builderNodeType());
  for (final t in subgraphNodeTypes()) {
    types.register(t);
  }
  return types;
}

/// The canvas as a whole, for any app: the graph open now, the view of it,
/// the subgraph shown, runs, builds and the Dashboard. [DihuangWorkspace]
/// shows it; the host app adds its own buttons, pages and files around it.
class WorkspaceController extends ChangeNotifier {
  WorkspaceController(this.host, {NodeTypeRegistry? types, GraphEditor? graph})
    : types =
          types ??
          (host.coreNodes
              ? coreNodeTypes(servers: host.servers != null)
              : NodeTypeRegistry()) {
    for (final n in host.nodes) {
      if (this.types[n.type.typeId] != null) {
        throw ArgumentError(
          "The host node type '${n.type.typeId}' is taken already.",
        );
      }
      this.types.register(n.type);
    }
    _doc = GraphDocument(graph ?? editorFor(Graph()));
    canvas = CanvasController(
      prefs: CanvasPrefs.fromStore(settings),
      editor: doc.editor,
    )..askTicks = host.askTicks;
    dashboard = DashboardTracker(
      changesKept: (settings.value('dashboard.changes_kept') as num).toInt(),
    );
    _watch();
    settings.addListener(_settingsChanged);
    host.connections.addListener(_showConnections);
    _showConnections();
    host.servers?.library.addListener(showServers);
    showServers();
  }

  final DihuangHost host;

  /// The node types the canvas knows: its own and the host's.
  final NodeTypeRegistry types;

  SettingsStore get settings => host.settings;
  ConnectionLibrary get connections => host.connections;

  late GraphDocument _doc;

  /// The graph open now, with its file path and whether it changed.
  GraphDocument get doc => _doc;

  late final CanvasController canvas;

  /// What the Dashboard shows: fed by the edit events and the run states.
  late final DashboardTracker dashboard;

  /// Bumped when the Dashboard should draw again (a run's state changed).
  final dashboardTick = ValueNotifier<int>(0);

  /// Shows or hides the node library.
  bool library = true;

  /// What the owner said yes to while the app is open; nothing is saved.
  final approvals = RunApprovals();

  StreamSubscription<GraphEvent>? _edits;
  final _changes = StreamController<GraphEvent>.broadcast(sync: true);
  bool _disposed = false;

  /// Every edit of the open graph, for the host's autosave and such.
  Stream<GraphEvent> get changes => _changes.stream;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _watch() {
    _edits?.cancel();
    _edits = doc.editor.events.listen((e) {
      dashboard.record(e);
      _changes.add(e);
      _notify();
    });
  }

  void _settingsChanged() {
    canvas.prefs = CanvasPrefs.fromStore(settings);
    doc.editor.historyLimit = (settings.value('editor.undo_steps') as num)
        .toInt();
    dashboard.changesKept = (settings.value('dashboard.changes_kept') as num)
        .toInt();
    _notify();
  }

  void _showConnections() {
    canvas.connectionOptions = [
      for (final c in connections.all)
        ConnectionOption(
          c.id,
          c.name,
          detail: [
            if (!c.enabled) 'Off',
            c.model.isEmpty ? 'no model picked' : c.model,
            c.baseUrl,
          ].join(' · '),
        ),
    ];
  }

  /// Lists the MCP servers for the boxes again, as after a change of
  /// [ServerAccess.starts]. A change to the servers does this by itself.
  void showServers() {
    final access = host.servers;
    canvas.serverOptions = [
      for (final s in access?.library.all ?? const <ToolServer>[])
        ServerOption(
          s.id,
          s.name,
          detail: [if (!s.enabled) 'Off', s.place].join(' · '),
          tools: [
            for (final t in s.tools)
              ToolOption(
                t.name,
                digest: t.digest,
                about: t.about.isEmpty ? t.title : t.about,
                reads: t.readOnly,
                allowed: t.readOnly || !s.readOnly,
              ),
          ],
          start: access!.startPicks(s),
        ),
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    _stop?.stop();
    _buildStop?.stop();
    _edits?.cancel();
    _insideEvents?.cancel();
    _inside?.close();
    settings.removeListener(_settingsChanged);
    connections.removeListener(_showConnections);
    host.servers?.library.removeListener(showServers);
    unawaited(_changes.close());
    canvas.dispose();
    dashboardTick.dispose();
    super.dispose();
  }

  // ---- graphs ---------------------------------------------------------------

  /// An editor for [g] with the canvas's node types and undo limit.
  GraphEditor editorFor(Graph g) => GraphEditor(
    g,
    types,
    historyLimit: (settings.value('editor.undo_steps') as num).toInt(),
  );

  /// Opens [next] in place of the graph on show. A run or build of the old
  /// graph stops; its marks would sit on the wrong nodes.
  void use(GraphDocument next) {
    _stop?.stop();
    _buildStop?.stop();
    _runGeneration++;
    _buildGeneration++;
    _clearRunStates();
    _insideEvents?.cancel();
    _insideEvents = null;
    _inside?.close();
    _inside = null;
    _views.clear();
    dashboard.clearChanges();
    path = const [];
    _doc = next;
    _stop = null;
    lastRun = null;
    _buildStop = null;
    building = null;
    lastBuild = null;
    canvas.attach(next.editor);
    _watch();
    _notify();
  }

  /// The Dashboard's summary now.
  DashboardSummary dashboardSummary() =>
      dashboard.summary(doc.editor.graph, types, version: doc.editor.sequence);

  bool get showDashboard => settings.value('dashboard.show') == true;

  void toggleDashboard() =>
      settings.change('dashboard.show', !showDashboard, author: Author.owner);

  void toggleLibrary() {
    library = !library;
    _notify();
  }

  /// The canvas tools for an agent (MCP, or the host's own agents): they
  /// edit the graph open now, and a run asks the owner first.
  CanvasTools tools({DateTime Function()? clock}) => CanvasTools(
    editor: () => doc.editor,
    connections: () => connections.all,
    settings: settings,
    run: runForAgent,
    readEnvironment: host.readEnvironment,
    keyCheck: host.keyCheck,
    servers: host.servers,
    dashboard: dashboardSummary,
    clock: clock,
  );

  // ---- subgraphs ------------------------------------------------------------

  /// The Subgraph nodes open, from the top: empty for the main graph.
  List<String> path = const [];
  SubgraphEditor? _inside;
  StreamSubscription<GraphEvent>? _insideEvents;

  /// Where the view was on each level, so going back shows the same place.
  final _views = <String, CanvasViewport>{};

  /// The editor of the level on show: the main graph, or a subgraph.
  GraphEditor get here => _inside ?? doc.editor;

  String get _prefix => path.isEmpty ? '' : '${path.join('/')}/';

  /// Opens Subgraph node [id] of the level on show.
  void openSubgraph(String id) => openPath([...path, id]);

  /// Goes one level out; does nothing on the main graph.
  void leaveSubgraph() {
    if (path.isNotEmpty) openPath(path.sublist(0, path.length - 1));
  }

  /// Shows the level [to] leads to ([] is the main graph). A path that no
  /// longer leads to a Subgraph shows the deepest level that still does.
  void openPath(List<String> to) {
    var target = List<String>.of(to);
    while (target.isNotEmpty) {
      final e = SubgraphEditor(doc.editor, target);
      final open = e.open;
      e.close();
      if (open) break;
      target = target.sublist(0, target.length - 1);
    }
    _views[path.join('/')] = canvas.viewport;
    _insideEvents?.cancel();
    _insideEvents = null;
    _inside?.close();
    _inside = target.isEmpty ? null : SubgraphEditor(doc.editor, target);
    final inside = _inside;
    if (inside != null) {
      _insideEvents = inside.events.listen((_) {
        // Undo or a change elsewhere took this subgraph away: go out.
        if (!inside.open) scheduleMicrotask(() => openPath(path));
      });
    }
    path = List.unmodifiable(target);
    canvas.attach(here);
    final saved = _views[path.join('/')];
    if (saved != null) {
      canvas.viewport = saved;
    } else if (path.isNotEmpty) {
      canvas.fit();
    }
    _showRunStates();
    _notify();
  }

  /// The names of the levels on show: "Main graph", then each subgraph.
  List<String> get pathNames {
    final names = <String>['Main graph'];
    var g = doc.editor.graph;
    for (final id in path) {
      final n = g.nodes[id];
      if (n == null) break;
      names.add(n.title ?? 'Subgraph $id');
      g = innerGraph(n, types);
    }
    return names;
  }

  /// Picks [ids] on the canvas and brings the first node into view. An id
  /// inside a subgraph ("n5/n2") opens that subgraph first.
  void point(List<String> ids) {
    final first = ids.where((id) => id.isNotEmpty).firstOrNull;
    if (first != null) {
      final parts = first.split('/');
      final level = parts.sublist(0, parts.length - 1);
      if (level.join('/') != path.join('/')) openPath(level);
      ids = [
        for (final id in ids)
          if (id.startsWith(_prefix)) id.substring(_prefix.length),
      ];
    }
    final nodes = [
      for (final id in ids)
        if (canvas.layouts.containsKey(id)) id,
    ];
    if (nodes.isEmpty) return;
    canvas.select(nodes);
    canvas.centerOn(canvas.layouts[nodes.first]!.bounds.center);
  }

  // ---- run states by level ---------------------------------------------------

  /// Every node's state in the current or last run, by its id in the whole
  /// file ("n5/n2" for n2 inside Subgraph n5).
  Map<String, NodeRunState> allRunStates = const {};

  void _setRunState(String id, NodeRunState state) {
    final before = allRunStates[id];
    allRunStates = Map.unmodifiable({...allRunStates, id: state});
    dashboard.nodeState(id, state);
    dashboardTick.value++;
    _showRunStates();
    // The line on what an agent does stands outside the canvas. Only a step
    // that changed redraws all that, not each word that comes in.
    if (state.steps.isNotEmpty &&
        (before?.status != state.status ||
            !listEquals(before?.steps, state.steps))) {
      _notify();
    }
  }

  void _clearRunStates() {
    allRunStates = const {};
    dashboard.clearRun();
    dashboardTick.value++;
    canvas.clearRunStates();
  }

  /// Gives the canvas the states of the level on show. A Subgraph node
  /// shows how far the nodes inside it got.
  void _showRunStates() {
    final shown = <String, NodeRunState>{};
    final inside = <String, List<NodeRunState>>{};
    for (final e in allRunStates.entries) {
      if (!e.key.startsWith(_prefix)) continue;
      final rest = e.key.substring(_prefix.length);
      final slash = rest.indexOf('/');
      if (slash < 0) {
        shown[rest] = e.value;
      } else {
        (inside[rest.substring(0, slash)] ??= []).add(e.value);
      }
    }
    for (final e in inside.entries) {
      shown[e.key] ??= _summary(e.value);
    }
    canvas.replaceRunStates(shown);
  }

  static NodeRunState _summary(List<NodeRunState> states) {
    int count(NodeRunStatus s) => states.where((v) => v.status == s).length;
    final done = count(NodeRunStatus.done);
    final status = count(NodeRunStatus.running) > 0
        ? NodeRunStatus.running
        : count(NodeRunStatus.failed) > 0
        ? NodeRunStatus.failed
        : count(NodeRunStatus.stopped) > 0
        ? NodeRunStatus.stopped
        : count(NodeRunStatus.waiting) > 0
        ? NodeRunStatus.waiting
        : done == states.length
        ? NodeRunStatus.done
        : NodeRunStatus.skipped;
    return NodeRunState(
      status,
      message: 'Inside: $done of ${states.length} done.',
    );
  }

  // ---- runs -----------------------------------------------------------------

  /// Set while a run goes; Stop calls it.
  StopSignal? _stop;
  bool get running => _stop != null;

  /// How the last run ended; null before the first run or once closed.
  RunResult? lastRun;

  /// The run that ended in an error of the app's own. Its message may repeat
  /// text of the run, so no agent gets it.
  RunResult? _broken;

  /// Changes when the graph is swapped, so an old run's news is dropped.
  int _runGeneration = 0;

  /// A setting being typed (such as the prompt) is kept when its box loses
  /// focus: let that happen first, so the run sends what is shown.
  Future<void> _finishTyping() async {
    final typing = FocusManager.instance.primaryFocus;
    if (typing?.context?.findAncestorWidgetOfExactType<EditableText>() !=
        null) {
      typing!.unfocus();
      await Future<void>.microtask(() {});
    }
  }

  /// Runs the graph: nodes feeding an Output node, in order. Asks first
  /// when a connection may cost money or sends text off this PC. Null when
  /// a run is going already.
  Future<RunResult?> run() async {
    if (running) return null;
    await _finishTyping();
    if (running || _disposed) return null;
    final stop = StopSignal();
    final generation = ++_runGeneration;
    _clearRunStates();
    _stop = stop;
    lastRun = null;
    _notify();
    RunResult r;
    try {
      r = await runGraph(
        graph: doc.editor.graph,
        types: types,
        connectionById: connections.byId,
        approvals: approvals,
        approve: host.approve,
        limits: RunLimits.of(settings),
        readEnvironment: host.readEnvironment,
        keyCheck: host.keyCheck,
        stop: stop,
        chat: host.chat,
        servers: host.servers,
        toolLimits: ToolLimits.of(settings),
        hostNodes: {for (final n in host.nodes) n.type.typeId: n.run},
        onNode: (id, state) {
          if (!_disposed && generation == _runGeneration) {
            _setRunState(id, state);
          }
        },
      );
    } on Object catch (e) {
      _broken = r = RunResult(RunOutcome.failed, message: 'The run broke: $e');
    }
    if (_disposed || generation != _runGeneration) return r;
    _stop = null;
    lastRun = r;
    _notify();
    return r;
  }

  /// Stops the run: a reply streaming in stops where it is.
  void stopRun() => _stop?.stop();

  /// Hides the last run's status line.
  void closeRunStatus() {
    lastRun = null;
    _notify();
  }

  /// An agent asks to run the graph: only the owner's yes starts it, and
  /// the usual cost and data questions still follow. A Builder gets every
  /// output with the highest label of them, which decides what its model may
  /// see; an agent outside the app gets what [_forOutside] lets through.
  Future<ToolResult> runForAgent(Author author) async {
    const busy = ToolResult.ok({
      'outcome': 'busy',
      'message': 'A run is going already.',
    });
    if (running) return busy;
    final ask = host.askAgentRun;
    if (ask == null || !await ask(author)) {
      return const ToolResult.ok({
        'outcome': 'declined',
        'message': 'The owner said no to this run.',
      });
    }
    final r = await run();
    if (r == null) return busy;
    // Taken now, before any question: the graph and its states can change
    // while the owner thinks. When another graph was opened during the run,
    // the states are no longer this run's.
    final outputs = <String, NodeRunState>{
      if (identical(r, lastRun))
        for (final n in doc.editor.graph.nodesInOrder)
          if (n.typeId == outputNodeTypeId)
            n.id:
                allRunStates[n.id] ?? const NodeRunState(NodeRunStatus.skipped),
    };
    final inside = author.kind == AuthorKind.builder;
    final texts = inside
        ? {for (final e in outputs.entries) e.key: e.value.text}
        : await _forOutside(author, outputs);
    return ToolResult.ok(
      {
        'outcome': r.outcome.name,
        if (r.message.isNotEmpty)
          'message': identical(r, _broken) ? 'The run broke.' : r.message,
        if (r.problems.isNotEmpty)
          'problems': [for (final p in r.problems) p.toJson()],
        'outputs': texts,
        'output_tokens': ?r.outputTokens,
      },
      label: inside
          ? outputs.values.map(_outputLabel).fold(DataLabel.public, higherLabel)
          : DataLabel.public,
    );
  }

  /// How private an output is. Text that nothing vouches for is private.
  static DataLabel _outputLabel(NodeRunState s) =>
      s.text.isEmpty ? DataLabel.public : s.label ?? DataLabel.private;

  /// The texts of [outputs] that [agent] may have. It passes them on to a
  /// model of its own that the app knows nothing of, so private text needs
  /// the owner's yes each time, and secret text never goes.
  Future<Map<String, String>> _forOutside(
    Author agent,
    Map<String, NodeRunState> outputs,
  ) async {
    final private = [
      for (final MapEntry(:key, :value) in outputs.entries)
        if (_outputLabel(value) == DataLabel.private) key,
    ];
    final ask = host.askAgentOutput;
    final yes = private.isNotEmpty && ask != null && await ask(agent, private);
    return {
      for (final MapEntry(:key, :value) in outputs.entries)
        key: switch (_outputLabel(value)) {
          DataLabel.public => value.text,
          DataLabel.private when yes => value.text,
          final label => redactionMarker(label),
        },
    };
  }

  // ---- builds ---------------------------------------------------------------

  StopSignal? _buildStop;

  /// The Builder node working now; null when none is.
  String? building;

  /// How the last build ended, with its plan; null once applied, discarded
  /// or closed.
  BuildResult? lastBuild;

  /// The editor the plan was made on, so it is never applied to another.
  GraphEditor? _buildEditor;
  int _buildGeneration = 0;

  /// The Builder that Build would use: the selected one, or the only one.
  String? builderToUse() {
    final graph = here.graph;
    bool isBuilder(String id) => graph.nodes[id]?.typeId == builderNodeTypeId;
    final picked = canvas.selected.where(isBuilder).toList();
    if (picked.length == 1) return picked.single;
    final all = [
      for (final n in graph.nodesInOrder)
        if (n.typeId == builderNodeTypeId) n.id,
    ];
    return picked.isEmpty && all.length == 1 ? all.single : null;
  }

  /// True when the level on show has a Builder node.
  bool get hasBuilder =>
      here.graph.nodes.values.any((n) => n.typeId == builderNodeTypeId);

  /// Runs Builder [id] (or [builderToUse]): its edits come back as a plan,
  /// and change nothing until [applyPlan].
  Future<BuildResult?> runBuilder([String? id]) async {
    final builderId = id ?? builderToUse();
    if (building != null || builderId == null) return null;
    await _finishTyping();
    if (building != null || _disposed) return null;
    final stop = StopSignal();
    final generation = ++_buildGeneration;
    final editor = here;
    final key = '$_prefix$builderId';
    _buildStop = stop;
    building = builderId;
    lastBuild = null;
    _buildEditor = editor;
    _notify();
    _setRunState(
      key,
      const NodeRunState(NodeRunStatus.running, message: 'Starting…'),
    );
    BuildResult r;
    try {
      r = await runBuild(
        editor: editor,
        builderId: builderId,
        connections: () => connections.all,
        settings: settings,
        approvals: approvals,
        approve: host.approve,
        run: runForAgent,
        readEnvironment: host.readEnvironment,
        keyCheck: host.keyCheck,
        servers: host.servers,
        stop: stop,
        chat: host.chat,
        onState: (state) {
          if (!_disposed && generation == _buildGeneration) {
            _setRunState(key, state);
          }
        },
      );
    } on Object catch (e) {
      r = BuildResult(
        BuildOutcome.failed,
        message: 'The build broke: $e',
        label: DataLabel.private,
      );
    }
    if (_disposed || generation != _buildGeneration) return r;
    final ok = switch (r.outcome) {
      BuildOutcome.planned ||
      BuildOutcome.applied ||
      BuildOutcome.nothingToDo => true,
      _ => false,
    };
    _setRunState(
      key,
      NodeRunState(
        ok
            ? NodeRunStatus.done
            : r.outcome == BuildOutcome.stopped
            ? NodeRunStatus.stopped
            : NodeRunStatus.failed,
        text: r.report,
        message: r.message,
        outputTokens: r.outputTokens,
        label: r.label,
      ),
    );
    _buildStop = null;
    building = null;
    lastBuild = r;
    _notify();
    if (r.outcome == BuildOutcome.applied) _selectMade(r.plan);
    return r;
  }

  void stopBuild() => _buildStop?.stop();

  /// Applies the plan on show as one undo step, unless the graph changed
  /// since it was made.
  void applyPlan() {
    final r = lastBuild, plan = r?.plan;
    if (plan == null) return;
    final e = identical(_buildEditor, here) ? applyBuildPlan(here, plan) : null;
    if (e == null) {
      lastBuild = const BuildResult(
        BuildOutcome.failed,
        message:
            'The graph changed after this plan was made, so it was not '
            'applied. Build again to get a new plan.',
      );
    } else if (!e.applied) {
      lastBuild = BuildResult(
        BuildOutcome.failed,
        message: 'The plan could not be applied: ${e.problems.first.message}',
        problems: e.problems,
      );
    } else {
      lastBuild = BuildResult(
        BuildOutcome.applied,
        message:
            'Applied the plan. Undo (Ctrl+Z) takes it all back in one '
            'step.',
      );
    }
    _notify();
    if (e != null && e.applied) _selectMade(plan);
  }

  void discardPlan() {
    lastBuild = null;
    _notify();
  }

  /// Picks the nodes a plan added, so the owner sees where they went.
  void _selectMade(BuildPlan? plan) {
    if (plan == null) return;
    final made = plan.added.where(canvas.layouts.containsKey).toList();
    if (made.isNotEmpty) canvas.select(made);
  }

  @visibleForTesting
  bool get disposed => _disposed;
}
