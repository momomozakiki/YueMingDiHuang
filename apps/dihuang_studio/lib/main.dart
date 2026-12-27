import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, Platform;
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'chat_desk.dart';
import 'chat_library.dart';
import 'chat_screen.dart';
import 'connections_page.dart';
import 'demo.dart';
import 'key_store.dart';
import 'late_button.dart';
import 'mcp_server.dart';
import 'own_files.dart';
import 'presets.dart';
import 'program_shelf.dart';
import 'server_client.dart';
import 'server_pane.dart';
import 'tool_ask_dialog.dart';
import 'web_tools.dart';
import 'settings_page.dart';
import 'starter.dart';
import 'studio_menu.dart';
import 'storage.dart';
import 'ticks_dialog.dart';
import 'trusted_graphs.dart';

void main() {
  runApp(DihuangStudio(storage: DiskStorage(), vault: const SystemKeyVault()));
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
    this.vault,
    this.tester,
    this.serverTester,
    this.serverOpener,
    this.shelf,
    this.chat,
    this.readEnvironment,
    this.mcpPort,
    this.onQuit,
    this.clock,
    this.retryWait = realRetryWait,
  });

  /// Where settings and the recovery copy live; null keeps them in memory.
  final StudioStorage? storage;
  final FilePicker picker;

  /// Where the keys pasted on the Connections page are kept; null keeps
  /// them in memory.
  final KeyVault? vault;

  /// Tests a connection (Test on the Connections page); null tests for real.
  final ConnectionTester? tester;

  /// Asks an MCP server for its tools; null asks for real.
  final ServerTester? serverTester;

  /// Opens a line to an MCP server for a run; null opens a real one.
  final OpenServer? serverOpener;

  /// The programs that serve tools on this PC; null keeps them next to the
  /// app's own files.
  final ProgramShelf? shelf;

  /// Makes a run's chat calls; null makes them for real. Tests put in a fake.
  final ChatCall? chat;

  /// Reads environment variables (API keys) at run time; null reads the
  /// real ones.
  final ReadEnvironment? readEnvironment;

  /// The MCP port to use in place of the setting; tests pass 0.
  final int? mcpPort;

  /// Ends the app once File > Exit has asked about unsaved work; null quits
  /// for real. Tests put in a fake.
  final VoidCallback? onQuit;

  /// The time, for the chats; null is the real one.
  final DateTime Function()? clock;

  /// Waits before a chat message is tried again; tests don't wait.
  final RetryWait retryWait;

  @override
  State<DihuangStudio> createState() => DihuangStudioState();
}

class DihuangStudioState extends State<DihuangStudio> {
  late final StudioStorage storage = widget.storage ?? MemoryStorage();
  final settings = SettingsStore(coreSettings);
  final types = _studioTypes();
  final connections = ConnectionLibrary();

  /// The MCP servers whose tools agents may be given.
  final servers = ServerLibrary();

  /// The graphs that open without a question about their ticked tools.
  final trusted = TrustedGraphs();

  /// The keys pasted on the Connections page.
  late final keys = KeyStore(widget.vault ?? MemoryKeyVault());

  /// The bundled connection presets, offered by Add on the Connections page.
  List<Connection> presets = const [];

  /// What the app knows of each kind of MCP server.
  Map<String, ServerPreset> serverPresets = const {};

  /// What the app knows of each kind of server.
  Map<String, EngineProfile> profiles = const {};

  /// Done once [profiles] are read, so no call goes without its settings.
  late final Future<void> _profilesReady = loadEngineProfiles(rootBundle)
      .then((all) {
        profiles = all;
        if (mounted) setState(() {});
      });

  /// The last test of each connection while the app is open.
  final reports = <String, ConnectionReport>{};
  final serverReports = <String, ServerReport>{};

  /// What paid calls cost, kept under a limit for each service. Every one
  /// goes through here: a chat's, a run's and a builder's.
  late final spend = SpendGuard(
    file: storage.usage,
    profileOf: (c) async {
      await _profilesReady;
      return profiles[c.engine];
    },
    clock: widget.clock,
  );

  /// How runs reach the MCP servers, and ask before using a tool.
  late final serverAccess = ServerAccess(
    library: servers,
    open: _openServer,
    ask: _askTool,
    problem: _serverProblem,
    clock: widget.clock,
  );

  /// The canvas as a whole: the graph open now, runs, builds, subgraphs
  /// and the Dashboard. The studio adds files, pages and MCP around it.
  late final workspace = WorkspaceController(
    DihuangHost(
      settings: settings,
      connections: connections,
      approve: _approve,
      askAgentRun: _askAgentRun,
      askAgentOutput: _askAgentOutput,
      askTicks: (ticks) => _keepTicks(
        'what you paste',
        'These nodes weren\'t copied in this studio since it was opened.',
        ticks,
      ),
      chat: spend.guard(widget.chat ?? _chat, () => const UsagePlace.canvas()),
      readEnvironment: widget.readEnvironment,
      keyCheck: keys.problem,
      servers: serverAccess,
    ),
    types: types,
    graph: GraphEditor(
      starterEditor(types).graph,
      types,
      historyLimit: (settings.value('editor.undo_steps') as num).toInt(),
    ),
  );

