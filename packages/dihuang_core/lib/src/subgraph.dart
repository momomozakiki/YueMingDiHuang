import 'dart:math' as math;

import 'commands.dart';
import 'graph.dart';
import 'graph_file.dart';
import 'mcp_box.dart' show toolsSocketType;
import 'node_type.dart';
import 'problem.dart';
import 'settings.dart';

const subgraphNodeTypeId = 'core.subgraph';
const graphInputTypeId = 'core.graph_input';
const graphOutputTypeId = 'core.graph_output';

/// Used only inside a flattened graph for a run: passes its input on.
const passNodeTypeId = 'core.pass';

/// The socket types a Graph input or output can carry.
const subgraphSocketTypes = [
  'text',
  'connection',
  toolsSocketType,
  anySocketType,
];

/// Subgraph settings (stage 6).
const subgraphSettings = [
  SettingDef.number(
    'graph.subgraph_depth',
    group: SettingGroup.ordinary,
    defaultValue: 8,
    min: 1,
    max: 32,
    description:
        'Most levels of graphs inside graphs. A deeper graph can still be '
        'opened, but it won\'t run until it is made shallower.',
  ),
];

String _typeSetting(Node node) {
  final t = node.settings['type'];
  return t is String && subgraphSocketTypes.contains(t) ? t : 'text';
}

String _nameSetting(Node node, String fallback) {
  final n = node.settings['name'];
  return n is String && n.trim().isNotEmpty ? n.trim() : fallback;
}

const _ioSettings = [
  SettingSpec('name', SettingKind.text, label: 'Name', defaultValue: ''),
  SettingSpec(
    'type',
    SettingKind.choice,
    label: 'Type',
    defaultValue: 'text',
    choices: subgraphSocketTypes,
  ),
];

/// Graph input: inside a subgraph, a value that comes in through the
/// Subgraph node's input of the same name.
NodeType graphInputNodeType() => NodeType(
  typeId: graphInputTypeId,
  title: 'Graph input',
  category: 'Graphs',
  description:
      'Inside a subgraph: a value from outside, through an input on the '
      'Subgraph node.',
  outputs: const [SocketSpec('value', 'text')],
  settings: _ioSettings,
  perNode: (node, types) => NodeType(
    typeId: graphInputTypeId,
    title: 'Graph input',
    category: 'Graphs',
    outputs: [SocketSpec('value', _typeSetting(node))],
    settings: _ioSettings,
  ),
);

/// Graph output: inside a subgraph, a value that goes out through the
/// Subgraph node's output of the same name.
NodeType graphOutputNodeType() => NodeType(
  typeId: graphOutputTypeId,
  title: 'Graph output',
  category: 'Graphs',
  description:
      'Inside a subgraph: a value sent out, through an output on the '
      'Subgraph node.',
  inputs: const [SocketSpec('value', 'text')],
  settings: _ioSettings,
  perNode: (node, types) => NodeType(
    typeId: graphOutputTypeId,
    title: 'Graph output',
    category: 'Graphs',
    inputs: [SocketSpec('value', _typeSetting(node))],
    settings: _ioSettings,
  ),
);

/// Subgraph: a whole graph as one node. Its inputs and outputs are the
/// Graph input and Graph output nodes inside it, in the order they were
/// added; each socket is named after its node's Name.
NodeType subgraphNodeType() => NodeType(
  typeId: subgraphNodeTypeId,
  title: 'Subgraph',
  category: 'Graphs',
  description:
      'A graph inside this one, shown as one node. Double-click it to open '
      'it.',
  perNode: (node, types) {
    final inner = innerGraph(node, types);
    return NodeType(
      typeId: subgraphNodeTypeId,
      title: 'Subgraph',
      category: 'Graphs',
      inputs: [
        for (final n in inner.nodesInOrder)
          if (n.typeId == graphInputTypeId)
            SocketSpec(n.id, _typeSetting(n), label: _nameSetting(n, n.id)),
      ],
      outputs: [
        for (final n in inner.nodesInOrder)
          if (n.typeId == graphOutputTypeId)
            SocketSpec(n.id, _typeSetting(n), label: _nameSetting(n, n.id)),
      ],
    );
  },
);

