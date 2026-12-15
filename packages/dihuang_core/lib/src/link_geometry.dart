import 'dart:math' as math;

import 'commands.dart';
import 'graph.dart';
import 'node_layout.dart';
import 'node_type.dart';

/// One cubic curve of a link, from [p0] to [p3] with control points [c1]
/// and [c2]. A link leaves an output to the right and enters an input from
/// the left, so the control points sit level with the ends.
class LinkCurve {
  const LinkCurve(this.p0, this.c1, this.c2, this.p3);

  /// The curve from [a] to [b], leaving [a] rightwards and arriving at [b]
  /// from the left. The pull grows with the horizontal gap so a link that
  /// runs backwards still loops out and in smoothly.
  factory LinkCurve.between(CanvasPoint a, CanvasPoint b) {
    final pull = math.max(40.0, (b.x - a.x).abs() * .5);
    return LinkCurve(
      a,
      CanvasPoint(a.x + pull, a.y),
      CanvasPoint(b.x - pull, b.y),
      b,
    );
  }

  final CanvasPoint p0, c1, c2, p3;

  CanvasPoint at(double t) {
    final u = 1 - t;
    final a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t;
    return CanvasPoint(
      a * p0.x + b * c1.x + c * c2.x + d * p3.x,
      a * p0.y + b * c1.y + c * c2.y + d * p3.y,
    );
  }
}

/// The drawn shape of a link: one curve per stretch between its ends and
/// reroute points, and the same shape as short straight pieces for hit
/// tests, the middle point and cutting.
class LinkPath {
  LinkPath._(this.curves, this.points);

  /// Pieces per curve when sampling; enough that the straight pieces stay
  /// within a pixel or two of the curve at 100%.
  static const samples = 24;

  factory LinkPath.through(
    CanvasPoint start,
    CanvasPoint end, [
    List<CanvasPoint> via = const [],
  ]) {
    final stops = [start, ...via, end];
    final curves = [
      for (var i = 0; i + 1 < stops.length; i++)
        LinkCurve.between(stops[i], stops[i + 1]),
    ];
    final points = <CanvasPoint>[start];
    for (final c in curves) {
      for (var s = 1; s <= samples; s++) {
        points.add(c.at(s / samples));
      }
    }
    return LinkPath._(curves, points);
  }

  final List<LinkCurve> curves;
  final List<CanvasPoint> points;

  /// The shortest distance from [p] to the link.
  double distanceTo(CanvasPoint p) {
    var best = double.infinity;
    for (var i = 0; i + 1 < points.length; i++) {
      best = math.min(best, _segmentDistance(p, points[i], points[i + 1]));
    }
    return best;
  }

  /// The point halfway along the link, where its × button goes.
  CanvasPoint get middle {
    var total = 0.0;
    for (var i = 0; i + 1 < points.length; i++) {
      total += _length(points[i], points[i + 1]);
    }
    var left = total / 2;
    for (var i = 0; i + 1 < points.length; i++) {
      final len = _length(points[i], points[i + 1]);
      if (left <= len && len > 0) {
        final t = left / len;
        return CanvasPoint(
          points[i].x + (points[i + 1].x - points[i].x) * t,
          points[i].y + (points[i + 1].y - points[i].y) * t,
        );
      }
      left -= len;
    }
    return points.last;
  }

  /// Whether the straight stroke from [a] to [b] crosses the link.
  bool crosses(CanvasPoint a, CanvasPoint b) {
    for (var i = 0; i + 1 < points.length; i++) {
      if (_segmentsCross(a, b, points[i], points[i + 1])) return true;
    }
    return false;
  }

  /// Where a new reroute point at [p] goes in the link's [via] list: after
  /// the reroute points that come before the nearest part of the link.
  int insertIndexFor(CanvasPoint p) {
    var best = double.infinity, curve = 0;
    for (var i = 0; i + 1 < points.length; i++) {
      final d = _segmentDistance(p, points[i], points[i + 1]);
      if (d < best) {
        best = d;
        curve = i ~/ samples;
      }
    }
    return curve;
  }
}

/// Where a link starts and ends on the canvas, from the node layouts. A
/// socket the layout doesn't list (its node type is unknown) is taken as
/// the middle of that side of the title bar. Null when a node is missing.
({CanvasPoint start, CanvasPoint end})? linkEnds(
  Link link,
  Map<String, NodeLayout> layouts,
) {
  final from = layouts[link.from.node], to = layouts[link.to.node];
  if (from == null || to == null) return null;
  return (
    start:
        from.outputs[link.from.socket] ??
        CanvasPoint(from.title.right, (from.title.top + from.title.bottom) / 2),
    end:
        to.inputs[link.to.socket] ??
        CanvasPoint(to.title.left, (to.title.top + to.title.bottom) / 2),
  );
}

/// The drawn path of [link], or null when one of its nodes is missing.
LinkPath? linkPath(Link link, Map<String, NodeLayout> layouts) {
  final ends = linkEnds(link, layouts);
  return ends == null ? null : LinkPath.through(ends.start, ends.end, link.via);
}

/// A socket on the canvas: which one, which side and where its dot is.
class SocketHit {
  const SocketHit(this.ref, this.isInput, this.center);
  final SocketRef ref;
  final bool isInput;
  final CanvasPoint center;

