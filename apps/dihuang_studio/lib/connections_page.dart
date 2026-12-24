import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

import 'key_store.dart';
import 'page_parts.dart';
import 'presets.dart';
import 'saving_box.dart';
import 'server_pane.dart';
import 'usage_part.dart';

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
    required this.spend,
    required this.chatName,
    required this.onExport,
    this.clock = DateTime.now,
    required this.servers,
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
  final String? Function(KeyUser c) keyProblem;

  /// The names of what uses the connection with this id.
  final List<String> Function(String id) usedBy;

  /// The limits and what is counted against them.
  final SpendGuard spend;

  /// The name of a chat, or null for one that was deleted.
  final String? Function(String id) chatName;

  /// Saves the paid calls of a service as a file; gives back what to say.
  final Future<String?> Function(String service) onExport;
  final DateTime Function() clock;

  /// The MCP servers, below the connections.
  final ServerDesk servers;

  /// The connection to show first; the first one in the list without it.
  final String? first;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

enum _Adding { nothing, service, server }

class _ConnectionsPageState extends State<ConnectionsPage> {
  late String? _id = widget.first;
  final _testing = <String>{};

  /// The boxes on screen, so what was typed is saved before they go.
  final _boxes = <SavingBoxState>{};

  /// The picked MCP server, or null while a connection is picked.
  String? _serverId;

  /// What the form on the right adds: nothing, a service or an MCP server.
  _Adding _adding = _Adding.nothing;
  bool get _addingOther => _adding != _Adding.nothing;

  /// Counts the picks, so each starts with its key box and questions closed.
  int _visit = 0;

  /// True for a service that was just added: its key box is open already.
  bool _keyNext = false;
  bool _savingKey = false;
  final _otherName = TextEditingController(text: 'Other service');
  final _otherAddress = TextEditingController();
  String? _otherError;

  ConnectionLibrary get _lib => widget.library;
  ServerLibrary get _servers => widget.servers.library;
  KeyStore get _keys => widget.keys;
  bool get _anyHost =>
      widget.settings.value('connections.local_any_host') == true;

  ToolServer? get _pickedServer =>
      _servers.byId(_serverId ?? '') ??
      (_lib.isEmpty ? _servers.all.firstOrNull : null);

  Connection? get _picked => _pickedServer != null
      ? null
      : _lib.byId(_id ?? '') ?? _lib.all.firstOrNull;

  @override
  void initState() {
    super.initState();
    _lib.addListener(_changed);
    _servers.addListener(_changed);
    _keys.addListener(_changed);
    widget.spend.addListener(_changed);
  }

