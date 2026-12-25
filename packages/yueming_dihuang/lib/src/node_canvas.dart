import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart';
import 'canvas_theme.dart';
import 'grid_painter.dart';
import 'groups_painter.dart';
import 'links_painter.dart';
import 'node_search.dart';
import 'node_view.dart';
import 'nodes_painter.dart';

/// The node canvas: grid, nodes, selection, pan and zoom.
///
/// Mouse on empty canvas: left drag pans (with the `select` drag style it
/// draws a selection box), Ctrl or Shift+left drag draws a selection box
/// (Shift adds), middle drag and Space+left drag always pan, a click clears
/// the selection. The wheel zooms around the pointer (with `select`, the
/// wheel pans and Ctrl+wheel zooms). Touchpad: two-finger scroll pans,
/// pinch zooms. Touch screen: one finger pans or moves a node, two pinch.
///
/// On a node: click selects it, Ctrl or Shift+click adds or removes it;
/// dragging the title or empty body moves the selection (Shift snaps to the
/// grid); the arrow in the title bar collapses it.
///
/// Links: drag from a socket to a socket of the other side (either way
/// round), or click one then the other; the loose end snaps to a fitting
/// socket within the link snap setting, and sockets that can't take it fade.
/// Dragging a linked input picks its link up (drop elsewhere to move it, in
/// space to take it off); Ctrl+drag from an output moves all its links. A
/// new link dropped in space opens the add-node search for types that fit.
/// Click a link to pick it; the × at the middle of the link under the mouse
/// deletes it; Ctrl+right drag across links cuts them; Alt+click on a link
/// adds a reroute point, which can be dragged, picked and deleted.
///
/// Adding: double-click on empty canvas opens the add-node search there;
/// right-click on empty canvas opens the same search with the types sorted
/// by category; right-click on a node opens its menu.
///
/// Subgraphs: Ctrl+Shift+G (or the node menu) turns the selected nodes into
/// one Subgraph node; double-click a Subgraph node (or "Open" in its menu)
/// to open it, and Esc with nothing picked to go back out ([onOpenSubgraph]
/// and [onLeave] do the opening and leaving). "Unpack" puts its nodes back.
///
/// Groups: Ctrl+G puts a group around the selected nodes. Drag its title bar
/// to move it with the nodes inside (Shift snaps), drag its bottom right
/// corner to resize it, double-click the title to rename it, click the
/// title and press Delete to remove the group (its nodes stay).
///
/// Keys while the canvas has focus: + and - zoom, 0 is 100%, `.` fits;
/// Delete or Backspace deletes what is picked; arrows nudge nodes a grid
/// step (Shift: ten); Ctrl+A selects all, Esc clears or cancels a link;
/// Alt+C collapses; Ctrl+Z undoes, Ctrl+Y or Ctrl+Shift+Z redoes; Ctrl+C
/// copies the selected nodes, Ctrl+X cuts, Ctrl+V pastes at the mouse
/// (Ctrl+Shift+V also keeps links coming in from other nodes), Ctrl+D
/// duplicates.
class NodeCanvas extends StatefulWidget {
  const NodeCanvas({
    super.key,
    required this.controller,
    this.theme = const CanvasTheme(),
    this.showControls = true,
    this.focusNode,
    this.autofocus = false,
    this.showMinimap = true,
    this.onManageConnections,
    this.onManageServers,
    this.onOpenSubgraph,
    this.onLeave,
  });

  final CanvasController controller;
  final CanvasTheme theme;

  /// Shows the zoom out, zoom level, zoom in and fit buttons.
  final bool showControls;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Shows the minimap above the zoom controls, when the canvas.minimap
  /// setting is on and the graph has nodes.
  final bool showMinimap;

  /// When set, the connection picker ends with "Manage connections", which
  /// calls this (the app opens its Connections page).
  final VoidCallback? onManageConnections;

  /// Opens the host's list of MCP servers; null opens its connections.
  final VoidCallback? onManageServers;

  /// Opens Subgraph node [nodeId]: a double-click on it, or Open in its
  /// menu. Without it, Subgraph nodes can't be opened here.
  final void Function(String nodeId)? onOpenSubgraph;

  /// Esc with nothing picked: the app goes back out of an open subgraph.
  final VoidCallback? onLeave;

  @override
  State<NodeCanvas> createState() => _NodeCanvasState();
}

enum _Drag { pan, nodes, box, link, point, cut, group, groupResize, menu }

class _NodeCanvasState extends State<NodeCanvas> {
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  /// The pointer that is dragging, and what it drags.
  int? _pointer;
  _Drag? _drag;
  Offset _downAt = Offset.zero;
  bool _moved = false;

  /// Box select: where it started (canvas) and what was picked before it.
  CanvasPoint? _boxStart;
  Set<String> _boxBase = const {};

  /// Touch points down on the canvas, for pinch.
  final Map<int, Offset> _touches = {};

  /// Touchpad pinch scale at the last update.
  double _lastPadScale = 1;

  bool _spaceDown = false;

  /// A link started by a click, waiting for the click on its other end.
  bool _armed = false;

  /// The reroute point being dragged.
  ({String link, int index})? _point;

  /// The add-node search: opened by a link dropped in space ([drop] set), or
  /// by a double-click or right-click on empty canvas (adds at [place]).
  ({LinkDrop? drop, CanvasPoint place, Offset at, bool grouped})? _search;

  /// The node menu opened by a right-click on a node.
  ({String node, Offset at})? _menu;

