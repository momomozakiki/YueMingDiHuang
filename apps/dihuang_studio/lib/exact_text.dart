import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// Text that would be sent, exactly. A long one shows its start, its end and
/// its length, so that nothing at the end goes unseen; a button shows it all.
/// There is no box to scroll in: what isn't on show is always said.
class ExactText extends StatefulWidget {
  const ExactText(this.text, {super.key, required this.name});

  /// Already without anything unseen.
  final String text;

  /// The key of the text, and the start of the keys of the other parts.
  final String name;

  /// The most characters and lines shown whole, and in each part of a longer
  /// one: few enough to be in view at once in a small window, also in Chinese,
  /// where each letter is twice as wide.
  static const most = 320, linesMost = 9;
  static const partMost = 120, partLinesMost = 4;

  @override
  State<ExactText> createState() => _ExactTextState();
}

class _ExactTextState extends State<ExactText> {
  bool _whole = false;

  @override
  Widget build(BuildContext context) {
    final runes = widget.text.runes.toList();
    final long =
        runes.length > ExactText.most ||
        const LineSplitter().convert(widget.text).length > ExactText.linesMost;
    if (!long) return _box(widget.text, widget.name);
    final start = _start(runes);
    final end = _start(runes.reversed.toList()).reversed.toList();
    final hidden = runes.length - start.length - end.length;
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${runes.length} characters in all'
          '${_whole ? '' : ', of which $hidden are not shown'}.',
          key: ValueKey('${widget.name}-length'),
          style: small,
        ),
        if (_whole)
          _box(widget.text, widget.name)
        else ...[
          _box(String.fromCharCodes(start), widget.name),
          Text('$hidden characters left out. It ends with:', style: small),
          _box(String.fromCharCodes(end), '${widget.name}-end'),
        ],
        // Under the text, so that it takes no room from the end of it.
        TextButton(
          key: ValueKey('${widget.name}-whole'),
          onPressed: () => setState(() => _whole = !_whole),
          child: Text(_whole ? 'Show less' : 'Show all of it'),
        ),
      ],
    );
  }

  /// The first few characters and lines of [runes].
  static List<int> _start(List<int> runes) {
    var lines = 1, i = 0;
    for (; i < runes.length && i < ExactText.partMost; i++) {
      if (runes[i] == 0x0a && ++lines > ExactText.partLinesMost) break;
    }
    return runes.sublist(0, i);
  }

  Widget _box(String text, String key) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(6),
    ),
    child: SelectableText(
      text,
      key: ValueKey(key),
      style: const TextStyle(
        fontFamily: 'Consolas',
        fontFamilyFallback: ['monospace'],
        fontSize: 13,
      ),
    ),
  );
}
