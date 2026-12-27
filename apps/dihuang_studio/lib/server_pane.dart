import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

import 'key_store.dart';
import 'page_parts.dart';
import 'program_shelf.dart';
import 'saving_box.dart';

/// Asks a server for its tools; the app uses `testServer`, tests a fake.
typedef ServerTester = Future<ServerReport> Function(
  ToolServer s,
  ConnectionLimits limits,
);

/// All the Connections page needs for its MCP servers.
class ServerDesk {
  const ServerDesk({
    required this.library,
    required this.presets,
    required this.reports,
    required this.tester,
    required this.usedBy,
    this.shelf,
    this.pickFolder,
    this.downloaded,
  });

  final ServerLibrary library;

  /// How each kind starts, and what to know of it, by [ToolServer.kind].
  final Map<String, ServerPreset> presets;

  /// The last test of each server, by id; kept while the app is open.
  final Map<String, ServerReport> reports;
  final ServerTester tester;

  /// The names of what uses the server with this id.
  final List<String> Function(String id) usedBy;

  /// The programs that serve tools on this PC; null when there can be none.
  final ProgramShelf? shelf;

  /// Told when a download ends, also when this page is gone by then.
  final VoidCallback? downloaded;

  /// Asks the owner for a folder that a program may see.
  final Future<String?> Function()? pickFolder;

  /// A few words on how [s] is, and whether they are good, bad or neither.
  (String, bool?) stateOf(ToolServer s, KeyStore keys, String? keyProblem) {
    if (!s.enabled) return ('Off', null);
    if (s.program case final p?) {
      final spec = presets[s.kind]?.program;
      if (spec == null || shelf == null || !shelf!.has(p, spec)) {
        return ('Not set up', null);
      }
      if (s.folders.isEmpty) return ('Needs a folder', null);
    }
    if (keyProblem != null) {
      return s.credentialRef == null && keys.stateOf(s) == KeyState.otherAddress
          ? ('Needs its key again', false)
          : ('Needs a key', null);
    }
    if (s.key == KeyNeed.required && !s.usesKey) return ('Needs a key', null);
    final r = reports[s.id];
    if (r == null) return ('Not tested', null);
    if (r.ok) return ('Ready', true);
    return switch (r.code) {
      'key_refused' => (s.usesKey ? 'Key refused' : 'Needs a key', false),
      'not_running' ||
      'program_stopped' ||
      'timed_out' => (s.hosted ? 'Not answering' : 'Not running', false),
      _ => ('Test failed', false),
    };
  }
}

/// The right side of the Connections page for one MCP server.
class ServerPane extends StatefulWidget {
  const ServerPane({
    super.key,
    required this.server,
    required this.desk,
    required this.keys,
    required this.keyProblem,
    required this.limits,
    required this.boxes,
    required this.keyNext,
    required this.busy,
    required this.onBusy,
    required this.onReport,
    required this.onGone,
  });

  final ToolServer server;
  final ServerDesk desk;
  final KeyStore keys;
  final String? keyProblem;
  final ConnectionLimits Function() limits;
  final Set<SavingBoxState> boxes;

  /// Starts with the key box open.
  final bool keyNext;

  /// True while a key is being saved or deleted.
  final bool busy;
  final ValueChanged<bool> onBusy;

  /// Called when its report has changed, which the list on the left shows.
  final VoidCallback onReport;

  /// Called once the server is deleted.
  final VoidCallback onGone;

  @override
  State<ServerPane> createState() => _ServerPaneState();
}

class _ServerPaneState extends State<ServerPane> {
  bool _testing = false;
  bool _allTools = false;

  /// What changed in its tools at the last test, for a person to read.
  List<(bool?, String)> _news = const [];

  ServerLibrary get _lib => widget.desk.library;
  ToolServer get _s => widget.server;

  /// The server as it is now; a box may save after another did.
  ToolServer get _now => _lib.byId(_s.id) ?? _s;

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _change(ToolServer next, {bool retest = false}) {
    if (_lib.byId(next.id) == null) return;
    if (retest) {
      widget.desk.reports.remove(next.id);
      _news = const [];
    }
    final problems = _lib.change(next);
    if (problems.isNotEmpty) _say(problems.first.message);
  }