  @override
  void dispose() {
    _lib.removeListener(_changed);
    _servers.removeListener(_changed);
    _keys.removeListener(_changed);
    widget.spend.removeListener(_changed);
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

  void _pick(String id) => _show(id: id);

  void _show({String? id, String? server}) {
    if (_savingKey) return;
    _saveBoxes();
    setState(() {
      _id = id;
      _serverId = server;
      _adding = _Adding.nothing;
      _visit++;
      _keyNext = false;
    });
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
    if (c.usesStoredKey) setState(() => _keyNext = true);
  }

  void _addFrom(Connection preset) {
    final id = _lib.freeId(preset.id);
    _add(preset.copyWith(id: id, name: _freeName(preset.name, id)));
  }

  void _addServer(ToolServer s) {
    final problems = _servers.add(s);
    if (problems.isNotEmpty) return _say(problems.first.message);
    _show(server: s.id);
    if (s.key == KeyNeed.required) setState(() => _keyNext = true);
  }

  String _freeServerName(String name, String id) =>
      _servers.all.any((s) => s.name == name)
      ? '$name ${id.substring(id.lastIndexOf('-') + 1)}'
      : name;

  void _addServerFrom(ServerPreset p) {
    if (p.server.kind == ToolServer.otherKind) {
      return _openOther(_Adding.server);
    }
    final id = _servers.freeId(p.server.id);
    _addServer(
      p.server.copyWith(id: id, name: _freeServerName(p.server.name, id)),
    );
  }

  void _openOther(_Adding what) {
    if (_savingKey) return;
    _saveBoxes();
    setState(() {
      _adding = what;
      _otherName.text = what == _Adding.server
          ? 'Other MCP server'
          : 'Other service';
      _otherAddress.clear();
      _otherError = null;
    });
  }

  void _addOther() {
    final name = _otherName.text.trim();
    if (_adding == _Adding.server) {
      final wrong =
          nameProblem(name) ?? ToolServer.addressProblem(_otherAddress.text);
      if (wrong != null) return setState(() => _otherError = wrong);
      final id = _servers.freeId(name);
      _addServer(
        widget.servers.presets[ToolServer.otherKind]!.server.copyWith(
          id: id,
          name: _freeServerName(name, id),
          address: _otherAddress.text.trim(),
        ),
      );
      return;
    }
    final id = _lib.freeId(name.isEmpty ? otherEngine : name);
    final (c, why) = otherService(
      id: id,
      name: _freeName(name, id),
      address: _otherAddress.text,
    );
    final wrong = nameProblem(name) ?? why;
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

  String? _addressProblem(Connection c, String text) => c
      .copyWith(baseUrl: text.trim())
      .baseUrlProblem(localAnyHost: _anyHost)
      ?.$2;

  static String? _pathProblem(String text) => ModelListSpec.isPath(text.trim())
      ? null
      : 'It must look like /v1/models.';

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

  Future<void> _delete(Connection c) async {
    // The key goes first, so none is left behind without a connection.
    if (_keys.stateOf(c) != KeyState.none || c.keyStored) {
      setState(() => _savingKey = true);
      final gone = await _keys.delete(c);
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
        _visit++;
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
    if (SpendGuard.costs(c)) {
      final s = widget.spend.stateOf(c, widget.profiles[c.engine]);
      if (s.limit != null && s.counted >= s.limit!) {
        return ('Limit reached', false);
      }
    }
    final r = widget.reports[c.id];
    if (r == null) return ('Not tested', null);
    if (r.ok) {
      if (r.balance?.enough == false) return ('No balance left', false);
      return c.model.isEmpty ? ('Pick a model', null) : ('Ready', true);
    }
    return switch (r.code) {
      'key_refused' => ('Key refused', false),
      'no_balance' => ('No balance left', false),
      'not_running' || 'timed_out' || 'wrong_address' => (
        c.onInternet ? 'Not answering' : 'Not running',
        false,
      ),
      _ => ('Test failed', false),
    };
  }

  // ---- the page -------------------------------------------------------------

  TextStyle get _muted => mutedOf(context);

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
            _menuHead('Models'),
            for (final p in widget.presets)
              MenuItemButton(
                key: ValueKey('add-${p.id}'),
                onPressed: () => _addFrom(p),
                child: Text(p.name),
              ),
            MenuItemButton(
              key: const ValueKey('add-other'),
              onPressed: () => _openOther(_Adding.service),
              child: const Text('Other service (OpenAI style)'),
            ),
            _menuHead('MCP servers'),
            for (final p in widget.servers.presets.values)
              MenuItemButton(
                key: ValueKey('add-server-${p.server.kind}'),
                onPressed: () => _addServerFrom(p),
                child: Text(p.server.name),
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
          children: [
            if (!_servers.isEmpty) _listHead('Models'),
            for (final c in _lib.all) _box(c),
            if (!_servers.isEmpty) ...[
              _listHead('MCP servers'),
              for (final s in _servers.all) _serverBox(s),
            ],
          ],
        ),
      ),
    ],
  );

  Widget _menuHead(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
    child: Text(text, style: _muted),
  );

  Widget _listHead(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
    child: Semantics(header: true, child: Text(text, style: _muted)),
  );

  Widget _serverBox(ToolServer s) {
    final (words, good) = widget.servers.stateOf(
      s,
      _keys,
      widget.keyProblem(s),
    );
    return ListBox(
      boxKey: ValueKey('server-${s.id}'),
      stateKey: ValueKey('server-state-${s.id}'),
      name: s.name,
      words: words,
      good: good,
      place: s.hosted ? 'Internet' : 'This PC',
      picked: !_addingOther && s.id == _pickedServer?.id,
      onTap: () => _show(server: s.id),
    );
  }

  Widget _box(Connection c) {
    final (words, good) = _state(c);
    return ListBox(
      boxKey: ValueKey('connection-${c.id}'),
      stateKey: ValueKey('state-${c.id}'),
      name: c.name,
      words: words,
      good: good,
      place: c.onInternet ? 'Internet' : 'This PC',
      picked: !_addingOther && c.id == _picked?.id,
      onTap: () => _pick(c.id),
    );
  }

