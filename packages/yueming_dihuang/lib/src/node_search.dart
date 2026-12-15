import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';

/// One choice in the add-node search.
class SearchEntry {
  const SearchEntry(this.type, {this.socket});
  final NodeType type;

  /// The socket to link, when the search was opened by dropping a link.
  final String? socket;
}

/// The words a search entry matches on: title, category and type id.
bool searchMatches(SearchEntry e, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final hay = '${e.type.title} ${e.type.category} ${e.type.typeId}'
      .toLowerCase();
  return q.split(RegExp(r'\s+')).every(hay.contains);
}

/// The add-node search: a box to type in and the matching node types.
/// Type to filter, Up and Down to move, Enter or a click to pick, Esc or a
/// click outside to close.
class NodeSearch extends StatefulWidget {
  const NodeSearch({
    super.key,
    required this.entries,
    required this.theme,
    required this.onPick,
    required this.onClose,
    this.title,
    this.grouped = false,
  });

  final List<SearchEntry> entries;
  final CanvasTheme theme;
  final void Function(SearchEntry entry) onPick;
  final VoidCallback onClose;

  /// A line above the box, such as which link is being joined.
  final String? title;

  /// Sorts the types by category, with a heading for each, while nothing is
  /// typed (the right-click menu).
  final bool grouped;

  static const width = 260.0;
  static const rowHeight = 28.0;
  static const maxRows = 8;

  @override
  State<NodeSearch> createState() => _NodeSearchState();
}

class _NodeSearchState extends State<NodeSearch> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  int _index = 0;

  bool get _headings => widget.grouped && _text.text.trim().isEmpty;

  List<SearchEntry> get _shown {
    final shown = [
      for (final e in widget.entries)
        if (searchMatches(e, _text.text)) e,
    ];
    if (_headings) {
      shown.sort((a, b) {
        final c = a.type.category.compareTo(b.type.category);
        return c != 0 ? c : a.type.title.compareTo(b.type.title);
      });
    }
    return shown;
  }

  /// The rows to show: a heading (string) before each category when
  /// grouped, else only the entries.
  List<Object> _rows(List<SearchEntry> shown) {
    if (!_headings) return shown;
    final rows = <Object>[];
    String? last;
    for (final e in shown) {
      if (e.type.category != last) rows.add(last = e.type.category);
      rows.add(e);
    }
    return rows;
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() => _index = 0));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final shown = _shown;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape) {
      widget.onClose();
    } else if (k == LogicalKeyboardKey.arrowDown && shown.isNotEmpty) {
      setState(() => _index = (_index + 1) % shown.length);
    } else if (k == LogicalKeyboardKey.arrowUp && shown.isNotEmpty) {
      setState(() => _index = (_index - 1 + shown.length) % shown.length);
    } else if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter) {
      if (shown.isNotEmpty) {
        widget.onPick(shown[_index.clamp(0, shown.length - 1)]);
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final shown = _shown;
    final rows = _rows(shown);
    final active = shown.isEmpty
        ? null
        : shown[_index.clamp(0, shown.length - 1)];
    final style = TextStyle(color: t.nodeText, fontSize: 13);
    return Focus(
      onKeyEvent: _key,
      skipTraversal: true,
      child: Container(
        key: const ValueKey('dihuang-search'),
        width: NodeSearch.width,
        decoration: BoxDecoration(
          color: t.controlBackground,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.nodeBorder),
        ),
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                child: Text(
                  widget.title!,
                  style: style.copyWith(color: t.mutedText, fontSize: 12),
                ),
              ),
            Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.centerLeft,
              color: t.fieldBackground,
              child: EditableText(
                key: const ValueKey('dihuang-search-field'),
                controller: _text,
                focusNode: _focus,
                style: style,
                cursorColor: t.selectedBorder,
                backgroundCursorColor: t.mutedText,
                selectionColor: t.boxFill,
              ),
            ),
            const SizedBox(height: 4),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(6),
                child: Text(
                  'No node type matches.',
                  style: style.copyWith(color: t.mutedText),
                ),
              )
            else
              SizedBox(
                height:
                    NodeSearch.rowHeight *
                    (rows.length < NodeSearch.maxRows
                        ? rows.length
                        : NodeSearch.maxRows),
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: rows.length,
                  itemExtent: NodeSearch.rowHeight,
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    return r is SearchEntry
                        ? _row(r, identical(r, active))
                        : _heading(r as String);
                  },
                ),
              ),
            if (active != null && active.type.description.isNotEmpty)
              Padding(
                key: const ValueKey('dihuang-search-about'),
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
                child: Text(
                  active.type.description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: style.copyWith(color: t.mutedText, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _heading(String category) => Container(
    key: ValueKey('search-heading-$category'),
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
    alignment: Alignment.bottomLeft,
    child: Text(
      category.toUpperCase(),
      style: TextStyle(
        color: widget.theme.mutedText,
        fontSize: 11,
        letterSpacing: .6,
      ),
    ),
  );

  Widget _row(SearchEntry e, bool active) {
    final t = widget.theme;
    return GestureDetector(
      key: ValueKey('search-item-${e.type.typeId}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onPick(e),
      child: Container(
        color: active ? t.boxFill : null,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            Expanded(
              child: Text(
                e.type.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.nodeText, fontSize: 13),
              ),
            ),
            Text(
              e.type.category,
              style: TextStyle(color: t.mutedText, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
