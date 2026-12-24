import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a model's reply the way it was meant: paragraphs, headings, lists,
/// tables, quotes and code, written in Markdown. Anything else is shown as
/// it is. A link shows its address and is never opened, and no picture is
/// fetched, so a reply can't make this PC call anything.
class ChatText extends StatefulWidget {
  const ChatText(this.text, {super.key});
  final String text;

  @override
  State<ChatText> createState() => _ChatTextState();
}

class _ChatTextState extends State<ChatText> {
  late List<ChatBlock> _blocks = chatBlocks(widget.text);

  @override
  void didUpdateWidget(ChatText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _blocks = chatBlocks(widget.text);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, b) in _blocks.indexed)
        Padding(
          padding: EdgeInsets.only(
            top: i == 0
                ? 0
                : b.kind == ChatBlockKind.item &&
                      _blocks[i - 1].kind == ChatBlockKind.item
                ? 4
                : 10,
          ),
          child: _show(context, b),
        ),
    ],
  );

  Widget _show(BuildContext context, ChatBlock b) {
    final t = Theme.of(context);
    final body = t.textTheme.bodyLarge!.copyWith(fontSize: 15, height: 1.5);
    Widget text(String s, [TextStyle? style]) =>
        Text.rich(TextSpan(children: chatSpans(s, t)), style: style ?? body);
    switch (b.kind) {
      case ChatBlockKind.paragraph:
        return text(b.text);
      case ChatBlockKind.heading:
        return Semantics(
          header: true,
          child: text(
            b.text,
            body.copyWith(
              fontSize: switch (b.level) {
                1 => 20,
                2 => 18,
                _ => 16,
              },
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      case ChatBlockKind.item:
        return Padding(
          padding: EdgeInsets.only(left: 20.0 * b.level),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 20),
                child: Text('${b.mark} ', style: body),
              ),
              Expanded(child: text(b.text)),
            ],
          ),
        );
      case ChatBlockKind.quote:
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: t.colorScheme.outline, width: 3),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: text(
              b.text,
              body.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
        );
      case ChatBlockKind.line:
        return const Divider(height: 1);
      case ChatBlockKind.code:
        return _Code(b.text, b.mark);
      case ChatBlockKind.table:
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const _CellWidth(),
            border: TableBorder.all(color: t.colorScheme.outlineVariant),
            children: [
              for (final (i, row) in b.rows.indexed)
                TableRow(
                  decoration: i == 0
                      ? BoxDecoration(color: t.colorScheme.surfaceContainerHigh)
                      : null,
                  children: [
                    for (final cell in row)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: text(
                          cell,
                          i == 0
                              ? body.copyWith(fontWeight: FontWeight.w600)
                              : null,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
    }
  }
}

/// As wide as the cell's text, up to a width that is still easy to read.
class _CellWidth extends IntrinsicColumnWidth {
  const _CellWidth();

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      super.maxIntrinsicWidth(cells, containerWidth).clamp(0, 320);
}

/// Code on its own, with a button that copies it.
class _Code extends StatelessWidget {
  const _Code(this.code, this.language);
  final String code, language;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerLowest,
        border: Border.all(color: t.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.bodySmall?.copyWith(
                      color: t.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                CopyButton(code, what: 'code'),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Text(
              code,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontFamilyFallback: ['monospace'],
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Copies [text], and shows a tick for a moment.
class CopyButton extends StatefulWidget {
  const CopyButton(this.text, {super.key, required this.what});
  final String text;

  /// What is copied, for the tooltip: "Copy code".
  final String what;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  bool _done = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onExit: (_) {
      if (_done) setState(() => _done = false);
    },
    child: IconButton(
      tooltip: _done ? 'Copied' : 'Copy ${widget.what}',
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      iconSize: 16,
      onPressed: () {
        Clipboard.setData(ClipboardData(text: widget.text));
        setState(() => _done = true);
      },
      icon: Icon(_done ? Icons.check : Icons.content_copy),
    ),
  );
}

// ---- reading the text ---------------------------------------------------------

enum ChatBlockKind { paragraph, heading, item, quote, line, code, table }

/// One piece of a reply. [mark] is a list item's bullet or number, or the
/// language of code; [level] a heading's size or a list item's depth.
class ChatBlock {
  const ChatBlock(
    this.kind,
    this.text, {
    this.mark = '',
    this.level = 0,
    this.rows = const [],
  });
  final ChatBlockKind kind;
  final String text, mark;
  final int level;

  /// A table's rows, the heading first, all with the same number of cells.
  final List<List<String>> rows;

  @override
  String toString() =>
      '${kind.name}${level > 0 ? level : ''}($mark|${rows.isEmpty ? text : rows})';
}

final _fence = RegExp(r'^ {0,8}(`{3,}|~{3,})\s*([^`]*)$');
final _heading = RegExp(r'^ {0,3}(#{1,6})\s+(.*?)\s*#*\s*$');
final _item = RegExp(r'^(\s*)([-*+•]|\d{1,9}[.)])\s+(.*)$');
final _rule = RegExp(r'^ {0,3}([-*_])(\s*\1){2,}\s*$');
final _quote = RegExp(r'^ {0,3}>\s?(.*)$');
final _tableLine = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');

/// Cuts a reply into blocks. Every character that isn't a mark of its own
/// ends up in one, so nothing a model wrote is lost. Code whose end hasn't
/// arrived yet is code up to the last line.
List<ChatBlock> chatBlocks(String text) {
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final out = <ChatBlock>[];
  final open = <String>[];
  void close() {
    if (open.isEmpty) return;
    out.add(ChatBlock(ChatBlockKind.paragraph, open.join('\n').trim()));
    open.clear();
  }

  // The spaces each open list level starts with.
  final depths = <int>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trim().isEmpty) {
      close();
      continue;
    }
    final fence = _fence.firstMatch(line);
    if (fence != null) {
      close();
      final mark = fence[1]!;
      final end = RegExp('^ {0,8}${mark[0]}{${mark.length},}\\s*\$');
      final indent = line.length - line.trimLeft().length;
      final code = <String>[];
      while (++i < lines.length && !end.hasMatch(lines[i])) {
        final l = lines[i];
        final spaces = l.length - l.trimLeft().length;
        code.add(l.substring(spaces < indent ? spaces : indent));
      }
      out.add(
        ChatBlock(
          ChatBlockKind.code,
          code.join('\n'),
          mark: fence[2]!.trim().split(RegExp(r'\s')).first,
        ),
      );
      continue;
    }
    if (_rule.hasMatch(line)) {
      close();
      depths.clear();
      out.add(const ChatBlock(ChatBlockKind.line, ''));
      continue;
    }
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      close();
      depths.clear();
      out.add(
        ChatBlock(
          ChatBlockKind.heading,
          heading[2]!,
          level: heading[1]!.length,
        ),
      );
      continue;
    }
    final item = _item.firstMatch(line);
    if (item != null) {
      close();
      final spaces = item[1]!.replaceAll('\t', '    ').length;
      final inList =
          out.isNotEmpty &&
          (out.last.kind == ChatBlockKind.item ||
              out.last.kind == ChatBlockKind.code);
      if (!inList) depths.clear();
      while (depths.isNotEmpty && depths.last > spaces) {
        depths.removeLast();
      }
      if (depths.isEmpty || spaces >= depths.last + 2) depths.add(spaces);
      final mark = item[2]!;
      out.add(
        ChatBlock(
          ChatBlockKind.item,
          item[3]!,
          mark: '-*+•'.contains(mark) ? '•' : mark,
          level: depths.length - 1,
        ),
      );
      continue;
    }
    final quote = _quote.firstMatch(line);
    if (quote != null) {
      close();
      final said = [quote[1]!];
      while (i + 1 < lines.length) {
        final next = _quote.firstMatch(lines[i + 1]);
        if (next == null) break;
        said.add(next[1]!);
        i++;
      }
      out.add(ChatBlock(ChatBlockKind.quote, said.join('\n').trim()));
      continue;
    }
    if (line.contains('|') &&
        i + 1 < lines.length &&
        lines[i + 1].contains('-') &&
        _tableLine.hasMatch(lines[i + 1])) {
      final head = _cells(line);
      if (_cells(lines[i + 1]).length == head.length) {
        close();
        final rows = [head];
        i++;
        while (i + 1 < lines.length &&
            lines[i + 1].trim().isNotEmpty &&
            lines[i + 1].contains('|')) {
          final row = _cells(lines[++i]);
          // Cells past the heading join the last one, so none is lost.
          if (row.length > head.length) {
            final rest = row.sublist(head.length - 1).join(' | ');
            row
              ..removeRange(head.length - 1, row.length)
              ..add(rest);
          }
          rows.add([...row, for (var n = row.length; n < head.length; n++) '']);
        }
        out.add(ChatBlock(ChatBlockKind.table, '', rows: rows));
        continue;
      }
    }
    // A line that goes on with the list item above it.
    if (open.isEmpty &&
        out.isNotEmpty &&
        out.last.kind == ChatBlockKind.item &&
        i > 0 &&
        lines[i - 1].trim().isNotEmpty) {
      final last = out.removeLast();
      out.add(
        ChatBlock(
          last.kind,
          '${last.text}\n${line.trim()}',
          mark: last.mark,
          level: last.level,
        ),
      );
      continue;
    }
    open.add(line.trimRight());
  }
  close();
  return out;
}

/// A table line's cells; `\|` is a bar inside one.
List<String> _cells(String line) {
  var t = line.trim();
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|') && !t.endsWith(r'\|')) t = t.substring(0, t.length - 1);
  return [
    for (final c in t.split(RegExp(r'(?<!\\)\|')))
      c.trim().replaceAll(r'\|', '|'),
  ];
}

/// A piece of a line: its text, and how it is shown.
typedef ChatRun = ({
  String text,
  bool code,
  bool bold,
  bool italic,
  bool struck,
});

/// Reads bold, italic, struck and code in [text]. A mark without its other
/// half is plain text.
List<ChatRun> chatRuns(
  String text, {
  bool bold = false,
  bool italic = false,
  bool struck = false,
}) {
  final out = <ChatRun>[];
  final plain = StringBuffer();
  void add(String t, {bool code = false}) {
    if (t.isEmpty) return;
    out.add((text: t, code: code, bold: bold, italic: italic, struck: struck));
  }

  void flush() {
    add(plain.toString());
    plain.clear();
  }

  bool word(int i) =>
      i >= 0 && i < text.length && RegExp(r'[A-Za-z0-9]').hasMatch(text[i]);
  bool space(int i) => i < 0 || i >= text.length || text[i].trim().isEmpty;

  // Marks known to have no other half further on, so a long line full of
  // them is still read once.
  final none = <String>{};
  int find(String mark, int from) {
    if (none.contains(mark)) return -1;
    final at = text.indexOf(mark, from);
    if (at < 0) none.add(mark);
    return at;
  }

  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (ch == r'\' &&
        i + 1 < text.length &&
        r'\`*_{}[]()#+-.!|~>'.contains(text[i + 1])) {
      plain.write(text[i + 1]);
      i += 2;
      continue;
    }
    if (ch == '`') {
      var n = 1;
      while (i + n < text.length && text[i + n] == '`') {
        n++;
      }
      final mark = '`' * n;
      final end = find(mark, i + n);
      if (end > 0) {
        flush();
        final code = text.substring(i + n, end);
        add(code.trim().isEmpty ? code : code.trim(), code: true);
        i = end + n;
      } else {
        plain.write(mark);
        i += n;
      }
      continue;
    }
    final mark = text.startsWith('**', i)
        ? '**'
        : text.startsWith('__', i)
        ? '__'
        : text.startsWith('~~', i)
        ? '~~'
        : ch == '*' || ch == '_'
        ? ch
        : '';
    if (mark.isNotEmpty) {
      final n = mark.length;
      // A `_` inside a word, as in file_name, is just a letter.
      final opens = !space(i + n) && !(ch == '_' && word(i - 1));
      var end = opens ? find(mark, i + n) : -1;
      while (end > 0 &&
          (end == i + n ||
              space(end - 1) ||
              (ch == '_' && word(end + n)) ||
              (n == 1 && end + 1 < text.length && text[end + 1] == ch))) {
        // A closing mark of two is not two of one.
        end = find(mark, end + (n == 1 ? 2 : 1));
      }
      if (end > 0) {
        flush();
        out.addAll(
          chatRuns(
            text.substring(i + n, end),
            bold: bold || mark == '**' || mark == '__',
            italic: italic || n == 1,
            struck: struck || mark == '~~',
          ),
        );
        i = end + n;
      } else {
        plain.write(mark);
        i += n;
      }
      continue;
    }
    if (ch == '[') {
      final m = RegExp(r'\[([^\[\]\n]{1,500})\]\(<?([^()\s<>]{1,2000})>?\)')
          .matchAsPrefix(text, i);
      if (m != null) {
        flush();
        final name = m[1]!, to = m[2]!;
        out.addAll(chatRuns(name, bold: bold, italic: italic, struck: struck));
        if (name != to) add(' ($to)');
        i = m.end;
        continue;
      }
    }
    plain.write(ch);
    i++;
  }
  flush();
  return out;
}

/// [chatRuns] as spans in the app's look.
List<InlineSpan> chatSpans(String text, ThemeData t) => [
  for (final r in chatRuns(text))
    TextSpan(
      text: r.text,
      style: TextStyle(
        fontWeight: r.bold ? FontWeight.w700 : null,
        fontStyle: r.italic ? FontStyle.italic : null,
        decoration: r.struck ? TextDecoration.lineThrough : null,
        fontFamily: r.code ? 'Consolas' : null,
        fontFamilyFallback: r.code ? const ['monospace'] : null,
        fontSize: r.code ? 13.5 : null,
        backgroundColor: r.code ? t.colorScheme.surfaceContainerHigh : null,
      ),
    ),
];
