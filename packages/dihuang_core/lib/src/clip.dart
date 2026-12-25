import 'dart:convert';

import 'commands.dart';
import 'graph.dart';
import 'node_json.dart';
import 'node_layout.dart';
import 'node_type.dart';
import 'viewport.dart';

/// The name written in copied graph pieces, so other clipboard text is
/// never pasted as nodes.
const clipFormatName = 'yueming_dihuang.clip';
const clipFormatVersion = 1;

/// Copies nodes for the clipboard as JSON: the nodes, the links between
/// them, and the links coming into them from other nodes (pasted only with
/// Ctrl+Shift+V). Text, so a copy can go to another graph, another app
/// window or an MCP client.
Map<String, Object?> copyNodes(Graph graph, Iterable<String> ids) {
  final picked = {
    for (final id in ids)
      if (graph.nodes.containsKey(id)) id,
  };
  return {
    'format': clipFormatName,
    'version': clipFormatVersion,
    'nodes': [
      for (final n in graph.nodesInOrder)
        if (picked.contains(n.id)) n.toJson(),
    ],
    'links': [
      for (final l in graph.linksInOrder)
        if (picked.contains(l.from.node) && picked.contains(l.to.node))
          l.toJson(),
    ],
    'incoming': [
      for (final l in graph.linksInOrder)
        if (!picked.contains(l.from.node) && picked.contains(l.to.node))
          l.toJson(),
    ],
  };
}

String copyNodesText(Graph graph, Iterable<String> ids) =>
    jsonEncode(copyNodes(graph, ids));

/// Reads clipboard text as a copied graph piece, or null when it is
/// anything else (plain text, another app's JSON, a newer version).
Map<String, Object?>? readClip(String? text) {
  if (text == null || text.isEmpty) return null;
  try {
    final json = jsonDecode(text);
    if (json is! Map ||
        json['format'] != clipFormatName ||
        json['version'] is! int ||
        (json['version'] as int) > clipFormatVersion ||
        json['nodes'] is! List ||
        nestsTooDeep(json)) {
      return null;
    }
    return json.cast<String, Object?>();
  } on FormatException {
    return null;
  }
}

/// What a paste does: the commands to apply as one step and the ids the new
/// nodes get.
class PastePlan {
  const PastePlan(this.commands, this.nodes);
  final List<GraphCommand> commands;
  final List<String> nodes;
}

/// Plans pasting [clip] into [graph] with the copied nodes' top left corner
/// at [at]. Every node gets a new id; links between copied nodes follow.
/// With [keepIncoming], links that came into the copied nodes from other
/// nodes are made again when those nodes are still in [graph].
PastePlan planPaste(
  Graph graph,
  NodeTypeRegistry types,
  Map<String, Object?> clip,
  CanvasPoint at, {
  bool keepIncoming = false,
}) {
  final nodes = [
    for (final raw in clip['nodes'] as List) Node.fromJson((raw as Map).cast()),
  ];
  if (nodes.isEmpty) return const PastePlan([], []);
  final box = graphBounds([
    for (final n in nodes) NodeLayout.of(n, types.typeOf(n)),
  ])!;
  final dx = at.x - box.left, dy = at.y - box.top;
  final ids = <String, String>{};
  final commands = <GraphCommand>[];
  var next = graph.nextNodeNumber;
  for (final n in nodes) {
    final id = 'n${next++}';
    ids[n.id] = id;
    commands.add(
      AddNode(
        n.typeId,
        CanvasPoint(n.position.x + dx, n.position.y + dy),
        settings: n.settings,
        title: n.title,
      ),
    );
    if (n.writers.isNotEmpty) commands.add(SetWriters(id, n.writers));
    // A pasted Subgraph gets its own copy of the inside.
    final inside = n.subgraph;
    if (inside != null) commands.add(SetSubgraph(id, inside));
    if (n.collapsed) commands.add(SetCollapsed(id, true));
  }
  List<Link> links(String key) => [
    for (final raw in (clip[key] as List? ?? const []))
      Link.fromJson((raw as Map).cast()),
  ];
  for (final l in links('links')) {
    final from = ids[l.from.node], to = ids[l.to.node];
    if (from == null || to == null) continue;
    commands.add(
      AddLink(
        SocketRef(from, l.from.socket),
        SocketRef(to, l.to.socket),
        via: [for (final p in l.via) CanvasPoint(p.x + dx, p.y + dy)],
      ),
    );
  }
  if (keepIncoming) {
    for (final l in links('incoming')) {
      final to = ids[l.to.node];
      if (to == null || !graph.nodes.containsKey(l.from.node)) continue;
      commands.add(AddLink(l.from, SocketRef(to, l.to.socket)));
    }
  }
  return PastePlan(commands, ids.values.toList());
}

/// The nodes a group carries when it is dragged: those whose middle is
/// inside its box.
List<String> nodesInGroup(Group group, Map<String, NodeLayout> layouts) => [
  for (final l in layouts.values)
    if (group.box.contains(l.bounds.center)) l.nodeId,
];

/// The box a new group gets around [layouts]: their bounds with room for
/// the group's title bar above and a margin around.
CanvasRect groupBoxAround(Iterable<NodeLayout> layouts) {
  final b = graphBounds(layouts)!;
  return CanvasRect(
    b.left - groupMargin,
    b.top - groupMargin - groupTitleHeight,
    b.right + groupMargin,
    b.bottom + groupMargin,
  );
}

/// Space around grouped nodes, and the height of a group's title bar.
const groupMargin = 16.0;
const groupTitleHeight = 30.0;

/// The topmost group whose title bar holds [p].
String? groupTitleAt(CanvasPoint p, Graph graph) {
  for (final g in graph.groupsInOrder.reversed) {
    final b = g.box;
    if (p.x >= b.left &&
        p.x <= b.right &&
        p.y >= b.top &&
        p.y <= b.top + groupTitleHeight) {
      return g.id;
    }
  }
  return null;
}
