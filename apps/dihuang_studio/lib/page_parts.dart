import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

import 'key_store.dart';

/// Small text beside the main text.
TextStyle mutedOf(BuildContext context) => TextStyle(
  color: Theme.of(context).colorScheme.onSurfaceVariant,
  fontSize: 13,
);

/// The color for something good, bad or neither.
Color toneOf(BuildContext context, bool? good) {
  final s = Theme.of(context).colorScheme;
  return switch (good) {
    true => const Color(0xFF7FC48A),
    false => s.error,
    null => s.outline,
  };
}

/// The right side of a page with a list on its left.
class PartPane extends StatelessWidget {
  const PartPane({super.key, required this.parts, this.scrollKey});
  final List<Widget> parts;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: SingleChildScrollView(
        key: scrollKey,
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: parts,
        ),
      ),
    ),
  );
}

/// A part of the right side, under a line and a heading.
class PartSection extends StatelessWidget {
  const PartSection(this.title, this.parts, {super.key});
  final String title;
  final List<Widget> parts;

  @override
  Widget build(BuildContext context) => Padding(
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
}

/// Two parts side by side, or one under the other when it is narrow.
class TwoParts extends StatelessWidget {
  const TwoParts(this.a, this.b, {super.key});
  final Widget a, b;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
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
}

/// The name at the top of the right side, with its switch.
class PartHead extends StatelessWidget {
  const PartHead({
    super.key,
    required this.id,
    required this.name,
    required this.leavesPc,
    required this.on,
    required this.switchLabel,
    required this.onSwitch,
  });
  final String id, name, switchLabel;
  final bool leavesPc, on;
  final ValueChanged<bool> onSwitch;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  leavesPc ? Icons.public : Icons.computer,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  leavesPc ? 'Data leaves this PC' : 'Stays on this PC',
                  style: mutedOf(context),
                ),
              ],
            ),
          ],
        ),
      ),
      Text(on ? 'On' : 'Off'),
      const SizedBox(width: 8),
      Semantics(
        label: switchLabel,
        child: Switch(key: ValueKey('on-$id'), value: on, onChanged: onSwitch),
      ),
    ],
  );
}

/// One of the boxes in the list on the left.
class ListBox extends StatelessWidget {
  const ListBox({
    super.key,
    required this.boxKey,
    required this.stateKey,
    required this.name,
    required this.words,
    required this.good,
    required this.place,
    required this.picked,
    required this.onTap,
  });
  final Key boxKey, stateKey;
  final String name, words, place;
  final bool? good;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = mutedOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: picked ? t.colorScheme.secondaryContainer : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: t.colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          selected: picked,
          child: InkWell(
            key: boxKey,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(Icons.circle, size: 8, color: toneOf(context, good)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          words,
                          key: stateKey,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      ),
                      Text(place, style: muted),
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
}

/// A few answers beside each other, one of them picked.
class ChoicePart<T extends Object> extends StatelessWidget {
  const ChoicePart({
    super.key,
    required this.buttonsKey,
    required this.label,
    required this.value,
    required this.all,
    required this.onPick,
  });
  final Key buttonsKey;
  final String label;
  final T value;
  final Map<T, String> all;
  final void Function(T v) onPick;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      const SizedBox(height: 8),
      SegmentedButton<T>(
        key: buttonsKey,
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
}

/// What a test found, a line each.
class FoundLines extends StatelessWidget {
  const FoundLines(this.lines, {super.key});
  final List<(bool?, String)> lines;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (good, text) in lines)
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
                  color: toneOf(context, good),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(text)),
              ],
            ),
          ),
      ],
    ),
  );
}

/// A Delete button that asks once before it deletes.
class DeletePart extends StatefulWidget {
  const DeletePart({
    super.key,
    required this.id,
    required this.name,
    required this.button,
    required this.text,
    required this.busy,
    required this.onDelete,
  });
  final String id, name, button, text;
  final bool busy;
  final VoidCallback onDelete;

  @override
  State<DeletePart> createState() => _DeletePartState();
}

class _DeletePartState extends State<DeletePart> {
  bool _ask = false;

