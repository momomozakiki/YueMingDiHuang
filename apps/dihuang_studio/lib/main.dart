import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'connections_page.dart';
import 'demo.dart';
import 'mcp_server.dart';
import 'presets.dart';
import 'settings_page.dart';
import 'starter.dart';
import 'storage.dart';

void main() {
  runApp(DihuangStudio(storage: DiskStorage()));
}

/// The studio app: the canvas with the node library, graph files (New,
/// Open, Save, Save as), a recovery copy of unsaved work, the Connections
/// and Settings pages, and runs (Run, Stop). It starts on a small graph
/// that asks an agent one question.
class DihuangStudio extends StatefulWidget {
  const DihuangStudio({
    super.key,
    this.storage,
    this.picker = const SystemFilePicker(),
    this.lister = defaultLister,
    this.chat = streamChat,
    this.readEnvironment,
    this.mcpPort,
  });

  /// Where settings and the recovery copy live; null keeps them in memory.
  final StudioStorage? storage;
  final FilePicker picker;

  /// Lists a connection's models (Test on the Connections page).
  final ModelLister lister;

  /// Makes a run's chat calls; tests put in a fake.
  final ChatCall chat;

  /// Reads environment variables (API keys) at run time; null reads the
  /// real ones.
  final ReadEnvironment? readEnvironment;

  /// The MCP port to use in place of the setting; tests pass 0.
  final int? mcpPort;

  @override
  State<DihuangStudio> createState() => DihuangStudioState();
}

class DihuangStudioState extends State<DihuangStudio> {
  late final StudioStorage storage = widget.storage ?? MemoryStorage();
  final settings = SettingsStore(coreSettings);
  final types = _studioTypes();
  final connections = ConnectionLibrary();

  /// The bundled connection presets, offered by Add on the Connections page.
  List<Connection> presets = const [];
  late GraphDocument doc = GraphDocument(_starter(''));
  late final canvas = CanvasController(
    prefs: CanvasPrefs.fromStore(settings),
    editor: doc.editor,
  );
  final _navigator = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _life;
  StreamSubscription<GraphEvent>? _edits;
  Timer? _autosave;

  /// A recovery copy found at start, waiting for "Bring back" or "Discard".
  Recovery? recovery;

  bool library = true;

  /// What the Dashboard shows: fed by the edit events and the run states.
  late final dashboard = DashboardTracker(
    changesKept: (settings.value('dashboard.changes_kept') as num).toInt(),
  );

  /// Bumped when the Dashboard should draw again without the rest of the
  /// studio (a run's state changed).
  final _dashboardTick = ValueNotifier<int>(0);

  DashboardSummary dashboardSummary() =>
      dashboard.summary(doc.editor.graph, types, version: doc.editor.sequence);

  bool get showDashboard => settings.value('dashboard.show') == true;

  void toggleDashboard() =>
      settings.change('dashboard.show', !showDashboard, author: Author.owner);

  @override
  void initState() {
    super.initState();
    _watch();
    settings.addListener(_settingsChanged);
    connections.addListener(_connectionsChanged);
    _life = AppLifecycleListener(onExitRequested: _exitRequested);
    _start();
  }

  Future<void> _start() async {
    final saved = await storage.readConnections();
    if (saved != null) {
      try {
        _loadingConnections = true;
        _connectionProblems = connections.loadJson(jsonDecode(saved));
      } on FormatException {
        _connectionProblems = const [
          GraphProblem('bad_format', 'The connections file is not JSON.'),
        ];
      } finally {
        _loadingConnections = false;
      }
      _showConnections();
      // The starter graph was made before the connections were read: pick
      // the first one in it, if it is still untouched.
      final first = connections.all.firstOrNull;
      if (first != null && _untouchedStarter) {
        _use(GraphDocument(_starter(first.id)));
      }
    }
    final text = await storage.readSettings();
    if (text != null) {
      try {
        settings.loadState((jsonDecode(text) as Map).cast());
      } on Object {
        // A broken settings file: keep the defaults; it is rewritten on
        // the next change.
      }
    }
    mcpToken = await storage.readMcpToken() ?? '';
    _settingsLoaded = true;
    await syncMcp();
    final r = readRecovery(await storage.readRecovery(), types);
    if (mounted && r != null) setState(() => recovery = r);
    if (mounted && _connectionProblems.isNotEmpty) {
      unawaited(
        _tell('Some of your connections could not be read', [
          for (final p in _connectionProblems) p.message,
        ]),
      );
    }
    // Last, as reading app assets takes a moment.
    final (bundled, _) = await loadConnectionPresets(rootBundle);
    presets = bundled;
  }

