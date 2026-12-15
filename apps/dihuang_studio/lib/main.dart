import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'connections_page.dart';
import 'demo.dart';
import 'presets.dart';
import 'settings_page.dart';
import 'storage.dart';

void main() {
  runApp(DihuangStudio(storage: DiskStorage()));
}

/// The studio app: the canvas with the node library, graph files (New,
/// Open, Save, Save as), a recovery copy of unsaved work, and the Settings
/// page. It starts on a small demo graph.
class DihuangStudio extends StatefulWidget {
  const DihuangStudio({
    super.key,
    this.storage,
    this.picker = const SystemFilePicker(),
    this.lister = defaultLister,
  });

  /// Where settings and the recovery copy live; null keeps them in memory.
  final StudioStorage? storage;
  final FilePicker picker;

  /// Lists a connection's models (Test on the Connections page).
  final ModelLister lister;

  @override
  State<DihuangStudio> createState() => DihuangStudioState();
}

class DihuangStudioState extends State<DihuangStudio> {
  late final StudioStorage storage = widget.storage ?? MemoryStorage();
  final settings = SettingsStore(coreSettings);
  final types = demoTypes()..register(connectionNodeType());
  final connections = ConnectionLibrary();

  /// The bundled connection presets, offered by Add on the Connections page.
  List<Connection> presets = const [];
  late GraphDocument doc = GraphDocument(demoEditor(types));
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
    canvas.dispose();
    super.dispose();
  }

  void _watch() {
    _edits?.cancel();
    _edits = doc.editor.events.listen((_) {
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

  void _use(GraphDocument next) {
    setState(() => doc = next);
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
    _use(GraphDocument(_editorFor(Graph())));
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
      },
      child: Scaffold(
        body: Column(
          children: [
            _bar(context),
            if (recovery != null) _recoveryBar(context),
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

  Widget _work() => Row(
    children: [
      if (library) NodeLibrary(types: types.all, onPick: canvas.addNodeInView),
      Expanded(
        child: Stack(
          children: [
            Positioned.fill(
              child: NodeCanvas(
                controller: canvas,
                autofocus: true,
                onManageConnections: openConnections,
              ),
            ),
            Positioned(
              left: 12,
              bottom: 12,
              child: FilledButton.tonal(
                key: const ValueKey('studio-library-toggle'),
                onPressed: () => setState(() => library = !library),
                child: Text(library ? 'Hide nodes' : 'Nodes'),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
