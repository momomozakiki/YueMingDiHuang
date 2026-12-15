import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart';
import 'canvas_theme.dart';
import 'grid_painter.dart';

/// The node canvas. Stage 1b: the grid, pan and zoom.
///
/// Mouse: left drag on empty canvas pans (or, with the `select` drag style,
/// is left for the selection box), middle drag and Space+left drag always
/// pan; the wheel zooms around the pointer (with `select`, the wheel pans
/// and Ctrl+wheel zooms). Touchpad: two-finger scroll pans, pinch zooms.
/// Touch screen: one finger pans, two fingers pan and zoom.
/// Keys while the canvas has focus: + and - zoom, 0 is 100%, `.` fits.
class NodeCanvas extends StatefulWidget {
  const NodeCanvas({
    super.key,
    required this.controller,
    this.theme = const CanvasTheme(),
    this.showControls = true,
    this.focusNode,
    this.autofocus = false,
  });

  final CanvasController controller;
  final CanvasTheme theme;

  /// Shows the zoom out, zoom level, zoom in and fit buttons.
  final bool showControls;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<NodeCanvas> createState() => _NodeCanvasState();
}

class _NodeCanvasState extends State<NodeCanvas> {
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  /// The mouse or pen pointer that is panning, if any.
  int? _panPointer;

  /// Touch points down on the canvas, for one-finger pan and pinch.
  final Map<int, Offset> _touches = {};

  /// Touchpad pinch scale at the last update.
  double _lastPadScale = 1;

  bool _spaceDown = false;