  void _saveBoxes() {
    for (final b in widget.boxes.toList()) {
      b.save();
    }
  }

  Future<void> _test() async {
    _saveBoxes();
    final now = _now;
    setState(() {
      _testing = true;
      _news = const [];
      widget.desk.reports.remove(now.id);
    });
    widget.onReport();
    final r = await widget.desk.tester(now, widget.limits());
    // A test of an address or key that has changed since says nothing.
    final same = _lib.byId(now.id);
    if (same != null &&
        same.address == now.address &&
        same.readOnly == now.readOnly &&
        '${same.folders}' == '${now.folders}' &&
        same.credentialRef == now.credentialRef) {
      widget.desk.reports[now.id] = r;
      if (r.ok) {
        _news = _whatChanged(same.tools, r.tools);
        _change(same.copyWith(tools: r.tools));
      }
    }
    if (!mounted) return;
    setState(() => _testing = false);
    widget.onReport();
  }

  static List<(bool?, String)> _whatChanged(
    List<KnownTool> before,
    List<KnownTool> after,
  ) {
    if (before.isEmpty) return const [];
    final old = {for (final t in before) t.name: t.digest};
    String names(Iterable<KnownTool> all) {
      final n = [for (final t in all) t.name];
      return n.length > 5
          ? '${n.take(5).join(', ')} and ${n.length - 5} more'
          : n.join(', ');
    }

    final added = after.where((t) => !old.containsKey(t.name));
    final changed = after.where(
      (t) => old.containsKey(t.name) && old[t.name] != t.digest,
    );
    final now = {for (final t in after) t.name};
    final gone = before.where((t) => !now.contains(t.name));
    return [
      if (added.isNotEmpty) (null, 'New since the last test: ${names(added)}'),
      if (changed.isNotEmpty)
        (null, 'Changed since the last test: ${names(changed)}'),
      if (gone.isNotEmpty) (null, 'Gone since the last test: ${names(gone)}'),
    ];
  }

  Future<void> _delete() async {
    final s = _now;
    // The key goes first, so none is left behind without a server.
    if (widget.keys.stateOf(s) != KeyState.none || s.keyStored) {
      widget.onBusy(true);
      final gone = await widget.keys.delete(s);
      if (!mounted) return;
      widget.onBusy(false);
      if (!gone) {
        return _say(
          'This PC\'s key store didn\'t delete the key, so ${s.name} is kept. '
          'Try again.',
        );
      }
    }
    widget.desk.reports.remove(s.id);
    widget.onGone();
    _lib.remove(s.id);
  }