  GraphDocument get doc => workspace.doc;
  CanvasController get canvas => workspace.canvas;
  List<String> get path => workspace.path;
  GraphEditor get here => workspace.here;
  bool get running => workspace.running;
  RunResult? get lastRun => workspace.lastRun;
  String? get building => workspace.building;
  BuildResult? get lastBuild => workspace.lastBuild;
  Map<String, NodeRunState> get allRunStates => workspace.allRunStates;
  RunApprovals get approvals => workspace.approvals;
  Future<RunResult?> run() => workspace.run();
  void stopRun() => workspace.stopRun();
  Future<BuildResult?> runBuilder([String? id]) => workspace.runBuilder(id);
  void stopBuild() => workspace.stopBuild();
  String? builderToUse() => workspace.builderToUse();
  void applyPlan() => workspace.applyPlan();
  void discardPlan() => workspace.discardPlan();
  void openSubgraph(String id) => workspace.openSubgraph(id);
  void leaveSubgraph() => workspace.leaveSubgraph();
  void openPath(List<String> to) => workspace.openPath(to);
  DashboardSummary dashboardSummary() => workspace.dashboardSummary();
  bool get showDashboard => workspace.showDashboard;
  void toggleDashboard() => workspace.toggleDashboard();

  /// The person's chats, and the chat screen's work.
  late final chats = ChatLibrary(storage, clock: widget.clock);
  late final desk = ChatDesk(
    library: chats,
    connections: connections,
    settings: settings,
    approvals: approvals,
    approve: (asks) => _approve(asks, chat: true),
    chat: widget.chat ?? _chat,
    readEnvironment: widget.readEnvironment,
    keyProblem: _keyProblem,
    contextOf: (c) => reports[c.id]?.models.facts[c.model]?.context,
    spend: spend,
    servers: serverAccess,
    wait: widget.retryWait,
  );
  final _chatScreen = GlobalKey<ChatScreenState>();

  /// Whether Chat is shown in place of the canvas. The canvas stays as it is
  /// underneath, and a run on it goes on.
  bool onChat = false;

  /// True once Chat has been shown, so it isn't built before it is wanted.
  bool _chatBuilt = false;