/// Only in flattened graphs, for runs.
NodeType passNodeType() => NodeType(
  typeId: passNodeTypeId,
  title: 'Subgraph socket',
  category: 'Hidden',
  hidden: true,
  inputs: const [SocketSpec('in', anySocketType)],
  outputs: const [SocketSpec('value', anySocketType)],
  settings: const [
    SettingSpec('name', SettingKind.text, defaultValue: ''),
    SettingSpec('subgraph', SettingKind.text, defaultValue: ''),
    SettingSpec('role', SettingKind.text, defaultValue: ''),
  ],
);

/// Graph input, Graph output and Subgraph, and the hidden pass node.
List<NodeType> subgraphNodeTypes() => [
  subgraphNodeType(),
  graphInputNodeType(),
  graphOutputNodeType(),
  passNodeType(),
];

/// The graph inside Subgraph node [node]; empty when it has none or it
/// can't be read.
Graph innerGraph(Node node, NodeTypeRegistry types) {
  final json = node.subgraph;
  if (json == null) return Graph(id: 'inner');
  try {
    return graphFromJson(json, types).graph;
  } on GraphFormatException {
    return Graph(id: 'inner');
  } on Object {
    return Graph(id: 'inner');
  }
}

/// Levels of subgraphs in [graph]: 0 with none, 1 with subgraphs that hold
/// none, and so on.
int subgraphDepth(Graph graph, NodeTypeRegistry types) {
  var deepest = 0;
  for (final n in graph.nodes.values) {
    if (n.typeId != subgraphNodeTypeId) continue;
    deepest = math.max(deepest, 1 + subgraphDepth(innerGraph(n, types), types));
  }
  return deepest;
}

/// [graph] with every Subgraph node replaced by the nodes inside it, so a
/// run can go through it. Inner nodes get ids like "n5/n2" (Subgraph n5,
/// node n2 inside it). Graph input and output nodes become pass nodes that
/// carry the value across. Gives problems instead when a subgraph is deeper
/// than [maxDepth] levels.
(Graph, List<GraphProblem>) flattenGraph(
  Graph graph,
  NodeTypeRegistry types, {
  int maxDepth = 8,
}) {
  final problems = <GraphProblem>[];
  final out = Graph(id: graph.id);

  // Ids of the node that feeds (or is fed by) a Subgraph's socket, in the
  // flattened graph.
  void add(Graph g, String prefix, int depth, String top) {
    for (final n in g.nodesInOrder) {
      final id = '$prefix${n.id}';
      if (n.typeId == subgraphNodeTypeId) {
        if (depth >= maxDepth) {
          problems.add(
            GraphProblem(
              'too_deep',
              'Subgraph ${top.isEmpty ? n.id : top} holds graphs more than '
                  '$maxDepth levels deep, so it can\'t run. You can raise '
                  '"graph.subgraph_depth" in Settings.',
              ids: [top.isEmpty ? n.id : top],
            ),
          );
          continue;
        }
        add(innerGraph(n, types), '$id/', depth + 1, top.isEmpty ? n.id : top);
        continue;
      }
      final pass =
          n.typeId == graphInputTypeId || n.typeId == graphOutputTypeId;
      out.nodes[id] = pass && prefix.isNotEmpty
          ? Node(
              id: id,
              typeId: passNodeTypeId,
              position: n.position,
              settings: {
                'name': _nameSetting(n, n.id),
                'subgraph': prefix.substring(0, prefix.length - 1),
                'role': n.typeId == graphInputTypeId ? 'input' : 'output',
              },
            )
          : Node(
              id: id,
              typeId: n.typeId,
              typeVersion: n.typeVersion,
              position: n.position,
              title: n.title,
              settings: n.settings,
              subgraph: n.subgraph,
              writers: n.writers,
            );
    }
    String? source(String node, String socket) {
      // A link out of a Subgraph's output comes from its Graph output node.
      final n = g.nodes[node];
      if (n?.typeId == subgraphNodeTypeId) {
        final key = '$prefix$node/$socket';
        return out.nodes.containsKey(key) ? key : null;
      }
      return '$prefix$node';
    }

    String? target(String node, String socket) {
      final n = g.nodes[node];
      if (n?.typeId == subgraphNodeTypeId) {
        final key = '$prefix$node/$socket';
        return out.nodes.containsKey(key) ? key : null;
      }
      return '$prefix$node';
    }

    var k = 0;
    for (final l in g.linksInOrder) {
      final from = source(l.from.node, l.from.socket);
      final to = target(l.to.node, l.to.socket);
      if (from == null || to == null) continue;
      final fromNode = out.nodes[from], toNode = out.nodes[to];
      if (fromNode == null || toNode == null) continue;
      final fromSocket = fromNode.typeId == passNodeTypeId
          ? 'value'
          : l.from.socket;
      final toSocket = toNode.typeId == passNodeTypeId ? 'in' : l.to.socket;
      final id = '$prefix${l.id}#${k++}';
      out.links[id] = Link(
        id: id,
        from: SocketRef(from, fromSocket),
        to: SocketRef(to, toSocket),
      );
    }
  }

  add(graph, '', 0, '');
  return (out, problems);
}