  Widget _box(
    String key,
    String label,
    String value, {
    required String? Function(String text) problem,
    required void Function(String text) onSave,
    String? help,
  }) => SavingBox(
    key: ValueKey('field-$key-${_s.id}'),
    boxes: widget.boxes,
    name: key,
    label: label,
    value: value,
    problem: problem,
    onSave: onSave,
    help: help,
  );

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final preset = widget.desk.presets[s.kind];
    final about = preset?.about ?? '';
    return PartPane(
      scrollKey: ValueKey('server-pane-${s.id}'),
      parts: [
        PartHead(
          id: s.id,
          name: s.name,
          leavesPc: s.hosted,
          on: s.enabled,
          switchLabel: 'Use this server',
          onSwitch: (on) => _change(_now.copyWith(enabled: on)),
        ),
        if (about.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(about, style: mutedOf(context)),
        ],
        if (s.isProgram) ...[
          PartSection('Folders it may see', _folders()),
          PartSection('Program', _program(preset)),
        ] else if (s.isBuiltIn)
          PartSection('Search', _search())
        else
          PartSection('Server', _server(preset)),
        // The app's own tools only read.
        if (!s.isBuiltIn) PartSection('What it may do', _access()),
        PartSection('Test', _testPart()),
        PartSection('Privacy and limit', _privacy()),
        PartSection('Used by', _users()),
        if (!s.isProgram && !s.isBuiltIn) _advanced(),
      ],
    );
  }

  Future<void> _addFolder() async {
    final picked = await widget.desk.pickFolder?.call();
    if (picked == null || !mounted) return;
    final now = _now;
    if (now.folders.contains(picked)) return;
    final why =
        widget.desk.shelf?.folderProblem(picked) ??
        ToolServer.folderProblem(picked);
    if (why != null) return _say(why);
    _change(now.copyWith(folders: [...now.folders, picked]), retest: true);
  }

  List<Widget> _folders() => [
    if (_s.folders.isEmpty)
      Text(
        'None yet. It can\'t see anything until you add one.',
        key: ValueKey('no-folder-${_s.id}'),
      ),
    for (final (i, f) in _s.folders.indexed)
      Row(
        children: [
          const Icon(Icons.folder_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(child: SelectableText(f, key: ValueKey('folder-$i'))),
          TextButton(
            key: ValueKey('folder-remove-$i'),
            onPressed: () => _change(
              _now.copyWith(
                folders: [
                  for (final o in _now.folders)
                    if (o != f) o,
                ],
              ),
              retest: true,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    const SizedBox(height: 8),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        key: ValueKey('folder-add-${_s.id}'),
        onPressed: _s.folders.length >= ToolServer.foldersMax
            ? null
            : _addFolder,
        icon: const Icon(Icons.add),
        label: const Text('Add folder'),
      ),
    ),
    const SizedBox(height: 8),
    Text(
      'It can open everything inside these folders, and nothing else on this '
      'PC. Leave out folders that hold passwords.',
      style: mutedOf(context),
    ),
  ];

  List<Widget> _search() => [
    _box(
      'address',
      'Address of your SearXNG',
      _s.address,
      help: 'Such as http://localhost:8888. Leave empty to only open pages.',
      problem: (t) =>
          t.trim().isEmpty ? null : ToolServer.addressProblem(t.trim()),
      onSave: (t) => _change(
        _now.copyWith(address: t.trim(), tools: const []),
        retest: true,
      ),
    ),
    const SizedBox(height: 8),
    Text(
      'Its settings.yml needs json under "formats" in the "search" part. '
      'docs/searxng.md in this app\'s repository has the few steps.',
      style: mutedOf(context),
    ),
  ];

  /// Why the last download didn't work.
  String? _downloadProblem;
  bool _downloading = false;

  Future<void> _download(ProgramSpec spec) async {
    setState(() {
      _downloading = true;
      _downloadProblem = null;
    });
    final done = widget.desk.downloaded;
    final why = await widget.desk.shelf!.download(_s.program!, spec);
    done?.call();
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _downloadProblem = why;
    });
    widget.onReport();
  }

  List<Widget> _program(ServerPreset? preset) {
    final spec = preset?.program, shelf = widget.desk.shelf;
    if (spec == null || shelf == null) {
      return const [Text('This app can\'t run it here.')];
    }
    final here = shelf.has(_s.program!, spec);
    final what = '${spec.name}, version ${spec.version}';
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              here ? 'Ready: $what.' : 'Not here yet: $what.',
              key: ValueKey('program-${_s.id}'),
            ),
          ),
          if (!here)
            FilledButton(
              key: ValueKey('program-get-${_s.id}'),
              onPressed: _downloading ? null : () => _download(spec),
              child: const Text('Download'),
            ),
        ],
      ),
      if (_downloading)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: SizedBox(height: 2, child: LinearProgressIndicator()),
        ),
      if (_downloadProblem case final why?)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            why,
            key: ValueKey('program-problem-${_s.id}'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      const SizedBox(height: 8),
      Text(
        here
            ? 'It starts for a test or a run and ends right after.'
            : 'It needs Node.js ${spec.nodeAtLeast} or later on this PC. '
                  'Download gets it from npm into this app\'s own folder, '
                  'always the same files, and runs nothing.',
        style: mutedOf(context),
      ),
    ];
  }

  List<Widget> _server(ServerPreset? preset) => [
    TwoParts(
      _box(
        'name',
        'Name',
        _s.name,
        problem: nameProblem,
        onSave: (t) => _change(_now.copyWith(name: t.trim())),
      ),
      _box(
        'address',
        'Address',
        _s.address,
        help: _s.hosted ? 'Starts with https://' : 'On this PC',
        problem: ToolServer.addressProblem,
        // Its tools were those of the old address.
        onSave: (t) => _change(
          _now.copyWith(address: t.trim(), tools: const []),
          retest: true,
        ),
      ),
    ),
    const SizedBox(height: 16),
    KeyPart(
      user: _s,
      keys: widget.keys,
      problem: widget.keyProblem,
      without: switch (_s.key) {
        KeyNeed.none => ('Not needed', 'Add one only if the server asks.'),
        KeyNeed.optional => ('None added', ''),
        KeyNeed.required => (
          'No key yet',
          'Paste it here once. This PC\'s key store keeps it, never this '
              'app\'s files.',
        ),
      },
      hint: preset?.keyHelp ?? '',
      open: widget.keyNext,
      busy: widget.busy,
      onBusy: widget.onBusy,
      latest: () {
        _saveBoxes();
        return _now;
      },
      onSaved: () => _change(
        _now.copyWith(keyStored: true, credentialRef: () => null),
        retest: true,
      ),
      onRemoved: () => _change(_now.copyWith(keyStored: false), retest: true),
    ),
  ];

  Widget _advanced() => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: ExpansionTile(
      key: ValueKey('advanced-${_s.id}'),
      title: const Text('Advanced'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
      children: [
        _box(
          'env',
          'Key from an environment variable',
          _s.credentialRef ?? '',
          help: 'Its name, not the key. Leave empty to use the saved key.',
          problem: variableProblem,
          onSave: (t) => _change(
            _now.copyWith(
              credentialRef: () => t.trim().isEmpty ? null : t.trim(),
              keyStored: widget.keys.stateOf(_now) != KeyState.none,
            ),
            retest: true,
          ),
        ),
      ],
    ),
  );

  /// True when the service itself can be told to only read.
  bool get _ownSwitch =>
      widget.desk.presets[_s.kind]
              ?.headersFor(_s.copyWith(readOnly: true))
              .isNotEmpty ==
          true ||
      _s.isProgram;

  List<Widget> _access() => [
    ChoicePart(
      buttonsKey: ValueKey('access-${_s.id}'),
      label: 'Access',
      value: _s.readOnly,
      all: const {true: 'Read only', false: 'Read and change'},
      onPick: (v) => _change(_now.copyWith(readOnly: v), retest: _ownSwitch),
    ),
    const SizedBox(height: 8),
    Text(
      _s.readOnly
          ? 'Every tool that the server doesn\'t mark as only reading is left '
                'out.${!_ownSwitch
                    ? ''
                    : _s.isProgram
                    ? ' The program is started as read only too.'
                    : ' The service\'s own read-only switch is on too.'}'
          : 'Its changing tools can now be ticked on a box. Each use of one '
                'still asks you first, every time.'
                '${_ownSwitch ? ' Press Test to list them.' : ''}',
      style: mutedOf(context),
    ),
  ];

  List<Widget> _testPart() {
    final r = widget.desk.reports[_s.id];
    final muted = mutedOf(context);
    return [
      Row(
        children: [
          FilledButton(
            key: ValueKey('test-${_s.id}'),
            onPressed: _testing || !_s.enabled || widget.busy ? null : _test,
            child: const Text('Test and list tools'),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _s.enabled
                  ? 'It runs none of them.'
                  : 'This server is off. Switch it on to test it.',
              style: muted,
            ),
          ),
        ],
      ),
      if (_testing)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: SizedBox(height: 2, child: LinearProgressIndicator()),
        ),
      if (r != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: FoundLines([
            ...serverLines(_s, r),
            ..._news,
          ], key: ValueKey('result-${_s.id}')),
        ),
      if (_s.tools.isNotEmpty) ..._tools(),
    ];
  }

  List<Widget> _tools() {
    const most = 25;
    final all = _s.allowed.toList();
    final shown = _allTools ? all : all.take(most).toList();
    final hidden = _s.tools.length - all.length;
    final t = Theme.of(context);
    final muted = mutedOf(context);
    return [
      const SizedBox(height: 8),
      Text(
        'These are the server\'s own words. A mark is a hint, not proof.',
        style: muted,
      ),
      const SizedBox(height: 8),
      Column(
        key: ValueKey('tools-${_s.id}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final tool in shown)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tool.name,
                          style: t.textTheme.bodyMedium?.copyWith(
                            fontFamily: 'Consolas',
                            fontFamilyFallback: const ['monospace'],
                          ),
                        ),
                        if (tool.about.isNotEmpty)
                          Text(
                            tool.about,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    tool.readOnly ? 'Reads' : 'Changes things',
                    key: ValueKey('mark-${_s.id}-${tool.name}'),
                    style: tool.readOnly
                        ? muted
                        : muted.copyWith(color: t.colorScheme.primary),
                  ),
                ],
              ),
            ),
        ],
      ),
      if (all.length > shown.length)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: ValueKey('tools-all-${_s.id}'),
            onPressed: () => setState(() => _allTools = true),
            child: Text('Show all ${all.length}'),
          ),
        ),
      if (hidden > 0)
        Text(
          '$hidden ${hidden == 1 ? 'tool isn\'t marked as only reading, so '
                    'it is' : 'tools aren\'t marked as only reading, so they '
                    'are'} left out while access is read only.',
          key: ValueKey('tools-hidden-${_s.id}'),
          style: muted,
        ),
    ];
  }

  static String? _limitProblem(String text) {
    final n = int.tryParse(text.trim().replaceAll(',', ''));
    return n == null || n < 1 || n > ToolServer.perMinuteMax
        ? 'Type a whole number from 1 to 1,000.'
        : null;
  }

  List<Widget> _privacy() => [
    TwoParts(
      ChoicePart(
        buttonsKey: ValueKey('label-${_s.id}'),
        label: 'What it reads counts as',
        value: _s.label,
        all: const {
          DataLabel.public: 'Public',
          DataLabel.private: 'Private',
          DataLabel.secret: 'Secret',
        },
        onPick: (v) => _change(_now.copyWith(label: v)),
      ),
      _box(
        'per-minute',
        'Most calls in a minute',
        '${_s.perMinute}',
        help: '1 to 1,000',
        problem: _limitProblem,
        onSave: (t) => _change(
          _now.copyWith(perMinute: int.parse(t.trim().replaceAll(',', ''))),
        ),
      ),
    ),
    const SizedBox(height: 8),
    Text(
      _s.label == DataLabel.public
          ? 'Any model may read it.'
          : 'It never goes to a model connection that takes less private text, '
                'such as DeepSeek as it comes.',
      style: mutedOf(context),
    ),
  ];

  List<Widget> _users() {
    final users = widget.desk.usedBy(_s.id);
    return [
      Text(
        users.isEmpty ? 'Nothing that is open uses it.' : users.join('\n'),
        key: ValueKey('users-${_s.id}'),
      ),
      const SizedBox(height: 12),
      DeletePart(
        id: _s.id,
        name: _s.name,
        button: 'Delete server',
        text: [
          if (users.isNotEmpty)
            '${users.join(', ')} uses it, and shows it as missing until you '
                'pick another one.',
          if (users.isEmpty) 'Nothing that is open uses it.',
          if (widget.keys.stateOf(_s) != KeyState.none)
            'Its saved key is deleted too.',
        ].join(' '),
        busy: widget.busy,
        onDelete: _delete,
      ),
    ];
  }
}

/// What asking a server for its tools found, a line each.
List<(bool?, String)> serverLines(ToolServer s, ServerReport r) {
  if (!r.ok) return [(false, r.message!)];
  final n = r.tools.length;
  final u = s.uri;
  return [
    if (s.isBuiltIn) ...[
      (true, 'Web pages can be opened'),
      u == null
          ? (null, 'Search is off until you add your SearXNG')
          : (true, 'SearXNG answers, so search works'),
    ] else if (s.isProgram || u == null)
      (true, 'The program starts and answers')
    else ...[
      (true, '${u.hasPort ? '${u.host}:${u.port}' : u.host} answers'),
      (true, r.usedKey ? 'The key is accepted' : 'It works without a key'),
    ],
    if (n == 0)
      (null, 'It has no tools')
    else
      (true, '$n tool${n == 1 ? '' : 's'} found'),
    if (r.skipped > 0)
      (
        null,
        '${r.skipped} more can\'t be used here: too many, or with a name that '
            'is odd or taken twice',
      ),
  ];
}