  Widget _right() {
    if (_addingOther) return _otherForm();
    if (_pickedServer case final s?) {
      return ServerPane(
        key: ValueKey('server-part-${s.id}-$_visit'),
        server: s,
        desk: widget.servers,
        keys: _keys,
        keyProblem: widget.keyProblem(s),
        limits: () => ConnectionLimits.of(widget.settings),
        boxes: _boxes,
        keyNext: _keyNext,
        busy: _savingKey,
        onBusy: (busy) => setState(() => _savingKey = busy),
        onReport: _changed,
        onGone: () => setState(() {
          _serverId = null;
          _visit++;
        }),
      );
    }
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
      _section('Usage and limit', [
        UsagePart(
          key: ValueKey('usage-${c.id}'),
          connection: c,
          profile: widget.profiles[c.engine],
          spend: widget.spend,
          boxes: _boxes,
          chatName: widget.chatName,
          clock: widget.clock,
          onPrices: (own) => _change(_now(c).copyWith(ownPrices: () => own)),
          onExport: (service) async {
            final said = await widget.onExport(service);
            if (said != null && mounted) _say(said);
          },
        ),
      ]),
      _section('Used by', _users(c)),
      _advanced(c),
    ], key: ValueKey('connection-pane-${c.id}'));
  }

  Widget _pane(List<Widget> parts, {Key? key}) =>
      PartPane(scrollKey: key, parts: parts);
  Widget _section(String title, List<Widget> parts) =>
      PartSection(title, parts);
  Widget _two(Widget a, Widget b) => TwoParts(a, b);

  Widget _field(
    Connection c,
    String key,
    String label,
    String value, {
    required String? Function(String text) problem,
    required void Function(String text) onSave,
    String? help,
    String? hint,
  }) => SavingBox(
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

  Widget _head(Connection c) => PartHead(
    id: c.id,
    name: c.name,
    leavesPc: c.onInternet,
    on: c.enabled,
    switchLabel: 'Use this connection',
    onSwitch: (on) => _change(_now(c).copyWith(enabled: on)),
  );

  List<Widget> _connection(Connection c) => [
    _two(
      _field(
        c,
        'name',
        'Name',
        c.name,
        problem: nameProblem,
        onSave: (t) => _change(_now(c).copyWith(name: t.trim())),
      ),
      _field(
        c,
        'address',
        'Address',
        c.baseUrl,
        help: c.hosted
            ? 'Starts with https://'
            : c.onInternet
            ? 'A service on the internet'
            : 'On this PC',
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

  Widget _key(Connection c) => KeyPart(
    key: ValueKey('key-part-${c.id}-$_visit'),
    user: c,
    keys: _keys,
    problem: widget.keyProblem(c),
    without: c.onInternet
        ? ('No key', 'Add one if the service asks for it.')
        : ('Not needed', 'Add one only if your server asks for it.'),
    open: _keyNext,
    busy: _savingKey,
    onBusy: (busy) => setState(() => _savingKey = busy),
    latest: () {
      _saveBoxes();
      return _now(c);
    },
    onSaved: () => _change(
      _now(c).copyWith(keyStored: true, credentialRef: () => null),
      retest: true,
    ),
    // A service still needs one; a server on this PC may work without.
    onRemoved: () =>
        _change(_now(c).copyWith(keyStored: c.hosted), retest: true),
  );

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
          problem: (t) => valueHoldsKey(t)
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
      return SavingBox(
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
          child: FoundLines(reportLines(c, r), key: ValueKey('result-${c.id}')),
        ),
    ];
  }

  // ---- privacy, use and the rest --------------------------------------------

  List<Widget> _privacy(Connection c) => [
    _two(
      ChoicePart(
        buttonsKey: ValueKey('label-${c.id}'),
        label: 'Most private data it may get',
        value: c.maxLabel,
        all: {
          DataLabel.public: 'Public',
          DataLabel.private: 'Private',
          // A local engine at a public address can't be given secret text.
          if (c.hosted || !c.onInternet) DataLabel.secret: 'Secret',
        },
        onPick: (v) => _change(_now(c).copyWith(maxLabel: v)),
      ),
      ChoicePart(
        buttonsKey: ValueKey('exceed-${c.id}'),
        label: 'When a message is more private',
        value: c.onExceed,
        all: const {
          OnExceed.block: 'Stop it',
          OnExceed.redact: 'Leave that part out',
        },
        onPick: (v) => _change(_now(c).copyWith(onExceed: v)),
      ),
    ),
  ];

  List<Widget> _users(Connection c) {
    final users = widget.usedBy(c.id);
    final keyGoes = _keys.stateOf(c) != KeyState.none;
    return [
      Text(
        users.isEmpty ? 'Nothing that is open uses it.' : users.join('\n'),
        key: ValueKey('users-${c.id}'),
      ),
      const SizedBox(height: 12),
      DeletePart(
        key: ValueKey('delete-part-${c.id}-$_visit'),
        id: c.id,
        name: c.name,
        button: 'Delete connection',
        text: [
          if (users.isNotEmpty) '${users.join(', ')} uses it.',
          'Graphs that use it keep its id and show it as missing until you '
              'pick another connection.',
          if (keyGoes) 'Its saved key is deleted too.',
          if (SpendGuard.costs(c)) 'The money already counted stays counted.',
        ].join(' '),
        busy: _savingKey,
        onDelete: () => _delete(c),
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
          problem: variableProblem,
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
      _adding == _Adding.server
          ? 'Add another MCP server'
          : 'Add another service',
      style: Theme.of(context).textTheme.headlineSmall,
    ),
    const SizedBox(height: 4),
    Text(
      _adding == _Adding.server
          ? 'Any server that gives tools over MCP. Its guide gives the whole '
                'address, which often ends in /mcp.'
          : 'Any service that takes chats in the OpenAI style. Its guide gives '
                'the address, often called the base URL.',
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
        decoration: InputDecoration(
          labelText: 'Address',
          hintText: _adding == _Adding.server
              ? 'https://example.com/mcp'
              : 'https://api.example.com/v1',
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
          onPressed: () => setState(() => _adding = _Adding.nothing),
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
