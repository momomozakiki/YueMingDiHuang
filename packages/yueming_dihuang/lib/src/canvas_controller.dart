import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_core/dihuang_core.dart' as core show unpackSubgraph;
import 'package:flutter/foundation.dart';

/// One connection a node's connection setting can pick: its [id] (what
/// the graph stores), the [label] shown, and a [detail] line such as the
/// model and address.
class ConnectionOption {
  const ConnectionOption(this.id, this.label, {this.detail = ''});

  final String id;
  final String label;
  final String detail;

  @override
  bool operator ==(Object other) =>
      other is ConnectionOption &&
      other.id == id &&
      other.label == label &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(id, label, detail);
}

/// One tool of a [ServerOption], for the owner to tick.
class ToolOption {
  const ToolOption(
    this.name, {
    required this.digest,
    this.about = '',
    this.reads = true,
    this.allowed = true,
  });

  final String name, digest, about;

  /// False when the server doesn't say that it changes nothing.
  final bool reads;

  /// False when its server may only be read.
  final bool allowed;

  @override
  bool operator ==(Object other) =>
      other is ToolOption &&
      other.name == name &&
      other.digest == digest &&
      other.about == about &&
      other.reads == reads &&
      other.allowed == allowed;

  @override
  int get hashCode => Object.hash(name, digest, about, reads, allowed);
}

/// One MCP server that a box can pick, with its [tools] and the ones that
/// are ticked when it is picked ([start], each with its digest).
class ServerOption extends ConnectionOption {
  const ServerOption(
    super.id,
    super.label, {
    super.detail,
    this.tools = const [],
    this.start = const {},
  });

  final List<ToolOption> tools;
  final Map<String, String> start;

  @override
  bool operator ==(Object other) =>
      other is ServerOption &&
      super == other &&
      listEquals(other.tools, tools) &&
      mapEquals(other.start, start);

  @override
  int get hashCode => Object.hash(super.hashCode, Object.hashAll(tools));
}