  @override
  void dispose() {
    _life.dispose();
    _edits?.cancel();
    _autosave?.cancel();
    settings.removeListener(_settingsChanged);
    connections.removeListener(_connectionsChanged);
    unawaited(mcp.stop());
    canvas.dispose();
    _dashboardTick.dispose();
    super.dispose();
  }

  void _watch() {
    _edits?.cancel();
    _edits = doc.editor.events.listen((e) {
      dashboard.record(e);
      setState(() {});
      _scheduleAutosave();
    });
  }

  void _settingsChanged() {
    canvas.prefs = CanvasPrefs.fromStore(settings);
    doc.editor.historyLimit = (settings.value('editor.undo_steps') as num)
        .toInt();
    storage.writeSettings(
      const JsonEncoder.withIndent('  ').convert(settings.stateToJson()),
    );
    if (settings.value('files.autosave') != true) _autosave?.cancel();
    dashboard.changesKept = (settings.value('dashboard.changes_kept') as num)
        .toInt();
    if (mounted) setState(() {});
    unawaited(syncMcp());
  }

  // ---- MCP ------------------------------------------------------------------

  /// The token agents need; made when the server first starts.
  String mcpToken = '';
  bool _settingsLoaded = false;
  Future<void> _mcpSync = Future.value();

  late final mcp = StudioMcpServer(
    tools: CanvasTools(
      editor: () => doc.editor,
      connections: () => connections.all,
      settings: settings,
      run: _runForAgent,
      readEnvironment: widget.readEnvironment,
      dashboard: dashboardSummary,
    ),
    limits: () => McpLimits.of(settings),
    token: () => mcpToken,
    onChange: () {
      if (mounted) setState(() {});
    },
  );

  int get _mcpPort => widget.mcpPort ?? McpLimits.of(settings).port;

  /// Starts or stops the MCP server to match Settings. Calls queue, so a
  /// quick on-off-on ends as on.
  Future<void> syncMcp() => _mcpSync = _mcpSync.then((_) async {
    if (!_settingsLoaded || !mounted) return;
    final on = McpLimits.of(settings).enabled;
    if (mcp.running &&
        (!on || (widget.mcpPort == null && mcp.port != _mcpPort))) {
      await mcp.stop();
    }
    if (on && !mcp.running) {
      if (mcpToken.isEmpty) await _newToken();
      await mcp.start(_mcpPort);
    }
    if (!on) mcp.error = null;
    if (mounted) setState(() {});
  });

  Future<void> _newToken() async {
    mcpToken = newMcpToken();
    await storage.writeMcpToken(mcpToken);
  }

  /// A new token: agents set up with the old one can no longer connect.
  Future<void> newMcpTokenNow() async {
    await _newToken();
    if (mounted) setState(() {});
  }

  /// An agent asks to run the graph: only the owner's yes here starts it,
  /// and the usual cost and data questions still follow.
  Future<Map<String, Object?>> _runForAgent(Author author) async {
    if (running) {
      return {'outcome': 'busy', 'message': 'A run is going already.'};
    }
    final yes = await showDialog<bool>(
      context: _dialogs,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('mcp-run-dialog'),
        title: const Text('Run this graph?'),
        content: SizedBox(
          width: 440,
          child: Text(
            '${author.name.isEmpty ? 'An agent' : author.name} asks to run the '
            'graph open now. If it uses a paid service or sends text off this '
            'PC, you will be asked about that too.',
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('mcp-run-no'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Don't run"),
          ),
          FilledButton(
            key: const ValueKey('mcp-run-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Run'),
          ),
        ],
      ),
    );
    if (yes != true) {
      return {
        'outcome': 'declined',
        'message': 'The owner said no to this run.',
      };
    }
    final r = await run();
    if (r == null) {
      return {'outcome': 'busy', 'message': 'A run is going already.'};
    }
    return {
      'outcome': r.outcome.name,
      if (r.message.isNotEmpty) 'message': r.message,
      if (r.problems.isNotEmpty)
        'problems': [for (final p in r.problems) p.toJson()],
      'outputs': {
        for (final n in doc.editor.graph.nodesInOrder)
          if (n.typeId == outputNodeTypeId)
            n.id: allRunStates[n.id]?.text ?? '',
      },
      'output_tokens': ?r.outputTokens,
    };
  }

