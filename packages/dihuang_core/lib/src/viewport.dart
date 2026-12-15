import 'dart:math' as math;

import 'graph.dart';
import 'settings.dart';

/// A rectangle on the canvas or on the screen.
class CanvasRect {
  const CanvasRect(this.left, this.top, this.right, this.bottom);

  /// The smallest rectangle around [points], or null when there are none.
  static CanvasRect? around(Iterable<CanvasPoint> points) {
    CanvasRect? box;
    for (final p in points) {
      box = box == null
          ? CanvasRect(p.x, p.y, p.x, p.y)
          : CanvasRect(
              math.min(box.left, p.x),
              math.min(box.top, p.y),
              math.max(box.right, p.x),
              math.max(box.bottom, p.y),
            );
    }
    return box;
  }

  /// The rectangle with corners [a] and [b], in any order.
  factory CanvasRect.corners(CanvasPoint a, CanvasPoint b) => CanvasRect(
    math.min(a.x, b.x),
    math.min(a.y, b.y),
    math.max(a.x, b.x),
    math.max(a.y, b.y),
  );

  final double left, top, right, bottom;

  /// Edges included.
  bool contains(CanvasPoint p) =>
      p.x >= left && p.x <= right && p.y >= top && p.y <= bottom;

  /// True when the two share any point, edges included.
  bool overlaps(CanvasRect o) =>
      left <= o.right && o.left <= right && top <= o.bottom && o.top <= bottom;

  CanvasRect inflate(double by) =>
      CanvasRect(left - by, top - by, right + by, bottom + by);

  double get width => right - left;
  double get height => bottom - top;
  CanvasPoint get center => CanvasPoint((left + right) / 2, (top + bottom) / 2);

  CanvasRect union(CanvasRect o) => CanvasRect(
    math.min(left, o.left),
    math.min(top, o.top),
    math.max(right, o.right),
    math.max(bottom, o.bottom),
  );

  @override
  bool operator ==(Object other) =>
      other is CanvasRect &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'CanvasRect($left, $top, $right, $bottom)';
}

/// Where the canvas sits on the screen: `screen = canvas * zoom + pan`.
///
/// [pan] is in screen pixels: the screen position of the canvas origin.
/// Every change returns a new viewport; nothing here knows about Flutter, so
/// the maths is tested in plain Dart.
class CanvasViewport {
  const CanvasViewport({this.pan = const CanvasPoint(0, 0), this.zoom = 1.0});

  factory CanvasViewport.fromView(GraphView view) =>
      CanvasViewport(pan: view.pan, zoom: view.zoom);

  final CanvasPoint pan;
  final double zoom;

  GraphView toView() => GraphView(pan: pan, zoom: zoom);

  CanvasPoint toScreen(CanvasPoint canvas) =>
      CanvasPoint(canvas.x * zoom + pan.x, canvas.y * zoom + pan.y);

  CanvasPoint toCanvas(CanvasPoint screen) =>
      CanvasPoint((screen.x - pan.x) / zoom, (screen.y - pan.y) / zoom);

  /// The part of the canvas a screen of [width] by [height] shows.
  CanvasRect visible(double width, double height) {
    final a = toCanvas(const CanvasPoint(0, 0));
    final b = toCanvas(CanvasPoint(width, height));
    return CanvasRect(a.x, a.y, b.x, b.y);
  }

  /// Moves the canvas by [dx], [dy] screen pixels.
  CanvasViewport panBy(double dx, double dy) =>
      CanvasViewport(pan: CanvasPoint(pan.x + dx, pan.y + dy), zoom: zoom);

  /// Sets the zoom to [newZoom], clamped to [min]..[max], keeping the canvas
  /// point under [focus] (a screen point) where it is on the screen.
  CanvasViewport zoomTo(
    double newZoom,
    CanvasPoint focus, {
    required double min,
    required double max,
  }) {
    final z = newZoom.clamp(min, max).toDouble();
    final under = toCanvas(focus);
    return CanvasViewport(
      pan: CanvasPoint(focus.x - under.x * z, focus.y - under.y * z),
      zoom: z,
    );
  }

  /// Multiplies the zoom by [factor] around [focus]; see [zoomTo].
  CanvasViewport zoomBy(
    double factor,
    CanvasPoint focus, {
    required double min,
    required double max,
  }) => zoomTo(zoom * factor, focus, min: min, max: max);

  /// Zooms by [step] raised to [steps] (negative zooms out), around [focus].
  CanvasViewport zoomSteps(
    double steps,
    CanvasPoint focus, {
    required double step,
    required double min,
    required double max,
  }) => zoomBy(math.pow(step, steps).toDouble(), focus, min: min, max: max);