/// Asks the owner whether copied nodes from elsewhere may keep [ticks], the
/// tools that are ticked in them; true keeps them.
typedef AskTicks = Future<bool> Function(List<TickedTool> ticks);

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
    _selectedGroup = null;
    _groupDrag = null;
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
    _disposed = true;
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
            : NodeLayout.of(n, e.types.typeOf(n));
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
      if (_selectedGroup != null &&
          !e.graph.groups.containsKey(_selectedGroup)) {
        _selectedGroup = null;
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
        _selectedPoint == null &&
        _selectedGroup == null) {
      return;
    }
    _selected
      ..clear()
      ..addAll(next);
    _selectedLinks.clear();
    _selectedPoint = null;
    _selectedGroup = null;
    notifyListeners();
  }

  /// Adds [id] to the selection, or takes it out if it is in.
  void toggle(String id) {
    if (!_layouts.containsKey(id)) return;
    if (!_selected.remove(id)) _selected.add(id);
    _selectedLinks.clear();
    _selectedPoint = null;
    _selectedGroup = null;
    notifyListeners();
  }

  void selectAll() => select(_layouts.keys);
  void clearSelection() => select(const []);

  /// Whether anything (node, link, reroute point or group) is picked.
  bool get hasSelection =>
      _selected.isNotEmpty ||
      _selectedLinks.isNotEmpty ||
      _selectedPoint != null ||
      _selectedGroup != null;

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
    final group = _groupDrag;
    if (group != null) {
      return group.nodes.contains(id) ? base + _groupOffset() : base;
    }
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
    final group = _selectedGroup;
    if (group != null) {
      _selectedGroup = null;
      e.applyOne(RemoveItems(groups: [group]), label: 'Delete group');
      return;
    }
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

  // ---- runs ---------------------------------------------------------------

  Map<String, NodeRunState> _runStates = const {};

  /// Where each node is in the current or last run, by node id. Not part of
  /// the graph and not undone: the app sets it while a run goes.
  Map<String, NodeRunState> get runStates => _runStates;

  /// Sets one node's run state; nodes drawn again pick it up.
  void setRunState(String nodeId, NodeRunState state) {
    _runStates = Map.unmodifiable({..._runStates, nodeId: state});
    notifyListeners();
  }

  /// Shows [states] in place of every run state, such as when the app
  /// opens a subgraph and shows that level's part of a run.
  void replaceRunStates(Map<String, NodeRunState> states) {
    _runStates = Map.unmodifiable(states);
    notifyListeners();
  }

  /// Forgets every run state, as before the first run.
  void clearRunStates() {
    if (_runStates.isEmpty) return;
    _runStates = const {};
    notifyListeners();
  }

  // ---- connections ------------------------------------------------------

  List<ConnectionOption> _connections = const [];

  /// The connections a connection setting can pick from, in the order the
  /// picker lists them. The app sets these from its connection library.
  List<ConnectionOption> get connectionOptions => _connections;
  set connectionOptions(List<ConnectionOption> v) {
    _connections = List.unmodifiable(v);
    notifyListeners();
  }

  /// The MCP servers a box can pick from.
  List<ServerOption> get serverOptions => _servers;
  List<ServerOption> _servers = const [];
  set serverOptions(List<ServerOption> v) {
    _servers = List.unmodifiable(v);
    notifyListeners();
  }

  /// Picks MCP server [id] for a box, with the tools it starts with, as one
  /// undo step. Picking the one it has changes nothing.
  List<GraphProblem> pickServer(String node, String key, String id) {
    final e = _editor;
    final n = e?.graph.nodes[node];
    if (e == null || n == null || n.settings[key] == id) return const [];
    final s = _servers.where((s) => s.id == id).firstOrNull;
    return e
        .apply(
          [
            SetSetting(node, key, id),
            for (final t
                in e.types.typeOf(n)?.settings ?? const <SettingSpec>[])
              if (t.kind == SettingKind.tools)
                // One that takes a single tool is for the owner to pick.
                SetSetting(
                  node,
                  t.key,
                  t.max == 1
                      ? const <String, String>{}
                      : s?.start ?? const <String, String>{},
                ),
          ],
          author: Author.owner,
          label: 'Pick an MCP server',
        )
        .problems;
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

  // ---- adding, copy and paste ------------------------------------------

  /// Where the mouse last was over the canvas (canvas units), for pasting.
  CanvasPoint? pointer;

  /// The middle of the view, canvas units.
  CanvasPoint get viewCenter => _viewport.toCanvas(_center);

  /// Adds a node of [type] with its top left corner at [at] and picks it.
  String? addNode(NodeType type, CanvasPoint at) {
    final e = _editor;
    if (e == null) return null;
    final r = e.applyOne(AddNode(type.typeId, at), label: 'Add ${type.title}');
    if (r.problems.isNotEmpty) return null;
    final id = r.created.single;
    select([id]);
    return id;
  }

  /// Adds a node of [type] in the middle of the view, a grid step further
  /// down and right while another node already starts at that spot, so
  /// nodes added one after another don't hide each other.
  String? addNodeInView(NodeType type) {
    final e = _editor;
    if (e == null) return null;
    final step = _prefs.gridSpacing;
    var at = snapToGrid(
      CanvasPoint(viewCenter.x - 90, viewCenter.y - 40),
      step,
    );
    final taken = {for (final n in e.graph.nodes.values) n.position};
    for (var i = 0; i < 50 && taken.contains(at); i++) {
      at = CanvasPoint(at.x + step, at.y + step);
    }
    return addNode(type, at);
  }

  /// The last copy, kept in case the system clipboard can't be read.
  String? get lastCopy => _copies.lastOrNull;

  /// The copies made here since the app started, the newest last. Only these
  /// bring the ticks of their tools along without a question.
  final _copies = <String>[];
  static const _copiesKept = 20;

  /// Asks about ticked tools in nodes copied elsewhere; null pastes them with
  /// nothing ticked.
  AskTicks? askTicks;

  /// The selected nodes as clipboard text, or null when none is picked.
  String? copySelection() {
    final e = _editor;
    if (e == null || _selected.isEmpty) return null;
    final text = copyNodesText(e.graph, _selected);
    _copies
      ..remove(text)
      ..add(text);
    if (_copies.length > _copiesKept) _copies.removeAt(0);
    return text;
  }

  /// Copies, then deletes the selected nodes: one undo step for the delete.
  String? cutSelection() {
    final text = copySelection();
    if (text != null) deleteSelection();
    return text;
  }

  /// Pastes clipboard [text] with its top left corner at [at] (the mouse,
  /// else the middle of the view) and picks the new nodes. With
  /// [keepIncoming] links into the copied nodes from nodes still in the
  /// graph are made again. Returns the new node ids, or null when [text] is
  /// not copied nodes. Tools ticked in a text that wasn't copied here come
  /// unticked; [pasteAsking] asks the owner about them.
  List<String>? paste(
    String? text, {
    CanvasPoint? at,
    bool keepIncoming = false,
  }) {
    final clip = readClip(text);
    if (clip == null) return null;
    return _paste(
      clip,
      keepTicks: _copies.contains(text),
      at: at,
      keepIncoming: keepIncoming,
    );
  }

  bool _asking = false, _disposed = false;

  /// As [paste], but asks with [askTicks] first when [text] wasn't copied here
  /// and has tools ticked. Pastes nothing when another graph or another level
  /// of it is on show by the time the answer comes.
  Future<List<String>?> pasteAsking(
    String? text, {
    bool keepIncoming = false,
  }) async {
    final e = _editor, ask = askTicks, clip = readClip(text);
    if (e == null || clip == null || _asking) return null;
    final at = pointer ?? viewCenter;
    final ticks = ask == null || _copies.contains(text)
        ? const <TickedTool>[]
        : ticksInClip(clip, e.types);
    if (ticks.isEmpty) return paste(text, at: at, keepIncoming: keepIncoming);
    _asking = true;
    final bool keep;
    try {
      keep = await ask!(ticks);
    } finally {
      _asking = false;
    }
    if (_disposed || !identical(e, _editor)) return null;
    return _paste(clip, keepTicks: keep, at: at, keepIncoming: keepIncoming);
  }

  List<String>? _paste(
    Map<String, Object?> clip, {
    required bool keepTicks,
    CanvasPoint? at,
    bool keepIncoming = false,
  }) {
    final e = _editor;
    if (e == null) return null;
    final plan = planPaste(
      e.graph,
      e.types,
      keepTicks ? clip : clipWithoutTicks(clip),
      at ?? pointer ?? viewCenter,
      keepIncoming: keepIncoming,
    );
    if (plan.nodes.isEmpty) return const [];
    final r = e.apply(plan.commands, label: 'Paste');
    if (r.problems.isNotEmpty) return null;
    select(plan.nodes);
    bringToFront(plan.nodes);
    return plan.nodes;
  }

  /// Copies the selected nodes next to themselves (one grid step down and
  /// right), with the links between them; the copies are picked.
  List<String>? duplicate() {
    final e = _editor;
    if (e == null || _selected.isEmpty) return null;
    final box = graphBounds([for (final id in _selected) _layouts[id]!])!;
    final step = _prefs.gridSpacing;
    return _paste(
      copyNodes(e.graph, _selected),
      keepTicks: true,
      at: CanvasPoint(box.left + step, box.top + step),
    );
  }

  // ---- subgraphs ------------------------------------------------------

  /// Turns the selected nodes into one Subgraph node in their place (links
  /// that cross the edge become its inputs and outputs) and picks it. One
  /// undo step. Returns the new node's id.
  String? makeSubgraph() {
    final e = _editor;
    if (e == null || _selected.isEmpty) return null;
    final commands = collapseToSubgraph(e.graph, e.types, _selected);
    if (commands == null) return null;
    final r = e.apply(commands, label: 'Make subgraph');
    if (!r.applied) return null;
    final id = r.created.first;
    select([id]);
    return id;
  }

  /// Puts the nodes inside Subgraph [id] back in its place and picks them.
  /// One undo step. Returns their ids.
  List<String>? unpackSubgraph(String id) {
    final e = _editor;
    if (e == null) return null;
    final commands = core.unpackSubgraph(e.graph, e.types, id);
    if (commands == null) return null;
    final r = e.apply(commands, label: 'Unpack subgraph');
    if (!r.applied) return null;
    final made = [
      for (final c in commands)
        if (c is RestoreItems) ...[for (final n in c.nodes) n.id],
    ];
    select(made);
    return made;
  }

  // ---- groups ---------------------------------------------------------

  String? _selectedGroup;
  ({String id, List<String> nodes, CanvasRect box})? _groupDrag;
  CanvasPoint _groupRaw = const CanvasPoint(0, 0);
  bool _groupSnaps = false;
  ({String id, CanvasRect box})? _groupResize;

  /// The picked group, or null.
  String? get selectedGroup => _selectedGroup;

  void selectGroup(String id) {
    if (_editor?.graph.groups[id] == null) return;
    _selected.clear();
    _selectedLinks.clear();
    _selectedPoint = null;
    _selectedGroup = id;
    notifyListeners();
  }

  /// Puts a group around the selected nodes and picks it.
  String? groupSelection({String title = 'Group'}) {
    final e = _editor;
    if (e == null || _selected.isEmpty) return null;
    final box = groupBoxAround([for (final id in _selected) _layouts[id]!]);
    final r = e.applyOne(AddGroup(title, box), label: 'Group');
    if (r.problems.isNotEmpty) return null;
    selectGroup(r.created.single);
    return r.created.single;
  }

  /// Where a group is drawn now, following a drag or resize.
  CanvasRect groupShown(Group g) {
    final resize = _groupResize;
    if (resize != null && resize.id == g.id) return resize.box;
    final drag = _groupDrag;
    if (drag == null || drag.id != g.id) return g.box;
    final o = _groupOffset();
    return CanvasRect(
      g.box.left + o.x,
      g.box.top + o.y,
      g.box.right + o.x,
      g.box.bottom + o.y,
    );
  }

  CanvasPoint _groupOffset() {
    final drag = _groupDrag;
    if (drag == null) return const CanvasPoint(0, 0);
    if (!_groupSnaps) return _groupRaw;
    final corner = CanvasPoint(drag.box.left, drag.box.top);
    final snapped = snapToGrid(corner + _groupRaw, _prefs.gridSpacing);
    return CanvasPoint(snapped.x - corner.x, snapped.y - corner.y);
  }

  /// Starts dragging a group by its title bar: it carries the nodes whose
  /// middle is inside it.
  void startGroupDrag(String id) {
    final g = _editor?.graph.groups[id];
    if (g == null) return;
    _groupDrag = (id: id, nodes: nodesInGroup(g, _layouts), box: g.box);
    _groupRaw = const CanvasPoint(0, 0);
    selectGroup(id);
  }

  void dragGroupBy(double dx, double dy, {bool snap = false}) {
    if (_groupDrag == null) return;
    _groupRaw = CanvasPoint(_groupRaw.x + dx, _groupRaw.y + dy);
    _groupSnaps = snap || _prefs.snapAlways;
    notifyListeners();
  }

  /// Puts the group and its nodes down: one undo step.
  void endGroupDrag() {
    final drag = _groupDrag;
    final e = _editor;
    if (drag == null || e == null) return;
    final o = _groupOffset();
    final to = {for (final id in drag.nodes) id: shownPosition(id)};
    _groupDrag = null;
    _groupRaw = const CanvasPoint(0, 0);
    _groupSnaps = false;
    if (o != const CanvasPoint(0, 0)) {
      final b = drag.box;
      e.apply([
        if (to.isNotEmpty) MoveNodes(to),
        SetGroup(
          drag.id,
          box: CanvasRect(
            b.left + o.x,
            b.top + o.y,
            b.right + o.x,
            b.bottom + o.y,
          ),
        ),
      ], label: 'Move group');
    }
    notifyListeners();
  }

  /// Lets go of a group drag or resize without changing anything.
  void cancelGroupDrag() {
    if (_groupDrag == null && _groupResize == null) return;
    _groupDrag = null;
    _groupResize = null;
    _groupRaw = const CanvasPoint(0, 0);
    _groupSnaps = false;
    notifyListeners();
  }

  /// Smallest size a group can be resized to.
  static const minGroupWidth = 120.0, minGroupHeight = 70.0;

  /// Shows a group's bottom right corner at [corner] while it is resized.
  void resizeGroup(String id, CanvasPoint corner) {
    final g = _editor?.graph.groups[id];
    if (g == null) return;
    final b = g.box;
    _groupResize = (
      id: id,
      box: CanvasRect(
        b.left,
        b.top,
        corner.x < b.left + minGroupWidth ? b.left + minGroupWidth : corner.x,
        corner.y < b.top + minGroupHeight ? b.top + minGroupHeight : corner.y,
      ),
    );
    notifyListeners();
  }

  /// Sets the resized box: one undo step.
  void endResize() {
    final r = _groupResize;
    _groupResize = null;
    final g = r == null ? null : _editor?.graph.groups[r.id];
    if (r != null && g != null && g.box != r.box) {
      _editor!.applyOne(SetGroup(r.id, box: r.box), label: 'Resize group');
    }
    notifyListeners();
  }

  /// Renames a group (empty keeps the old name).
  void renameGroup(String id, String title) {
    final g = _editor?.graph.groups[id];
    final t = title.trim();
    if (g == null || t.isEmpty || t == g.title) return;
    _editor!.applyOne(SetGroup(id, title: t), label: 'Rename group');
  }

  /// The group whose resize corner is at [p], within [radius].
  String? groupCornerAt(CanvasPoint p, double radius) {
    final e = _editor;
    if (e == null) return null;
    for (final g in e.graph.groupsInOrder.reversed) {
      final b = g.box;
      if ((p.x - b.right).abs() <= radius && (p.y - b.bottom).abs() <= radius) {
        return g.id;
      }
    }
    return null;
  }

  /// Puts the middle of the view on [p] (the minimap).
  void centerOn(CanvasPoint p) {
    final now = viewCenter;
    final z = _viewport.zoom;
    panBy((now.x - p.x) * z, (now.y - p.y) * z);
  }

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
    _selectedGroup = null;
    _selectedLinks
      ..clear()
      ..add(id);
    notifyListeners();
  }

  /// Picks one reroute point of one link.
  void selectPoint(String link, int index) {
    _selected.clear();
    _selectedLinks.clear();
    _selectedGroup = null;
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