  /// The connection list opened from a node's connection setting [key].
  ({String node, String key, Offset at})? _picker;

  /// The group whose corner is dragged, its box and where the drag started.
  ({String id, CanvasRect box, CanvasPoint from})? _resize;

  /// The group whose title is being typed, and the field for it.
  String? _renaming;
  final _renameText = TextEditingController();
  final _renameFocus = FocusNode();

  /// The last click, to tell a double-click: what was clicked and where. The
  /// timer runs for the double-click time after it.
  Timer? _clickTimer;
  String? _clickWhat;
  Offset _clickAt = Offset.zero;

  CanvasController get _c => widget.controller;
  double get _zoom => _c.viewport.zoom;

  /// Grab distances in screen pixels, turned into canvas units.
  double get _socketGrab => 10 / _zoom;
  double get _linkSnap =>
      (_c.prefs.linkSnap < 10 ? 10 : _c.prefs.linkSnap) / _zoom;
  double get _linkGrab => 6 / _zoom;
  double get _pointGrab => 8 / _zoom;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
  }

  @override
  void didUpdateWidget(NodeCanvas old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    _ownFocus?.dispose();
    _clickTimer?.cancel();
    _renameText.dispose();
    _renameFocus.dispose();
    super.dispose();
  }

  /// Whether this click on [what] is the second of a double-click.
  bool _isDouble(String what, Offset at) {
    final second =
        (_clickTimer?.isActive ?? false) &&
        _clickWhat == what &&
        (at - _clickAt).distance <= kDoubleTapSlop;
    _clickTimer?.cancel();
    if (second) {
      _clickTimer = null;
      _clickWhat = null;
    } else {
      _clickTimer = Timer(kDoubleTapTimeout, () {});
      _clickWhat = what;
      _clickAt = at;
    }
    return second;
  }

  void _changed() => setState(() {});

  static CanvasPoint _p(Offset o) => CanvasPoint(o.dx, o.dy);
  CanvasPoint _canvasAt(Offset screen) => _c.viewport.toCanvas(_p(screen));

  /// Zoomed out so far that nodes are drawn as plain boxes.
  bool get _simple =>
      _c.prefs.detailZoom > 0 && _c.viewport.zoom < _c.prefs.detailZoom;

  bool get _ctrl => HardwareKeyboard.instance.isControlPressed;
  bool get _shift => HardwareKeyboard.instance.isShiftPressed;

  // ---- pointer ------------------------------------------------------------

  void _down(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.touch) {
      _touches[e.pointer] = e.localPosition;
      if (_touches.length > 1) {
        // A second finger turns any drag into a pinch.
        _cancelDrag();
        return;
      }
    }
    if (_pointer != null) return;
    if (_search != null || _menu != null || _picker != null) {
      // A click outside the search or a menu closes it.
      _closeSearch();
      return;
    }
    if (_renaming != null) _endRename();
    final middle = e.buttons & kMiddleMouseButton != 0;
    final left = e.buttons & kPrimaryButton != 0;
    final right = e.buttons & kSecondaryButton != 0;
    if (_armed) {
      _armed = false;
      if (left) {
        _c.dragLinkTo(_canvasAt(e.localPosition), _linkSnap);
        if (_c.linkDrag?.target != null) {
          _dropLink();
          return;
        }
      }
      _c.cancelLink();
      return;
    }
    if (right && _ctrl) {
      _focus.requestFocus();
      _c.startCut(_canvasAt(e.localPosition));
      _start(e, _Drag.cut);
      return;
    }
    if (right && e.kind == PointerDeviceKind.mouse) {
      // The menu opens when the button comes up without moving.
      _focus.requestFocus();
      _start(e, _Drag.menu);
      return;
    }
    if (!left && !middle) return;
    if (left && !_spaceDown && _linkPart(e)) return;
    final at = _canvasAt(e.localPosition);
    final hit = middle || _spaceDown ? null : nodeAt(at, _c.layouts, _c.order);
    final part = hit == null ? null : _c.layouts[hit]!.partAt(at);

    // A setting control keeps the pointer (and focus, for typing). Zoomed
    // out below the detail zoom there are no controls: the row moves the
    // node like the rest of the body.
    if ((part == NodePart.setting || part == NodePart.result) && !_simple) {
      if (!_c.isSelected(hit!)) _c.select([hit]);
      _c.bringToFront([hit]);
      return;
    }
    _focus.requestFocus();

    if (hit != null) {
      if (part == NodePart.arrow) {
        _c.toggleCollapsed([hit]);
        _c.bringToFront([hit]);
        return;
      }
      if (_ctrl || _shift) {
        _c.toggle(hit);
      } else if (!_c.isSelected(hit)) {
        _c.select([hit]);
      }
      _c.bringToFront(_c.selected);
      if (_c.isSelected(hit)) _start(e, _Drag.nodes);
      return;
    }

    final graph = _c.editor?.graph;
    if (left && !_spaceDown && graph != null) {
      final corner = _c.groupCornerAt(at, 10 / _zoom);
      if (corner != null) {
        _resize = (id: corner, box: graph.groups[corner]!.box, from: at);
        _c.selectGroup(corner);
        _start(e, _Drag.groupResize);
        return;
      }
      final title = groupTitleAt(at, graph);
      if (title != null) {
        _c.startGroupDrag(title);
        _start(e, _Drag.group);
        return;
      }
    }

    final link = left && !_spaceDown && !middle
        ? _c.linkNear(at, _linkGrab)
        : null;
    if (link != null) {
      if (HardwareKeyboard.instance.isAltPressed) {
        final index = _c.addPoint(link, at);
        if (index != null) {
          _point = (link: link, index: index);
          _start(e, _Drag.point);
        }
      } else {
        _c.selectLink(link);
      }
      return;
    }

    final boxes =
        left &&
        !middle &&
        !_spaceDown &&
        e.kind != PointerDeviceKind.touch &&
        (_ctrl || _shift || _c.prefs.dragStyle == DragStyle.select);
    if (boxes) {
      _boxStart = at;
      _boxBase = _shift ? _c.selected : const {};
      _start(e, _Drag.box);
    } else {
      _start(e, _Drag.pan);
    }
  }

  /// Sockets, the × of the link under the mouse and reroute points take a
  /// left press before nodes do. Returns whether one took it.
  bool _linkPart(PointerDownEvent e) {
    final editor = _c.editor;
    if (editor == null) return false;
    final at = _canvasAt(e.localPosition);
    final hover = _c.hoverLink;
    final hoverLink = hover == null ? null : editor.graph.links[hover];
    if (hoverLink != null) {
      final mid = shownLinkPath(_c, hoverLink)?.middle;
      if (mid != null) {
        final m = _c.viewport.toScreen(mid);
        if ((Offset(m.x, m.y) - e.localPosition).distance <=
            LinkOverlayPainter.crossRadius + 2) {
          _c.hoverLink = null;
          _c.removeLink(hoverLink.id);
          return true;
        }
      }
    }
    final socket = _c.socketNear(at, _socketGrab);
    if (socket != null) {
      _focus.requestFocus();
      final g = editor.graph;
      final into = socket.isInput ? g.linkInto(socket.ref) : null;
      final out = !socket.isInput && _ctrl
          ? [
              for (final l in g.linksInOrder)
                if (l.from == socket.ref) l.id,
            ]
          : const <String>[];
      if (into != null) {
        _c.startMove([into.id], keepOutputs: true, pointer: at);
      } else if (out.isNotEmpty) {
        _c.startMove(out, keepOutputs: false, pointer: at);
      } else {
        _c.startLink(socket, at);
      }
      _c.hoverLink = null;
      _start(e, _Drag.link);
      return true;
    }
    final point = _c.pointNear(at, _pointGrab);
    if (point != null) {
      _focus.requestFocus();
      _c.selectPoint(point.link, point.index);
      _point = point;
      _start(e, _Drag.point);
      return true;
    }
    return false;
  }

  void _dropLink() {
    final drop = _c.endLink();
    if (drop == null) return;
    final s = _c.viewport.toScreen(drop.at);
    setState(
      () => _search = (
        drop: drop,
        place: drop.at,
        at: Offset(s.x, s.y),
        grouped: false,
      ),
    );
  }

  /// Opens the search for every node type at [screen] (a double-click or a
  /// right-click on empty canvas).
  void _openSearch(Offset screen, {bool grouped = false}) {
    if (_c.editor == null) return;
    setState(
      () => _search = (
        drop: null,
        place: _canvasAt(screen),
        at: screen,
        grouped: grouped,
      ),
    );
  }

  void _closeSearch() {
    setState(() {
      _search = null;
      _menu = null;
      _picker = null;
    });
    _focus.requestFocus();
  }

  void _pickSearch(SearchEntry entry) {
    final s = _search;
    final drop = s?.drop;
    if (drop != null) {
      _c.addLinked(drop, entry.type, entry.socket!);
    } else if (s != null) {
      _c.addNode(entry.type, s.place);
    }
    _closeSearch();
  }

  // ---- clipboard ----------------------------------------------------------

  void _copy({bool cut = false}) {
    final text = cut ? _c.cutSelection() : _c.copySelection();
    if (text != null) Clipboard.setData(ClipboardData(text: text));
  }

  /// Pastes copied nodes from the system clipboard; when it holds no nodes
  /// (or can't be read), the last copy made on this canvas.
  Future<void> _paste({bool keepIncoming = false}) async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Exception {
      text = null;
    }
    if (!mounted) return;
    if (readClip(text) == null) text = _c.lastCopy;
    await _c.pasteAsking(text, keepIncoming: keepIncoming);
  }

  // ---- group title --------------------------------------------------------

  void _startRename(String id) {
    final g = _c.editor?.graph.groups[id];
    if (g == null) return;
    _renameText.text = g.title;
    _renameText.selection = TextSelection(
      baseOffset: 0,
      extentOffset: g.title.length,
    );
    setState(() => _renaming = id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _renaming == id) _renameFocus.requestFocus();
    });
  }

  /// Keeps the typed title (empty keeps the old one), or with [keep] false
  /// drops it.
  void _endRename({bool keep = true}) {
    final id = _renaming;
    if (id == null) return;
    setState(() => _renaming = null);
    if (keep) _c.renameGroup(id, _renameText.text);
    _focus.requestFocus();
  }

  Widget _renameView() {
    final g = _c.editor?.graph.groups[_renaming];
    if (g == null) return const SizedBox.shrink();
    final z = _zoom;
    final b = _c.groupShown(g);
    final a = _c.viewport.toScreen(CanvasPoint(b.left, b.top));
    return Positioned(
      left: a.x + 4,
      top: a.y + 3,
      width: (b.width * z - 8).clamp(60.0, double.infinity),
      height: (groupTitleHeight * z - 6).clamp(20.0, double.infinity),
      child: Focus(
        onKeyEvent: (node, e) {
          if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
            _endRename(keep: false);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        onFocusChange: (has) {
          if (!has && _renaming == g.id) _endRename();
        },
        child: Container(
          color: widget.theme.fieldBackground,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: Alignment.centerLeft,
          child: EditableText(
            key: const ValueKey('dihuang-group-title-field'),
            controller: _renameText,
            focusNode: _renameFocus,
            style: TextStyle(color: widget.theme.nodeText, fontSize: 14),
            cursorColor: widget.theme.selectedBorder,
            backgroundCursorColor: widget.theme.mutedText,
            selectionColor: widget.theme.boxFill,
            onSubmitted: (_) => _endRename(),
          ),
        ),
      ),
    );
  }

  void _hover(PointerHoverEvent e) {
    final at = _canvasAt(e.localPosition);
    _c.pointer = at;
    if (_armed) {
      _c.dragLinkTo(at, _linkSnap);
      return;
    }
    if (_pointer != null || _c.editor == null) return;
    final overNode = nodeAt(at, _c.layouts, _c.order) != null;
    _c.hoverLink = overNode ? null : _c.linkNear(at, _linkGrab);
  }

  void _start(PointerDownEvent e, _Drag drag) => setState(() {
    _pointer = e.pointer;
    _drag = drag;
    _downAt = e.localPosition;
    _moved = false;
  });

  void _move(PointerMoveEvent e) {
    if (_touches.containsKey(e.pointer)) {
      if (_touches.length == 2) {
        final before = _touches.values.toList();
        _touches[e.pointer] = e.localPosition;
        final after = _touches.values.toList();
        final c0 = (before[0] + before[1]) / 2;
        final c1 = (after[0] + after[1]) / 2;
        final d0 = (before[0] - before[1]).distance;
        final d1 = (after[0] - after[1]).distance;
        _c.panBy(c1.dx - c0.dx, c1.dy - c0.dy);
        if (d0 > 0 && d1 > 0) _c.zoomBy(d1 / d0, focus: _p(c1));
        return;
      }
      _touches[e.pointer] = e.localPosition;
    }
    if (e.pointer != _pointer) return;
    if ((e.localPosition - _downAt).distance > 3) _moved = true;
    switch (_drag!) {
      case _Drag.pan:
        _c.panBy(e.delta.dx, e.delta.dy);
      case _Drag.nodes:
        final z = _c.viewport.zoom;
        _c.dragBy(e.delta.dx / z, e.delta.dy / z, snap: _shift);
      case _Drag.box:
        final box = CanvasRect.corners(_boxStart!, _canvasAt(e.localPosition));
        _c.selectionBox = box;
        _c.select({..._boxBase, ...nodesTouching(box, _c.layouts)});
      case _Drag.link:
        _c.dragLinkTo(_canvasAt(e.localPosition), _linkSnap);
      case _Drag.point:
        final p = _point!;
        _c.dragPoint(p.link, p.index, _canvasAt(e.localPosition), snap: _shift);
      case _Drag.cut:
        _c.cutTo(_canvasAt(e.localPosition));
      case _Drag.group:
        final z = _c.viewport.zoom;
        _c.dragGroupBy(e.delta.dx / z, e.delta.dy / z, snap: _shift);
      case _Drag.groupResize:
        final r = _resize!;
        final p = _canvasAt(e.localPosition);
        _c.resizeGroup(
          r.id,
          CanvasPoint(
            r.box.right + p.x - r.from.x,
            r.box.bottom + p.y - r.from.y,
          ),
        );
      case _Drag.menu:
        break;
    }
  }

  void _up(PointerEvent e) {
    _touches.remove(e.pointer);
    if (e.pointer != _pointer) return;
    switch (_drag!) {
      case _Drag.pan:
        // A click on empty canvas clears the selection; a second one opens
        // the add-node search.
        if (!_moved && e is PointerUpEvent) {
          _c.clearSelection();
          if (_isDouble('canvas', e.localPosition)) {
            _openSearch(e.localPosition);
          }
        }
      case _Drag.nodes:
        _c.endDrag();
        if (!_moved && e is PointerUpEvent) {
          final hit = nodeAt(_canvasAt(_downAt), _c.layouts, _c.order);
          final node = hit == null ? null : _c.editor?.graph.nodes[hit];
          if (node != null &&
              node.typeId == subgraphNodeTypeId &&
              _isDouble('node:$hit', e.localPosition)) {
            widget.onOpenSubgraph?.call(hit!);
          }
        }
      case _Drag.box:
        _c.selectionBox = null;
      case _Drag.link:
        if (!_moved && e is PointerUpEvent) {
          // A click on a socket: the link waits for a click on its other end.
          _armed = true;
        } else if (e is PointerUpEvent) {
          _dropLink();
        } else {
          _c.cancelLink();
        }
      case _Drag.point:
        _c.endPoint();
        _point = null;
      case _Drag.cut:
        _c.endCut();
      case _Drag.group:
        final id = _c.selectedGroup;
        _c.endGroupDrag();
        if (!_moved && e is PointerUpEvent && id != null) {
          if (_isDouble('group:$id', e.localPosition)) _startRename(id);
        }
      case _Drag.groupResize:
        _c.endResize();
        _resize = null;
      case _Drag.menu:
        if (!_moved && e is PointerUpEvent) _openMenu(_downAt);
    }
    setState(() {
      _pointer = null;
      _drag = null;
    });
  }

  /// A right-click: the node's menu on a node, else the add-node search
  /// with the types by category.
  void _openMenu(Offset screen) {
    final at = _canvasAt(screen);
    final hit = nodeAt(at, _c.layouts, _c.order);
    if (hit == null) {
      _openSearch(screen, grouped: true);
      return;
    }
    if (!_c.isSelected(hit)) _c.select([hit]);
    setState(() => _menu = (node: hit, at: screen));
  }

  void _cancelDrag() {
    if (_drag == _Drag.nodes) {
      // Put the nodes back where they were: nothing is changed.
      _c.dragBy(-_c.dragOffset.x, -_c.dragOffset.y);
      _c.endDrag();
    }
    // A group drag or resize is let go with nothing changed.
    _c.cancelGroupDrag();
    _resize = null;
    _c.selectionBox = null;
    _c.cancelLink();
    _c.cancelPoint();
    if (_drag == _Drag.cut) _c.endCut();
    _armed = false;
    _point = null;
    setState(() {
      _pointer = null;
      _drag = null;
    });
  }

  void _signal(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(e, (_) {
        // A touchpad that sends scroll events instead of pan-zoom events
        // still pans with two fingers, like one that sends pan-zoom events.
        final pad = e.kind == PointerDeviceKind.trackpad;
        final zooms = _ctrl || (!pad && _c.prefs.dragStyle == DragStyle.pan);
        if (zooms) {
          final dy = e.scrollDelta.dy;
          if (dy == 0) return;
          // One wheel event is one notch: one zoom step.
          _c.zoomSteps(dy < 0 ? 1 : -1, focus: _p(e.localPosition));
        } else {
          var dx = e.scrollDelta.dx, dy = e.scrollDelta.dy;
          if (_shift && dx == 0) (dx, dy) = (dy, 0);
          _c.panBy(-dx, -dy);
        }
      });
    } else if (e is PointerScaleEvent) {
      _c.zoomBy(e.scale, focus: _p(e.localPosition));
    }
  }

  void _padStart(PointerPanZoomStartEvent e) => _lastPadScale = 1;

  void _padUpdate(PointerPanZoomUpdateEvent e) {
    _c.panBy(e.panDelta.dx, e.panDelta.dy);
    if (e.scale > 0 && e.scale != _lastPadScale) {
      _c.zoomBy(e.scale / _lastPadScale, focus: _p(e.localPosition));
      _lastPadScale = e.scale;
    }
  }

  // ---- keys ---------------------------------------------------------------

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    // Keys typed into a node's text field belong to the field.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space) {
      if (e is KeyDownEvent) setState(() => _spaceDown = true);
      if (e is KeyUpEvent) setState(() => _spaceDown = false);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.shiftLeft ||
        k == LogicalKeyboardKey.shiftRight) {
      // Snap on or off while dragging, as Shift goes down or up.
      if (_drag == _Drag.nodes) _c.dragBy(0, 0, snap: e is! KeyUpEvent);
      return KeyEventResult.ignored;
    }
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final hw = HardwareKeyboard.instance;
    final ctrl = hw.isControlPressed || hw.isMetaPressed;
    final repeat = e is KeyRepeatEvent;

    if (ctrl && !hw.isAltPressed) {
      if (k == LogicalKeyboardKey.keyA && !repeat) {
        _c.selectAll();
      } else if (k == LogicalKeyboardKey.keyZ) {
        hw.isShiftPressed ? _c.redo() : _c.undo();
      } else if (k == LogicalKeyboardKey.keyY) {
        _c.redo();
      } else if (repeat) {
        return KeyEventResult.ignored;
      } else if (k == LogicalKeyboardKey.keyC) {
        _copy();
      } else if (k == LogicalKeyboardKey.keyX) {
        _copy(cut: true);
      } else if (k == LogicalKeyboardKey.keyV) {
        _paste(keepIncoming: hw.isShiftPressed);
      } else if (k == LogicalKeyboardKey.keyD) {
        _c.duplicate();
      } else if (k == LogicalKeyboardKey.keyG && hw.isShiftPressed) {
        _c.makeSubgraph();
      } else if (k == LogicalKeyboardKey.keyG) {
        _c.groupSelection();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (hw.isAltPressed) {
      if (k == LogicalKeyboardKey.keyC && !repeat) {
        _c.toggleCollapsed(_c.selected);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final n = hw.isShiftPressed ? 10 : 1;
    if (k == LogicalKeyboardKey.equal ||
        k == LogicalKeyboardKey.add ||
        k == LogicalKeyboardKey.numpadAdd) {
      _c.zoomSteps(1);
    } else if (k == LogicalKeyboardKey.minus ||
        k == LogicalKeyboardKey.numpadSubtract) {
      _c.zoomSteps(-1);
    } else if (k == LogicalKeyboardKey.arrowLeft && _c.selected.isNotEmpty) {
      _c.nudge(-n, 0);
    } else if (k == LogicalKeyboardKey.arrowRight && _c.selected.isNotEmpty) {
      _c.nudge(n, 0);
    } else if (k == LogicalKeyboardKey.arrowUp && _c.selected.isNotEmpty) {
      _c.nudge(0, -n);
    } else if (k == LogicalKeyboardKey.arrowDown && _c.selected.isNotEmpty) {
      _c.nudge(0, n);
    } else if (repeat) {
      return KeyEventResult.ignored;
    } else if (k == LogicalKeyboardKey.digit0 ||
        k == LogicalKeyboardKey.numpad0) {
      _c.resetZoom();
    } else if (k == LogicalKeyboardKey.period ||
        k == LogicalKeyboardKey.numpadDecimal) {
      _c.fit();
    } else if (k == LogicalKeyboardKey.delete ||
        k == LogicalKeyboardKey.backspace) {
      _c.deleteSelection();
    } else if (k == LogicalKeyboardKey.escape) {
      if (_menu != null || _picker != null) {
        _closeSearch();
      } else if (_c.linkDrag != null) {
        _armed = false;
        _c.cancelLink();
      } else if (_c.selected.isEmpty &&
          _c.selectedLinks.isEmpty &&
          _c.selectedGroup == null &&
          widget.onLeave != null) {
        widget.onLeave!();
      } else {
        _c.clearSelection();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---- build --------------------------------------------------------------

  /// Builds only the nodes on screen (with a margin), in drawing order.
  List<Widget> _nodes(double width, double height) {
    final editor = _c.editor;
    if (editor == null) return const [];
    final v = _c.viewport;
    final shown = v.visible(width, height).inflate(60 / v.zoom);
    final out = <Widget>[];
    for (final id in _c.order) {
      final layout = _c.layouts[id]!;
      final at = _c.shownPosition(id);
      final dx = at.x - layout.bounds.left, dy = at.y - layout.bounds.top;
      final box = CanvasRect(
        layout.bounds.left + dx,
        layout.bounds.top + dy,
        layout.bounds.right + dx,
        layout.bounds.bottom + dy,
      );
      if (!box.overlaps(shown)) continue;
      final screen = v.toScreen(at);
      out.add(
        Positioned(
          key: ValueKey('node-$id'),
          left: screen.x,
          top: screen.y,
          child: Transform.scale(
            scale: v.zoom,
            alignment: Alignment.topLeft,
            child: _nodeView(editor, id, layout),
          ),
        ),
      );
    }
    _views.removeWhere((id, _) => !_c.layouts.containsKey(id));
    return out;
  }

  /// Node widgets kept from the last build. When a node, its layout and its
  /// selection are unchanged, the same widget is used again, so panning and
  /// zooming only move nodes and never rebuild them.
  final Map<String, _CachedView> _views = {};

  Widget _nodeView(GraphEditor editor, String id, NodeLayout layout) {
    final node = editor.graph.nodes[id]!;
    final selected = _c.isSelected(id);
    final old = _views[id];
    if (old != null &&
        identical(old.node, node) &&
        identical(old.layout, layout) &&
        old.selected == selected &&
        identical(old.theme, widget.theme) &&
        identical(old.connections, _c.connectionOptions) &&
        identical(old.servers, _c.serverOptions) &&
        identical(old.run, _c.runStates[id])) {
      return old.widget;
    }
    final view = RepaintBoundary(
      child: NodeView(
        node: node,
        type: editor.types.typeOf(node),
        layout: layout,
        selected: selected,
        theme: widget.theme,
        onSetting: (key, value) => _set(id, key, value),
        connections: _c.connectionOptions,
        servers: _c.serverOptions,
        onOpenPicker: (key) => _openPicker(id, key),
        run: _c.runStates[id],
      ),
    );
    _views[id] = _CachedView(
      node,
      layout,
      selected,
      widget.theme,
      _c.connectionOptions,
      _c.serverOptions,
      _c.runStates[id],
      view,
    );
    return view;
  }

  @override
  Widget build(BuildContext context) {
    final cursor = _drag == _Drag.pan || _drag == _Drag.nodes
        ? SystemMouseCursors.grabbing
        : _spaceDown
        ? SystemMouseCursors.grab
        : MouseCursor.defer;
    final count = _c.layouts.length;
    return Focus(
      focusNode: _focus,
      autofocus: widget.autofocus,
      onKeyEvent: _key,
      onFocusChange: (has) {
        if (!has && _spaceDown) setState(() => _spaceDown = false);
      },
      child: LayoutBuilder(
        builder: (context, size) {
          _c.viewWidth = size.maxWidth;
          _c.viewHeight = size.maxHeight;
          final box = _c.selectionBox;
          return MouseRegion(
            cursor: cursor,
            onExit: (_) {
              _c.hoverLink = null;
              _c.pointer = null;
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: _move,
                  onPointerUp: _up,
                  onPointerCancel: _up,
                  onPointerSignal: _signal,
                  onPointerHover: _hover,
                  onPointerPanZoomStart: _padStart,
                  onPointerPanZoomUpdate: _padUpdate,
                  child: Stack(
                    fit: StackFit.expand,
                    clipBehavior: Clip.hardEdge,
                    children: [
                      CustomPaint(
                        key: const ValueKey('dihuang-grid'),
                        painter: GridPainter(
                          viewport: _c.viewport,
                          spacing: _c.prefs.gridSpacing,
                          theme: widget.theme,
                        ),
                      ),
                      if (_c.editor != null &&
                          _c.editor!.graph.groups.isNotEmpty)
                        CustomPaint(
                          key: const ValueKey('dihuang-groups'),
                          painter: GroupsPainter(
                            controller: _c,
                            theme: widget.theme,
                          ),
                        ),
                      if (_c.editor != null)
                        CustomPaint(
                          key: const ValueKey('dihuang-links'),
                          painter: LinksPainter(
                            controller: _c,
                            theme: widget.theme,
                          ),
                        ),
                      if (_simple && _c.editor != null)
                        CustomPaint(
                          key: const ValueKey('dihuang-nodes-simple'),
                          painter: NodesPainter(
                            viewport: _c.viewport,
                            order: _c.order,
                            layouts: _c.layouts,
                            positionOf: _c.shownPosition,
                            selected: _c.selected,
                            graph: _c.editor!.graph,
                            types: _c.editor!.types,
                            theme: widget.theme,
                            revision: _c.revision,
                          ),
                        )
                      else
                        ..._nodes(size.maxWidth, size.maxHeight),
                      if (_c.editor != null)
                        IgnorePointer(
                          child: CustomPaint(
                            key: const ValueKey('dihuang-link-overlay'),
                            painter: LinkOverlayPainter(
                              controller: _c,
                              theme: widget.theme,
                            ),
                          ),
                        ),
                      if (box != null) _boxView(box),
                    ],
                  ),
                ),
                if (_renaming != null) _renameView(),
                if (_search != null) _searchView(size.maxWidth, size.maxHeight),
                if (_menu != null) _menuView(size.maxWidth, size.maxHeight),
                if (_picker != null) _pickerView(size.maxWidth, size.maxHeight),
                if (count > _c.prefs.nodesWarning)
                  Positioned(
                    left: 12,
                    top: 12,
                    child: _note(
                      '$count nodes: above ${_c.prefs.nodesWarning}, '
                      'the canvas may slow down.',
                    ),
                  ),
                if (widget.showControls)
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: _ZoomControls(controller: _c, theme: widget.theme),
                  ),
                if (widget.showMinimap &&
                    _c.prefs.minimap &&
                    _c.layouts.isNotEmpty &&
                    size.maxWidth > Minimap.size.width + 24 &&
                    size.maxHeight > Minimap.size.height + 64)
                  Positioned(
                    right: 12,
                    bottom: widget.showControls ? 52 : 12,
                    child: Minimap(controller: _c, theme: widget.theme),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _searchView(double width, double height) {
    final s = _search!;
    final editor = _c.editor!;
    final drop = s.drop;
    final entries = drop == null
        ? [
            for (final t in editor.types.all)
              if (!t.hidden) SearchEntry(t),
          ]
        : [
            for (final f in typesThatFit(editor.graph, editor.types, drop.from))
              SearchEntry(f.type, socket: f.socket),
          ];
    final left = s.at.dx.clamp(
      0.0,
      (width - NodeSearch.width).clamp(0.0, width),
    );
    final top = s.at.dy.clamp(0.0, (height - 300).clamp(0.0, height));
    return Positioned(
      left: left,
      top: top,
      child: NodeSearch(
        entries: entries,
        theme: widget.theme,
        title: drop == null
            ? 'Add a node'
            : drop.from.isInput
            ? 'Add a node that feeds this input'
            : 'Add a node that takes this output',
        grouped: s.grouped,
        onPick: _pickSearch,
        onClose: _closeSearch,
      ),
    );
  }

  /// True when setting [key] of [node] picks an MCP server.
  bool _picksServer(String node, String key) {
    final n = _c.editor?.graph.nodes[node];
    return n != null &&
        _c.editor!.types.typeOf(n)?.setting(key)?.kind == SettingKind.server;
  }

  void _set(String node, String key, Object? value) {
    if (value is String && _picksServer(node, key)) {
      _c.pickServer(node, key, value);
    } else {
      _c.setSetting(node, key, value);
    }
  }

  /// Opens the connection list under the setting row [key] of [node].
  void _openPicker(String node, String key) {
    final row = _c.layouts[node]?.settings.where((r) => r.key == key);
    if (row == null || row.isEmpty) return;
    final r = row.first.rect;
    final p = _c.viewport.toScreen(CanvasPoint(r.left, r.bottom));
    setState(() => _picker = (node: node, key: key, at: Offset(p.x, p.y + 2)));
    _focus.requestFocus(); // so Escape closes it
  }

  Widget _pickerView(double width, double height) {
    final p = _picker!;
    final node = _c.editor?.graph.nodes[p.node];
    if (node == null) return const SizedBox.shrink();
    final current = node.settings[p.key];
    final servers = _picksServer(p.node, p.key);
    final options = servers ? _c.serverOptions : _c.connectionOptions;
    final t = widget.theme;
    void pick(String id) {
      _set(p.node, p.key, id);
      _closeSearch();
    }

    Widget row(String key, Widget child, VoidCallback? onTap) => MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        key: ValueKey(key),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: child,
        ),
      ),
    );

    final rows = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Text(
          servers ? 'Pick an MCP server' : 'Pick a connection',
          style: TextStyle(color: t.mutedText, fontSize: 11),
        ),
      ),
      if (options.isEmpty)
        Padding(
          key: const ValueKey('picker-empty'),
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
          child: Text(
            servers
                ? 'No MCP servers yet. Add one on the Connections page.'
                : 'No connections yet. Add one on the Connections page.',
            style: TextStyle(color: t.nodeText, fontSize: 13),
          ),
        ),
      for (final o in options)
        row(
          'picker-${o.id}',
          Row(
            children: [
              SizedBox(
                width: 16,
                child: Text(
                  o.id == current ? '✓' : '',
                  style: TextStyle(color: t.selectedBorder),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      o.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: t.nodeText, fontSize: 13),
                    ),
                    if (o.detail.isNotEmpty)
                      Text(
                        o.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: t.mutedText, fontSize: 11),
                      ),
                  ],
                ),
              ),
            ],
          ),
          () => pick(o.id),
        ),
      if (widget.onManageConnections != null)
        row(
          'picker-manage',
          Text(
            servers ? 'Manage servers…' : 'Manage connections…',
            style: TextStyle(color: t.selectedBorder, fontSize: 13),
          ),
          () {
            _closeSearch();
            (servers ? widget.onManageServers : null) != null
                ? widget.onManageServers!()
                : widget.onManageConnections!();
          },
        ),
    ];
    const w = 260.0;
    final left = p.at.dx.clamp(0.0, (width - w).clamp(0.0, width));
    final top = p.at.dy.clamp(0.0, (height - 60).clamp(0.0, height));
    return Positioned(
      left: left,
      top: top,
      child: Container(
        key: const ValueKey('dihuang-connection-picker'),
        width: w,
        constraints: BoxConstraints(maxHeight: (height - top).clamp(60, 400)),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: t.controlBackground,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.nodeBorder),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      ),
    );
  }

  Widget _menuView(double width, double height) {
    final m = _menu!;
    final node = _c.editor?.graph.nodes[m.node];
    if (node == null) return const SizedBox.shrink();
    final many = _c.selected.length > 1;
    void run(VoidCallback act) {
      act();
      _closeSearch();
    }

    final items = [
      ('copy', 'Copy', 'Ctrl+C', () => run(_copy)),
      ('duplicate', 'Duplicate', 'Ctrl+D', () => run(() => _c.duplicate())),
      (
        'collapse',
        node.collapsed ? 'Expand' : 'Collapse',
        'Alt+C',
        () => run(() => _c.toggleCollapsed(_c.selected)),
      ),
      (
        'group',
        many ? 'Group these nodes' : 'Put in a group',
        'Ctrl+G',
        () => run(() => _c.groupSelection()),
      ),
      (
        'make_subgraph',
        'Make a subgraph',
        'Ctrl+Shift+G',
        () => run(() => _c.makeSubgraph()),
      ),
      if (!many &&
          node.typeId == subgraphNodeTypeId &&
          widget.onOpenSubgraph != null)
        (
          'open_subgraph',
          'Open',
          'Dbl-click',
          () => run(() => widget.onOpenSubgraph!(node.id)),
        ),
      if (!many && node.typeId == subgraphNodeTypeId)
        (
          'unpack_subgraph',
          'Unpack',
          '',
          () => run(() => _c.unpackSubgraph(node.id)),
        ),
      (
        'delete',
        many ? 'Delete nodes' : 'Delete',
        'Del',
        () {
          run(_c.deleteSelection);
        },
      ),
    ];
    const w = 200.0;
    final left = m.at.dx.clamp(0.0, (width - w).clamp(0.0, width));
    final top = m.at.dy.clamp(
      0.0,
      (height - items.length * 30 - 12).clamp(0.0, height),
    );
    final t = widget.theme;
    return Positioned(
      left: left,
      top: top,
      child: Container(
        key: const ValueKey('dihuang-node-menu'),
        width: w,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: t.controlBackground,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.nodeBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, label, keys, onTap) in items)
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  key: ValueKey('menu-$id'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: SizedBox(
                    height: 30,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: TextStyle(color: t.nodeText, fontSize: 13),
                            ),
                          ),
                          Text(
                            keys,
                            style: TextStyle(color: t.mutedText, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _boxView(CanvasRect box) {
    final a = _c.viewport.toScreen(CanvasPoint(box.left, box.top));
    final b = _c.viewport.toScreen(CanvasPoint(box.right, box.bottom));
    return Positioned(
      key: const ValueKey('dihuang-selection-box'),
      left: a.x,
      top: a.y,
      width: b.x - a.x,
      height: b.y - a.y,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: widget.theme.boxFill,
            border: Border.all(color: widget.theme.boxBorder),
          ),
        ),
      ),
    );
  }

  Widget _note(String text) => DecoratedBox(
    key: const ValueKey('dihuang-node-warning'),
    decoration: BoxDecoration(
      color: widget.theme.controlBackground,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Text(
        text,
        style: TextStyle(color: widget.theme.controlText, fontSize: 13),
      ),
    ),
  );
}

