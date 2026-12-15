import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart';
import 'canvas_theme.dart';

/// Draws group boxes behind links and nodes: a tinted box, a title bar with
/// the group's name, and a small corner mark to resize it.
class GroupsPainter extends CustomPainter {
  GroupsPainter({required this.controller, required this.theme})
    : revision = controller.revision,
      viewport = controller.viewport;

  final CanvasController controller;
  final CanvasTheme theme;
  final int revision;
  final CanvasViewport viewport;

  /// Groups the last paint drew, for tests.
  int lastDrawn = 0;

  @override
  void paint(Canvas canvas, Size size) {
    final e = controller.editor;
    if (e == null) return;
    final shown = viewport.visible(size.width, size.height);
    final z = viewport.zoom;
    var drawn = 0;
    for (final g in e.graph.groupsInOrder) {
      final b = controller.groupShown(g);
      if (!b.overlaps(shown)) continue;
      drawn++;
      final a = viewport.toScreen(CanvasPoint(b.left, b.top));
      final r = Rect.fromLTWH(a.x, a.y, b.width * z, b.height * z);
      final title = Rect.fromLTWH(r.left, r.top, r.width, groupTitleHeight * z);
      final picked = controller.selectedGroup == g.id;
      canvas.drawRect(r, Paint()..color = theme.groupFill);
      canvas.drawRect(title, Paint()..color = theme.groupTitle);
      canvas.drawRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = picked ? 2 : 1
          ..color = picked ? theme.selectedBorder : theme.groupBorder,
      );
      // Resize mark in the bottom right corner.
      final mark = Paint()
        ..strokeWidth = 1.2
        ..color = theme.mutedText;
      for (final d in [6.0, 10.0]) {
        canvas.drawLine(
          Offset(r.right - d, r.bottom - 2),
          Offset(r.right - 2, r.bottom - d),
          mark,
        );
      }
      if (z * 14 < 6) continue; // too small to read
      final tp = TextPainter(
        text: TextSpan(
          text: g.title,
          style: TextStyle(color: theme.nodeText, fontSize: 14 * z),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: (r.width - 16 * z).clamp(0, double.infinity));
      tp.paint(
        canvas,
        Offset(r.left + 8 * z, r.top + (title.height - tp.height) / 2),
      );
    }
    lastDrawn = drawn;
  }

  @override
  bool shouldRepaint(GroupsPainter old) =>
      old.revision != revision ||
      old.viewport != viewport ||
      old.theme != theme;
}

/// A small map of the whole graph: node boxes and the part of the canvas
/// on screen. Click or drag on it to move the view there.
class Minimap extends StatelessWidget {
  const Minimap({super.key, required this.controller, required this.theme});

  final CanvasController controller;
  final CanvasTheme theme;

  static const size = Size(200, 130);

  /// The canvas area the map shows: the graph and the view together.
  CanvasRect _area() {
    final view = controller.viewport.visible(
      controller.viewWidth,
      controller.viewHeight,
    );
    final content = controller.contentBounds();
    final box = content == null ? view : content.union(view);
    return box.inflate(40);
  }

  /// Turns a point on the map into a canvas point.
  CanvasPoint _toCanvas(Offset p) {
    final a = _area();
    final s = _scale(a);
    final ox = (size.width - a.width * s) / 2,
        oy = (size.height - a.height * s) / 2;
    return CanvasPoint(a.left + (p.dx - ox) / s, a.top + (p.dy - oy) / s);
  }

  static double _scale(CanvasRect a) {
    final sx = size.width / a.width, sy = size.height / a.height;
    return sx < sy ? sx : sy;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const ValueKey('dihuang-minimap'),
    behavior: HitTestBehavior.opaque,
    onTapDown: (d) => controller.centerOn(_toCanvas(d.localPosition)),
    onPanUpdate: (d) => controller.centerOn(_toCanvas(d.localPosition)),
    child: Container(
      width: size.width,
      height: size.height,
      decoration: BoxDecoration(
        color: theme.controlBackground,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.nodeBorder),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: CustomPaint(
          painter: _MinimapPainter(controller, theme, _area()),
        ),
      ),
    ),
  );
}

class _MinimapPainter extends CustomPainter {
  _MinimapPainter(this.c, this.theme, this.area)
    : revision = c.revision,
      viewport = c.viewport;

  final CanvasController c;
  final CanvasTheme theme;
  final CanvasRect area;
  final int revision;
  final CanvasViewport viewport;

  @override
  void paint(Canvas canvas, Size size) {
    final s = Minimap._scale(area);
    final ox = (size.width - area.width * s) / 2;
    final oy = (size.height - area.height * s) / 2;
    Rect r(CanvasRect b) => Rect.fromLTRB(
      ox + (b.left - area.left) * s,
      oy + (b.top - area.top) * s,
      ox + (b.right - area.left) * s,
      oy + (b.bottom - area.top) * s,
    );
    final e = c.editor;
    if (e != null) {
      final group = Paint()..color = theme.groupTitle;
      for (final g in e.graph.groupsInOrder) {
        canvas.drawRect(r(c.groupShown(g)), group);
      }
    }
    final node = Paint()..color = theme.mutedText;
    final picked = Paint()..color = theme.selectedBorder;
    for (final id in c.order) {
      final l = c.layouts[id]!;
      final at = c.shownPosition(id);
      canvas.drawRect(
        r(CanvasRect(at.x, at.y, at.x + l.width, at.y + l.height)),
        c.isSelected(id) ? picked : node,
      );
    }
    canvas.drawRect(
      r(viewport.visible(c.viewWidth, c.viewHeight)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = theme.controlText,
    );
  }

  @override
  bool shouldRepaint(_MinimapPainter old) =>
      old.revision != revision || old.viewport != viewport || old.area != area;
}
