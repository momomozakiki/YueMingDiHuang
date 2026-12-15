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
    _selectedLinks.clear();
    _selectedPoint = null;
    _hoverLink = null;
    _link = null;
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
      _selectedLinks.removeWhere((id) => !e.graph.links.containsKey(id));
      if (_hoverLink != null && !e.graph.links.containsKey(_hoverLink)) {
        _hoverLink = null;
      }
      final point = _selectedPoint;
      if (point != null &&
          (e.graph.links[point.link]?.via.length ?? 0) <= point.index) {
        _selectedPoint = null;
      }
    }
    notifyListeners();
  }

  /// Where each node sits, from the graph as it is now.
  Map<String, NodeLayout> get layouts => _layouts;

  /// Drawing order: the last node is drawn on top.
  List<String> get order => List.unmodifiable(_order);

  Set<String> get selected => Set.unmodifiable(_selected);
  bool isSelected(String id) => _selected.contains(id);

  /// Picks exactly the nodes [ids]; any picked link or point is let go.
  void select(Iterable<String> ids) {
    final next = {
      for (final id in ids)
        if (_layouts.containsKey(id)) id,
    };
    if (setEquals(next, _selected) &&
        _selectedLinks.isEmpty &&
        _selectedPoint == null) {
      return;
    }
    _selected
      ..clear()
      ..addAll(next);
    _selectedLinks.clear();
    _selectedPoint = null;
    notifyListeners();
  }

  /// Adds [id] to the selection, or takes it out if it is in.
  void toggle(String id) {
    if (!_layouts.containsKey(id)) return;
    if (!_selected.remove(id)) _selected.add(id);
    _selectedLinks.clear();
    _selectedPoint = null;
    notifyListeners();
  }

  void selectAll() => select(_layouts.keys);
  void clearSelection() => select(const []);

  /// Whether anything (node, link or reroute point) is picked.
  bool get hasSelection =>
      _selected.isNotEmpty ||
      _selectedLinks.isNotEmpty ||
      _selectedPoint != null;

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

  /// Deletes what is picked: the selected nodes with their links, the
  /// selected links, or the selected reroute point. One undo step.
  void deleteSelection() {
    final e = _editor;
    if (e == null) return;
    final point = _selectedPoint;
    if (point != null) {
      final link = e.graph.links[point.link];
      _selectedPoint = null;
      if (link == null) return;
      e.applyOne(
        SetLinkVia(link.id, [...link.via]..removeAt(point.index)),
        label: 'Remove reroute point',
      );
      return;
    }
    if (_selected.isEmpty && _selectedLinks.isEmpty) return;
    final nodes = [
      for (final n in e.graph.nodesInOrder)
        if (_selected.contains(n.id)) n.id,
    ];
    final links = [
      for (final l in e.graph.linksInOrder)
        if (_selectedLinks.contains(l.id) &&
            !nodes.contains(l.from.node) &&
            !nodes.contains(l.to.node))
          l.id,
    ];
    e.applyOne(
      RemoveItems(nodes: nodes, links: links),
      label: nodes.isEmpty ? 'Delete link' : 'Delete',
    );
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

  // ---- links --------------------------------------------------------------

  final Set<String> _selectedLinks = {};
  ({String link, int index})? _selectedPoint;
  String? _hoverLink;
  LinkDrag? _link;
  ({String link, List<CanvasPoint> via})? _viaPreview;
  List<CanvasPoint>? _cut;

  Set<String> get selectedLinks => Set.unmodifiable(_selectedLinks);

  /// The reroute point that is picked: which link and which of its points.
  ({String link, int index})? get selectedPoint => _selectedPoint;

  /// The link under the mouse, which shows its × button.
  String? get hoverLink => _hoverLink;
  set hoverLink(String? id) {
    if (id == _hoverLink) return;
    _hoverLink = id;
    notifyListeners();
  }

  /// Picks exactly the link [id], letting go of nodes.
  void selectLink(String id) {
    if (_editor?.graph.links[id] == null) return;
    _selected.clear();
    _selectedPoint = null;
    _selectedLinks
      ..clear()
      ..add(id);
    notifyListeners();
  }

  /// Picks one reroute point of one link.
  void selectPoint(String link, int index) {
    _selected.clear();
    _selectedLinks.clear();
    _selectedPoint = (link: link, index: index);
    notifyListeners();
  }

  /// The link being drawn or moved, or null.
  LinkDrag? get linkDrag => _link;

  /// The points of a link while one of them is dragged.
  List<CanvasPoint> viaOf(Link link) =>
      _viaPreview?.link == link.id ? _viaPreview!.via : link.via;

  /// The stroke of a link cut in progress (Ctrl+right drag), canvas units.
  List<CanvasPoint>? get cutStroke => _cut;

  /// Where a socket's dot is drawn now, following a node drag.
  CanvasPoint socketShown(SocketHit s) {
    final l = _layouts[s.ref.node];
    if (l == null) return s.center;
    final at = shownPosition(s.ref.node);
    return CanvasPoint(
      s.center.x + at.x - l.bounds.left,
      s.center.y + at.y - l.bounds.top,
    );
  }

  /// The socket at [p] (canvas units) within [radius], or null. A
  /// collapsed node's sockets can't be grabbed: its title bar is too small
  /// to hold both them and the collapse arrow; open it to link.
  SocketHit? socketNear(CanvasPoint p, double radius) =>
      socketAt(p, _layouts, radius, where: _open);

  bool _open(SocketHit s) =>
      _editor?.graph.nodes[s.ref.node]?.collapsed == false;

  /// Starts drawing a new link from [start].
  void startLink(SocketHit start, CanvasPoint pointer) {
    _link = LinkDrag._([start], const [], const [], pointer, false);
    notifyListeners();
  }

  /// Picks up existing links to move one end. [keep] is the end that stays:
  /// for a link picked up from its input, its output; for Ctrl+drag from an
  /// output, each link's input. The links stay in the graph until the drop.
  void startMove(
    List<String> links, {
    required bool keepOutputs,
    required CanvasPoint pointer,
  }) {
    final e = _editor;
    if (e == null || links.isEmpty) return;
    final anchors = <SocketHit>[];
    final via = <List<CanvasPoint>>[];
    for (final id in links) {
      final l = e.graph.links[id]!;
      final ref = keepOutputs ? l.from : l.to;
      final layout = _layouts[ref.node];
      final center = layout == null
          ? pointer
          : (keepOutputs
                    ? layout.outputs[ref.socket]
                    : layout.inputs[ref.socket]) ??
                pointer;
      anchors.add(SocketHit(ref, !keepOutputs, center));
      via.add(l.via);
    }
    _link = LinkDrag._(anchors, links, via, pointer, true);
    notifyListeners();
  }

  /// Whether the link being dragged could end at [s].
  bool fits(SocketHit s) {
    final drag = _link;
    final e = _editor;
    if (drag == null || e == null || !_open(s)) return false;
    return drag.anchors.every((a) => canJoin(e.graph, e.types, a, s));
  }

  /// Moves the loose end to [pointer]; it snaps to a fitting socket within
  /// [radius] canvas units.
  void dragLinkTo(CanvasPoint pointer, double radius) {
    final drag = _link;
    if (drag == null) return;
    drag.pointer = pointer;
    drag.target = socketAt(pointer, _layouts, radius, where: fits);
    notifyListeners();
  }

  /// Drops the dragged link. On a fitting socket it links (one undo step,
  /// replacing any link already in that input). A moved link dropped on
  /// empty canvas is taken off; a new one returns where it was dropped, so
  /// the canvas can offer node types to add there, already linked.
  LinkDrop? endLink() {
    final drag = _link;
    final e = _editor;
    _link = null;
    if (drag == null || e == null) {
      notifyListeners();
      return null;
    }
    final target = drag.target;
    LinkDrop? drop;
    final unchanged =
        target != null &&
        drag.moving &&
        drag.moved.every((id) {
          final l = e.graph.links[id];
          return l != null && (target.isInput ? l.to : l.from) == target.ref;
        });
    if (unchanged) {
      // Dropped back where it was.
    } else if (target != null) {
      e.apply([
        if (drag.moving) RemoveItems(links: drag.moved),
        for (var i = 0; i < drag.anchors.length; i++)
          () {
            final pair = linkBetween(drag.anchors[i], target)!;
            return AddLink(
              pair.from,
              pair.to,
              via: drag.moving ? drag.via[i] : const [],
            );
          }(),
      ], label: drag.moving ? 'Move link' : 'Link');
    } else if (drag.moving) {
      if (drag.anchors.first.isInput) {
        // Ctrl+drag from an output let go in space: nothing changes.
      } else {
        e.applyOne(RemoveItems(links: drag.moved), label: 'Detach link');
      }
    } else {
      drop = LinkDrop(drag.anchors.single, drag.pointer);
    }
    notifyListeners();
    return drop;
  }

  /// Drops the dragged link with no change.
  void cancelLink() {
    if (_link == null) return;
    _link = null;
    notifyListeners();
  }

  /// Adds a node of [type] with the socket [socket] at [at], linked to the
  /// socket the link was dragged from: one undo step.
  String? addLinked(LinkDrop drop, NodeType type, String socket) {
    final e = _editor;
    if (e == null) return null;
    final input = !drop.from.isInput;
    final probe = NodeLayout.of(
      Node(id: '_', typeId: type.typeId, position: const CanvasPoint(0, 0)),
      type,
    );
    final offset =
        (input ? probe.inputs[socket] : probe.outputs[socket]) ??
        const CanvasPoint(0, 0);
    final id = e.graph.nextNodeId;
    final ref = SocketRef(id, socket);
    final r = e.apply([
      AddNode(
        type.typeId,
        CanvasPoint(drop.at.x - offset.x, drop.at.y - offset.y),
      ),
      input ? AddLink(drop.from.ref, ref) : AddLink(ref, drop.from.ref),
    ], label: 'Add ${type.title}');
    if (r.problems.isNotEmpty) return null;
    select([id]);
    return id;
  }

  /// Adds a reroute point to [link] at [at]; returns its index.
  int? addPoint(String link, CanvasPoint at) {
    final e = _editor;
    final l = e?.graph.links[link];
    if (e == null || l == null) return null;
    final path = linkPath(l, _layouts);
    final index = path == null ? l.via.length : path.insertIndexFor(at);
    e.applyOne(
      SetLinkVia(link, [...l.via]..insert(index, at)),
      label: 'Add reroute point',
    );
    selectPoint(link, index);
    return index;
  }

  /// The reroute point near [p] within [radius]: link and index.
  ({String link, int index})? pointNear(CanvasPoint p, double radius) {
    final e = _editor;
    if (e == null) return null;
    for (final l in e.graph.linksInOrder.reversed) {
      for (var i = 0; i < l.via.length; i++) {
        final v = l.via[i];
        final dx = v.x - p.x, dy = v.y - p.y;
        if (dx * dx + dy * dy <= radius * radius) return (link: l.id, index: i);
      }
    }
    return null;
  }

  /// Shows a reroute point at [at] while it is dragged.
  void dragPoint(String link, int index, CanvasPoint at, {bool snap = false}) {
    final l = _editor?.graph.links[link];
    if (l == null) return;
    final via = [...viaOf(l)];
    via[index] = snap || _prefs.snapAlways
        ? snapToGrid(at, _prefs.gridSpacing)
        : at;
    _viaPreview = (link: link, via: via);
    notifyListeners();
  }

  /// Drops a reroute point drag with no change.
  void cancelPoint() {
    if (_viaPreview == null) return;
    _viaPreview = null;
    notifyListeners();
  }

  /// Puts a dragged reroute point down: one undo step.
  void endPoint() {
    final preview = _viaPreview;
    _viaPreview = null;
    if (preview != null) {
      final l = _editor?.graph.links[preview.link];
      if (l != null && !listEquals(l.via, preview.via)) {
        _editor!.applyOne(
          SetLinkVia(preview.link, preview.via),
          label: 'Move reroute point',
        );
      }
    }
    notifyListeners();
  }

  /// The link near [p] within [radius] canvas units, or null.
  String? linkNear(CanvasPoint p, double radius) {
    final e = _editor;
    if (e == null) return null;
    return linkAt(p, e.graph, _layouts, radius);
  }

  /// Starts a cut stroke at [p].
  void startCut(CanvasPoint p) {
    _cut = [p];
    notifyListeners();
  }

  void cutTo(CanvasPoint p) {
    final cut = _cut;
    if (cut == null) return;
    _cut = [...cut, p];
    notifyListeners();
  }

  /// Removes every link the stroke crossed: one undo step.
  void endCut() {
    final cut = _cut;
    final e = _editor;
    _cut = null;
    if (cut != null && e != null) {
      final hit = <String>{};
      for (var i = 0; i + 1 < cut.length; i++) {
        hit.addAll(linksCrossed(cut[i], cut[i + 1], e.graph, _layouts));
      }
      if (hit.isNotEmpty) {
        e.applyOne(
          RemoveItems(
            links: [
              for (final l in e.graph.linksInOrder)
                if (hit.contains(l.id)) l.id,
            ],
          ),
          label: 'Cut links',
        );
      }
    }
    notifyListeners();
  }

  /// Removes one link (its × button).
  void removeLink(String id) {
    final e = _editor;
    if (e?.graph.links[id] == null) return;
    e!.applyOne(RemoveItems(links: [id]), label: 'Delete link');
  }
}

/// A link being drawn or moved. [anchors] are the ends that stay put; the
/// other end follows the pointer and snaps to [target].
class LinkDrag {
  LinkDrag._(this.anchors, this.moved, this.via, this.pointer, this.moving);

  final List<SocketHit> anchors;

  /// Links being moved (empty for a new link), and their reroute points.
  final List<String> moved;
  final List<List<CanvasPoint>> via;
  final bool moving;

  /// The loose end, canvas units.
  CanvasPoint pointer;

  /// The fitting socket the loose end snapped to, or null.
  SocketHit? target;

  /// Where the loose end is drawn: on the target's dot, else the pointer.
  CanvasPoint get end => target?.center ?? pointer;
}

/// A new link let go on empty canvas: where it came from and where it fell.
class LinkDrop {
  const LinkDrop(this.from, this.at);
  final SocketHit from;
  final CanvasPoint at;
}