class _CachedView {
  const _CachedView(
    this.node,
    this.layout,
    this.selected,
    this.theme,
    this.connections,
    this.servers,
    this.run,
    this.widget,
  );
  final Node node;
  final NodeLayout layout;
  final bool selected;
  final CanvasTheme theme;
  final List<ConnectionOption> connections;
  final List<ServerOption> servers;
  final NodeRunState? run;
  final Widget widget;
}

/// Zoom out, the zoom level (click for 100%), zoom in, fit.
class _ZoomControls extends StatelessWidget {
  const _ZoomControls({required this.controller, required this.theme});

  final CanvasController controller;
  final CanvasTheme theme;

  @override
  Widget build(BuildContext context) {
    final percent = (controller.viewport.zoom * 100).round();
    return DefaultTextStyle(
      style: TextStyle(color: theme.controlText, fontSize: 13),
      child: Container(
        decoration: BoxDecoration(
          color: theme.controlBackground,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _button('dihuang-zoom-out', 'Zoom out', '−', () {
              controller.zoomSteps(-1);
            }),
            _button('dihuang-zoom-level', 'Back to 100%', '$percent%', () {
              controller.resetZoom();
            }, width: 52),
            _button('dihuang-zoom-in', 'Zoom in', '+', () {
              controller.zoomSteps(1);
            }),
            _button('dihuang-fit', 'Fit the graph', 'Fit', controller.fit),
          ],
        ),
      ),
    );
  }

  Widget _button(
    String key,
    String label,
    String text,
    VoidCallback onTap, {
    double width = 32,
  }) => Semantics(
    button: true,
    label: label,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: ValueKey(key),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: 30,
          child: Center(child: Text(text)),
        ),
      ),
    ),
  );
}
