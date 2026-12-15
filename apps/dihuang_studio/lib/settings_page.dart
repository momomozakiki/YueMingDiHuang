import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

/// "canvas.grid_spacing" → "Grid spacing".
String settingLabel(String key) {
  final last = key.split('.').last.replaceAll('_', ' ');
  return last.isEmpty ? key : last[0].toUpperCase() + last.substring(1);
}

/// "canvas.grid_spacing" → "Canvas".
String settingSection(String key) {
  final first = key.split('.').first;
  if (first == 'mcp') return 'MCP';
  return first.isEmpty ? key : first[0].toUpperCase() + first.substring(1);
}

String _show(Object? v) => switch (v) {
  true => 'on',
  false => 'off',
  double d when d == d.roundToDouble() => d.toInt().toString(),
  _ => '$v',
};

String _who(Author a) => switch (a.kind) {
  AuthorKind.owner => 'you',
  AuthorKind.system => 'the app',
  AuthorKind.builder => 'builder ${a.name}',
  AuthorKind.mcp => 'MCP ${a.name}',
};

String _when(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// Every setting with its value, default, group and a reset button; open
/// proposals from agents to approve or reject; and the change log.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store});

  final SettingsStore store;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  SettingsStore get _s => widget.store;

  /// Why the last typed value was refused, by setting.
  final Map<String, String> _errors = {};

  @override
  void initState() {
    super.initState();
    _s.addListener(_changed);
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _set(SettingDef d, Object value) {
    final r = _s.change(d.key, value, author: Author.owner);
    setState(() {
      if (r.done) {
        _errors.remove(d.key);
      } else {
        _errors[d.key] = r.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final sections = <String, List<SettingDef>>{};
    for (final d in _s.defs) {
      sections.putIfAbsent(settingSection(d.key), () => []).add(d);
    }
    final proposals = _s.proposals;
    final log = _s.log.reversed.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        key: const ValueKey('settings-list'),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (proposals.isNotEmpty) ...[
            _heading('Waiting for you'),
            for (final p in proposals) _proposal(p),
          ],
          for (final e in sections.entries) ...[
            _heading(e.key),
            for (final d in e.value) _row(d),
          ],
          _heading('Change log'),
          if (log.isEmpty)
            const ListTile(title: Text('No changes yet.'))
          else
            for (final c in log)
              ListTile(
                key: ValueKey('log-${c.sequence}'),
                dense: true,
                title: Text('${settingLabel(c.key)}: ${_logText(c)}'),
                subtitle: Text('${_when(c.at)} by ${_who(c.author)}'),
              ),
        ],
      ),
    );
  }

  String _logText(SettingChange c) => switch (c.kind) {
    SettingChangeKind.change => '${_show(c.from)} to ${_show(c.to)}',
    SettingChangeKind.reset => 'reset to ${_show(c.to)}',
    SettingChangeKind.propose => 'asked for ${_show(c.to)}',
    SettingChangeKind.approve => 'approved ${_show(c.to)}',
    SettingChangeKind.reject => 'rejected ${_show(c.to)}',
  };

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget _proposal(SettingProposal p) => ListTile(
    key: ValueKey('proposal-${p.id}'),
    title: Text(
      '${_who(p.author)} asks to set ${settingLabel(p.key)} to '
      '${_show(p.value)} (now ${_show(_s.value(p.key))})',
    ),
    subtitle: p.reason.isEmpty ? null : Text(p.reason),
    trailing: Wrap(
      spacing: 8,
      children: [
        TextButton(
          key: ValueKey('reject-${p.id}'),
          onPressed: () => _s.reject(p.id, author: Author.owner),
          child: const Text('Reject'),
        ),
        FilledButton(
          key: ValueKey('approve-${p.id}'),
          onPressed: () => _s.approve(p.id, author: Author.owner),
          child: const Text('Approve'),
        ),
      ],
    ),
  );

  Widget _row(SettingDef d) {
    final changed = !_s.isDefault(d.key);
    final safety = d.group == SettingGroup.safety;
    final limits = d.kind == SettingValueKind.number
        ? ', ${_show(d.min)} to ${_show(d.max)}'
        : '';
    return ListTile(
      key: ValueKey('setting-${d.key}'),
      title: Row(
        children: [
          Flexible(child: Text(settingLabel(d.key))),
          const SizedBox(width: 8),
          _badge(safety ? 'Safety' : 'Ordinary', safety),
          if (changed) ...[const SizedBox(width: 6), _badge('Changed', false)],
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (d.description.isNotEmpty) Text(d.description),
          Text(
            'Default ${_show(d.defaultValue)}$limits · ${d.key}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_errors[d.key] != null)
            Text(
              _errors[d.key]!,
              key: ValueKey('error-${d.key}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _control(d),
          const SizedBox(width: 8),
          TextButton(
            key: ValueKey('reset-${d.key}'),
            onPressed: changed
                ? () {
                    _s.reset(d.key, author: Author.owner);
                    _errors.remove(d.key);
                  }
                : null,
            child: const Text('Reset'),
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, bool strong) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(4),
      color: strong
          ? Theme.of(context).colorScheme.errorContainer
          : Theme.of(context).colorScheme.surfaceContainerHighest,
    ),
    child: Text(text, style: Theme.of(context).textTheme.labelSmall),
  );

  Widget _control(SettingDef d) {
    final v = _s.value(d.key);
    switch (d.kind) {
      case SettingValueKind.toggle:
        return Switch(
          key: ValueKey('value-${d.key}'),
          value: v as bool,
          onChanged: (on) => _set(d, on),
        );
      case SettingValueKind.choice:
        return DropdownButton<String>(
          key: ValueKey('value-${d.key}'),
          value: v as String,
          items: [
            for (final c in d.choices)
              DropdownMenuItem(value: c, child: Text(c.replaceAll('_', ' '))),
          ],
          onChanged: (c) {
            if (c != null) _set(d, c);
          },
        );
      case SettingValueKind.number:
        return SizedBox(
          width: 96,
          child: _NumberField(
            key: ValueKey('value-${d.key}'),
            value: v as num,
            onSubmit: (text) {
              final n = num.tryParse(text.trim());
              if (n == null) {
                setState(() => _errors[d.key] = 'Type a number.');
                return;
              }
              _set(d, d.integer && n == n.roundToDouble() ? n.toInt() : n);
            },
          ),
        );
    }
  }
}

/// A number box that sends its text on Enter or when it loses focus, and
/// shows the stored value again when that changes.
class _NumberField extends StatefulWidget {
  const _NumberField({super.key, required this.value, required this.onSubmit});

  final num value;
  final void Function(String text) onSubmit;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final _text = TextEditingController(text: _show(widget.value));
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _text.text != _show(widget.value)) {
        widget.onSubmit(_text.text);
      }
    });
  }

  @override
  void didUpdateWidget(_NumberField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _text.text = _show(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    textAlign: TextAlign.end,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: const InputDecoration(isDense: true),
    onSubmitted: widget.onSubmit,
  );
}