  void showChat() {
    if (onChat) return;
    setState(() => onChat = _chatBuilt = true);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _chatScreen.currentState?.focusMessage(),
    );
  }

  void showCanvas() {
    if (!onChat) return;
    _chatScreen.currentState?.saveBoxes();
    setState(() => onChat = false);
  }

  /// Opens a new chat, on the chat screen.
  void newChat() {
    showChat();
    final screen = _chatScreen.currentState;
    screen == null ? desk.create() : screen.newChat();
  }

  final _navigator = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _life;
  StreamSubscription<GraphEvent>? _edits;
  Timer? _autosave;

  /// A recovery copy found at start, waiting for "Bring back" or "Discard".
  Recovery? recovery;

  @override
  void initState() {
    super.initState();
    workspace.addListener(_workspaceChanged);
    _edits = workspace.changes.listen((_) => _scheduleAutosave());
    settings.addListener(_settingsChanged);
    connections.addListener(_connectionsChanged);
    servers.addListener(_serversChanged);
    _life = AppLifecycleListener(onExitRequested: _exitRequested);
    _start();
  }

  Future<void> _start() async {
    await _loadConnections();
    await _loadServers();
    await _loadTrusted();
    await keys.load([...connections.all, ...servers.all]);
    await _loadSettings();
    await chats.load();
    await spend.load();
    if (mounted && settings.value('chat.open_first') == true) showChat();
    await _loadToken();
    _settingsLoaded = true;
    await syncMcp();
    await _loadRecovery();
    for (final (title, lines) in [
      (
        'Some of your connections could not be read',
        [for (final p in _connectionProblems) p.message],
      ),
      (
        'Some of your MCP servers could not be read',
        [for (final p in _serverProblems) p.message],
      ),
      ('Some of your settings could not be read', _settingProblems),
      ('Some of the app\'s own files could not be read', _otherProblems),
      (
        'Some of your chats could not be opened',
        [
          ...chats.problems,
          if (chats.problems.isNotEmpty)
            'These files are left where they are. Your other chats are fine.',
        ],
      ),
    ]) {
      if (mounted && lines.isNotEmpty) unawaited(_tell(title, lines));
    }
    // Last, as reading app assets takes a moment.
    final (bundled, _) = await loadConnectionPresets(rootBundle);
    presets = bundled;
    serverPresets = await loadServerPresets(rootBundle);
    if (!mounted) return;
    serverAccess.starts = {
      for (final MapEntry(:key, :value) in serverPresets.entries)
        if (value.startTools.isNotEmpty) key: value.startTools,
    };
    workspace.showServers();
    await _profilesReady;
  }

  @override
  void dispose() {
    unawaited(ServerSession.closePrograms());
    _life.dispose();
    _edits?.cancel();
    _autosave?.cancel();
    settings.removeListener(_settingsChanged);
    connections.removeListener(_connectionsChanged);
    servers.removeListener(_serversChanged);
    unawaited(mcp.stop());
    workspace.removeListener(_workspaceChanged);
    workspace.dispose();
    desk.dispose();
    chats.dispose();
    keys.dispose();
    super.dispose();
  }

  void _workspaceChanged() {
    if (mounted) setState(() {});
  }

  void _settingsChanged() {
    files.save(OwnFile.settings);
    if (settings.value('files.autosave') != true) _autosave?.cancel();
    if (mounted) setState(() {});
    unawaited(syncMcp());
  }

  // ---- the studio's own files ----------------------------------------------

  late final files = OwnFiles(storage, write: _writeOwn, failed: _notSaved);

  Future<void> _writeOwn(OwnFile file) {
    String text(Object? json) =>
        const JsonEncoder.withIndent('  ').convert(json);
    return switch (file) {
      OwnFile.settings => storage.writeSettings(text(settings.stateToJson())),
      OwnFile.connections => storage.writeConnections(
        text(connections.toJson()),
      ),
      OwnFile.servers => storage.writeServers(text(servers.toJson())),
      OwnFile.recovery => storage.writeRecovery(
        recoveryText(doc, DateTime.now()),
      ),
      OwnFile.trusted => storage.writeTrusted(text(trusted.toJson())),
    };
  }

  static String _whyNotSaved(Object error) => error is NotKeptException
      ? error.message
      : 'The file couldn\'t be written. Check that the disk isn\'t full and '
            'that no other program has the file open.';

  void _notSaved(OwnFile file, Object error) {
    if (!mounted) return;
    unawaited(
      _tell('${file.fileName} couldn\'t be saved', [
        _whyNotSaved(error),
        'Your changes are still here while the app is open. The next change '
            'tries again.',
      ]),
    );
  }

  /// What to say of a file that can't be read at all.
  static String _unreadable(OwnFile file) =>
      '${file.fileName} can\'t be read: it is damaged, or another program has '
      'it open. Before the app writes over it, it keeps a copy next to it.';

  /// What to do with a list file that is JSON, or not.
  List<GraphProblem> _loadList(SavedList<Object> list, String text) {
    // What was added before the file was read stays, after what is in it.
    final early = list.all;
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return [
        GraphProblem('bad_format', 'The ${list.listName} file is not JSON.'),
      ];
    }
    final problems = list.loadJson(json);
    for (final item in early) {
      if (list.byId(list.idOf(item)) == null) {
        list.add(item, localAnyHost: true); // It was checked when added.
      }
    }
    return problems;
  }

  List<String> _settingProblems = const [];

  /// Of the files that have no page of their own.
  final _otherProblems = <String>[];

  Future<void> _loadSettings() async {
    final read = await files.load(OwnFile.settings, storage.readSettings, (
      text,
    ) {
      // A setting changed before the file was read keeps its new value.
      final early = settings.toJson();
      try {
        _settingProblems = settings.loadState((jsonDecode(text) as Map).cast());
      } on Object {
        _settingProblems = const ['The settings file is damaged.'];
      }
      if (early.isNotEmpty) settings.loadJson(early);
      return _settingProblems.isEmpty;
    });
    if (!read) _settingProblems = [_unreadable(OwnFile.settings)];
  }

  Future<void> _loadRecovery() async {
    final read = await files.load(OwnFile.recovery, storage.readRecovery, (
      text,
    ) {
      final r = readRecovery(text, types);
      if (mounted && r != null) setState(() => recovery = r);
      if (r == null) {
        _otherProblems.add(
          'recovery.json, the copy of unsaved work, is damaged. Before the app '
          'writes over it, it keeps a copy next to it.',
        );
      }
      return r != null;
    });
    if (!read) _otherProblems.add(_unreadable(OwnFile.recovery));
  }

  Future<void> _loadTrusted() async {
    final read = await files.load(OwnFile.trusted, storage.readTrusted, (text) {
      final whole = trusted.load(text);
      if (!whole) {
        _otherProblems.add(
          'trusted.json, the list of graphs you saved here, is damaged. You '
          'are asked again about the ticked tools in a graph that you open. '
          'Before the app writes over it, it keeps a copy next to it.',
        );
      }
      return whole;
    });
    if (!read) _otherProblems.add(_unreadable(OwnFile.trusted));
  }

  void _trust(String text) {
    trusted.remember(text);
    files.save(OwnFile.trusted);
  }

  /// Deletes the recovery copy, but not one that nobody has seen yet, nor one
  /// that is being brought back.
  Future<void> _deleteRecovery() async {
    if (_bringingBack || !files.isReady(OwnFile.recovery)) return;
    try {
      await storage.deleteRecovery();
    } on Exception {
      // It is offered again at the next start, which loses nothing.
    }
  }

  // ---- MCP ------------------------------------------------------------------

  /// The token agents need; made when the server first starts.
  String mcpToken = '';
  bool _settingsLoaded = false;
  Future<void> _mcpSync = Future.value();

  late final mcp = StudioMcpServer(
    tools: ToolGroup([workspace.tools(), desk.tools]),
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

  /// The token file is there but can't be read: only the owner's New token
  /// writes over it, as agents may still hold the token in it.
  bool _tokenUnread = false;

  Future<void> _loadToken() async {
    try {
      mcpToken = await storage.readMcpToken() ?? '';
    } on Object {
      _tokenUnread = true;
      _otherProblems.add(
        'mcp_token.txt, the token agents need, can\'t be read, so agents that '
        'were set up before can\'t connect now. Open the app again, or make a '
        'new token under MCP in Settings.',
      );
    }
  }

  Future<void> _newToken({bool asked = false}) async {
    mcpToken = newMcpToken();
    if (_tokenUnread && !asked) return;
    try {
      await storage.writeMcpToken(mcpToken);
      _tokenUnread = false;
    } on Exception {
      if (!mounted) return;
      unawaited(
        _tell('The new token couldn\'t be saved', const [
          'It works until the app closes. Agents set up with it can\'t connect '
              'after that.',
        ]),
      );
    }
  }

  /// A new token: agents set up with the old one can no longer connect.
  Future<void> newMcpTokenNow() async {
    await _newToken(asked: true);
    if (mounted) setState(() {});
  }

  /// An agent asks to run the graph: only the owner's yes here starts it,
  /// and the usual cost and data questions still follow.
  Future<bool> _askAgentRun(Author author) async {
    for (var again = false; mounted; again = true) {
      final asked = doc, sequence = doc.editor.sequence;
      final runs = _inARun(), graph = doc.editor.graph;
      final ticks = [
        for (final t in ticksIn(graph, types))
          if (runs(t.node)) t,
      ];
      final written = [
        for (final t in writtenTexts(graph, types))
          if (runs(t.node)) t,
      ];
      final yes = await showDialog<bool>(
        context: _dialogs,
        barrierDismissible: false,
        builder: (_) => AgentRunDialog(
          author: author,
          ticks: ticks,
          written: written,
          serverName: _serverName,
          again: again,
        ),
      );
      if (yes != true) return false;
      // An agent can go on editing meanwhile: a yes is for what was shown.
      if (identical(doc, asked) && doc.editor.sequence == sequence) return true;
    }
    return false;
  }

  /// Tells which nodes of the open graph a run would reach, by their place in
  /// the whole file. All of them, while something still stops a run.
  bool Function(String place) _inARun() {
    final plan = planRun(
      doc.editor.graph,
      types,
      connections.byId,
      limits: RunLimits.of(settings),
      readEnvironment: widget.readEnvironment,
      keyCheck: keys.problem,
      servers: serverAccess,
    );
    return plan.problems.isEmpty ? plan.order.toSet().contains : (_) => true;
  }

  /// An outside agent would get private text of the run it asked for: only
  /// the owner's yes here sends it.
  Future<bool> _askAgentOutput(Author author, List<String> nodeIds) async {
    if (!mounted) return false;
    final name = agentName(author);
    final yes = await showDialog<bool>(
      context: _dialogs,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('mcp-output-dialog'),
        title: Text('Give private text to $name?'),
        content: SizedBox(
          width: 440,
          child: Text(
            'The run is over. The text in Output ${nodeIds.join(', ')} is '
            'private. If you say yes, it goes to $name and to the AI model it '
            'uses, which may be on the internet.',
          ),
        ),
        actions: [
          // Enter must not send by itself, so No has the focus.
          TextButton(
            key: const ValueKey('mcp-output-no'),
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Don't send"),
          ),
          LateButton(
            key: const ValueKey('mcp-output-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send once'),
          ),
        ],
      ),
    );
    return yes == true;
  }

  // ---- connections ------------------------------------------------------

  /// A run's chat call: the kept key is read now, for exactly the address
  /// the call goes to. Runs started by an outside agent come here too.
  Future<ChatResult> _chat(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) async {
    await _profilesReady;
    return streamChat(
      c,
      request,
      limits: limits,
      readEnvironment: readEnvironment,
      onPiece: onPiece,
      stop: stop,
      storedKey: keys.keyFor,
      profile: profiles[c.engine],
    );
  }

  Future<ConnectionReport> _test(Connection c, ConnectionLimits limits) =>
      testConnection(
        c,
        limits: limits,
        readEnvironment: widget.readEnvironment,
        storedKey: keys.keyFor,
        profile: profiles[c.engine],
      );

  /// Why the key of [c] can't be used now, or null when it can or when it
  /// has none.
  String? _keyProblem(KeyUser c) {
    final ref = c.credentialRef;
    if (ref != null) {
      final read =
          widget.readEnvironment ?? (name) => Platform.environment[name];
      return (read(ref) ?? '').trim().isEmpty ? noKeyMessage(c) : null;
    }
    return c.keyStored ? keys.problem(c) : null;
  }

  /// The graph open now, with how many of its nodes of [types] have [id] picked
  /// as their [key], inside Subgraphs too.
  List<String> _onCanvas(Set<String> types, String key, String id) {
    int count(Graph g) => [
      for (final n in g.nodes.values)
        if (types.contains(n.typeId) && n.settings[key] == id)
          1
        else if (n.typeId == subgraphNodeTypeId)
          count(innerGraph(n, this.types)),
    ].fold(0, (a, b) => a + b);
    final n = count(doc.editor.graph);
    return [
      if (n > 0) '${doc.name} on the canvas ($n node${n == 1 ? '' : 's'})',
    ];
  }

  List<String> _serverUsedBy(String id) =>
      _onCanvas(const {mcpBoxNodeTypeId, mcpToolNodeTypeId}, 'server', id);

  /// What uses connection [id].
  List<String> _usedBy(String id) {
    return [
      ..._onCanvas(const {connectionNodeTypeId}, 'connection', id),
      for (final c in chats.all)
        if (c.connection == id && !c.isEmpty) 'Chat: ${c.name}',
    ];
  }

  /// Saves the paid calls of [service] where the owner says, for a
  /// spreadsheet. Gives back what to say, or null when they changed their mind.
  Future<String?> _exportUsage(String service) async {
    final t = widget.clock?.call() ?? DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    final path = await widget.picker.pickTable(
      'usage-${t.year}-${two(t.month)}-${two(t.day)}.csv',
    );
    if (path == null) return null;
    final text = usageCsv(
      spend.callsOf(service),
      chatName: (id) => chats.byId(id)?.name,
    );
    try {
      // The mark at the start tells a spreadsheet that it is UTF-8.
      await storage.writeFile(path, '\uFEFF$text');
      return 'Saved.';
    } on Exception {
      return 'The file couldn\'t be saved there. Try another folder.';
    }
  }

  /// Problems found when the connections file was read at start.
  List<GraphProblem> _connectionProblems = const [];
  List<GraphProblem> get connectionProblems => _connectionProblems;

  Future<void> _loadConnections() async {
    final read = await files.load(
      OwnFile.connections,
      storage.readConnections,
      (text) {
        _connectionProblems = _loadList(connections, text);
        if (_connectionProblems.isEmpty) {
          // Copied once before this version first changes it, so an older
          // version can still use it.
          storage.keepBeforeWrite(OwnFile.connections, firstOnly: true);
        }
        return _connectionProblems.isEmpty;
      },
    );
    if (!read) {
      _connectionProblems = [
        GraphProblem('unreadable', _unreadable(OwnFile.connections)),
      ];
    }
    // The starter graph was made before the connections were read: pick
    // the first one in it, if it is still untouched.
    final first = connections.all.firstOrNull;
    if (mounted && first != null && _untouchedStarter) {
      _use(GraphDocument(_starter(first.id)));
    }
  }

  void _connectionsChanged() => files.save(OwnFile.connections);

  // ---- MCP servers --------------------------------------------------------

  List<GraphProblem> _serverProblems = const [];
  Future<void> _loadServers() async {
    final read = await files.load(OwnFile.servers, storage.readServers, (text) {
      _serverProblems = _loadList(servers, text);
      return _serverProblems.isEmpty;
    });
    if (!read) {
      _serverProblems = [
        GraphProblem('unreadable', _unreadable(OwnFile.servers)),
      ];
    }
  }

  void _serversChanged() => files.save(OwnFile.servers);

  late final ProgramShelf? shelf =
      widget.shelf ??
      switch (storage) {
        final DiskStorage disk => ProgramShelf(
          Directory('${disk.folder.path}${Platform.pathSeparator}programs'),
        ),
        _ => null,
      };

  /// Why [s] can't be used now, or null.
  String? _serverProblem(ToolServer s) => s.isBuiltIn
      ? s.builtIn == 'web'
            ? null
            : 'This app doesn\'t know the tools of ${s.name}.'
      : s.isProgram
      ? shelf == null
            ? 'This app can\'t run ${s.name} here.'
            : shelf!.problem(s, serverPresets[s.kind]?.program)
      : _keyProblem(s);

  Future<ProgramStart?> _programFor(ToolServer s) async => s.isProgram
      ? await shelf?.startOf(s, serverPresets[s.kind]?.program)
      : null;

  Map<String, String> _headersFor(ToolServer s) =>
      serverPresets[s.kind]?.headersFor(s) ?? const {};

  /// Opens a line to [s] for a run. The tools it lists now are kept, so a box
  /// shows which of its ticks no longer hold.
  Future<ToolSession> _openServer(ToolServer s) async {
    final open = widget.serverOpener;
    final session = open != null
        ? await open(s)
        : s.isBuiltIn
        ? WebSession(s)
        : await ServerSession.open(
            s,
            limits: ConnectionLimits.of(settings),
            readEnvironment: widget.readEnvironment,
            storedKey: keys.keyFor,
            headers: _headersFor(s),
            program: await _programFor(s),
          );
    final now = [for (final t in session.offered) t.known];
    final saved = servers.byId(s.id);
    String look(List<KnownTool> l) =>
        [for (final t in l) '${t.name} ${t.digest}'].join('\n');
    if (mounted && saved != null && look(saved.tools) != look(now)) {
      servers.change(
        saved.copyWith(tools: now),
        localAnyHost: settings.value('connections.local_any_host') == true,
      );
    }
    return session;
  }

  /// Asks before a tool that may change something, or that private text could
  /// go to. Shows exactly what would be sent.
  Future<bool> _askTool(ToolAsk ask, StopSignal? stop) async {
    if (!mounted || (stop?.stopped ?? false)) return false;
    final yes = await showDialog<bool>(
      context: _dialogs,
      barrierDismissible: false,
      builder: (_) => ToolAskDialog(ask: ask, stop: stop, onStop: stopRun),
    );
    return yes ?? false;
  }

  @visibleForTesting
  Future<ServerReport> testServerNow(
    ToolServer s,
    ConnectionLimits limits,
  ) async {
    if (s.isBuiltIn) {
      final web = WebSession(s);
      try {
        await web.check(Duration(seconds: limits.seconds));
      } on ServerProblem catch (e) {
        return ServerReport.failed(e.code, e.message);
      }
      return ServerReport.ok(tools: [for (final t in web.offered) t.known]);
    }
    final ProgramStart? program;
    try {
      program = await _programFor(s);
    } on ServerProblem catch (e) {
      return ServerReport.failed(e.code, e.message);
    }
    return testServer(
      s,
      limits: limits,
      readEnvironment: widget.readEnvironment,
      storedKey: keys.keyFor,
      headers: _headersFor(s),
      program: program,
    );
  }

  Future<void> openConnections() async {
    await _navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectionsPage(
          library: connections,
          presets: presets,
          settings: settings,
          keys: keys,
          reports: reports,
          profiles: profiles,
          tester: widget.tester ?? _test,
          keyProblem: _keyProblem,
          usedBy: _usedBy,
          spend: spend,
          chatName: (id) => chats.byId(id)?.name,
          onExport: _exportUsage,
          clock: widget.clock ?? DateTime.now,
          servers: ServerDesk(
            library: servers,
            presets: serverPresets,
            reports: serverReports,
            tester: widget.serverTester ?? testServerNow,
            usedBy: _serverUsedBy,
            shelf: shelf,
            pickFolder: widget.picker.pickFolder,
            downloaded: desk.recheckTools,
          ),
        ),
      ),
    );
    // A test may have listed more models, which Chat offers.
    if (mounted) setState(() {});
  }

  // ---- recovery copy ------------------------------------------------------

  void _scheduleAutosave() {
    _autosave?.cancel();
    if (settings.value('files.autosave') != true || !doc.dirty) return;
    final seconds = (settings.value('files.autosave_seconds') as num).toInt();
    _autosave = Timer(Duration(seconds: seconds), () {
      if (doc.dirty && !_bringingBack) files.save(OwnFile.recovery);
    });
  }

  Future<void> _clearRecovery() async {
    _autosave?.cancel();
    await _deleteRecovery();
  }

  /// While this is so, the recovery copy on disk is neither deleted nor
  /// written over: until the owner has answered, it is the only one.
  bool _bringingBack = false;

  /// Opens the recovery copy, once the owner has said what to do with the
  /// graph open now and with any ticked tools in the copy. Those are always
  /// asked about, as the copy is a file that other programs can write.
  Future<void> bringBack() async {
    final r = recovery;
    if (r == null || _bringingBack) return;
    _bringingBack = true;
    try {
      if (!await _keepOrDrop()) return;
      final fine = _now;
      final graph = r.load.graph;
      final ticks = ticksIn(graph, types);
      final keep =
          ticks.isEmpty ||
          await _keepTicks(
            'the unsaved work',
            'This copy was kept in a file, which other programs can change.',
            ticks,
          );
      if (!mounted || fine != _now && !await _keepOrDrop(again: true)) return;
      _use(
        GraphDocument.unsaved(
          _editorFor(keep ? graph : withoutTicks(graph)),
          path: r.path,
        ),
      );
      setState(() => recovery = null);
      _problems([...r.load.problems, ..._missing(graph)]);
    } finally {
      _bringingBack = false;
      if (mounted) _scheduleAutosave();
    }
  }

  Future<void> discardRecovery() async {
    setState(() => recovery = null);
    await _deleteRecovery();
  }

  // ---- files --------------------------------------------------------------

  GraphEditor _editorFor(Graph g) => workspace.editorFor(g);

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
    workspace.use(next);
    if (mounted) setState(() {});
  }

  BuildContext get _dialogs => _navigator.currentContext!;

  String? _serverName(String id) => servers.byId(id)?.name;

  /// Asks whether [what], a graph from elsewhere, may keep [ticks].
  Future<bool> _keepTicks(
    String what,
    String why,
    List<TickedTool> ticks,
  ) async {
    if (!mounted) return false;
    final keep = await showDialog<bool>(
      context: _dialogs,
      builder: (_) => TicksDialog(
        what: what,
        why: why,
        ticks: ticks,
        serverName: _serverName,
      ),
    );
    return keep ?? false;
  }

  /// The open graph as it is now. An agent can go on editing it while a
  /// question is up, so an answer is only for the state that it was asked of.
  (GraphDocument, int) get _now => (doc, doc.editor.sequence);

  /// With unsaved changes, asks whether to save them first, again when more
  /// were made meanwhile. False means stop (the user cancelled, or the save
  /// did not happen). [again] says that an earlier question came before.
  Future<bool> _keepOrDrop({bool again = false}) async {
    for (; mounted && doc.dirty; again = true) {
      final asked = _now;
      final answer = await _askToSave(again: again);
      if (answer == 'drop' && asked == _now) return true;
      if (answer == 'save' && !await save()) return false;
      if (answer != 'save' && answer != 'drop') return false;
    }
    return mounted;
  }

  Future<String?> _askToSave({required bool again}) => showDialog<String>(
    context: _dialogs,
    builder: (context) {
      void Function() say(String answer) =>
          () => Navigator.pop(context, answer);
      const drop = Text('Don\'t save'), keep = Text('Save');
      return AlertDialog(
        title: Text('Save changes to ${doc.name}?'),
        content: Text(
          '${again ? 'The graph changed while you were asked. ' : ''}'
          'Your changes are lost if you don\'t save them.',
        ),
        actions: [
          TextButton(
            key: const ValueKey('ask-cancel'),
            autofocus: again,
            onPressed: say('cancel'),
            child: const Text('Cancel'),
          ),
          // Right after another question, a double-click on that one must not
          // answer this one.
          if (again) ...[
            LateButton(
              key: const ValueKey('ask-drop'),
              plain: true,
              onPressed: say('drop'),
              child: drop,
            ),
            LateButton(
              key: const ValueKey('ask-save'),
              onPressed: say('save'),
              child: keep,
            ),
          ] else ...[
            TextButton(
              key: const ValueKey('ask-drop'),
              onPressed: say('drop'),
              child: drop,
            ),
            FilledButton(
              key: const ValueKey('ask-save'),
              onPressed: say('save'),
              child: keep,
            ),
          ],
        ],
      );
    },
  );

  Future<void> newGraph() async {
    showCanvas();
    if (!await _keepOrDrop()) return;
    _use(GraphDocument(_starter(connections.all.firstOrNull?.id ?? '')));
    await _clearRecovery();
  }

  Future<void> open() async {
    showCanvas();
    if (!await _keepOrDrop()) return;
    final fine = _now;
    final path = await widget.picker.pickOpen();
    if (path == null) return;
    final name = path.split(RegExp(r'[\\/]')).last;
    final String text;
    final LoadResult load;
    final List<TickedTool> ticks;
    try {
      text = await storage.readFile(path);
      load = graphFromText(text, types);
      ticks = ticksIn(load.graph, types);
    } on Object catch (e) {
      await _tell('Couldn\'t open $name', [
        e is GraphFormatException ? e.message : '$e',
      ]);
      return;
    }
    final known = ticks.isEmpty || trusted.knows(text);
    final keep =
        known ||
        await _keepTicks(
          shownName(name),
          'This file wasn\'t saved by this studio as it is now.',
          ticks,
        );
    if (!mounted || fine != _now && !await _keepOrDrop(again: true)) return;
    // From here to `_use` nothing may wait, or an edit could be lost.
    if (keep && !known) _trust(text);
    _use(
      keep
          ? GraphDocument(_editorFor(load.graph), path: path)
          : GraphDocument.unsaved(
              _editorFor(withoutTicks(load.graph)),
              path: path,
            ),
    );
    canvas.fit();
    await _clearRecovery();
    if (!mounted) return;
    _scheduleAutosave();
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
    final saving = doc, sequence = doc.editor.sequence, text = doc.text();
    try {
      await storage.writeFile(path, text);
    } on Object catch (e) {
      await _tell('Couldn\'t save ${doc.name}', ['$e']);
      return false;
    }
    _trust(text);
    setState(() => saving.markSaved(path!, sequence: sequence));
    await _clearRecovery();
    // An agent may have gone on while the file was written.
    if (mounted) _scheduleAutosave();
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

  /// Waits for the chats and the app's own files to be saved and, when some
  /// can't be, asks what to do. False means that the app stays open.
  Future<bool> _allOnDisk() async {
    while (true) {
      await Future.wait([desk.finish(), files.flush()])
          .timeout(const Duration(seconds: 5), onTimeout: () => const []);
      final names = chats.unsaved, own = files.unsaved;
      if (names.isEmpty && own.isEmpty || !mounted) return true;
      final lines = [
        if (names.isNotEmpty)
          'The last messages of these chats are lost: ${names.join(', ')}.',
        for (final MapEntry(key: file, value: error) in own.entries) ...[
          'Your last changes to ${switch (file) {
            OwnFile.settings => 'the settings',
            OwnFile.connections => 'your connections',
            OwnFile.servers => 'your MCP servers',
            OwnFile.recovery => 'the copy of unsaved work',
            OwnFile.trusted => 'the list of graphs you saved here',
          }} are lost.',
          if (error != null) _whyNotSaved(error),
        ],
        if (names.isNotEmpty) 'Check that the disk isn\'t full.',
      ];
      final answer = await showDialog<String>(
        context: _dialogs,
        builder: (context) => AlertDialog(
          key: const ValueKey('chats-unsaved'),
          title: const Text('Some things couldn\'t be saved'),
          content: SingleChildScrollView(
            child: Text(['If you close the app now:', ...lines].join('\n\n')),
          ),
          actions: [
            TextButton(
              key: const ValueKey('chats-stay'),
              onPressed: () => Navigator.pop(context, 'stay'),
              child: const Text('Cancel'),
            ),
            // It can follow "Don't save", which is in the same place.
            LateButton(
              key: const ValueKey('chats-drop'),
              plain: true,
              onPressed: () => Navigator.pop(context, 'drop'),
              child: const Text('Close anyway'),
            ),
            FilledButton(
              key: const ValueKey('chats-again'),
              onPressed: () => Navigator.pop(context, 'again'),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
      if (answer == 'drop') return true;
      if (answer != 'again') return false;
    }
  }

  Future<AppExitResponse> _exitRequested() async {
    if (!await _keepOrDrop()) return AppExitResponse.cancel;
    // What has arrived of a reply is kept, and everything is on disk.
    _chatScreen.currentState?.saveBoxes();
    if (!await _allOnDisk()) return AppExitResponse.cancel;
    // Only now is it sure that the app closes.
    await _deleteRecovery();
    await ServerSession.closePrograms().timeout(
      const Duration(seconds: 5),
      onTimeout: () => const [],
    );
    return AppExitResponse.exit;
  }

  /// The Settings section shown last, to open there again.
  String? settingsSection;

  void openSettings() => _navigator.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => SettingsPage(
        store: settings,
        initialSection: settingsSection,
        onSectionChanged: (id) => settingsSection = id,
        onManageConnections: openConnections,
      ),
    ),
  );

  // ---- menu actions -------------------------------------------------------

  bool get mcpOn => McpLimits.of(settings).enabled;

  /// File > Exit: asks about unsaved work, as closing the window does.
  Future<void> exitApp() async {
    if (await _exitRequested() != AppExitResponse.exit) return;
    final quit = widget.onQuit;
    if (quit != null) {
      quit();
    } else {
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    }
  }

  /// Edit > Copy and Cut: the selected nodes to the system clipboard, as
  /// Ctrl+C and Ctrl+X on the canvas.
  void copyNodes({bool cut = false}) {
    final text = cut ? canvas.cutSelection() : canvas.copySelection();
    if (text != null) Clipboard.setData(ClipboardData(text: text));
  }

  /// Edit > Paste: nodes from the system clipboard or, when it holds none,
  /// the last copy made on the canvas, as Ctrl+V.
  Future<void> pasteNodes() async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Exception {
      text = null;
    }
    if (!mounted) return;
    if (readClip(text) == null) text = canvas.lastCopy;
    await canvas.pasteAsking(text);
  }

  Future<void> showShortcuts() => showDialog<void>(
    context: _dialogs,
    builder: (_) => const ShortcutsDialog(),
  );

  void showAbout() => showAboutDialog(
    context: _dialogs,
    applicationName: 'YueMingDiHuang Studio',
    applicationVersion: studioVersion,
    applicationLegalese: 'MIT License',
  );

  // ---- questions for the owner ----------------------------------------------

  String _countedLine(Connection c) {
    final s = spend.stateOf(c, profiles[c.engine]);
    final limit = s.limit;
    return limit == null
        ? ''
        : ' ${showMoney(s.counted)} of your ${showMoney(limit)} limit is '
              'counted so far.';
  }

  /// The one question before a run that may cost money or sends text off
  /// this PC. Only a yes here lets the run go on.
  Future<bool> _approve(List<ApprovalAsk> asks, {bool chat = false}) async {
    final blocked = {
      for (final a in asks)
        if (a.connection case final c?)
          c.id: ?spend.blocked(c, profiles[c.engine]),
    };
    final yes = await showDialog<bool>(
      context: _dialogs,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('approve-dialog'),
        title: Text(chat ? 'Send this message?' : 'Send this run?'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in asks) ...[
                Text(
                  '${a.who.name} at ${a.address}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (a.reasons.contains(AskReason.costsMoney))
                  Text(
                    '• It is a paid service, so this '
                    '${chat ? 'message' : 'run'} may cost money.'
                    '${a.calls > 1 ? ' With tools it can take up to ${a.calls} '
                              'calls to the model.' : ''}'
                    '${_countedLine(a.connection!)}',
                  ),
                if (blocked[a.connection?.id] case final why?)
                  Text(
                    '• $why',
                    key: ValueKey('approve-blocked-${a.who.id}'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (a.reasons.contains(AskReason.leavesPc))
                  Text(
                    a.connection == null
                        ? '• What an agent asks its tools leaves this PC and '
                              'goes to it. Private text is asked about each '
                              'time.'
                        : chat
                        ? '• This chat and its instructions leave this PC '
                              'and go to it.'
                        : '• Your prompt and instructions leave this PC and '
                              'go to it.',
                  ),
                const SizedBox(height: 8),
              ],
              Text(
                'Cancel sends nothing. You can change when this is asked '
                'under ${chat ? 'Chat and Runs' : 'Runs'} in Settings.',
              ),
            ],
          ),
        ),
        actions: [
          // Enter must not send by itself, so Cancel has the focus.
          TextButton(
            key: const ValueKey('approve-cancel'),
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          LateButton(
            key: const ValueKey('approve-run'),
            onPressed: blocked.isEmpty
                ? () => Navigator.pop(context, true)
                : null,
            child: Text(chat ? 'Send' : 'Run'),
          ),
        ],
      ),
    );
    return yes ?? false;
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
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            onChat ? newChat() : newGraph(),
        // On Chat the graph is out of sight, so no key runs it.
        if (!onChat)
          const SingleActivator(LogicalKeyboardKey.enter, control: true): run,
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            openSettings,
      },
      child: Scaffold(
        body: Column(
          children: [
            _bar(context),
            if (recovery != null) _recoveryBar(context),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _screen(
                    shown: !onChat,
                    child: DihuangWorkspace(
                      controller: workspace,
                      runButtons: false,
                      onManageConnections: openConnections,
                    ),
                  ),
                  if (_chatBuilt)
                    _screen(
                      shown: onChat,
                      child: ChatScreen(
                        key: _chatScreen,
                        desk: desk,
                        profiles: profiles,
                        reports: reports,
                        onManageConnections: openConnections,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// One of the two screens. The one that isn't shown keeps its state, but
  /// takes no keys, no clicks and no drawing.
  static Widget _screen({required bool shown, required Widget child}) =>
      Offstage(
        offstage: !shown,
        child: TickerMode(
          enabled: shown,
          child: ExcludeFocus(excluding: !shown, child: child),
        ),
      );

  /// Moves between the canvas and the chats.
  Widget _switcher(BuildContext context) {
    // In a narrow window the pictures alone, so the buttons still fit.
    final words = MediaQuery.widthOf(context) >= 960;
    ButtonSegment<bool> part(bool chat, String label, IconData icon) =>
        ButtonSegment(
          value: chat,
          tooltip: words ? null : label,
          icon: Icon(icon, size: 16),
          label: words ? Text(label) : null,
        );
    return SegmentedButton<bool>(
      key: const ValueKey('studio-screens'),
      showSelectedIcon: false,
      style: const ButtonStyle(
        visualDensity: VisualDensity(horizontal: -2, vertical: -3),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      segments: [
        part(false, 'Canvas', Icons.account_tree_outlined),
        part(true, 'Chat', Icons.chat_outlined),
      ],
      selected: {onChat},
      onSelectionChanged: (to) => to.first ? showChat() : showCanvas(),
    );
  }

  /// The menu bar, the switch between canvas and chats, the graph's name, and
  /// the buttons used most: Run or Stop, Build, and the MCP status.
  Widget _bar(BuildContext context) => Material(
    color: const Color(0xFF23252A),
    child: SizedBox(
      height: 40,
      child: Row(
        children: [
          const SizedBox(width: 4),
          StudioMenuBar(studio: this),
          const SizedBox(width: 8),
          _switcher(context),
          const SizedBox(width: 12),
          Expanded(
            child: onChat
                ? const SizedBox.shrink()
                : Text(
                    doc.dirty ? '${doc.name} • not saved' : doc.name,
                    key: const ValueKey('studio-title'),
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
          const SizedBox(width: 12),
          // A run on the canvas can be stopped from Chat too.
          if (running)
            _action(
              'studio-stop',
              onChat ? 'Stop the run' : 'Stop',
              '',
              stopRun,
              icon: Icons.stop,
            )
          else if (!onChat)
            _action(
              'studio-run',
              'Run',
              'Ctrl+Enter',
              run,
              icon: Icons.play_arrow,
            ),
          if (!onChat) _buildButton(),
          if (mcpOn) _mcpButton(),
          const SizedBox(width: 8),
        ],
      ),
    ),
  );

  Widget _action(
    String key,
    String label,
    String keys,
    VoidCallback onTap, {
    IconData? icon,
  }) => Tooltip(
    message: keys.isEmpty ? label : '$label ($keys)',
    child: icon == null
        ? TextButton(key: ValueKey(key), onPressed: onTap, child: Text(label))
        : TextButton.icon(
            key: ValueKey(key),
            onPressed: onTap,
            icon: Icon(icon, size: 18),
            label: Text(label),
          ),
  );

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
                    'your graph, and rename your chats if "Agent access" is '
                    'on under Chat in Settings. A new token locks out the '
                    'old one.',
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
              onPressed: bringBack,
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
      if (!workspace.hasBuilder) return const SizedBox.shrink();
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
}

/// Every node type the studio knows: Connection, the agent nodes, Builder,
/// and the stage 1 demo nodes (only so files that use them still open).
NodeTypeRegistry _studioTypes() {
  final types = coreNodeTypes();
  for (final t in demoTypes().all) {
    types.register(t);
  }
  return types;
}
