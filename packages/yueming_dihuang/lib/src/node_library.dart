import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';
import 'node_search.dart';

/// A side panel listing every node type by category, with a filter box and
/// each type's description. A click on a type calls [onPick] (the app adds
/// the node in the middle of the view).
class NodeLibrary extends StatefulWidget {
  const NodeLibrary({
    super.key,
    required this.types,
    required this.onPick,
    this.theme = const CanvasTheme(),
    this.width = 240,
  });

  final Iterable<NodeType> types;
  final void Function(NodeType type) onPick;
  final CanvasTheme theme;
  final double width;

  @override
  State<NodeLibrary> createState() => _NodeLibraryState();
}

class _NodeLibraryState extends State<NodeLibrary> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final Set<String> _closed = {};

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final filtering = _text.text.trim().isNotEmpty;
    final byCategory = <String, List<NodeType>>{};
    for (final type in widget.types) {
      if (!searchMatches(SearchEntry(type), _text.text)) continue;
      byCategory.putIfAbsent(type.category, () => []).add(type);
    }
    final categories = byCategory.keys.toList()..sort();
    final style = TextStyle(color: t.nodeText, fontSize: 13);
    return Container(
      key: const ValueKey('dihuang-library'),
      width: widget.width,
      color: t.controlBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Text('Nodes', style: style.copyWith(fontSize: 14)),
          ),
          Container(
            height: 28,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            alignment: Alignment.centerLeft,
            color: t.fieldBackground,
            child: EditableText(
              key: const ValueKey('dihuang-library-filter'),
              controller: _text,
              focusNode: _focus,
              style: style,
              cursorColor: t.selectedBorder,
              backgroundCursorColor: t.mutedText,
              selectionColor: t.boxFill,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: categories.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      'No node type matches.',
                      style: style.copyWith(color: t.mutedText),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 8),
                    children: [
                      for (final c in categories) ...[
                        _category(c, byCategory[c]!.length),
                        if (filtering || !_closed.contains(c))
                          for (final type
                              in byCategory[c]!
                                ..sort((a, b) => a.title.compareTo(b.title)))
                            _type(type),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _category(String name, int count) {
    final t = widget.theme;
    final open = !_closed.contains(name) || _text.text.trim().isNotEmpty;
    return GestureDetector(
      key: ValueKey('library-category-$name'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() {
        if (!_closed.remove(name)) _closed.add(name);
      }),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
        child: Text(
          '${open ? '▾' : '▸'} ${name.toUpperCase()}  $count',
          style: TextStyle(color: t.mutedText, fontSize: 11, letterSpacing: .6),
        ),
      ),
    );
  }

  Widget _type(NodeType type) {
    final t = widget.theme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: ValueKey('library-item-${type.typeId}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onPick(type),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 5, 10, 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                type.title,
                style: TextStyle(color: t.nodeText, fontSize: 13),
              ),
              if (type.description.isNotEmpty)
                Text(
                  type.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.mutedText, fontSize: 11),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