  @override
  bool operator ==(Object other) =>
      other is SocketHit && other.ref == ref && other.isInput == isInput;

  @override
  int get hashCode => Object.hash(ref, isInput);

  @override
  String toString() => '${isInput ? 'in' : 'out'} $ref';
}

/// Every socket dot of every laid-out node.
Iterable<SocketHit> allSockets(Map<String, NodeLayout> layouts) sync* {
  for (final l in layouts.values) {
    for (final e in l.inputs.entries) {
      yield SocketHit(SocketRef(l.nodeId, e.key), true, e.value);
    }
    for (final e in l.outputs.entries) {
      yield SocketHit(SocketRef(l.nodeId, e.key), false, e.value);
    }
  }
}

/// The socket nearest [p] within [radius], or null. [where] can rule out
/// sockets, for instance those a dragged link can't join.
SocketHit? socketAt(
  CanvasPoint p,
  Map<String, NodeLayout> layouts,
  double radius, {
  bool Function(SocketHit)? where,
}) {
  SocketHit? best;
  var bestDistance = radius;
  for (final s in allSockets(layouts)) {
    final d = _length(p, s.center);
    if (d <= bestDistance && (where == null || where(s))) {
      best = s;
      bestDistance = d;
    }
  }
  return best;
}

/// The link a drag from [start] to [other] would make, output first, or
/// null when both are on the same side.
({SocketRef from, SocketRef to})? linkBetween(
  SocketHit start,
  SocketHit other,
) {
  if (start.isInput == other.isInput) return null;
  return start.isInput
      ? (from: other.ref, to: start.ref)
      : (from: start.ref, to: other.ref);
}

/// Whether a link from [start] can end at [other]: opposite sides, and the
/// link rules allow it (types fit, not the same node).
bool canJoin(
  Graph graph,
  NodeTypeRegistry types,
  SocketHit start,
  SocketHit other,
) {
  final pair = linkBetween(start, other);
  return pair != null && checkLink(graph, types, pair.from, pair.to).isEmpty;
}

/// Node types with a socket that a link from [start] could join, with the
/// socket key of the first that fits, for the add-node search after a link
/// is dropped on empty canvas.
List<({NodeType type, String socket})> typesThatFit(
  Graph graph,
  NodeTypeRegistry types,
  SocketHit start,
) {
  final node = graph.nodes[start.ref.node];
  final nodeType = node == null ? null : types.typeOf(node);
  final spec = start.isInput
      ? nodeType?.input(start.ref.socket)
      : nodeType?.output(start.ref.socket);
  if (spec == null) return const [];
  return [
    for (final t in types.all)
      if (!t.hidden)
        for (final s in start.isInput ? t.outputs : t.inputs)
          if (start.isInput
              ? socketTypesFit(s.type, spec.type)
              : socketTypesFit(spec.type, s.type))
            (type: t, socket: s.key),
  ]._firstPerType();
}

extension on List<({NodeType type, String socket})> {
  List<({NodeType type, String socket})> _firstPerType() {
    final seen = <String>{};
    return [
      for (final e in this)
        if (seen.add(e.type.typeId)) e,
    ];
  }
}

/// Links that the stroke from [a] to [b] crosses, for cutting.
List<String> linksCrossed(
  CanvasPoint a,
  CanvasPoint b,
  Graph graph,
  Map<String, NodeLayout> layouts,
) => [
  for (final l in graph.linksInOrder)
    if (linkPath(l, layouts)?.crosses(a, b) ?? false) l.id,
];

/// The topmost link within [radius] of [p], or null.
String? linkAt(
  CanvasPoint p,
  Graph graph,
  Map<String, NodeLayout> layouts,
  double radius,
) {
  String? best;
  var bestDistance = radius;
  for (final l in graph.linksInOrder) {
    final d = linkPath(l, layouts)?.distanceTo(p) ?? double.infinity;
    if (d <= bestDistance) {
      best = l.id;
      bestDistance = d;
    }
  }
  return best;
}

double _length(CanvasPoint a, CanvasPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  return math.sqrt(dx * dx + dy * dy);
}

double _segmentDistance(CanvasPoint p, CanvasPoint a, CanvasPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final len2 = dx * dx + dy * dy;
  if (len2 == 0) return _length(p, a);
  final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / len2).clamp(0.0, 1.0);
  return _length(p, CanvasPoint(a.x + dx * t, a.y + dy * t));
}

bool _segmentsCross(
  CanvasPoint a,
  CanvasPoint b,
  CanvasPoint c,
  CanvasPoint d,
) {
  double cross(CanvasPoint o, CanvasPoint p, CanvasPoint q) =>
      (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x);
  final d1 = cross(c, d, a), d2 = cross(c, d, b);
  final d3 = cross(a, b, c), d4 = cross(a, b, d);
  // Each segment must reach the other's line from both sides; touching at
  // an end counts, so a stroke whose corner lies on the link still cuts it.
  // Two segments on one line never cross.
  if (d1 == 0 && d2 == 0) return false;
  return d1 * d2 <= 0 && d3 * d4 <= 0;
}
