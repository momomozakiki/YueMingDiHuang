import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

import 'key_store.dart';
import 'presets.dart';

/// Tests a connection; the app uses [testConnection], tests a fake.
typedef ConnectionTester = Future<ConnectionReport> Function(
  Connection c,
  ConnectionLimits limits,
);

/// The Connections page: every connection on the left, and all of the picked
/// one on the right. What is typed is saved as soon as its box is left; the
/// library lives in the studio's own folder, not in graphs, and a key only
/// in the system's key store.
class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({
    super.key,
    required this.library,
    required this.presets,
    required this.settings,
    required this.keys,
    required this.reports,
    required this.profiles,
    required this.tester,
    required this.keyProblem,
    required this.usedBy,
    this.first,
  });

  final ConnectionLibrary library;
  final List<Connection> presets;
  final SettingsStore settings;
  final KeyStore keys;

  /// The last test of each connection, by id; kept while the app is open.
  final Map<String, ConnectionReport> reports;
  final ConnectionTester tester;

  /// What each kind of server takes, by [Connection.engine].
  final Map<String, EngineProfile> profiles;

  /// Why a connection's key can't be used now, or null.
  final String? Function(Connection c) keyProblem;

  /// The names of what uses the connection with this id.
  final List<String> Function(String id) usedBy;

  /// The connection to show first; the first one in the list without it.
  final String? first;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage> {
  late String? _id = widget.first;
  final _testing = <String>{};

  /// The boxes on screen, so what was typed is saved before they go.
  final _boxes = <_BoxState>{};

  bool _addingOther = false;
  bool _typingKey = false;
  bool _savingKey = false;
  bool _askDelete = false;
  String? _keyError;
  final _keyText = TextEditingController();
  final _otherName = TextEditingController(text: 'Other service');
  final _otherAddress = TextEditingController();
  String? _otherError;

  ConnectionLibrary get _lib => widget.library;
  KeyStore get _keys => widget.keys;
  bool get _anyHost =>
      widget.settings.value('connections.local_any_host') == true;

  Connection? get _picked =>
      _lib.byId(_id ?? '') ?? (_lib.isEmpty ? null : _lib.all.first);

  @override
  void initState() {
    super.initState();
    _lib.addListener(_changed);
    _keys.addListener(_changed);
  }

  @override
  void dispose() {
    _lib.removeListener(_changed);
    _keys.removeListener(_changed);
    _keyText.dispose();
    _otherName.dispose();
    _otherAddress.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _saveBoxes() {
    for (final b in _boxes.toList()) {
      b.save();
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  // ---- picking and adding ---------------------------------------------------

  void _pick(String id) {
    if (_savingKey) return;
    _saveBoxes();
    setState(() {
      _id = id;
      _addingOther = false;
      _askDelete = false;
      _closeKey();
    });
  }

  void _closeKey() {
    _typingKey = false;
    _keyError = null;
    _keyText.clear();
  }

  String _freeName(String name, String id) =>
      _lib.all.any((c) => c.name == name)
      ? '$name ${id.substring(id.lastIndexOf('-') + 1)}'
      : name;

  void _add(Connection preset) {
    final c = preset.copyWith(
      modelSettings: widget.profiles[preset.engine]?.starts,
    );
    final problems = _lib.add(c, localAnyHost: true);
    if (problems.isNotEmpty) return _say(problems.first.message);
    _pick(c.id);
    // A service needs its key next, so its box is open already.
    if (c.usesStoredKey) setState(() => _typingKey = true);
  }

  void _addFrom(Connection preset) {
    final id = _lib.freeId(preset.id);
    _add(preset.copyWith(id: id, name: _freeName(preset.name, id)));
  }

  void _openOther() {
    if (_savingKey) return;
    _saveBoxes();
    setState(() {
      _addingOther = true;
      _otherName.text = 'Other service';
      _otherAddress.clear();
      _otherError = null;
      _closeKey();
    });
  }

  void _addOther() {
    final name = _otherName.text.trim();
    final id = _lib.freeId(name.isEmpty ? otherEngine : name);
    final (c, why) = otherService(
      id: id,
      name: _freeName(name, id),
      address: _otherAddress.text,
    );
    final wrong = _nameProblem(name) ?? why;
    if (wrong != null || c == null) {
      setState(() => _otherError = wrong);
      return;
    }
    _add(c);
  }

  // ---- changing -------------------------------------------------------------

  /// The picked connection as it is now; a box may save after another did.
  Connection _now(Connection c) => _lib.byId(c.id) ?? c;

  void _change(Connection next, {bool retest = false}) {
    if (_lib.byId(next.id) == null) return;
    if (retest) widget.reports.remove(next.id);
    final problems = _lib.change(next, localAnyHost: true);
    if (problems.isNotEmpty) _say(problems.first.message);
  }

  static String? _nameProblem(String text) {
    final t = text.trim();
    if (t.isEmpty) return 'Type a name.';
    if (looksLikeKey(t)) {
      return 'This looks like a key. Paste it under Key, not here.';
    }
    return t.length > 80 ? 'Use at most 80 characters.' : null;
  }

  String? _addressProblem(Connection c, String text) => c
      .copyWith(baseUrl: text.trim())
      .baseUrlProblem(localAnyHost: _anyHost)
      ?.$2;

  static String? _pathProblem(String text) => ModelListSpec.isPath(text.trim())
      ? null
      : 'It must look like /v1/models.';

  static String? _variableProblem(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    if (looksLikeKey(t) || !Connection.keyNamePattern.hasMatch(t)) {
      return 'Type the name of an environment variable, such as MY_API_KEY, '
          'not the key itself.';
    }
    return null;
  }

  Future<void> _test(Connection c) async {
    _saveBoxes();
    final now = _now(c);
    setState(() {
      _testing.add(now.id);
      widget.reports.remove(now.id);
    });
    final r = await widget.tester(now, ConnectionLimits.of(widget.settings));
    _testing.remove(now.id);
    // A test of an address or key that has changed since says nothing.
    final same = _lib.byId(now.id);
    if (same != null &&
        same.origin == now.origin &&
        same.credentialRef == now.credentialRef) {
      widget.reports[now.id] = r;
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveKey(Connection c) async {
    _saveBoxes();
    final now = _now(c);
    setState(() {
      _savingKey = true;
      _keyError = null;
    });
    final wrong = await _keys.save(now, _keyText.text);
    if (!mounted) return;
    setState(() {
      _savingKey = false;
      _keyError = wrong;
      if (wrong == null) _closeKey();
    });
    if (wrong != null) return;
    _change(
      _now(now).copyWith(keyStored: true, credentialRef: () => null),
      retest: true,
    );
  }

  Future<void> _removeKey(Connection c) async {
    setState(() => _savingKey = true);
    final gone = await _keys.delete(c.id);
    if (!mounted) return;
    setState(() => _savingKey = false);
    if (!gone) {
      return _say('This PC\'s key store didn\'t delete the key. Try again.');
    }
    // A service still needs one; a server on this PC may work without.
    _change(_now(c).copyWith(keyStored: c.hosted), retest: true);
  }

  Future<void> _delete(Connection c) async {
    // The key goes first, so none is left behind without a connection.
    if (_keys.stateOf(c) != KeyState.none || c.keyStored) {
      setState(() => _savingKey = true);
      final gone = await _keys.delete(c.id);
      if (!mounted) return;
      setState(() => _savingKey = false);
      if (!gone) {
        return _say(
          'This PC\'s key store didn\'t delete the key, so ${c.name} is kept. '
          'Try again.',
        );
      }
    }
    widget.reports.remove(c.id);
    _lib.remove(c.id);
    if (mounted) {
      setState(() {
        _id = null;
        _askDelete = false;
        _closeKey();
      });
    }
  }

  // ---- how a connection is --------------------------------------------------

  /// A few words on how [c] is, and whether they are good, bad or neither.
  (String, bool?) _state(Connection c) {
    if (!c.enabled) return ('Off', null);
    if (c.baseUrlProblem(localAnyHost: _anyHost) != null) {
      return ('Address not allowed', false);
    }
    if (widget.keyProblem(c) != null) {
      return c.usesStoredKey && _keys.stateOf(c) == KeyState.otherAddress
          ? ('Needs its key again', false)
          : ('Needs a key', null);
    }
    if (_testing.contains(c.id)) return ('Testing', null);
    final r = widget.reports[c.id];
    if (r == null) return ('Not tested', null);
    if (r.ok) {
      if (r.balance?.enough == false) return ('No balance left', false);
      return c.model.isEmpty ? ('Pick a model', null) : ('Ready', true);
    }
    return switch (r.code) {
      'key_refused' => ('Key refused', false),
      'no_balance' => ('No balance left', false),
      'not_running' ||
      'timed_out' ||
      'wrong_address' => (c.hosted ? 'Not answering' : 'Not running', false),
      _ => ('Test failed', false),
    };
  }

  static const _good = Color(0xFF7FC48A);

  Color _tone(bool? good) {
    final s = Theme.of(context).colorScheme;
    return switch (good) {
      true => _good,
      false => s.error,
      null => s.outline,
    };
  }

  // ---- the page -------------------------------------------------------------

  TextStyle get _muted => TextStyle(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    fontSize: 13,
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_savingKey,
    onPopInvokedWithResult: (left, _) {
      if (left) {
        _saveBoxes();
      } else {
        _say('Wait a moment: the key is being saved.');
      }
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('Connections')),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 272, child: _list()),
          const VerticalDivider(width: 1),
          Expanded(child: _right()),
        ],
      ),
    ),
  );

  Widget _list() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: MenuAnchor(
          menuChildren: [
            for (final p in widget.presets)
              MenuItemButton(
                key: ValueKey('add-${p.id}'),
                onPressed: () => _addFrom(p),
                child: Text(p.name),
              ),
            MenuItemButton(
              key: const ValueKey('add-other'),
              onPressed: _openOther,
              child: const Text('Other service (OpenAI style)'),
            ),
          ],
          builder: (context, menu, _) => FilledButton.icon(
            key: const ValueKey('connections-add'),
            onPressed: _savingKey
                ? null
                : () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add connection'),
          ),
        ),
      ),
      Expanded(
        child: ListView(
          key: const ValueKey('connections-list'),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          children: [for (final c in _lib.all) _box(c)],
        ),
      ),
    ],
  );

  Widget _box(Connection c) {
    final t = Theme.of(context);
    final (words, good) = _state(c);
    final on = !_addingOther && c.id == _picked?.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: on ? t.colorScheme.secondaryContainer : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: t.colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          selected: on,
          child: InkWell(
            key: ValueKey('connection-${c.id}'),
            onTap: () => _pick(c.id),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.name,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(Icons.circle, size: 8, color: _tone(good)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          words,
                          key: ValueKey('state-${c.id}'),
                          overflow: TextOverflow.ellipsis,
                          style: _muted,
                        ),
                      ),
                      Text(c.hosted ? 'Internet' : 'This PC', style: _muted),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _right() {
    if (_addingOther) return _otherForm();
    final c = _picked;
    if (c == null) {
      return Center(
        child: Padding(
          key: const ValueKey('connections-empty'),
          padding: const EdgeInsets.all(24),
          child: Text(
            'No connections yet. Press Add connection and pick one: '
            '${widget.presets.map((p) => p.name).join(', ')}, or another '
            'service.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return _pane([
      _head(c),
      _section('Connection', _connection(c)),
      if (widget.profiles[c.engine] case final p? when p.settings.isNotEmpty)
        _section('Model settings', _modelSettings(c, p)),
      _section('Test', _testPart(c)),
      _section('Privacy', _privacy(c)),
      _section('Used by', _users(c)),
      _advanced(c),
    ], key: ValueKey('connection-pane-${c.id}'));
  }

  Widget _pane(List<Widget> parts, {Key? key}) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: SingleChildScrollView(
        key: key,
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: parts,
        ),
      ),
    ),
  );

  Widget _section(String title, List<Widget> parts) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        const SizedBox(height: 12),
        ...parts,
      ],
    ),
  );

  /// Two parts side by side, or one under the other when it is narrow.
  Widget _two(Widget a, Widget b) => LayoutBuilder(
    builder: (context, box) => box.maxWidth < 520
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [a, const SizedBox(height: 16), b],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 20),
              Expanded(child: b),
            ],
          ),
  );

  Widget _field(
    Connection c,
    String key,
    String label,
    String value, {
    required String? Function(String text) problem,
    required void Function(String text) onSave,
    String? help,
    String? hint,
  }) => _Box(
    key: ValueKey('field-$key-${c.id}'),
    boxes: _boxes,
    name: key,
    label: label,
    value: value,
    problem: problem,
    onSave: onSave,
    help: help,
    hint: hint,
  );

  Widget _head(Connection c) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(c.name, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  c.hosted ? Icons.public : Icons.computer,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  c.hosted ? 'Data leaves this PC' : 'Stays on this PC',
                  style: _muted,
                ),
              ],
            ),
          ],
        ),
      ),
      Text(c.enabled ? 'On' : 'Off'),
      const SizedBox(width: 8),
      Semantics(
        label: 'Use this connection',
        child: Switch(
          key: ValueKey('on-${c.id}'),
          value: c.enabled,
          onChanged: (on) => _change(_now(c).copyWith(enabled: on)),
        ),
      ),
    ],
  );

  List<Widget> _connection(Connection c) => [
    _two(
      _field(
        c,
        'name',
        'Name',
        c.name,
        problem: _nameProblem,
        onSave: (t) => _change(_now(c).copyWith(name: t.trim())),
      ),
      _field(
        c,
        'address',
        'Address',
        c.baseUrl,
        help: c.hosted ? 'Starts with https://' : 'On this PC',
        hint: c.hosted ? 'https://api.example.com' : 'http://127.0.0.1:11434',
        problem: (t) => _addressProblem(c, t),
        onSave: (t) =>
            _change(_now(c).copyWith(baseUrl: t.trim()), retest: true),
      ),
    ),
    const SizedBox(height: 16),
    _key(c),
    const SizedBox(height: 16),
    _model(c),
  ];

  // ---- the key --------------------------------------------------------------

  Widget _key(Connection c) {
    final scheme = Theme.of(context).colorScheme;
    final state = _keys.stateOf(c);
    final missing = widget.keyProblem(c);
    final (String words, String help, bool bad) = switch (c) {
      Connection(credentialRef: final ref?) => (
        missing == null ? 'From $ref' : '$ref is not set',
        missing ?? 'The environment variable holds the key.',
        missing != null,
      ),
      Connection(keyStored: true) => switch (state) {
        KeyState.saved => (
          '•••••••••••• saved',
          'This PC\'s key store keeps it, for ${_short(c)} only. It is never '
              'in this app\'s files, and this page never shows it again.',
          false,
        ),
        KeyState.otherAddress => (
          'The address changed',
          'The saved key belongs to ${_plain(_keys.addressOf(c)!)} and is '
              'never sent anywhere else. Paste the key for the new address.',
          true,
        ),
        KeyState.unreadable => ('Can\'t be read', missing ?? '', true),
        KeyState.none => (
          'No key yet',
          'Paste it here once. This PC\'s key store keeps it, never this '
              'app\'s files.',
          false,
        ),
      },
      _ when c.hosted => (
        'No key',
        'Add one if the service asks for it.',
        false,
      ),
      _ => ('Not needed', 'Add one only if your server asks for it.', false),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Key'),
        const SizedBox(height: 6),
        if (_typingKey)
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('key-text-${c.id}'),
                  controller: _keyText,
                  autofocus: true,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  enabled: !_savingKey,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: OutlineInputBorder(),
                    hintText: 'Paste the key',
                  ),
                  onSubmitted: (_) => _saveKey(c),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: ValueKey('key-save-${c.id}'),
                onPressed: _savingKey ? null : () => _saveKey(c),
                child: const Text('Save key'),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: ValueKey('key-cancel-${c.id}'),
                onPressed: _savingKey ? null : () => setState(_closeKey),
                child: const Text('Cancel'),
              ),
            ],
          )
        else
          Row(
            children: [
              Expanded(child: Text(words, key: ValueKey('key-state-${c.id}'))),
              if (c.usesStoredKey &&
                  (state == KeyState.saved || state == KeyState.unreadable))
                TextButton(
                  key: ValueKey('key-remove-${c.id}'),
                  onPressed: _savingKey ? null : () => _removeKey(c),
                  child: const Text('Remove'),
                ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: ValueKey('key-add-${c.id}'),
                onPressed: _savingKey
                    ? null
                    : () => setState(() => _typingKey = true),
                child: Text(switch (state) {
                  KeyState.saved when c.usesStoredKey => 'Replace',
                  KeyState.otherAddress when c.usesStoredKey => 'Add again',
                  _ => 'Add key',
                }),
              ),
            ],
          ),
        const SizedBox(height: 6),
        Text(
          _keyError ?? help,
          key: ValueKey('key-help-${c.id}'),
          style: _keyError != null || (bad && !_typingKey)
              ? _muted.copyWith(color: scheme.error)
              : _muted,
        ),
      ],
    );
  }

  /// The server's name for a person, such as `api.example.com`.
  static String _short(Connection c) {
    final u = c.uri;
    if (u == null) return c.baseUrl;
    return u.hasPort ? '${u.host}:${u.port}' : u.host;
  }

  /// An address without the port that goes without saying.
  static String _plain(String origin) {
    final u = Uri.parse(origin);
    return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
  }

  // ---- the model ------------------------------------------------------------

  Widget _model(Connection c) {
    const shown = 24;
    final models = widget.reports[c.id]?.models.models ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(
          c,
          'model',
          'Model',
          c.model,
          help: models.isEmpty
              ? 'Press Test connection to list the models, or type one.'
              : 'Pick one below, or type one.',
          problem: (t) => looksLikeKey(t) && Connection.keyShape.hasMatch(t)
              ? 'This looks like a key. Paste it under Key, not here.'
              : null,
          onSave: (t) => _change(_now(c).copyWith(model: t.trim())),
        ),
        if (models.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final m in models.take(shown))
                ChoiceChip(
                  key: ValueKey('pick-${c.id}-$m'),
                  label: Text(m),
                  selected: m == c.model,
                  onSelected: (_) => _change(_now(c).copyWith(model: m)),
                ),
              if (models.length > shown)
                Text(
                  'and ${models.length - shown} more: type one above',
                  style: _muted,
                ),
            ],
          ),
        ],
      ],
    );
  }

  // ---- model settings -------------------------------------------------------

  List<Widget> _modelSettings(Connection c, EngineProfile p) {
    final more = [
      for (final s in p.settings)
        if (s.more) s,
    ];
    return [
      Text(
        'Sent with every message. A setting left empty isn\'t sent.',
        style: _muted,
      ),
      const SizedBox(height: 12),
      _pairs([
        for (final s in p.settings)
          if (!s.more) _setting(c, p, s),
      ]),
      if (more.isNotEmpty)
        ExpansionTile(
          key: ValueKey('more-${c.id}'),
          title: const Text('More model settings'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
          shape: const Border(),
          // Closed boxes still save what was typed in them.
          maintainState: true,
          children: [
            _pairs([for (final s in more) _setting(c, p, s)]),
          ],
        ),
      if (p.note.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(p.note, style: _muted),
      ],
    ];
  }

  /// Two on each line, or one when it is narrow.
  Widget _pairs(List<Widget> all) => Column(
    children: [
      for (var i = 0; i < all.length; i += 2)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 16),
          child: _two(
            all[i],
            i + 1 < all.length ? all[i + 1] : const SizedBox.shrink(),
          ),
        ),
    ],
  );

  void _setSetting(Connection c, String id, Object? value) {
    final now = _now(c);
    _change(
      now.copyWith(
        modelSettings: {
          for (final e in now.modelSettings.entries)
            if (e.key != id) e.key: e.value,
          id: ?value,
        },
      ),
    );
  }

  Widget _setting(Connection c, EngineProfile p, ModelSetting s) {
    final value = c.modelSettings[s.id];
    final off = p.noEffectOf(c, s.id);
    final help = [
      if (s.range.isNotEmpty) s.range,
      if (s.hint.isNotEmpty) s.hint,
    ].join('. ');
    if (s.kind != ModelSettingKind.choice) {
      return _Box(
        key: ValueKey('field-${s.id}-${c.id}'),
        boxes: _boxes,
        name: s.id,
        label: s.label,
        value: ModelSetting.write(value),
        lines: s.kind == ModelSettingKind.lines,
        problem: (t) => s.read(t).$2,
        // A value from a file edited by hand may be out of its range.
        wrong: s.problem(value),
        help: off ?? (help.isEmpty ? null : help),
        warns: off != null,
        onSave: (t) => _setSetting(c, s.id, s.read(t).$1),
      );
    }
    return DropdownButtonFormField<String>(
      key: ValueKey('set-${s.id}-${c.id}-$value'),
      initialValue: s.options.any((o) => o.value == value)
          ? value! as String
          : value == null
          ? ''
          : null,
      isExpanded: true,
      style: Theme.of(context).textTheme.bodyLarge,
      decoration: InputDecoration(
        labelText: s.label,
        errorText: s.problem(value),
        helperText: off ?? (s.hint.isEmpty ? null : s.hint),
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final o in s.options)
          DropdownMenuItem(
            value: o.value,
            child: Text(o.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) {
        if (v != null) _setSetting(c, s.id, v.isEmpty ? null : v);
      },
    );
  }

  // ---- the test -------------------------------------------------------------

  List<Widget> _testPart(Connection c) {
    final r = widget.reports[c.id];
    final busy = _testing.contains(c.id);
    return [
      Row(
        children: [
          FilledButton(
            key: ValueKey('test-${c.id}'),
            onPressed: busy || !c.enabled ? null : () => _test(c),
            child: const Text('Test connection'),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              c.enabled
                  ? 'Free. It never sends a prompt.'
                  : 'This connection is off. Switch it on to test it.',
              style: _muted,
            ),
          ),
        ],
      ),
      if (busy)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: SizedBox(height: 2, child: LinearProgressIndicator()),
        ),
      if (r != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(
            liveRegion: true,
            child: Column(
              key: ValueKey('result-${c.id}'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (good, text) in reportLines(c, r))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          switch (good) {
                            true => Icons.check_circle_outline,
                            false => Icons.error_outline,
                            null => Icons.info_outline,
                          },
                          size: 18,
                          color: _tone(good),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(text)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
    ];
  }

  // ---- privacy, use and the rest --------------------------------------------

  List<Widget> _privacy(Connection c) {
    Widget choice<T extends Object>(
      String key,
      String label,
      T value,
      Map<T, String> all,
      void Function(T v) onPick,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        const SizedBox(height: 8),
        SegmentedButton<T>(
          key: ValueKey('$key-${c.id}'),
          showSelectedIcon: false,
          segments: [
            for (final MapEntry(:key, :value) in all.entries)
              ButtonSegment(value: key, label: Text(value)),
          ],
          selected: {value},
          onSelectionChanged: (v) => onPick(v.first),
        ),
      ],
    );
    return [
      _two(
        choice('label', 'Most private data it may get', c.maxLabel, const {
          DataLabel.public: 'Public',
          DataLabel.private: 'Private',
          DataLabel.secret: 'Secret',
        }, (v) => _change(_now(c).copyWith(maxLabel: v))),
        choice('exceed', 'When a message is more private', c.onExceed, const {
          OnExceed.block: 'Stop it',
          OnExceed.redact: 'Leave that part out',
        }, (v) => _change(_now(c).copyWith(onExceed: v))),
      ),
    ];
  }

  List<Widget> _users(Connection c) {
    final users = widget.usedBy(c.id);
    final keyGoes = _keys.stateOf(c) != KeyState.none;
    return [
      Text(
        users.isEmpty ? 'Nothing that is open uses it.' : users.join('\n'),
        key: ValueKey('users-${c.id}'),
      ),
      const SizedBox(height: 12),
      if (!_askDelete)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            key: ValueKey('delete-${c.id}'),
            onPressed: _savingKey
                ? null
                : () => setState(() => _askDelete = true),
            child: const Text('Delete connection'),
          ),
        )
      else
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Delete ${c.name}?',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (users.isNotEmpty) '${users.join(', ')} uses it.',
                    'Graphs that use it keep its id and show it as missing '
                        'until you pick another connection.',
                    if (keyGoes) 'Its saved key is deleted too.',
                  ].join(' '),
                  key: const ValueKey('delete-text'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton(
                      key: const ValueKey('delete-confirm'),
                      onPressed: _savingKey ? null : () => _delete(c),
                      child: const Text('Delete'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      key: const ValueKey('delete-cancel'),
                      onPressed: () => setState(() => _askDelete = false),
                      child: const Text('Keep it'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _advanced(Connection c) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: ExpansionTile(
      key: ValueKey('advanced-${c.id}'),
      title: const Text('Advanced'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
      children: [
        _field(
          c,
          'env',
          'Key from an environment variable',
          c.credentialRef ?? '',
          help: 'Its name, not the key. Leave empty to use the saved key.',
          problem: _variableProblem,
          onSave: (t) => _change(
            _now(c).copyWith(
              credentialRef: () => t.trim().isEmpty ? null : t.trim(),
              // Without a variable, a service's key comes from the key store.
              keyStored: c.hosted || _keys.stateOf(_now(c)) != KeyState.none
                  ? true
                  : null,
            ),
            retest: true,
          ),
        ),
        if (c.engine == otherEngine) ...[
          const SizedBox(height: 16),
          _two(
            _field(
              c,
              'chat',
              'Chat address, after the main address',
              c.chatPath,
              problem: _pathProblem,
              onSave: (t) => _change(_now(c).copyWith(chatPath: t.trim())),
            ),
            _field(
              c,
              'models',
              'Model list address, after the main address',
              c.models.path,
              problem: _pathProblem,
              onSave: (t) => _change(
                _now(c).copyWith(
                  models: ModelListSpec(
                    path: t.trim(),
                    list: c.models.list,
                    id: c.models.id,
                  ),
                ),
                retest: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            key: ValueKey('thinking-back-${c.id}'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Send thinking back while it uses tools'),
            subtitle: const Text('Only if the service\'s guide says so.'),
            value: c.sendThinkingBack,
            onChanged: (on) => _change(_now(c).copyWith(sendThinkingBack: on)),
          ),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Text('Id in graph files: ${c.id}', style: _muted),
        ),
      ],
    ),
  );

  Widget _otherForm() => _pane([
    Text(
      'Add another service',
      style: Theme.of(context).textTheme.headlineSmall,
    ),
    const SizedBox(height: 4),
    Text(
      'Any service that takes chats in the OpenAI style. Its guide gives the '
      'address, often called the base URL.',
      style: _muted,
    ),
    const SizedBox(height: 20),
    _two(
      TextField(
        key: const ValueKey('other-name'),
        controller: _otherName,
        decoration: const InputDecoration(
          labelText: 'Name',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => _addOther(),
      ),
      TextField(
        key: const ValueKey('other-address'),
        controller: _otherAddress,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Address',
          hintText: 'https://api.example.com/v1',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => _addOther(),
      ),
    ),
    if (_otherError != null)
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          _otherError!,
          key: const ValueKey('other-problem'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    const SizedBox(height: 16),
    Row(
      children: [
        FilledButton(
          key: const ValueKey('other-add'),
          onPressed: _addOther,
          child: const Text('Add'),
        ),
        const SizedBox(width: 8),
        TextButton(
          key: const ValueKey('other-cancel'),
          onPressed: () => setState(() => _addingOther = false),
          child: const Text('Cancel'),
        ),
      ],
    ),
  ]);
}

/// What a test found, a line each: true is good, false is a problem, null
/// is something to know.
List<(bool?, String)> reportLines(Connection c, ConnectionReport r) {
  if (!r.ok) return [(false, r.message!)];
  final u = c.uri!;
  final models = r.models.models;
  final facts = r.models.facts[c.model];
  final b = r.balance;
  final can = [
    for (final a in r.abilities ?? const <String>[])
      ?const {
        'thinking': 'think',
        'tools': 'use tools',
        'vision': 'read pictures',
      }[a],
  ];
  return [
    (true, '${u.hasPort ? '${u.host}:${u.port}' : u.host} answers'),
    (true, r.usedKey ? 'The key is accepted' : 'No key needed'),
    if (models.isEmpty)
      (null, 'It has no models yet')
    else
      (true, '${models.length} model${models.length == 1 ? '' : 's'} found'),
    if (c.model.isNotEmpty && models.isNotEmpty && !models.contains(c.model))
      (false, '${c.model} is not in its list. Pick another model.'),
    if (b != null)
      (
        b.enough,
        'Account balance: ${b.amounts.entries.map(_money).join(' and ')}'
            '${b.enough ? '' : ', too low to send paid messages'}',
      ),
    if (r.balanceProblem != null)
      (null, 'The account balance couldn\'t be read'),
    if (facts?.context != null || facts?.longestReply != null)
      (
        null,
        '${c.model} ${[if (facts!.context != null) 'reads up to ${_count(facts.context!)} tokens', if (facts.longestReply != null) 'writes up to ${_count(facts.longestReply!)}'].join(' and ')}',
      ),
    if (facts != null && facts.thinking.isNotEmpty)
      (null, 'Thinking levels: ${facts.thinking.join(', ')}'),
    if (can.isNotEmpty) (null, '${c.model} can ${_and(can)}'),
  ];
}

String _money(MapEntry<String, String> m) =>
    m.key == 'USD' ? 'US\$${m.value}' : '${m.key} ${m.value}';

String _and(List<String> words) => words.length == 1
    ? words.single
    : '${words.take(words.length - 1).join(', ')} and ${words.last}';

/// 1048576 as 1,048,576.
String _count(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

/// A text box that saves when it is left or on Enter. A text with a problem
/// is shown with the problem and isn't saved.
class _Box extends StatefulWidget {
  const _Box({
    super.key,
    required this.boxes,
    required this.name,
    required this.label,
    required this.value,
    required this.problem,
    required this.onSave,
    this.help,
    this.hint,
    this.wrong,
    this.warns = false,
    this.lines = false,
  });

  final Set<_BoxState> boxes;
  final String name, label, value;
  final String? Function(String text) problem;
  final void Function(String text) onSave;
  final String? help, hint;

  /// What is wrong with [value] itself.
  final String? wrong;

  /// Shows [help] as a warning.
  final bool warns;

  /// Several lines, each kept exactly as it is typed.
  final bool lines;

  @override
  State<_Box> createState() => _BoxState();
}

class _BoxState extends State<_Box> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  String? _problem;

  @override
  void initState() {
    super.initState();
    widget.boxes.add(this);
    _focus.addListener(() {
      if (!_focus.hasFocus) save();
    });
  }

  @override
  void didUpdateWidget(_Box old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && _typed != widget.value) {
      _text.text = widget.value;
      _problem = null;
    }
  }

  @override
  void dispose() {
    widget.boxes.remove(this);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  String get _typed => widget.lines ? _text.text : _text.text.trim();

  void save() {
    final t = _text.text;
    if (_typed == widget.value) return;
    if (widget.problem(t) != null) return;
    widget.onSave(t);
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: ValueKey('field-${widget.name}'),
    controller: _text,
    focusNode: _focus,
    minLines: 1,
    maxLines: widget.lines ? 6 : 1,
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: widget.help,
      helperMaxLines: 2,
      hintText: widget.hint,
      helperStyle: widget.warns
          ? TextStyle(color: Theme.of(context).colorScheme.primary)
          : null,
      errorText: _problem ?? (_typed == widget.value ? widget.wrong : null),
      errorMaxLines: 3,
      border: const OutlineInputBorder(),
    ),
    onChanged: (t) {
      final p = _typed == widget.value ? null : widget.problem(t);
      if (p != _problem) setState(() => _problem = p);
    },
    onSubmitted: (_) => save(),
  );
}