  /// Shows all of [content] in a screen of [width] by [height], with
  /// [padding] pixels free on each side. The zoom is clamped to [min]..[max]
  /// and never goes above [fitMax], so a tiny graph is not blown up.
  /// With no content the view goes back to 100% at the origin.
  static CanvasViewport fit(
    CanvasRect? content,
    double width,
    double height, {
    required double min,
    required double max,
    double padding = 40,
    double fitMax = 1.0,
  }) {
    if (content == null) return const CanvasViewport();
    final w = math.max(width - 2 * padding, 1.0);
    final h = math.max(height - 2 * padding, 1.0);
    var z = math.min(
      content.width <= 0 ? double.infinity : w / content.width,
      content.height <= 0 ? double.infinity : h / content.height,
    );
    if (z.isInfinite) z = 1.0;
    z = math.min(z, fitMax).clamp(min, max).toDouble();
    final c = content.center;
    return CanvasViewport(
      pan: CanvasPoint(width / 2 - c.x * z, height / 2 - c.y * z),
      zoom: z,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CanvasViewport && other.pan == pan && other.zoom == zoom;

  @override
  int get hashCode => Object.hash(pan, zoom);

  @override
  String toString() => 'CanvasViewport(pan: $pan, zoom: $zoom)';
}

/// Which grid lines to draw at a zoom, so lines never crowd together.
class GridLevel {
  const GridLevel({
    required this.minorSpacing,
    required this.majorSpacing,
    required this.minorOpacity,
  });

  /// Canvas units between minor lines: the grid spacing, doubled until the
  /// lines are at least [minGap] screen pixels apart.
  final double minorSpacing;

  /// Canvas units between major lines: every fifth minor line.
  final double majorSpacing;

  /// 0..1. Minor lines fade in as they move from [minGap] to twice that
  /// apart, so they thin out smoothly instead of popping.
  final double minorOpacity;

  static const majorEvery = 5;

  static GridLevel at(double zoom, double spacing, {double minGap = 8}) {
    var s = spacing;
    while (s * zoom < minGap) {
      s *= 2;
    }
    final gap = s * zoom;
    final opacity = ((gap - minGap) / minGap).clamp(0.0, 1.0).toDouble();
    return GridLevel(
      minorSpacing: s,
      majorSpacing: s * majorEvery,
      minorOpacity: opacity,
    );
  }
}

/// What left drag on empty canvas and the wheel do.
enum DragStyle {
  /// Left drag pans, the wheel zooms (the default, like ComfyUI and Node-RED).
  pan,

  /// Left drag draws a selection box, the wheel pans, Ctrl+wheel zooms
  /// (like design tools).
  select,
}

/// The canvas settings in the form the canvas uses them.
class CanvasPrefs {
  const CanvasPrefs({
    this.zoomMin = 0.1,
    this.zoomMax = 3.0,
    this.zoomStep = 1.1,
    this.gridSpacing = 20,
    this.dragStyle = DragStyle.pan,
    this.snapAlways = false,
    this.nodesWarning = 500,
    this.detailZoom = 0.5,
    this.linkSnap = 20,
    this.minimap = true,
  });

  /// Reads the `canvas.*` settings from [store] (see `canvasSettings`).
  factory CanvasPrefs.fromStore(SettingsStore store) {
    final lo = (store.value('canvas.zoom_min') as num) / 100;
    final hi = (store.value('canvas.zoom_max') as num) / 100;
    return CanvasPrefs(
      zoomMin: math.min(lo, hi).toDouble(),
      zoomMax: math.max(lo, hi).toDouble(),
      zoomStep: (store.value('canvas.zoom_step') as num).toDouble(),
      gridSpacing: (store.value('canvas.grid_spacing') as num).toDouble(),
      dragStyle: DragStyle.values.byName(
        store.value('canvas.drag_style') as String,
      ),
      snapAlways: store.value('canvas.snap_always') as bool,
      nodesWarning: store.value('canvas.nodes_warning') as int,
      detailZoom: (store.value('canvas.detail_zoom') as num) / 100,
      linkSnap: (store.value('canvas.link_snap') as num).toDouble(),
      minimap: store.value('canvas.minimap') as bool,
    );
  }

  final double zoomMin, zoomMax, zoomStep, gridSpacing;
  final DragStyle dragStyle;

  /// Moved nodes always land on the grid (else only with Shift held).
  final bool snapAlways;

  /// Above this many nodes the canvas shows a note that it may slow down.
  final int nodesWarning;

  /// Below this zoom nodes are drawn as plain boxes (no text or controls).
  final double detailZoom;

  /// A dragged link joins a fitting socket within this many screen pixels.
  final double linkSnap;

  /// Shows the small map of the whole graph in a corner.
  final bool minimap;

  @override
  bool operator ==(Object other) =>
      other is CanvasPrefs &&
      other.zoomMin == zoomMin &&
      other.zoomMax == zoomMax &&
      other.zoomStep == zoomStep &&
      other.gridSpacing == gridSpacing &&
      other.dragStyle == dragStyle &&
      other.snapAlways == snapAlways &&
      other.nodesWarning == nodesWarning &&
      other.detailZoom == detailZoom &&
      other.linkSnap == linkSnap &&
      other.minimap == minimap;

  @override
  int get hashCode => Object.hash(
    zoomMin,
    zoomMax,
    zoomStep,
    gridSpacing,
    dragStyle,
    snapAlways,
    nodesWarning,
    detailZoom,
    linkSnap,
    minimap,
  );
}
