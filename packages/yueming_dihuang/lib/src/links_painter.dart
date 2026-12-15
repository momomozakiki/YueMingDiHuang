import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart';
import 'canvas_theme.dart';

Offset _o(CanvasViewport v, CanvasPoint p) {
  final s = v.toScreen(p);
  return Offset(s.x, s.y);
}

/// Adds [path]'s curves to a Flutter path in screen pixels.
Path _screenPath(CanvasViewport v, LinkPath path) {
  final out = Path();
  final first = _o(v, path.curves.first.p0);
  out.moveTo(first.dx, first.dy);
  for (final c in path.curves) {
    final a = _o(v, c.c1), b = _o(v, c.c2), d = _o(v, c.p3);
    out.cubicTo(a.dx, a.dy, b.dx, b.dy, d.dx, d.dy);
  }
  return out;
}

/// Where [link] is drawn now, following node drags and point drags.
LinkPath? shownLinkPath(CanvasController c, Link link) {
  final layouts = c.layouts;
  final from = layouts[link.from.node], to = layouts[link.to.node];
  if (from == null || to == null) return null;
  final ends = linkEnds(link, layouts)!;
  final a = c.socketShown(SocketHit(link.from, false, ends.start));
  final b = c.socketShown(SocketHit(link.to, true, ends.end));
  return LinkPath.through(a, b, c.viaOf(link));
}

/// Draws the links under the nodes, coloured by the type of the output
/// they leave, with their reroute points. A picked link is drawn in the
/// selection colour; links being moved are left out (the overlay draws
/// them at the pointer).
class LinksPainter extends CustomPainter {
  LinksPainter({required this.controller, required this.theme})
    : revision = controller.revision,
      viewport = controller.viewport;

  final CanvasController controller;
  final CanvasTheme theme;
  final int revision;
  final CanvasViewport viewport;

  /// Links the last paint drew, for tests.
  int lastDrawn = 0;

  @override
  void paint(Canvas canvas, Size size) {
    final c = controller;
    final e = c.editor;
    if (e == null) return;
    final shown = viewport.visible(size.width, size.height).inflate(200);
    final hidden = c.linkDrag?.moved.toSet() ?? const <String>{};
    final width = (2.5 * viewport.zoom).clamp(1.2, 4.0);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final dot = Paint();
    var drawn = 0;
    for (final link in e.graph.linksInOrder) {
      if (hidden.contains(link.id)) continue;
      final path = shownLinkPath(c, link);
      if (path == null) continue;
      if (!path.points.any(
        (p) =>
            p.x >= shown.left &&
            p.x <= shown.right &&
            p.y >= shown.top &&
            p.y <= shown.bottom,
      )) {
        continue;
      }
      drawn++;
      final picked = c.selectedLinks.contains(link.id);
      final hover = c.hoverLink == link.id;
      line
        ..color = picked ? theme.selectedBorder : _colour(e, link)
        ..strokeWidth = picked || hover ? width + 1.5 : width;
      canvas.drawPath(_screenPath(viewport, path), line);
      final via = c.viaOf(link);
      for (var i = 0; i < via.length; i++) {
        final at = _o(viewport, via[i]);
        final sel = c.selectedPoint;
        final isPicked = sel?.link == link.id && sel?.index == i;
        dot.color = isPicked ? theme.selectedBorder : line.color;
        canvas.drawCircle(at, isPicked ? 6 : 4.5, dot);
      }
    }
    lastDrawn = drawn;
  }

  Color _colour(GraphEditor e, Link link) {
    final node = e.graph.nodes[link.from.node];
    final type = node == null ? null : e.types.typeOf(node);
    final spec = type?.output(link.from.socket);
    return spec == null ? theme.mutedText : theme.socketColor(spec.type);
  }

  @override
  bool shouldRepaint(LinksPainter old) =>
      old.revision != revision ||
      old.viewport != viewport ||
      old.theme != theme;
}

/// Draws over the nodes: the link being dragged, which sockets can take it
/// (others fade), the cut stroke and the × of the link under the mouse.
class LinkOverlayPainter extends CustomPainter {
  LinkOverlayPainter({required this.controller, required this.theme})
    : revision = controller.revision,
      viewport = controller.viewport;

  final CanvasController controller;
  final CanvasTheme theme;
  final int revision;
  final CanvasViewport viewport;

  /// Sockets marked as fitting and as faded in the last paint, for tests.
  int lastFitting = 0, lastFaded = 0;

  /// Radius of the × button, screen pixels.
  static const crossRadius = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final c = controller;
    final e = c.editor;
    if (e == null) return;
    final drag = c.linkDrag;
    var fitting = 0, faded = 0;
    if (drag != null) {
      final shown = viewport.visible(size.width, size.height);
      final r = NodeMetrics.socketRadius * viewport.zoom;
      final fade = Paint()..color = theme.background.withValues(alpha: .72);
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = theme.selectedBorder;
      for (final s in allSockets(c.layouts)) {
        if (drag.anchors.contains(s)) continue;
        final p = c.socketShown(s);
        if (!shown.contains(p)) continue;
        final at = _o(viewport, p);
        if (c.fits(s)) {
          fitting++;
          canvas.drawCircle(at, r + (s == drag.target ? 5 : 3), ring);
        } else {
          faded++;
          canvas.drawCircle(at, r + 1.5, fade);
        }
      }
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (2.5 * viewport.zoom).clamp(1.2, 4.0)
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < drag.anchors.length; i++) {
        final a = drag.anchors[i];
        final from = c.socketShown(a);
        final via = drag.moving ? drag.via[i] : const <CanvasPoint>[];
        final path = a.isInput
            ? LinkPath.through(drag.end, from, via)
            : LinkPath.through(from, drag.end, via);
        line.color = _anchorColour(e, a);
        canvas.drawPath(_screenPath(viewport, path), line);
      }
    }
    lastFitting = fitting;
    lastFaded = faded;

    final cut = c.cutStroke;
    if (cut != null && cut.length > 1) {
      final stroke = Path();
      final first = _o(viewport, cut.first);
      stroke.moveTo(first.dx, first.dy);
      for (final p in cut.skip(1)) {
        final o = _o(viewport, p);
        stroke.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(
        stroke,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = theme.missingType,
      );
    }

    final hover = c.hoverLink;
    final link = hover == null ? null : e.graph.links[hover];
    if (drag == null && link != null) {
      final path = shownLinkPath(c, link);
      if (path != null) {
        final at = _o(viewport, path.middle);
        canvas.drawCircle(
          at,
          crossRadius,
          Paint()..color = theme.controlBackground,
        );
        final x = Paint()
          ..strokeWidth = 1.6
          ..color = theme.controlText;
        const d = 3.5;
        canvas.drawLine(at + const Offset(-d, -d), at + const Offset(d, d), x);
        canvas.drawLine(at + const Offset(-d, d), at + const Offset(d, -d), x);
      }
    }
  }

  Color _anchorColour(GraphEditor e, SocketHit s) {
    final node = e.graph.nodes[s.ref.node];
    final type = node == null ? null : e.types.typeOf(node);
    final spec = s.isInput
        ? type?.input(s.ref.socket)
        : type?.output(s.ref.socket);
    return spec == null ? theme.mutedText : theme.socketColor(spec.type);
  }

  @override
  bool shouldRepaint(LinkOverlayPainter old) =>
      old.revision != revision ||
      old.viewport != viewport ||
      old.theme != theme;
}