  // ---- connections ------------------------------------------------------

  bool _loadingConnections = false;

  /// Problems found when the connections file was read at start.
  List<GraphProblem> _connectionProblems = const [];
  List<GraphProblem> get connectionProblems => _connectionProblems;

  void _connectionsChanged() {
    _showConnections();
    if (_loadingConnections) return;
    storage.writeConnections(
      const JsonEncoder.withIndent('  ').convert(connections.toJson()),
    );
  }

  void _showConnections() {
    canvas.connectionOptions = [
      for (final c in connections.all)
        ConnectionOption(
          c.id,
          c.name,
          detail: [
            c.model.isEmpty ? 'no model picked' : c.model,
            c.baseUrl,
          ].join(' · '),
        ),
    ];
  }

  void openConnections() => _navigator.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => ConnectionsPage(
        library: connections,
        presets: presets,
        settings: settings,
        lister: widget.lister,
      ),
    ),
  );

  // ---- recovery copy ------------------------------------------------------

  void _scheduleAutosave() {
    _autosave?.cancel();
    if (settings.value('files.autosave') != true || !doc.dirty) return;
    final seconds = (settings.value('files.autosave_seconds') as num).toInt();
    _autosave = Timer(Duration(seconds: seconds), () {
      if (doc.dirty) {
        storage.writeRecovery(recoveryText(doc, DateTime.now()));
      }
    });
  }

  Future<void> _clearRecovery() async {
    _autosave?.cancel();
    await storage.deleteRecovery();
  }

  void bringBack() {
    final r = recovery;
    if (r == null) return;
    _use(GraphDocument.unsaved(_editorFor(r.load.graph), path: r.path));
    setState(() => recovery = null);
    _problems([...r.load.problems, ..._missing(r.load.graph)]);
  }

  Future<void> discardRecovery() async {
    setState(() => recovery = null);
    await storage.deleteRecovery();
  }

  // ---- files --------------------------------------------------------------

  GraphEditor _editorFor(Graph g) => GraphEditor(
    g,
    types,
    historyLimit: (settings.value('editor.undo_steps') as num).toInt(),
  );

  /// A fresh starter graph, with no undo step for making it.
  GraphEditor _starter(String connection) =>
      _editorFor(starterEditor(types, connection: connection).graph);

  /// The starter graph as it was made: never saved, not changed, and its
  /// Connection node picks nothing yet.
  bool get _untouchedStarter {
    if (doc.path != null || doc.dirty) return false;
    final picks = [
      for (final n in doc.editor.graph.nodes.values)
        if (n.typeId == connectionNodeTypeId) n.settings['connection'],
    ];
    return picks.length == 1 && (picks.single ?? '') == '';
  }

  void _use(GraphDocument next) {
    // A run of the old graph stops; its marks would sit on the wrong nodes.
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
    setState(() {
      path = const [];
      doc = next;
      _stop = null;
      lastRun = null;
      _buildStop = null;
      building = null;
      lastBuild = null;
    });
    canvas.attach(next.editor);
    _watch();
  }

  BuildContext get _dialogs => _navigator.currentContext!;

  /// With unsaved changes, asks whether to save them first. False means
  /// stop (the user cancelled, or the save did not happen).
  Future<bool> _keepOrDrop() async {
    if (!doc.dirty) return true;
    final answer = await showDialog<String>(
      context: _dialogs,
      builder: (context) => AlertDialog(
        title: Text('Save changes to ${doc.name}?'),
        content: const Text('Your changes are lost if you don\'t save them.'),
        actions: [
          TextButton(
            key: const ValueKey('ask-cancel'),
            onPressed: () => Navigator.pop(context, 'cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('ask-drop'),
            onPressed: () => Navigator.pop(context, 'drop'),
            child: const Text('Don\'t save'),
          ),
          FilledButton(
            key: const ValueKey('ask-save'),
            onPressed: () => Navigator.pop(context, 'save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (answer == 'drop') return true;
    if (answer == 'save') return save();
    return false;
  }

  Future<void> newGraph() async {
    if (!await _keepOrDrop()) return;
    await _clearRecovery();
    _use(GraphDocument(_starter(connections.all.firstOrNull?.id ?? '')));
  }

  Future<void> open() async {
    if (!await _keepOrDrop()) return;
    final path = await widget.picker.pickOpen();
    if (path == null) return;
    final LoadResult load;
    try {
      load = graphFromText(await storage.readFile(path), types);
    } on Object catch (e) {
      await _tell('Couldn\'t open ${path.split(RegExp(r'[\\/]')).last}', [
        e is GraphFormatException ? e.message : '$e',
      ]);
      return;
    }
    await _clearRecovery();
    _use(GraphDocument(_editorFor(load.graph), path: path));
    canvas.fit();
    _problems([...load.problems, ..._missing(load.graph)]);
  }

  /// Saves to the document's file, asking where the first time. Returns
  /// whether it was saved.
  Future<bool> save({bool askWhere = false}) async {
    var path = doc.path;
    if (askWhere || path == null) {
      final name = doc.path == null ? 'Untitled.json' : doc.name;
      path = await widget.picker.pickSave(name);
      if (path == null) return false;
    }
    try {
      await storage.writeFile(path, doc.text());
    } on Object catch (e) {
      await _tell('Couldn\'t save ${doc.name}', ['$e']);
      return false;
    }
    setState(() => doc.markSaved(path!));
    await _clearRecovery();
    return true;
  }

  List<GraphProblem> _missing(Graph g) =>
      missingConnections(g, types, (id) => connections.byId(id) != null);

  void _problems(List<GraphProblem> problems) {
    if (problems.isEmpty) return;
    _tell(
      'Opened with ${problems.length} problem'
      '${problems.length == 1 ? '' : 's'}',
      [for (final p in problems) p.message],
    );
  }

  Future<void> _tell(String title, List<String> lines) => showDialog<void>(
    context: _dialogs,
    builder: (context) => AlertDialog(
      key: const ValueKey('studio-message'),
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [for (final l in lines) Text('• $l')],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  Future<AppExitResponse> _exitRequested() async {
    if (!await _keepOrDrop()) return AppExitResponse.cancel;
    await storage.deleteRecovery();
    return AppExitResponse.exit;
  }

  void openSettings() => _navigator.currentState!.push(
    MaterialPageRoute<void>(builder: (_) => SettingsPage(store: settings)),
  );

  // ---- runs ---------------------------------------------------------------

  /// What the owner said yes to while the app is open; nothing is saved.
  final approvals = RunApprovals();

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
      if (e.open) {
        e.close();
        break;
      }
      e.close();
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
    setState(() => path = List.unmodifiable(target));
    canvas.attach(here);
    final saved = _views[path.join('/')];
    if (saved != null) {
      canvas.viewport = saved;
    } else if (path.isNotEmpty) {
      canvas.fit();
    }
    _showRunStates();
  }

  // ---- run states by level ---------------------------------------------------

  /// Every node's state in the current or last run, by its id in the whole
  /// file ("n5/n2" for n2 inside Subgraph n5).
  Map<String, NodeRunState> allRunStates = const {};

  void _setRunState(String id, NodeRunState state) {
    allRunStates = Map.unmodifiable({...allRunStates, id: state});
    dashboard.nodeState(id, state);
    _dashboardTick.value++;
    _showRunStates();
  }

  void _clearRunStates() {
    allRunStates = const {};
    dashboard.clearRun();
    _dashboardTick.value++;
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

  /// Set while a run goes; Stop calls it.
  StopSignal? _stop;
  bool get running => _stop != null;

  /// How the last run ended; null before the first run or once closed.
  RunResult? lastRun;

  /// Changes when the graph is swapped, so an old run's news is dropped.
  int _runGeneration = 0;

  /// Runs the graph: nodes feeding an Output node, in order. Asks first
  /// when a connection may cost money or sends text off this PC.
  Future<RunResult?> run() async {
    if (running) return null;
    // A setting being typed (such as the prompt) is kept when its box
    // loses focus: let that happen first, so the run sends what is shown.
    final typing = FocusManager.instance.primaryFocus;
    if (typing?.context?.findAncestorWidgetOfExactType<EditableText>() !=
        null) {
      typing!.unfocus();
      await Future<void>.microtask(() {});
      if (running) return null;
    }
    final stop = StopSignal();
    final generation = ++_runGeneration;
    _clearRunStates();
    setState(() {
      _stop = stop;
      lastRun = null;
    });
    RunResult r;
    try {
      r = await runGraph(
        graph: doc.editor.graph,
        types: types,
        connectionById: connections.byId,
        approvals: approvals,
        approve: _approve,
        limits: RunLimits.of(settings),
        readEnvironment: widget.readEnvironment,
        stop: stop,
        chat: widget.chat,
        onNode: (id, state) {
          if (mounted && generation == _runGeneration) {
            _setRunState(id, state);
          }
        },
      );
    } on Object catch (e) {
      r = RunResult(RunOutcome.failed, message: 'The run broke: $e');
    }
    if (!mounted || generation != _runGeneration) return r;
    setState(() {
      _stop = null;
      lastRun = r;
    });
    return r;
  }

  /// Stops the run: a reply streaming in stops where it is.
  void stopRun() => _stop?.stop();

  // ---- builds -------------------------------------------------------------

  /// Set while a build goes; its Stop calls it.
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

  /// Runs Builder [id] (or [builderToUse]): its edits come back as a plan
  /// shown under the top bar, and change nothing until Apply.
  Future<BuildResult?> runBuilder([String? id]) async {
    final builderId = id ?? builderToUse();
    if (building != null || builderId == null) return null;
    final typing = FocusManager.instance.primaryFocus;
    if (typing?.context?.findAncestorWidgetOfExactType<EditableText>() !=
        null) {
      typing!.unfocus();
      await Future<void>.microtask(() {});
      if (building != null) return null;
    }
    final stop = StopSignal();
    final generation = ++_buildGeneration;
    final editor = here;
    final key = '$_prefix$builderId';
    setState(() {
      _buildStop = stop;
      building = builderId;
      lastBuild = null;
      _buildEditor = editor;
    });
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
        approve: _approve,
        run: _runForAgent,
        readEnvironment: widget.readEnvironment,
        stop: stop,
        chat: widget.chat,
        onState: (state) {
          if (mounted && generation == _buildGeneration) {
            _setRunState(key, state);
          }
        },
      );
    } on Object catch (e) {
      r = BuildResult(BuildOutcome.failed, message: 'The build broke: $e');
    }
    if (!mounted || generation != _buildGeneration) return r;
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
      ),
    );
    setState(() {
      _buildStop = null;
      building = null;
      lastBuild = r;
    });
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
    setState(() {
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
    });
    if (e != null && e.applied) _selectMade(plan);
  }

  void discardPlan() => setState(() => lastBuild = null);

  /// Picks the nodes a plan added, so the owner sees where they went.
  void _selectMade(BuildPlan? plan) {
    if (plan == null) return;
    final made = plan.added.where(canvas.layouts.containsKey).toList();
    if (made.isNotEmpty) canvas.select(made);
  }

  /// The one question before a run that may cost money or sends text off
  /// this PC. Only a yes here lets the run go on.
  Future<bool> _approve(List<ApprovalAsk> asks) async {
    final yes = await showDialog<bool>(
      context: _dialogs,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('approve-dialog'),
        title: const Text('Send this run?'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in asks) ...[
                Text(
                  '${a.connection.name} at ${a.connection.baseUrl}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (a.reasons.contains(AskReason.costsMoney))
                  const Text(
                    '• It is a paid service, so this run may cost money.',
                  ),
                if (a.reasons.contains(AskReason.leavesPc))
                  const Text(
                    '• Your prompt and instructions leave this PC and go '
                    'to it.',
                  ),
                const SizedBox(height: 8),
              ],
              const Text(
                'Cancel sends nothing. You can change when this is asked '
                'under Runs in Settings.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('approve-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('approve-run'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Run'),
          ),
        ],
      ),
    );
    return yes ?? false;
  }

  /// Picks [ids] on the canvas and brings the first node into view.
  void _point(List<String> ids) {
    // An id inside a subgraph ("n5/n2") opens that subgraph first.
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

  // ---- build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'YueMingDiHuang Studio',
    navigatorKey: _navigator,
    theme: ThemeData(
      colorSchemeSeed: const Color(0xFF8A6D1F),
      brightness: Brightness.dark,
    ),
    home: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          control: true,
          shift: true,
        ): () =>
            save(askWhere: true),
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): open,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): newGraph,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): run,
      },
      child: Scaffold(
        body: Column(
          children: [
            _bar(context),
            if (recovery != null) _recoveryBar(context),
            if (running || lastRun != null) _runBar(context),
            if (building != null || lastBuild != null) _buildBar(context),
            Expanded(child: _work()),
          ],
        ),
      ),
    ),
  );

  Widget _bar(BuildContext context) => Material(
    color: const Color(0xFF23252A),
    child: SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              doc.dirty ? '${doc.name} • not saved' : doc.name,
              key: const ValueKey('studio-title'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _action('studio-new', 'New', 'Ctrl+N', newGraph),
          _action('studio-open', 'Open', 'Ctrl+O', open),
          _action('studio-save', 'Save', 'Ctrl+S', save),
          _action(
            'studio-save-as',
            'Save as',
            'Ctrl+Shift+S',
            () => save(askWhere: true),
          ),
          if (running)
            _action('studio-stop', 'Stop', '', stopRun)
          else
            _action('studio-run', 'Run', 'Ctrl+Enter', run),
          _buildButton(),
          if (McpLimits.of(settings).enabled) _mcpButton(),
          _action('studio-connections', 'Connections', '', openConnections),
          _action('studio-settings', 'Settings', '', openSettings),
          const SizedBox(width: 8),
        ],
      ),
    ),
  );

  Widget _action(String key, String label, String keys, VoidCallback onTap) =>
      Tooltip(
        message: keys.isEmpty ? label : '$label ($keys)',
        child: TextButton(
          key: ValueKey(key),
          onPressed: onTap,
          child: Text(label),
        ),
      );

  /// Where the view is, inside subgraphs: "Main graph › Subgraph n5 › …".
  /// A click on a level goes back to it; Esc goes one level out.
  Widget _pathBar() {
    final names = <String>['Main graph'];
    var g = doc.editor.graph;
    for (final id in path) {
      final n = g.nodes[id];
      if (n == null) break;
      names.add(n.title ?? 'Subgraph $id');
      g = innerGraph(n, types);
    }
    final last = names.length - 1;
    return Material(
      key: const ValueKey('studio-path'),
      color: const Color(0xFF1B2330),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < names.length; i++) ...[
              if (i > 0)
                const Text('›', style: TextStyle(color: Color(0xFF8A97A8))),
              if (i == last)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    names[i],
                    key: ValueKey('studio-path-$i'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                )
              else
                Tooltip(
                  message: i == last - 1
                      ? 'Back to ${names[i]} (Esc)'
                      : 'Back to ${names[i]}',
                  child: TextButton(
                    key: ValueKey('studio-path-$i'),
                    onPressed: () => openPath(path.sublist(0, i)),
                    child: Text(names[i]),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _mcpButton() {
    final ok = mcp.running;
    final n = mcp.clients.length;
    return Tooltip(
      message: ok
          ? 'MCP server on this PC, port ${mcp.port}'
          : (mcp.error ?? 'MCP server starting'),
      child: TextButton.icon(
        key: const ValueKey('studio-mcp'),
        onPressed: openMcp,
        icon: Icon(
          ok ? Icons.hub : Icons.error_outline,
          size: 16,
          color: ok ? const Color(0xFF7FC48A) : const Color(0xFFE07A6E),
        ),
        label: Text(n == 0 ? 'MCP' : 'MCP · $n'),
      ),
    );
  }

  /// How to connect an agent: the address, the token, the command for
  /// Claude Code, and who is connected.
  Future<void> openMcp() => showDialog<void>(
    context: _dialogs,
    builder: (context) => StatefulBuilder(
      builder: (context, redraw) {
        final command = mcp.running
            ? claudeCodeCommand(mcp.port!, mcpToken)
            : '';
        return AlertDialog(
          key: const ValueKey('mcp-dialog'),
          title: const Text('Connect an agent'),
          content: SizedBox(
            width: 520,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!mcp.running)
                  Text(
                    mcp.error ?? 'The MCP server is starting.',
                    key: const ValueKey('mcp-error'),
                  )
                else ...[
                  Text(
                    'Agents on this PC can use the canvas at '
                    'http://127.0.0.1:${mcp.port}/mcp with this token. '
                    'Their edits show here and you can undo them.',
                  ),
                  const SizedBox(height: 12),
                  const Text('For Claude Code, run this once in a terminal:'),
                  const SizedBox(height: 4),
                  SelectableText(
                    command,
                    key: const ValueKey('mcp-command'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    mcp.clients.isEmpty
                        ? 'No agent has connected yet.'
                        : 'Connected: ${mcp.clients.join(', ')}',
                    key: const ValueKey('mcp-clients'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Keep the token to yourself: anyone with it can edit '
                    'your graph. A new token locks out the old one.',
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (mcp.running) ...[
              TextButton(
                key: const ValueKey('mcp-new-token'),
                onPressed: () async {
                  await newMcpTokenNow();
                  redraw(() {});
                },
                child: const Text('New token'),
              ),
              TextButton(
                key: const ValueKey('mcp-copy'),
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: command)),
                child: const Text('Copy command'),
              ),
            ],
            FilledButton(
              key: const ValueKey('mcp-close'),
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    ),
  );

  Widget _recoveryBar(BuildContext context) {
    final r = recovery!;
    final t = r.at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = r.path?.split(RegExp(r'[\\/]')).last ?? 'an untitled graph';
    return Material(
      key: const ValueKey('studio-recovery'),
      color: const Color(0xFF3B3322),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Unsaved work on $name from ${t.year}-${two(t.month)}-'
                '${two(t.day)} ${two(t.hour)}:${two(t.minute)} was kept. '
                'Bring it back?',
              ),
            ),
            TextButton(
              key: const ValueKey('recovery-discard'),
              onPressed: discardRecovery,
              child: const Text('Discard'),
            ),
            FilledButton(
              key: const ValueKey('recovery-bring-back'),
              onPressed: () async {
                if (await _keepOrDrop()) bringBack();
              },
              child: const Text('Bring it back'),
            ),
          ],
        ),
      ),
    );
  }

  /// Build shows when the graph has a Builder node. With more than one, the
  /// one to use is picked by selecting it.
  Widget _buildButton() => ListenableBuilder(
    listenable: canvas,
    builder: (context, _) {
      if (building != null) {
        return _action('studio-build-stop', 'Stop build', '', stopBuild);
      }
      final any = here.graph.nodes.values.any(
        (n) => n.typeId == builderNodeTypeId,
      );
      if (!any) return const SizedBox.shrink();
      final id = builderToUse();
      return Tooltip(
        message: id == null
            ? 'Select the Builder to use, then press Build'
            : 'Run Builder $id: you see its plan before anything changes',
        child: TextButton(
          key: const ValueKey('studio-build'),
          onPressed: id == null ? null : runBuilder,
          child: const Text('Build'),
        ),
      );
    },
  );

  Widget _buildBar(BuildContext context) {
    final r = lastBuild;
    final plan = r?.plan;
    final pending =
        plan != null &&
        r!.outcome != BuildOutcome.applied &&
        r.outcome != BuildOutcome.failed;
    final failedRed = const Color(0xFF402626), calm = const Color(0xFF2C2D31);
    final (String text, Color color) = switch (r?.outcome) {
      null => ('Builder $building is working…', const Color(0xFF233042)),
      BuildOutcome.planned => (
        'Builder ${plan!.builderId} made a plan. Look it over, then Apply or '
                'Discard. ${r!.message}'
            .trim(),
        const Color(0xFF233042),
      ),
      BuildOutcome.applied => (r!.message, const Color(0xFF243A26)),
      BuildOutcome.nothingToDo => (r!.message, calm),
      BuildOutcome.cantBuild => (
        'Can\'t build yet. Click a problem to see its node.',
        const Color(0xFF3B3322),
      ),
      BuildOutcome.refused || BuildOutcome.stopped => (r!.message, calm),
      BuildOutcome.capReached ||
      BuildOutcome.roundsUsed => (r!.message, const Color(0xFF3B3322)),
      BuildOutcome.failed => (r!.message, failedRed),
    };
    return Material(
      key: const ValueKey('build-status'),
      color: color,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(text, key: const ValueKey('build-status-text')),
                ),
                if (pending) ...[
                  TextButton(
                    key: const ValueKey('build-discard'),
                    onPressed: discardPlan,
                    child: const Text('Discard'),
                  ),
                  FilledButton(
                    key: const ValueKey('build-apply'),
                    onPressed: applyPlan,
                    child: const Text('Apply'),
                  ),
                ] else if (r != null)
                  IconButton(
                    key: const ValueKey('build-status-close'),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: discardPlan,
                  ),
              ],
            ),
            if (r != null)
              for (final (i, p) in r.problems.indexed)
                InkWell(
                  key: ValueKey('build-problem-$i'),
                  onTap: () => _point(p.ids),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text('• ${p.message}'),
                  ),
                ),
            if (pending)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: ListView(
                  key: const ValueKey('build-plan'),
                  shrinkWrap: true,
                  children: [
                    for (final (i, line) in plan.lines.indexed)
                      Text(
                        line.startsWith(' ') ? '    ${line.trim()}' : line,
                        key: ValueKey('build-line-$i'),
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color:
                              line.startsWith('Remove') ||
                                  line.startsWith('Unlink')
                              ? const Color(0xFFE8A0A0)
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _runBar(BuildContext context) {
    final r = lastRun;
    final failed = [
      for (final e in allRunStates.entries)
        if (e.value.status == NodeRunStatus.failed) e.key,
    ];
    final (String text, Color color) = switch (r?.outcome) {
      null => ('Running…', const Color(0xFF233042)),
      RunOutcome.done => (
        r!.outputTokens == null
            ? 'Done.'
            : 'Done. The agents wrote ${r.outputTokens} tokens.',
        const Color(0xFF243A26),
      ),
      RunOutcome.cantRun => (
        'Can\'t run yet. Click a problem to see its node.',
        const Color(0xFF3B3322),
      ),
      RunOutcome.refused ||
      RunOutcome.stopped => (r!.message, const Color(0xFF2C2D31)),
      RunOutcome.failed => (r!.message, const Color(0xFF402626)),
    };
    return Material(
      key: const ValueKey('run-status'),
      color: color,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(text, key: const ValueKey('run-status-text')),
                ),
                if (r?.outcome == RunOutcome.failed && failed.isNotEmpty)
                  TextButton(
                    key: const ValueKey('run-show-failed'),
                    onPressed: () => _point(failed),
                    child: const Text('Show'),
                  ),
                if (r != null)
                  IconButton(
                    key: const ValueKey('run-status-close'),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => lastRun = null),
                  ),
              ],
            ),
            if (r != null)
              for (final (i, p) in r.problems.indexed)
                InkWell(
                  key: ValueKey('run-problem-$i'),
                  onTap: () => _point(p.ids),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text('• ${p.message}'),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _work() => Row(
    children: [
      if (library)
        NodeLibrary(
          // The demo nodes stay registered, so older files still open,
          // but are not offered.
          types: types.all.where((t) => t.category != 'Demo' && !t.hidden),
          onPick: canvas.addNodeInView,
        ),
      Expanded(
        child: Stack(
          children: [
            Positioned.fill(
              child: NodeCanvas(
                controller: canvas,
                autofocus: true,
                onManageConnections: openConnections,
                onOpenSubgraph: openSubgraph,
                onLeave: path.isEmpty ? null : leaveSubgraph,
              ),
            ),
            if (path.isNotEmpty)
              Positioned(left: 12, top: 12, child: _pathBar()),
            Positioned(
              left: 12,
              bottom: 12,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.tonal(
                    key: const ValueKey('studio-library-toggle'),
                    onPressed: () => setState(() => library = !library),
                    child: Text(library ? 'Hide nodes' : 'Nodes'),
                  ),
                  // Once shown, the Dashboard has its own Hide, and the
                  // canvas keeps the room for its zoom buttons.
                  if (!showDashboard) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      key: const ValueKey('studio-dashboard-toggle'),
                      onPressed: toggleDashboard,
                      child: const Text('Dashboard'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      if (showDashboard)
        ValueListenableBuilder<int>(
          valueListenable: _dashboardTick,
          builder: (context, _, _) => DashboardPanel(
            summary: dashboardSummary(),
            onPick: _point,
            onHide: toggleDashboard,
          ),
        ),
    ],
  );
}

/// Every node type the studio knows: Connection, the agent nodes, Builder,
/// and the stage 1 demo nodes (only so files that use them still open).
NodeTypeRegistry _studioTypes() {
  final types = demoTypes()..register(connectionNodeType());
  for (final t in agentNodeTypes()) {
    types.register(t);
  }
  types.register(builderNodeType());
  for (final t in subgraphNodeTypes()) {
    types.register(t);
  }
  return types;
}
