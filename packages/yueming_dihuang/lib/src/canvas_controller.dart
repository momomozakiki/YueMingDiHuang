import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/foundation.dart';

/// Holds where the canvas is looking and the canvas settings. The canvas
/// widget changes it as you pan and zoom; an app can change it too (zoom
/// buttons, opening a file, an agent moving the view).
class CanvasController extends ChangeNotifier {
  CanvasController({
    this._viewport = const CanvasViewport(),
    this._prefs = const CanvasPrefs(),
    this.contentBounds,
  });

  CanvasViewport _viewport;
  CanvasPrefs _prefs;

  /// The canvas area the graph covers, for fit. Null, or returning null,
  /// means an empty graph.
  CanvasRect? Function()? contentBounds;

  /// The size of the canvas on screen, set by the widget on each layout.
  /// Zooming with no pointer (keys, buttons) centres on it.
  double viewWidth = 0, viewHeight = 0;

  CanvasViewport get viewport => _viewport;
  set viewport(CanvasViewport v) {
    if (v == _viewport) return;
    _viewport = v;
    notifyListeners();
  }

  CanvasPrefs get prefs => _prefs;

  /// New settings; the zoom is pulled into the new range if it is outside.
  set prefs(CanvasPrefs p) {
    if (p == _prefs) return;
    _prefs = p;
    final z = _viewport.zoom;
    if (z < p.zoomMin || z > p.zoomMax) {
      _viewport = _viewport.zoomTo(z, _center, min: p.zoomMin, max: p.zoomMax);
    }
    notifyListeners();
  }

  CanvasPoint get _center => CanvasPoint(viewWidth / 2, viewHeight / 2);

  void panBy(double dx, double dy) => viewport = _viewport.panBy(dx, dy);

  /// Zooms by [steps] of the zoom step setting (positive zooms in), around
  /// [focus] or the middle of the view.
  void zoomSteps(double steps, {CanvasPoint? focus}) =>
      viewport = _viewport.zoomSteps(
        steps,
        focus ?? _center,
        step: _prefs.zoomStep,
        min: _prefs.zoomMin,
        max: _prefs.zoomMax,
      );

  void zoomBy(double factor, {CanvasPoint? focus}) =>
      viewport = _viewport.zoomBy(
        factor,
        focus ?? _center,
        min: _prefs.zoomMin,
        max: _prefs.zoomMax,
      );

  void zoomTo(double zoom, {CanvasPoint? focus}) => viewport = _viewport.zoomTo(
    zoom,
    focus ?? _center,
    min: _prefs.zoomMin,
    max: _prefs.zoomMax,
  );

  /// Back to 100%, keeping the middle of the view where it is.
  void resetZoom() => zoomTo(1);

  /// Shows the whole graph; with no graph, 100% at the origin.
  void fit() => viewport = CanvasViewport.fit(
    contentBounds?.call(),
    viewWidth,
    viewHeight,
    min: _prefs.zoomMin,
    max: _prefs.zoomMax,
  );
}
