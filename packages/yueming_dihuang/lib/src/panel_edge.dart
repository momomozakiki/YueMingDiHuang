import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';

/// The border between the canvas and a panel, dragged to size the panel. It
/// shows a thin line that lights up under the pointer and while dragged.
///
/// It keeps no size itself: [onDrag] gets how far the pointer is from where
/// the drag began, so a panel stopped at its limit follows the pointer again
/// only once the pointer is back.
class PanelEdge extends StatefulWidget {
  const PanelEdge({
    super.key,
    required this.label,
    required this.onStart,
    required this.onDrag,
    required this.onEnd,
    required this.onCancel,
    required this.onReset,
    this.vertical = true,
    this.theme = const CanvasTheme(),
  });

  /// What a screen reader says, such as "Width of the Nodes list".
  final String label;

  /// True for an upright border, dragged left and right.
  final bool vertical;
  final VoidCallback onStart;
  final void Function(double moved) onDrag;
  final VoidCallback onEnd;

  /// The drag was broken off (another gesture won): keep the old size.
  final VoidCallback onCancel;

  /// A double-click: back to the normal size.
  final VoidCallback onReset;
  final CanvasTheme theme;

  /// The room the border takes, wide enough to grab.
  static const thickness = 6.0;

  @override
  State<PanelEdge> createState() => _PanelEdgeState();
}

class _PanelEdgeState extends State<PanelEdge> {
  bool _over = false, _dragging = false;
  double _from = 0;

  double _at(Offset p) => widget.vertical ? p.dx : p.dy;

  void _start(DragStartDetails d) {
    _from = _at(d.globalPosition);
    setState(() => _dragging = true);
    widget.onStart();
  }

  void _update(DragUpdateDetails d) =>
      widget.onDrag(_at(d.globalPosition) - _from);

  void _end(DragEndDetails d) {
    setState(() => _dragging = false);
    widget.onEnd();
  }

  void _cancel() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    widget.onCancel();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.vertical;
    final lit = _over || _dragging;
    return Semantics(
      label: widget.label,
      hint: 'Drag to resize, double-click for the normal size',
      child: MouseRegion(
        cursor: v
            ? SystemMouseCursors.resizeLeftRight
            : SystemMouseCursors.resizeUpDown,
        onEnter: (_) => setState(() => _over = true),
        onExit: (_) => setState(() => _over = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // From where the button went down, so the border stays under the
          // pointer.
          dragStartBehavior: DragStartBehavior.down,
          onDoubleTap: widget.onReset,
          onHorizontalDragStart: v ? _start : null,
          onHorizontalDragUpdate: v ? _update : null,
          onHorizontalDragEnd: v ? _end : null,
          onHorizontalDragCancel: v ? _cancel : null,
          onVerticalDragStart: v ? null : _start,
          onVerticalDragUpdate: v ? null : _update,
          onVerticalDragEnd: v ? null : _end,
          onVerticalDragCancel: v ? null : _cancel,
          child: Container(
            width: v ? PanelEdge.thickness : null,
            height: v ? null : PanelEdge.thickness,
            color: widget.theme.background,
            alignment: Alignment.center,
            child: Container(
              width: v ? (lit ? 3 : 1) : null,
              height: v ? null : (lit ? 3 : 1),
              color: lit
                  ? widget.theme.selectedBorder
                  : widget.theme.nodeBorder,
            ),
          ),
        ),
      ),
    );
  }
}