/// The commands that turn the nodes [ids] of [graph] into one Subgraph node
/// at the same place. Links that cross the edge become its inputs and
/// outputs: one Graph input for each outside output that feeds the
/// selection, one Graph output for each inside output that feeds outside.
/// Null when [ids] names no node of [graph].
List<GraphCommand>? collapseToSubgraph(
  Graph graph,
  NodeTypeRegistry types,
  Iterable<String> ids, {
  String? title,
}) {
  final chosen = {
    for (final id in ids)
      if (graph.nodes.containsKey(id)) id,
  };
  if (chosen.isEmpty) return null;
  final nodes = [
    for (final n in graph.nodesInOrder)
      if (chosen.contains(n.id)) n,
  ];
  final left = nodes.map((n) => n.position.x).reduce(math.min);
  final top = nodes.map((n) => n.position.y).reduce(math.min);
  final right = nodes.map((n) => n.position.x).reduce(math.max);

  final inner = Graph(id: Graph.newGraphId());
  var next = 1;
  for (final n in nodes) {
    inner.nodes[n.id] = n;
    inner.reserveId(n.id);
  }
  next = inner.nextNodeNumber;
  for (final l in graph.linksInOrder) {
    if (chosen.contains(l.from.node) && chosen.contains(l.to.node)) {
      inner.links[l.id] = l;
      inner.reserveId(l.id);
    }
  }

  String socketType(Node n, String key, {required bool output}) {
    final t = types.typeOf(n);
    final s = output ? t?.output(key) : t?.input(key);
    final type = s?.type ?? anySocketType;
    return subgraphSocketTypes.contains(type) ? type : anySocketType;
  }

  String label(Node n, String key, {required bool output}) {
    final t = types.typeOf(n);
    final s = output ? t?.output(key) : t?.input(key);
    return '${n.title ?? t?.title ?? n.typeId} ${s?.label ?? key}';
  }

  final subgraphId = 'n${graph.nextNodeNumber}';
  final outerLinks = <(SocketRef, SocketRef)>[];

  // Inputs: one per outside source socket.
  final inputFor = <SocketRef, String>{};
  var inputs = 0;
  for (final l in graph.linksInOrder) {
    if (chosen.contains(l.from.node) || !chosen.contains(l.to.node)) continue;
    final made = inputFor[l.from];
    final String inId;
    if (made == null) {
      final src = graph.nodes[l.from.node]!;
      inId = 'n${next++}';
      inner.nodes[inId] = Node(
        id: inId,
        typeId: graphInputTypeId,
        position: CanvasPoint(left - 300, top + 150.0 * inputs++),
        settings: {
          'name': label(src, l.from.socket, output: true),
          'type': socketType(src, l.from.socket, output: true),
        },
      );
      inner.reserveId(inId);
      inputFor[l.from] = inId;
      outerLinks.add((l.from, SocketRef(subgraphId, inId)));
    } else {
      inId = made;
    }
    final id = inner.takeLinkId();
    inner.links[id] = Link(id: id, from: SocketRef(inId, 'value'), to: l.to);
  }

  // Outputs: one per inside source socket that feeds outside.
  final outputFor = <SocketRef, String>{};
  var outputs = 0;
  for (final l in graph.linksInOrder) {
    if (!chosen.contains(l.from.node) || chosen.contains(l.to.node)) continue;
    var outId = outputFor[l.from];
    if (outId == null) {
      final src = graph.nodes[l.from.node]!;
      outId = 'n${next++}';
      inner.nodes[outId] = Node(
        id: outId,
        typeId: graphOutputTypeId,
        position: CanvasPoint(right + 340, top + 150.0 * outputs++),
        settings: {
          'name': label(src, l.from.socket, output: true),
          'type': socketType(src, l.from.socket, output: true),
        },
      );
      inner.reserveId(outId);
      outputFor[l.from] = outId;
      final id = inner.takeLinkId();
      inner.links[id] = Link(
        id: id,
        from: l.from,
        to: SocketRef(outId, 'value'),
      );
    }
    outerLinks.add((SocketRef(subgraphId, outId), l.to));
  }

  return [
    RemoveItems(nodes: [for (final n in nodes) n.id]),
    AddNode(subgraphNodeTypeId, CanvasPoint(left, top), title: title),
    SetSubgraph(subgraphId, graphToJson(inner)),
    for (final (from, to) in outerLinks) AddLink(from, to),
  ];
}

