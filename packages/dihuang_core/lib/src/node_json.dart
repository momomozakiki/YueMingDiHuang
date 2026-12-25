/// Reads and changes nodes in the form a graph file has, those inside
/// subgraphs too. For checks that nothing may slip past: this also sees what
/// `innerGraph` leaves out, such as a second node with the same id or a
/// subgraph that can't be read, which could come to life later.
library;

import 'graph.dart';

typedef NodeJson = Map<String, Object?>;

/// A node with its place in the whole file, such as "n5/n2".
typedef PlacedNode = ({String place, NodeJson node});

/// The most levels of graphs inside graphs that a file may have. Far more
/// than can run ("graph.subgraph_depth"); without an end, a file made for it
/// could break every check that looks inside.
const graphLevelsMax = 100;

/// Why an edit is refused that would put more levels than that in a file.
const graphTooDeepText =
    'That would put graphs more than $graphLevelsMax levels inside each other, '
    'and such a file can\'t be opened again.';

/// Every node of [nodes], a list of nodes as a graph file has it.
List<PlacedNode> placedNodes(Object? nodes, [String prefix = '']) => [
  if (nodes is List)
    for (final raw in nodes)
      if (raw is Map) ...[
        (place: '$prefix${raw['id']}', node: raw.cast()),
        if (raw['subgraph'] case {'nodes': final Object? inside})
          ...placedNodes(inside, '$prefix${raw['id']}/'),
      ],
];

/// Every node of [graph].
List<PlacedNode> placedNodesOf(Graph graph) => placedNodes(_json(graph));

List<NodeJson> _json(Graph graph) => [
  for (final n in graph.nodes.values) n.toJson(),
];

/// [nodes] with each one as [change] gives it back, the outer one first. One
/// that isn't changed must come back as the same object.
List<Object?> changeNodes(
  List<Object?> nodes,
  NodeJson Function(String place, NodeJson node) change, [
  String prefix = '',
]) => [
  for (final raw in nodes)
    raw is Map ? _changeNode(raw.cast(), change, prefix) : raw,
];

NodeJson _changeNode(
  NodeJson node,
  NodeJson Function(String place, NodeJson node) change,
  String prefix,
) {
  final place = '$prefix${node['id']}';
  final changed = change(place, node);
  final inside = changed['subgraph'];
  if (inside is! Map || inside['nodes'] is! List) return changed;
  final before = inside['nodes'] as List;
  final after = changeNodes(before, change, '$place/');
  final same = [for (final (i, n) in before.indexed) _same(n, after[i])]
      .every((s) => s);
  return same
      ? changed
      : {
          ...changed,
          'subgraph': <String, Object?>{...inside.cast(), 'nodes': after},
        };
}

/// The nodes of [graph] that [change] changes, themselves or inside them. For
/// a node that [sameInside] says yes to, it isn't given what is inside.
Map<String, Node> changedNodes(
  Graph graph,
  NodeJson Function(String place, NodeJson node) change, {
  bool Function(Node node)? sameInside,
}) {
  final before = _json(graph);
  final after = [
    for (final (i, n) in graph.nodes.values.indexed)
      sameInside?.call(n) ?? false
          ? change(n.id, before[i])
          : changeNodes([before[i]], change).single,
  ];
  return {
    for (final (i, n) in before.indexed)
      if (!_same(n, after[i]))
        n['id']! as String: Node.fromJson(after[i]! as NodeJson),
  };
}

/// Whether two are one object. [Map.cast] wraps a map each time, so each
/// changed node is a new map and an unchanged one is told by what it holds.
bool _same(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is! Map || b is! Map || a.length != b.length) return false;
  return a.entries.every(
    (e) => b.containsKey(e.key) && identical(b[e.key], e.value),
  );
}

/// Whether [graph], as a file or the clipboard has it, is deeper than
/// [graphLevelsMax].
bool nestsTooDeep(Object? graph) {
  var level = [graph];
  for (var depth = 0; level.isNotEmpty; depth++) {
    if (depth > graphLevelsMax) return true;
    level = [
      for (final g in level)
        if (g case {'nodes': final List<Object?> nodes})
          for (final n in nodes)
            if (n case {'subgraph': final Map<Object?, Object?> inside}) inside,
    ];
  }
  return false;
}
