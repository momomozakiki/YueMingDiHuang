import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';

/// Paints the background and the grid for a viewport. Lines are drawn only
/// for the visible part, and thin out when zoomed out (see [GridLevel]).
class GridPainter extends CustomPainter {
  GridPainter({
    required this.viewport,
    required this.spacing,
    required this.theme,
  });

  final CanvasViewport viewport;
  final double spacing;
  final CanvasTheme theme;

  /// Minor and major lines the last paint drew, for tests.
  int lastMinorLines = 0, lastMajorLines = 0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = theme.background);
    final level = GridLevel.at(viewport.zoom, spacing);
    final shown = viewport.visible(size.width, size.height);
    final minor = Paint()
      ..color = theme.minorLine.withValues(
        alpha: theme.minorLine.a * level.minorOpacity,
      )
      ..strokeWidth = 1;
    final major = Paint()
      ..color = theme.majorLine
      ..strokeWidth = 1;
    final s = level.minorSpacing;
    var minors = 0, majors = 0;

    void line(int i, Offset a, Offset b) {
      final isMajor = i % GridLevel.majorEvery == 0;
      if (!isMajor && level.minorOpacity == 0) return;
      canvas.drawLine(a, b, isMajor ? major : minor);
      isMajor ? majors++ : minors++;
    }

    for (var i = (shown.left / s).floor(); i * s <= shown.right; i++) {
      final x = viewport.toScreen(CanvasPoint(i * s, 0)).x.roundToDouble() + .5;
      line(i, Offset(x, 0), Offset(x, size.height));
    }
    for (var j = (shown.top / s).floor(); j * s <= shown.bottom; j++) {
      final y = viewport.toScreen(CanvasPoint(0, j * s)).y.roundToDouble() + .5;
      line(j, Offset(0, y), Offset(size.width, y));
    }
    lastMinorLines = minors;
    lastMajorLines = majors;
  }

  @override
  bool shouldRepaint(GridPainter old) =>
      old.viewport != viewport || old.spacing != spacing || old.theme != theme;
}