/// The commands that put the nodes inside Subgraph [nodeId] back into
/// [graph] in its place, with new ids, and link them as the Subgraph was
/// linked. Null when [nodeId] is not a Subgraph of [graph].
List<GraphCommand>? unpackSubgraph(
  Graph graph,
  NodeTypeRegistry types,
  String nodeId,
) {
  final s = graph.nodes[nodeId];
  if (s == null || s.typeId != subgraphNodeTypeId) return null;
  final inner = innerGraph(s, types);
  final kept = [
    for (final n in inner.nodesInOrder)
      if (n.typeId != graphInputTypeId && n.typeId != graphOutputTypeId) n,
  ];
  // Place the inside so its top-left lands where the Subgraph was.
  final left = kept.isEmpty
      ? 0.0
      : kept.map((n) => n.position.x).reduce(math.min);
  final top = kept.isEmpty
      ? 0.0
      : kept.map((n) => n.position.y).reduce(math.min);
  final dx = s.position.x - left, dy = s.position.y - top;

  var nodeNumber = graph.nextNodeNumber;
  final newId = <String, String>{};
  final placed = <Node>[];
  for (final n in kept) {
    final id = 'n${nodeNumber++}';
    newId[n.id] = id;
    placed.add(
      Node(
        id: id,
        typeId: n.typeId,
        typeVersion: n.typeVersion,
        position: CanvasPoint(n.position.x + dx, n.position.y + dy),
        title: n.title,
        collapsed: n.collapsed,
        settings: n.settings,
        subgraph: n.subgraph,
        writers: n.writers,
      ),
    );
  }

  // Where each Graph input's value comes from outside, and where each Graph
  // output goes.
  final feeds = <String, SocketRef>{}; // input node id → outside source
  for (final l in graph.links.values) {
    if (l.to.node == nodeId) feeds[l.to.socket] = l.from;
  }
  final goesTo = <String, List<SocketRef>>{}; // output node id → targets
  for (final l in graph.linksInOrder) {
    if (l.from.node == nodeId) {
      (goesTo[l.from.socket] ??= []).add(l.to);
    }
  }

  // Each link's start inside, followed through Graph inputs to the outside.
  SocketRef? start(SocketRef from) {
    final n = inner.nodes[from.node];
    if (n == null) return null;
    if (n.typeId == graphInputTypeId) return feeds[n.id];
    final id = newId[n.id];
    return id == null ? null : SocketRef(id, from.socket);
  }

  var linkNumber = graph.nextLinkNumber;
  final links = <Link>[];
  final usedInputs = <SocketRef>{};
  void link(SocketRef from, SocketRef to) {
    if (!usedInputs.add(to)) return;
    final id = 'l${linkNumber++}';
    links.add(Link(id: id, from: from, to: to));
  }

  for (final l in inner.linksInOrder) {
    final from = start(l.from);
    if (from == null) continue;
    final toNode = inner.nodes[l.to.node];
    if (toNode == null) continue;
    if (toNode.typeId == graphOutputTypeId) {
      for (final t in goesTo[toNode.id] ?? const <SocketRef>[]) {
        link(from, t);
      }
      continue;
    }
    final to = newId[toNode.id];
    if (to != null) link(from, SocketRef(to, l.to.socket));
  }

  return [
    RemoveItems(nodes: [nodeId]),
    RestoreItems(nodes: placed, links: links),
  ];
}