  @override
  Widget build(BuildContext context) => !_ask
      ? Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            key: ValueKey('delete-${widget.id}'),
            onPressed: widget.busy ? null : () => setState(() => _ask = true),
            child: Text(widget.button),
          ),
        )
      : Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Delete ${widget.name}?',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Text(widget.text, key: const ValueKey('delete-text')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton(
                      key: const ValueKey('delete-confirm'),
                      onPressed: widget.busy ? null : widget.onDelete,
                      child: const Text('Delete'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      key: const ValueKey('delete-cancel'),
                      onPressed: () => setState(() => _ask = false),
                      child: const Text('Keep it'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
}

/// The key of a connection or a server: whether there is one, and a box to
/// paste it in. The key itself is never shown again.
class KeyPart extends StatefulWidget {
  const KeyPart({
    super.key,
    required this.user,
    required this.keys,
    required this.problem,
    required this.without,
    this.hint = '',
    this.open = false,
    required this.busy,
    required this.onBusy,
    required this.latest,
    required this.onSaved,
    required this.onRemoved,
  });

  final KeyUser user;
  final KeyStore keys;

  /// Why the key can't be used now, or null.
  final String? problem;

  /// What to say when it has no key: in a few words, and what to do.
  final (String, String) without;

  /// What to know of this service's key; shown while none is kept.
  final String hint;

  /// Starts with the box open.
  final bool open;
  final bool busy;
  final ValueChanged<bool> onBusy;

  /// Saves what is typed elsewhere on the page and gives back [user] as it is
  /// then, so a key is kept for the address on the screen.
  final KeyUser Function() latest;
  final VoidCallback onSaved, onRemoved;

  @override
  State<KeyPart> createState() => _KeyPartState();
}

class _KeyPartState extends State<KeyPart> {
  late bool _typing = widget.open;
  String? _error;
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _close() {
    _typing = false;
    _error = null;
    _text.clear();
  }

  Future<void> _save() async {
    final user = widget.latest();
    widget.onBusy(true);
    setState(() => _error = null);
    final wrong = await widget.keys.save(user, _text.text);
    if (!mounted) return;
    widget.onBusy(false);
    setState(() {
      _error = wrong;
      if (wrong == null) _close();
    });
    if (wrong == null) widget.onSaved();
  }

  Future<void> _remove() async {
    widget.onBusy(true);
    final gone = await widget.keys.delete(widget.user);
    if (!mounted) return;
    widget.onBusy(false);
    if (!gone) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This PC\'s key store didn\'t delete the key. Try again.',
          ),
        ),
      );
      return;
    }
    widget.onRemoved();
  }

  /// The server's name for a person, such as `api.example.com`.
  String _short() {
    final u = widget.user.uri;
    if (u == null) return widget.user.name;
    return u.hasPort ? '${u.host}:${u.port}' : u.host;
  }

  /// An address without the port that goes without saying.
  static String _plain(String origin) {
    final u = Uri.parse(origin);
    return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = mutedOf(context);
    final c = widget.user;
    final state = widget.keys.stateOf(c);
    final missing = widget.problem;
    final ref = c.credentialRef;
    final fromStore = ref == null && c.keyStored;
    final (String words, String help, bool bad) = ref != null
        ? (
            missing == null ? 'From $ref' : '$ref is not set',
            missing ?? 'The environment variable holds the key.',
            missing != null,
          )
        : !c.keyStored
        ? (widget.without.$1, widget.without.$2, false)
        : switch (state) {
            KeyState.saved => (
              '•••••••••••• saved',
              'This PC\'s key store keeps it, for ${_short()} only. It is '
                  'never in this app\'s files, and this page never shows it '
                  'again.',
              false,
            ),
            KeyState.otherAddress => (
              'The address changed',
              'The saved key belongs to ${_plain(widget.keys.addressOf(c)!)} '
                  'and is never sent anywhere else. Paste the key for the new '
                  'address.',
              true,
            ),
            KeyState.unreadable => ('Can\'t be read', missing ?? '', true),
            KeyState.none => (
              'No key yet',
              'Paste it here once. This PC\'s key store keeps it, never this '
                  'app\'s files.',
              false,
            ),
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Key'),
        const SizedBox(height: 6),
        if (_typing)
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('key-text-${c.id}'),
                  controller: _text,
                  autofocus: true,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  enabled: !widget.busy,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: OutlineInputBorder(),
                    hintText: 'Paste the key',
                  ),
                  onSubmitted: (_) => _save(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: ValueKey('key-save-${c.id}'),
                onPressed: widget.busy ? null : _save,
                child: const Text('Save key'),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: ValueKey('key-cancel-${c.id}'),
                onPressed: widget.busy ? null : () => setState(_close),
                child: const Text('Cancel'),
              ),
            ],
          )
        else
          Row(
            children: [
              Expanded(child: Text(words, key: ValueKey('key-state-${c.id}'))),
              if (fromStore &&
                  (state == KeyState.saved || state == KeyState.unreadable))
                TextButton(
                  key: ValueKey('key-remove-${c.id}'),
                  onPressed: widget.busy ? null : _remove,
                  child: const Text('Remove'),
                ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: ValueKey('key-add-${c.id}'),
                onPressed: widget.busy
                    ? null
                    : () => setState(() => _typing = true),
                child: Text(switch (state) {
                  KeyState.saved when fromStore => 'Replace',
                  KeyState.otherAddress when fromStore => 'Add again',
                  _ => 'Add key',
                }),
              ),
            ],
          ),
        const SizedBox(height: 6),
        if ((_error ?? help).isNotEmpty)
          Text(
            _error ?? help,
            key: ValueKey('key-help-${c.id}'),
            style: _error != null || (bad && !_typing)
                ? muted.copyWith(color: scheme.error)
                : muted,
          ),
        if (widget.hint.isNotEmpty && state != KeyState.saved)
          Text(widget.hint, key: ValueKey('key-hint-${c.id}'), style: muted),
      ],
    );
  }
}

/// Null when [text] can be a name, else why not.
String? nameProblem(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'Type a name.';
  if (looksLikeKey(t)) {
    return 'This looks like a key. Paste it under Key, not here.';
  }
  return t.length > 80 ? 'Use at most 80 characters.' : null;
}

/// Null when [text] can name an environment variable, else why not.
String? variableProblem(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  if (looksLikeKey(t) || !Connection.keyNamePattern.hasMatch(t)) {
    return 'Type the name of an environment variable, such as MY_API_KEY, '
        'not the key itself.';
  }
  return null;
}
