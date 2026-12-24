import 'dart:math' as math;

import 'graph.dart';
import 'node_type.dart';
import 'viewport.dart';

/// Fixed sizes of a node on the canvas, in canvas units. Every node is laid
/// out from these alone, so socket positions, hit tests and the selection
/// box are worked out here in plain Dart and match what the widgets draw.
abstract final class NodeMetrics {
  static const width = 220.0;
  static const collapsedWidth = 160.0;
  static const titleHeight = 28.0;
  static const socketRow = 22.0;
  static const settingRow = 26.0;
  static const multilineRow = 70.0;

  /// Height of the list of a server's tools: five, and it scrolls.
  static const toolsRow = 128.0;

  /// Height of the area where a result node (such as Output) shows text.
  static const resultHeight = 160.0;
  static const padding = 6.0;
  static const socketRadius = 5.0;

  /// Width of the collapse arrow at the left of the title bar.
  static const arrowWidth = 22.0;
}

/// What a point on a node is over.
enum NodePart {
  /// The collapse arrow in the title bar.
  arrow,

  /// The title bar: drag moves, click selects.
  title,

  /// Body outside the setting rows: drag moves, click selects.
  body,

  /// A setting row: its control takes the pointer.
  setting,

  /// The result area of a node that shows a run's text: it takes the
  /// pointer, so the text can be scrolled and copied.
  result,
}

/// One setting row in a node's body.
class SettingRowLayout {
  const SettingRowLayout(this.key, this.rect);
  final String key;
  final CanvasRect rect;
}

/// Where everything on one node sits, in canvas units.
class NodeLayout {
  NodeLayout._({
    required this.nodeId,
    required this.bounds,
    required this.title,
    required this.arrow,
    required this.inputs,
    required this.outputs,
    required this.settings,
    this.result,
  });

  /// Lays out [node] at its position. A node whose type is not registered
  /// ([type] is null) gets a title bar and one row saying so.
  factory NodeLayout.of(Node node, NodeType? type) {
    final x = node.position.x, y = node.position.y;
    const m = NodeMetrics.padding;
    final ins = type?.inputs ?? const <SocketSpec>[];
    final outs = type?.outputs ?? const <SocketSpec>[];
    final width = node.collapsed
        ? NodeMetrics.collapsedWidth
        : NodeMetrics.width;
    final title = CanvasRect(x, y, x + width, y + NodeMetrics.titleHeight);
    final arrow = CanvasRect(x, y, x + NodeMetrics.arrowWidth, title.bottom);

    if (node.collapsed) {
      // Every socket sits on the middle of the title bar's edge.
      final cy = y + NodeMetrics.titleHeight / 2;
      return NodeLayout._(
        nodeId: node.id,
        bounds: title,
        title: title,
        arrow: arrow,
        inputs: {for (final s in ins) s.key: CanvasPoint(x, cy)},
        outputs: {for (final s in outs) s.key: CanvasPoint(x + width, cy)},
        settings: const [],
      );
    }

    var top = title.bottom + m;
    final rows = math.max(ins.length, outs.length);
    final inputs = <String, CanvasPoint>{};
    final outputs = <String, CanvasPoint>{};
    for (var i = 0; i < ins.length; i++) {
      inputs[ins[i].key] = CanvasPoint(
        x,
        top + (i + .5) * NodeMetrics.socketRow,
      );
    }
    for (var i = 0; i < outs.length; i++) {
      outputs[outs[i].key] = CanvasPoint(
        x + width,
        top + (i + .5) * NodeMetrics.socketRow,
      );
    }
    top += rows * NodeMetrics.socketRow;
    if (type == null) top += NodeMetrics.socketRow; // "missing type" line

    final settings = <SettingRowLayout>[];
    for (final s in type?.settings ?? const <SettingSpec>[]) {
      final h = switch (s.kind) {
        SettingKind.multiline => NodeMetrics.multilineRow,
        SettingKind.tools => NodeMetrics.toolsRow,
        _ => NodeMetrics.settingRow,
      };
      settings.add(
        SettingRowLayout(s.key, CanvasRect(x + m, top, x + width - m, top + h)),
      );
      top += h + 2;
    }
    CanvasRect? result;
    if (type?.showsResult ?? false) {
      result = CanvasRect(
        x + m,
        top,
        x + width - m,
        top + NodeMetrics.resultHeight,
      );
      top += NodeMetrics.resultHeight + 2;
    }
    final bottom = top + m;
    return NodeLayout._(
      nodeId: node.id,
      bounds: CanvasRect(x, y, x + width, bottom),
      title: title,
      arrow: arrow,
      inputs: inputs,
      outputs: outputs,
      settings: settings,
      result: result,
    );
  }

  final String nodeId;
  final CanvasRect bounds;
  final CanvasRect title;
  final CanvasRect arrow;

  /// Socket centres by socket key.
  final Map<String, CanvasPoint> inputs, outputs;
  final List<SettingRowLayout> settings;

  /// Where a result node shows a run's text; null for other nodes and when
  /// collapsed.
  final CanvasRect? result;

  double get width => bounds.width;
  double get height => bounds.height;

  /// What [p] is over, or null when it is outside the node.
  NodePart? partAt(CanvasPoint p) {
    if (!bounds.contains(p)) return null;
    if (arrow.contains(p)) return NodePart.arrow;
    if (title.contains(p)) return NodePart.title;
    for (final row in settings) {
      if (row.rect.contains(p)) return NodePart.setting;
    }
    if (result?.contains(p) ?? false) return NodePart.result;
    return NodePart.body;
  }
}

/// Lays out every node of [graph].
Map<String, NodeLayout> layoutGraph(Graph graph, NodeTypeRegistry types) => {
  for (final n in graph.nodes.values) n.id: NodeLayout.of(n, types.typeOf(n)),
};

/// The box around every node, or null for an empty graph.
CanvasRect? graphBounds(Iterable<NodeLayout> layouts) {
  CanvasRect? box;
  for (final l in layouts) {
    box = box == null ? l.bounds : box.union(l.bounds);
  }
  return box;
}

/// The topmost node under [p], going by [order] (last is on top).
String? nodeAt(
  CanvasPoint p,
  Map<String, NodeLayout> layouts,
  List<String> order,
) {
  for (final id in order.reversed) {
    final l = layouts[id];
    if (l != null && l.bounds.contains(p)) return id;
  }
  return null;
}

/// Nodes the box [box] touches (overlaps at all).
Set<String> nodesTouching(CanvasRect box, Map<String, NodeLayout> layouts) => {
  for (final l in layouts.values)
    if (l.bounds.overlaps(box)) l.nodeId,
};

/// [p] moved to the nearest grid point.
CanvasPoint snapToGrid(CanvasPoint p, double spacing) => CanvasPoint(
  (p.x / spacing).roundToDouble() * spacing,
  (p.y / spacing).roundToDouble() * spacing,
);