  CanvasController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
  }

  @override
  void didUpdateWidget(NodeCanvas old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    _ownFocus?.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  static CanvasPoint _p(Offset o) => CanvasPoint(o.dx, o.dy);

  bool get _ctrl => HardwareKeyboard.instance.isControlPressed;
  bool get _shift => HardwareKeyboard.instance.isShiftPressed;

  void _down(PointerDownEvent e) {
    _focus.requestFocus();
    if (e.kind == PointerDeviceKind.touch) {
      _touches[e.pointer] = e.localPosition;
      return;
    }
    if (_panPointer != null) return;
    final middle = e.buttons & kMiddleMouseButton != 0;
    final left = e.buttons & kPrimaryButton != 0;
    final pans =
        middle ||
        (left && _spaceDown) ||
        (left && !_ctrl && !_shift && _c.prefs.dragStyle == DragStyle.pan);
    if (pans) setState(() => _panPointer = e.pointer);
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer == _panPointer) {
      _c.panBy(e.delta.dx, e.delta.dy);
      return;
    }
    if (!_touches.containsKey(e.pointer)) return;
    if (_touches.length == 1) {
      _touches[e.pointer] = e.localPosition;
      _c.panBy(e.delta.dx, e.delta.dy);
      return;
    }
    if (_touches.length == 2) {
      final before = _touches.values.toList();
      _touches[e.pointer] = e.localPosition;
      final after = _touches.values.toList();
      final c0 = (before[0] + before[1]) / 2;
      final c1 = (after[0] + after[1]) / 2;
      final d0 = (before[0] - before[1]).distance;
      final d1 = (after[0] - after[1]).distance;
      _c.panBy(c1.dx - c0.dx, c1.dy - c0.dy);
      if (d0 > 0 && d1 > 0) _c.zoomBy(d1 / d0, focus: _p(c1));
      return;
    }
    _touches[e.pointer] = e.localPosition;
  }

  void _up(PointerEvent e) {
    _touches.remove(e.pointer);
    if (e.pointer == _panPointer) setState(() => _panPointer = null);
  }

  void _signal(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(e, (_) {
        // A touchpad that sends scroll events instead of pan-zoom events
        // still pans with two fingers, like one that sends pan-zoom events.
        final pad = e.kind == PointerDeviceKind.trackpad;
        final zooms = _ctrl || (!pad && _c.prefs.dragStyle == DragStyle.pan);
        if (zooms) {
          final dy = e.scrollDelta.dy;
          if (dy == 0) return;
          // One wheel event is one notch: one zoom step.
          _c.zoomSteps(dy < 0 ? 1 : -1, focus: _p(e.localPosition));
        } else {
          var dx = e.scrollDelta.dx, dy = e.scrollDelta.dy;
          if (_shift && dx == 0) (dx, dy) = (dy, 0);
          _c.panBy(-dx, -dy);
        }
      });
    } else if (e is PointerScaleEvent) {
      _c.zoomBy(e.scale, focus: _p(e.localPosition));
    }
  }

  void _padStart(PointerPanZoomStartEvent e) => _lastPadScale = 1;

  void _padUpdate(PointerPanZoomUpdateEvent e) {
    _c.panBy(e.panDelta.dx, e.panDelta.dy);
    if (e.scale > 0 && e.scale != _lastPadScale) {
      _c.zoomBy(e.scale / _lastPadScale, focus: _p(e.localPosition));
      _lastPadScale = e.scale;
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space) {
      if (e is KeyDownEvent) setState(() => _spaceDown = true);
      if (e is KeyUpEvent) setState(() => _spaceDown = false);
      return KeyEventResult.handled;
    }
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.equal ||
        k == LogicalKeyboardKey.add ||
        k == LogicalKeyboardKey.numpadAdd) {
      _c.zoomSteps(1);
    } else if (k == LogicalKeyboardKey.minus ||
        k == LogicalKeyboardKey.numpadSubtract) {
      _c.zoomSteps(-1);
    } else if (e is KeyRepeatEvent) {
      return KeyEventResult.ignored;
    } else if (k == LogicalKeyboardKey.digit0 ||
        k == LogicalKeyboardKey.numpad0) {
      _c.resetZoom();
    } else if (k == LogicalKeyboardKey.period ||
        k == LogicalKeyboardKey.numpadDecimal) {
      _c.fit();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cursor = _panPointer != null
        ? SystemMouseCursors.grabbing
        : _spaceDown
        ? SystemMouseCursors.grab
        : MouseCursor.defer;
    return Focus(
      focusNode: _focus,
      autofocus: widget.autofocus,
      onKeyEvent: _key,
      onFocusChange: (has) {
        if (!has && _spaceDown) setState(() => _spaceDown = false);
      },
      child: LayoutBuilder(
        builder: (context, box) {
          _c.viewWidth = box.maxWidth;
          _c.viewHeight = box.maxHeight;
          return MouseRegion(
            cursor: cursor,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: _move,
                  onPointerUp: _up,
                  onPointerCancel: _up,
                  onPointerSignal: _signal,
                  onPointerPanZoomStart: _padStart,
                  onPointerPanZoomUpdate: _padUpdate,
                  child: CustomPaint(
                    key: const ValueKey('dihuang-grid'),
                    painter: GridPainter(
                      viewport: _c.viewport,
                      spacing: _c.prefs.gridSpacing,
                      theme: widget.theme,
                    ),
                  ),
                ),
                if (widget.showControls)
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: _ZoomControls(controller: _c, theme: widget.theme),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Zoom out, the zoom level (click for 100%), zoom in, fit.
class _ZoomControls extends StatelessWidget {
  const _ZoomControls({required this.controller, required this.theme});

  final CanvasController controller;
  final CanvasTheme theme;

  @override
  Widget build(BuildContext context) {
    final percent = (controller.viewport.zoom * 100).round();
    return DefaultTextStyle(
      style: TextStyle(color: theme.controlText, fontSize: 13),
      child: Container(
        decoration: BoxDecoration(
          color: theme.controlBackground,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _button('dihuang-zoom-out', 'Zoom out', '−', () {
              controller.zoomSteps(-1);
            }),
            _button('dihuang-zoom-level', 'Back to 100%', '$percent%', () {
              controller.resetZoom();
            }, width: 52),
            _button('dihuang-zoom-in', 'Zoom in', '+', () {
              controller.zoomSteps(1);
            }),
            _button('dihuang-fit', 'Fit the graph', 'Fit', controller.fit),
          ],
        ),
      ),
    );
  }

  Widget _button(
    String key,
    String label,
    String text,
    VoidCallback onTap, {
    double width = 32,
  }) => Semantics(
    button: true,
    label: label,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: ValueKey(key),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: 30,
          child: Center(child: Text(text)),
        ),
      ),
    ),
  );
}
