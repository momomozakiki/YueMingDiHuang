import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';

/// Draws every node as a plain box (card, title bar, socket dots; no text or
/// controls) in one picture. Used when zoomed out below the detail zoom
/// setting, where text is too small to read and building a widget per node
/// would make a big graph slow.
class NodesPainter extends CustomPainter {
  NodesPainter({
    required this.viewport,
    required this.order,
    required this.layouts,
    required this.positionOf,
    required this.selected,
    required this.graph,
    required this.types,
    required this.theme,
    required this.revision,
  });

  final CanvasViewport viewport;
  final List<String> order;
  final Map<String, NodeLayout> layouts;
  final CanvasPoint Function(String id) positionOf;
  final Set<String> selected;
  final Graph graph;
  final NodeTypeRegistry types;
  final CanvasTheme theme;

  /// Changes whenever what is drawn changes, so the canvas repaints.
  final int revision;

  /// Nodes the last paint drew, for tests.
  int lastDrawn = 0;

  @override
  void paint(Canvas canvas, Size size) {
    final shown = viewport.visible(size.width, size.height);
    final z = viewport.zoom;
    final card = Paint()..color = theme.nodeBackground;
    final title = Paint()..color = theme.nodeTitle;
    final missing = Paint()..color = theme.missingType;
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = theme.nodeBorder;
    final picked = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = theme.selectedBorder;
    var drawn = 0;

    for (final id in order) {
      final l = layouts[id];
      if (l == null) continue;
      final at = positionOf(id);
      final dx = at.x - l.bounds.left, dy = at.y - l.bounds.top;
      final b = CanvasRect(
        l.bounds.left + dx,
        l.bounds.top + dy,
        l.bounds.right + dx,
        l.bounds.bottom + dy,
      );
      if (!b.overlaps(shown)) continue;
      drawn++;
      Rect r(CanvasRect c) {
        final a = viewport.toScreen(CanvasPoint(c.left + 0, c.top + 0));
        return Rect.fromLTWH(a.x, a.y, c.width * z, c.height * z);
      }

      final box = r(b);
      final radius = Radius.circular(6 * z);
      canvas.drawRRect(RRect.fromRectAndRadius(box, radius), card);
      final t = l.title;
      final tb = r(
        CanvasRect(t.left + dx, t.top + dy, t.right + dx, t.bottom + dy),
      );
      final node = graph.nodes[id];
      final type = node == null ? null : types.typeOf(node);
      canvas.drawRRect(
        RRect.fromRectAndRadius(tb, radius),
        type == null ? missing : title,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, radius),
        selected.contains(id) ? picked : border,
      );
      if (type == null) continue;
      final dot = Paint();
      final rad = NodeMetrics.socketRadius * z;
      for (final s in type.inputs) {
        final p = l.inputs[s.key]!;
        final c = viewport.toScreen(CanvasPoint(p.x + dx, p.y + dy));
        dot.color = theme.socketColor(s.type);
        canvas.drawCircle(Offset(c.x, c.y), rad, dot);
      }
      for (final s in type.outputs) {
        final p = l.outputs[s.key]!;
        final c = viewport.toScreen(CanvasPoint(p.x + dx, p.y + dy));
        dot.color = theme.socketColor(s.type);
        canvas.drawCircle(Offset(c.x, c.y), rad, dot);
      }
    }
    lastDrawn = drawn;
  }

  @override
  bool shouldRepaint(NodesPainter old) =>
      old.revision != revision ||
      old.viewport != viewport ||
      old.theme != theme;
}
