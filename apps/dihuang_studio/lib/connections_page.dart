import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

/// Lists a connection's models; the app uses `listModels`, tests a fake.
typedef ModelLister = Future<ModelListResult> Function(
  Connection c,
  ConnectionLimits limits,
);

Future<ModelListResult> defaultLister(Connection c, ConnectionLimits limits) =>
    listModels(c, limits: limits);

/// The connections page: add from a preset, test, pick a model, change and
/// delete. The library lives in the studio's own folder, not in graphs.
class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({
    super.key,
    required this.library,
    required this.presets,
    required this.settings,
    this.lister = defaultLister,
  });

  final ConnectionLibrary library;
  final List<Connection> presets;
  final SettingsStore settings;
  final ModelLister lister;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage> {
  final _results = <String, ModelListResult>{};
  final _testing = <String>{};

  ConnectionLibrary get _lib => widget.library;
  bool get _anyHost =>
      widget.settings.value('connections.local_any_host') == true;

  @override
  void initState() {
    super.initState();
    _lib.addListener(_changed);
  }

  @override
  void dispose() {
    _lib.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _addFrom(Connection preset) {
    final id = _lib.freeId(preset.id);
    final taken = _lib.all.where((c) => c.name == preset.name).isNotEmpty;
    final suffix = id == preset.id ? '' : id.substring(preset.id.length);
    final c = preset.copyWith(
      id: id,
      name: taken ? '${preset.name} ${suffix.replaceAll('-', '')}' : null,
    );
    final problems = _lib.add(c, localAnyHost: true);
    if (problems.isNotEmpty) _say(problems.first.message);
  }

  Future<void> test(Connection c) async {
    setState(() {
      _testing.add(c.id);
      _results.remove(c.id);
    });
    final r = await widget.lister(c, ConnectionLimits.of(widget.settings));
    if (!mounted) return;
    setState(() {
      _testing.remove(c.id);
      _results[c.id] = r;
    });
  }

  void _pickModel(Connection c, String model) {
    final problems = _lib.change(c.copyWith(model: model), localAnyHost: true);
    if (problems.isNotEmpty) _say(problems.first.message);
  }

  Future<void> _delete(Connection c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${c.name}?'),
        content: const Text(
          'Graphs that use it keep its id and show it as missing until you '
          'pick another connection.',
        ),
        actions: [
          TextButton(
            key: const ValueKey('delete-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) {
      _lib.remove(c.id);
      _results.remove(c.id);
    }
  }

  Future<void> _edit(Connection c) async {
    final changed = await showDialog<Connection>(
      context: context,
      builder: (context) => _EditDialog(
        connection: c,
        check: (next) => next.check(localAnyHost: _anyHost),
      ),
    );
    if (changed == null) return;
    final problems = _lib.change(changed, localAnyHost: _anyHost);
    if (problems.isNotEmpty) _say(problems.first.message);
    if (changed.baseUrl != c.baseUrl ||
        changed.credentialRef != c.credentialRef) {
      setState(() => _results.remove(c.id));
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final items = _lib.all;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connections'),
        actions: [
          PopupMenuButton<Connection>(
            key: const ValueKey('connections-add'),
            tooltip: 'Add a connection',
            onSelected: _addFrom,
            itemBuilder: (_) => [
              for (final p in widget.presets)
                PopupMenuItem(
                  key: ValueKey('add-${p.id}'),
                  value: p,
                  child: Text(p.name),
                ),
            ],
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(child: Text('Add')),
            ),
          ),
        ],
      ),
      body: items.isEmpty
          ? Center(
              child: Padding(
                key: const ValueKey('connections-empty'),
                padding: const EdgeInsets.all(24),
                child: Text(
                  'No connections yet. Press Add and pick one: '
                  '${widget.presets.map((p) => p.name).join(', ')}.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              key: const ValueKey('connections-list'),
              padding: const EdgeInsets.all(12),
              children: [for (final c in items) _card(context, c)],
            ),
    );
  }

  Widget _card(BuildContext context, Connection c) {
    final scheme = Theme.of(context).colorScheme;
    final r = _results[c.id];
    final busy = _testing.contains(c.id);
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    return Card(
      key: ValueKey('connection-${c.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    c.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  key: ValueKey('test-${c.id}'),
                  onPressed: busy ? null : () => test(c),
                  child: const Text('Test'),
                ),
                TextButton(
                  key: ValueKey('edit-${c.id}'),
                  onPressed: () => _edit(c),
                  child: const Text('Edit'),
                ),
                TextButton(
                  key: ValueKey('delete-${c.id}'),
                  onPressed: () => _delete(c),
                  child: const Text('Delete'),
                ),
              ],
            ),
            Text(
              '${c.hosted ? 'Internet service' : 'On this PC'} · ${c.baseUrl}'
              ' · id ${c.id}',
              style: muted,
            ),
            Text(
              c.model.isEmpty
                  ? 'No model picked yet: press Test, then pick one.'
                  : 'Model: ${c.model}',
              key: ValueKey('model-${c.id}'),
              style: muted,
            ),
            if (c.credentialRef != null)
              Text(
                'Key from the environment variable ${c.credentialRef}',
                style: muted,
              ),
            if (busy)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: SizedBox(height: 2, child: LinearProgressIndicator()),
              ),
            if (r != null) _result(context, c, r),
          ],
        ),
      ),
    );
  }

  Widget _result(BuildContext context, Connection c, ModelListResult r) {
    final scheme = Theme.of(context).colorScheme;
    if (!r.ok) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          r.message!,
          key: ValueKey('result-${c.id}'),
          style: TextStyle(color: scheme.error),
        ),
      );
    }
    const shown = 40;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            r.models.isEmpty
                ? 'It works, but it has no models yet.'
                : 'It works. ${r.models.length} model'
                      '${r.models.length == 1 ? '' : 's'}: pick one.',
            key: ValueKey('result-${c.id}'),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in r.models.take(shown))
                ChoiceChip(
                  key: ValueKey('pick-${c.id}-$m'),
                  label: Text(m),
                  selected: m == c.model,
                  onSelected: (_) => _pickModel(c, m),
                ),
              if (r.models.length > shown)
                Text('and ${r.models.length - shown} more (type one in Edit)'),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditDialog extends StatefulWidget {
  const _EditDialog({required this.connection, required this.check});

  final Connection connection;
  final List<GraphProblem> Function(Connection next) check;

  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final c = widget.connection;
  late final _name = TextEditingController(text: c.name);
  late final _address = TextEditingController(text: c.baseUrl);
  late final _key = TextEditingController(text: c.credentialRef ?? '');
  late final _model = TextEditingController(text: c.model);
  late DataLabel _label = c.maxLabel;
  String? _problem;

  @override
  void dispose() {
    for (final t in [_name, _address, _key, _model]) {
      t.dispose();
    }
    super.dispose();
  }

  void _save() {
    final key = _key.text.trim();
    final next = c.copyWith(
      name: _name.text.trim(),
      baseUrl: _address.text.trim(),
      credentialRef: () => key.isEmpty ? null : key,
      model: _model.text.trim(),
      maxLabel: _label,
    );
    final problems = widget.check(next);
    if (problems.isNotEmpty) {
      setState(() => _problem = problems.first.message);
      return;
    }
    Navigator.pop(context, next);
  }

  @override
  Widget build(BuildContext context) {
    Widget field(
      String key,
      String label,
      TextEditingController t, {
      String? help,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        key: ValueKey(key),
        controller: t,
        decoration: InputDecoration(labelText: label, helperText: help),
        onSubmitted: (_) => _save(),
      ),
    );
    return AlertDialog(
      title: Text('Edit ${c.name}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              field('field-name', 'Name', _name),
              field(
                'field-address',
                'Address',
                _address,
                help: c.hosted
                    ? 'Must start with https://'
                    : 'On this PC, such as http://127.0.0.1:11434',
              ),
              field(
                'field-key',
                'Key name',
                _key,
                help:
                    'The name of the environment variable that holds the '
                    'key, not the key itself',
              ),
              field('field-model', 'Model', _model),
              const Text('Most private data it may get'),
              const SizedBox(height: 6),
              SegmentedButton<DataLabel>(
                key: const ValueKey('field-label'),
                segments: [
                  for (final l in DataLabel.values)
                    ButtonSegment(value: l, label: Text(l.name)),
                ],
                selected: {_label},
                onSelectionChanged: (v) => setState(() => _label = v.first),
              ),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _problem!,
                    key: const ValueKey('edit-problem'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('edit-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('edit-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
