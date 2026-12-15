import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/foundation.dart';

/// Holds what the canvas shows and what is picked: the view (pan and zoom),
/// the canvas settings, and, when a graph is attached, the selection, the
/// drawing order and node layouts. The canvas widget changes it as you work;
/// an app can change it too (zoom buttons, opening a file, an agent).
///
/// Every change to the graph itself goes through the attached
/// [GraphEditor] as a command, so it can be undone and is logged with its
/// author. The selection and drawing order are view state and are not
/// saved with the graph.
class CanvasController extends ChangeNotifier {
  CanvasController({
    this._viewport = const CanvasViewport(),
    this._prefs = const CanvasPrefs(),
    this._contentBounds,
    GraphEditor? editor,
  }) {
    if (editor != null) attach(editor);
  }

  CanvasViewport _viewport;
  CanvasPrefs _prefs;
  int _revision = 0;

  /// Goes up by one on every change, so painters know when to repaint.
  int get revision => _revision;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  final CanvasRect? Function()? _contentBounds;

  /// The size of the canvas on screen, set by the widget on each layout.
  /// Zooming with no pointer (keys, buttons) centres on it.
  double viewWidth = 0, viewHeight = 0;

  // ---- the view -----------------------------------------------------------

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

  /// The canvas area to fit: the graph's nodes when a graph is attached.
  CanvasRect? contentBounds() =>
      _contentBounds?.call() ??
      (_editor == null ? null : graphBounds(_layouts.values));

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
    contentBounds(),
    viewWidth,
    viewHeight,
    min: _prefs.zoomMin,
    max: _prefs.zoomMax,
  );

  // ---- the graph ----------------------------------------------------------

  GraphEditor? _editor;
  StreamSubscription<GraphEvent>? _events;
  Map<String, NodeLayout> _layouts = const {};
  Map<String, Node> _laidOut = const {};
  final List<String> _order = [];
  final Set<String> _selected = {};

  /// The graph being shown, or null for an empty canvas.
  GraphEditor? get editor => _editor;

  /// Shows [editor]'s graph. The selection is cleared.
  void attach(GraphEditor? editor) {
    _events?.cancel();
    _editor = editor;
    _selected.clear();
    _order.clear();
    _layouts = const {};
    _laidOut = const {};
    _events = editor?.events.listen((_) => _graphChanged());
    _graphChanged();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  void _graphChanged() {
    final e = _editor;
    if (e == null) {
      _layouts = const {};
    } else {
      // Keep the layout of every node that did not change, so the canvas
      // can keep its widget too.
      final next = <String, NodeLayout>{};
      final seen = <String, Node>{};
      for (final n in e.graph.nodes.values) {
        final old = _layouts[n.id];
        next[n.id] = old != null && identical(_laidOut[n.id], n)
            ? old
            : NodeLayout.of(n, e.types[n.typeId]);
        seen[n.id] = n;
      }
      _layouts = next;
      _laidOut = seen;
      _order.removeWhere((id) => !_layouts.containsKey(id));
      final known = _order.toSet();
      for (final n in e.graph.nodesInOrder) {
        if (!known.contains(n.id)) _order.add(n.id);
      }
      _selected.removeWhere((id) => !_layouts.containsKey(id));
    }
    notifyListeners();
  }

  /// Where each node sits, from the graph as it is now.
  Map<String, NodeLayout> get layouts => _layouts;

  /// Drawing order: the last node is drawn on top.
  List<String> get order => List.unmodifiable(_order);

  Set<String> get selected => Set.unmodifiable(_selected);
  bool isSelected(String id) => _selected.contains(id);

  /// Picks exactly [ids].
  void select(Iterable<String> ids) {
    final next = {
      for (final id in ids)
        if (_layouts.containsKey(id)) id,
    };
    if (setEquals(next, _selected)) return;
    _selected
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  /// Adds [id] to the selection, or takes it out if it is in.
  void toggle(String id) {
    if (!_layouts.containsKey(id)) return;
    if (!_selected.remove(id)) _selected.add(id);
    notifyListeners();
  }

  void selectAll() => select(_layouts.keys);
  void clearSelection() => select(const []);

  /// Draws [ids] on top of the others, keeping their order among themselves.
  void bringToFront(Iterable<String> ids) {
    final move = ids.toSet();
    final front = [
      for (final id in _order)
        if (move.contains(id)) id,
    ];
    if (front.isEmpty) return;
    final rest = [
      for (final id in _order)
        if (!move.contains(id)) id,
    ];
    final next = [...rest, ...front];
    if (listEquals(next, _order)) return;
    _order
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  // ---- dragging nodes -----------------------------------------------------

  CanvasPoint _dragOffset = const CanvasPoint(0, 0);
  bool _dragSnaps = false;
  CanvasRect? _box;

  /// While nodes are dragged: how far (canvas units) the selection has moved.
  CanvasPoint get dragOffset => _dragOffset;

  /// The selection box being drawn, in canvas units, or null.
  CanvasRect? get selectionBox => _box;
  set selectionBox(CanvasRect? box) {
    if (box == _box) return;
    _box = box;
    notifyListeners();
  }

  /// Moves the selection's preview by [dx], [dy] canvas units; nothing is
  /// changed in the graph until [endDrag].
  void dragBy(double dx, double dy, {bool snap = false}) {
    _dragOffset = CanvasPoint(_dragOffset.x + dx, _dragOffset.y + dy);
    _dragSnaps = snap || _prefs.snapAlways;
    notifyListeners();
  }

  /// Where [id] is drawn now: its position plus the drag preview.
  CanvasPoint shownPosition(String id) {
    final at = _layouts[id]!.bounds;
    final base = CanvasPoint(at.left, at.top);
    if (!_selected.contains(id) || _dragOffset == const CanvasPoint(0, 0)) {
      return base;
    }
    final moved = base + _dragOffset;
    return _dragSnaps ? snapToGrid(moved, _prefs.gridSpacing) : moved;
  }

  /// Puts the dragged nodes down: one move command, one undo step.
  void endDrag() {
    final moved = {
      if (_dragOffset != const CanvasPoint(0, 0))
        for (final id in _selected) id: shownPosition(id),
    };
    _dragOffset = const CanvasPoint(0, 0);
    _dragSnaps = false;
    _moveTo(moved, 'Move');
    notifyListeners();
  }

  /// Moves the selection by whole grid steps (arrow keys).
  void nudge(int dx, int dy) {
    final s = _prefs.gridSpacing;
    _moveTo({
      for (final id in _selected)
        id: shownPosition(id) + CanvasPoint(dx * s, dy * s),
    }, 'Nudge');
  }

  void _moveTo(Map<String, CanvasPoint> to, String label) {
    final e = _editor;
    if (e == null || to.isEmpty) return;
    final changed = {
      for (final entry in to.entries)
        if (e.graph.nodes[entry.key]?.position != entry.value)
          entry.key: entry.value,
    };
    if (changed.isEmpty) return;
    e.applyOne(MoveNodes(changed), label: label);
  }

  // ---- other edits --------------------------------------------------------

  /// Deletes the selected nodes and their links: one undo step.
  void deleteSelection() {
    final e = _editor;
    if (e == null || _selected.isEmpty) return;
    final ids = [
      for (final n in e.graph.nodesInOrder)
        if (_selected.contains(n.id)) n.id,
    ];
    e.applyOne(RemoveItems(nodes: ids), label: 'Delete');
  }

  /// Collapses the given nodes, or opens them all if all are collapsed.
  void toggleCollapsed(Iterable<String> ids) {
    final e = _editor;
    if (e == null) return;
    final nodes = [
      for (final id in ids)
        if (e.graph.nodes[id] != null) e.graph.nodes[id]!,
    ];
    if (nodes.isEmpty) return;
    final collapse = nodes.any((n) => !n.collapsed);
    e.apply([
      for (final n in nodes)
        if (n.collapsed != collapse) SetCollapsed(n.id, collapse),
    ], label: collapse ? 'Collapse' : 'Expand');
  }

  /// Sets one setting of one node (null goes back to the default).
  List<GraphProblem> setSetting(String node, String key, Object? value) {
    final e = _editor;
    if (e == null) return const [];
    return e
        .applyOne(SetSetting(node, key, value), label: 'Change $key')
        .problems;
  }

  void undo() => _editor?.undo();
  void redo() => _editor?.redo();
}
