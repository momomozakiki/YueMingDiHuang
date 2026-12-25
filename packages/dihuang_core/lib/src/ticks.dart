/// The ticks of a graph: which tools its boxes may use. They are the owner's
/// choice, so a graph from elsewhere mustn't bring its own unseen, and an
/// agent mustn't make more of them.
library;

import 'author.dart';
import 'graph.dart';
import 'graph_file.dart';
import 'graph_format.dart';
import 'mcp_box.dart' show mcpBoxNodeTypeId, mcpToolNodeTypeId, pickedTools;
import 'node_json.dart';
import 'node_type.dart';
import 'problem.dart';
import 'run.dart' show agentNodeTypeId, agentToolSockets;
import 'subgraph.dart' show flattenGraph, passNodeTypeId;
import 'writers.dart';

/// An agent node's instructions, and the agent that wrote them, if one did.
class AgentText {
  const AgentText(this.node, this.instructions, this.by);

  /// The agent node's place in the whole file, such as "n5/n2".
  final String node;
  final String instructions;
  final Author? by;
}

/// A longer text of a node that an agent wrote last.
class WrittenText {
  const WrittenText(this.node, this.type, this.setting, this.by);

  /// The node's place in the whole file, such as "n5/n2".
  final String node;

  /// What its type and the setting are called, or their ids when this app
  /// doesn't know them.
  final String type, setting;
  final Author by;
}

/// One ticked tool.
class TickedTool {
  const TickedTool(
    this.node,
    this.server,
    this.tool,
    this.agents, {
    this.alone,
  });

  /// The place of the box, such as "n5/n2".
  final String node;

  /// The server's id, as the graph has it.
  final String server;
  final String tool;

  /// The agents that may use it: those the box is linked to or, when that
  /// can't be told, every agent there is.
  final List<AgentText> agents;

  /// For a tool that runs by itself, with no agent: the settings that say
  /// which field the text goes into, and what else it is given.
  final ({String field, String more})? alone;
}

/// The ticks of [node]. Of any type: one that this app doesn't know may be a
/// box in the next version.
Map<String, String> _ticksOf(NodeJson node) => switch (node['settings']) {
  final Map<Object?, Object?> s => pickedTools(s['tools']),
  _ => const {},
};

String _serverOf(NodeJson node) => switch (node['settings']) {
  {'server': final String id} => id,
  _ => '',
};

/// How often each tool is ticked in [graph], as (server, tool, digest).
Map<(String, String, String), int> countTicks(Graph graph) {
  final out = <(String, String, String), int>{};
  for (final (place: _, :node) in placedNodesOf(graph)) {
    for (final t in _ticksOf(node).entries) {
      final tick = (_serverOf(node), t.key, t.value);
      out[tick] = (out[tick] ?? 0) + 1;
    }
  }
  return out;
}

/// Whether [after] has any tick more often than [before].
bool moreTicks(
  Map<(String, String, String), int> before,
  Map<(String, String, String), int> after,
) => after.entries.any((t) => t.value > (before[t.key] ?? 0));

NodeJson _untick(String place, NodeJson node) => _ticksOf(node).isEmpty
    ? node
    : {
        ...node,
        'settings': <String, Object?>{
          ...(node['settings']! as Map).cast<String, Object?>(),
        }..remove('tools'),
      };

/// [graph] with nothing ticked. Make the editor of the graph after this, so
/// that no undo brings the ticks back.
Graph withoutTicks(Graph graph) => Graph(id: graph.id)
  ..replaceWith(graph)
  ..nodes.addAll(changedNodes(graph, _untick));

/// The copied nodes [clip] with nothing ticked.
Map<String, Object?> clipWithoutTicks(Map<String, Object?> clip) => {
  ...clip,
  'nodes': changeNodes(clip['nodes']! as List, _untick),
};

/// The agent nodes in [graph], in its subgraphs too.
List<AgentText> agentTexts(Graph graph) => _agents(placedNodesOf(graph));

/// Every text in [graph] that an agent wrote, in its subgraphs too.
List<WrittenText> writtenTexts(Graph graph, NodeTypeRegistry types) => [
  for (final (:place, :node) in placedNodesOf(graph))
    for (final MapEntry(:key, value: by) in writersOf(node).entries)
      WrittenText(
        place,
        types['${node['type']}']?.title ?? '${node['type']}',
        types['${node['type']}']?.setting(key)?.label ?? key,
        by,
      ),
];

/// The settings of [node] when it is one that runs its tool by itself.
({String field, String more})? _alone(NodeJson node) {
  if (node['type'] != mcpToolNodeTypeId) return null;
  final settings = switch (node['settings']) {
    final Map<Object?, Object?> s => s,
    _ => const <Object?, Object?>{},
  };
  String text(String key) => switch (settings[key]) {
    final String t => t,
    _ => '',
  };
  return (field: text('field'), more: text('more'));
}

List<AgentText> _agents(List<PlacedNode> placed) => [
  for (final (:place, :node) in placed)
    if (node['type'] == agentNodeTypeId)
      AgentText(place, switch (node['settings']) {
        {'instructions': final String text} => text,
        _ => '',
      }, writersOf(node)['instructions']),
];

/// What is ticked in [graph].
List<TickedTool> ticksIn(Graph graph, NodeTypeRegistry types) =>
    _ticks(placedNodesOf(graph), graph, types);

/// What is ticked in the copied nodes [clip].
List<TickedTool> ticksInClip(
  Map<String, Object?> clip,
  NodeTypeRegistry types,
) {
  Graph? graph;
  try {
    graph = graphFromJson({
      'format': graphFormatName,
      'version': graphFormatVersion,
      'nodes': clip['nodes'],
      'links': clip['links'],
    }, types).graph;
  } on GraphFormatException {
    // Then nobody can say which agent a box is linked to.
  }
  return _ticks(placedNodes(clip['nodes']), graph, types);
}

List<TickedTool> _ticks(
  List<PlacedNode> placed,
  Graph? graph,
  NodeTypeRegistry types,
) {
  if (placed.every((p) => _ticksOf(p.node).isEmpty)) return const [];
  final agents = _agents(placed);
  // With two nodes in one place, a link may lead to either.
  final clear = {for (final p in placed) p.place}.length == placed.length;
  final flat = graph == null || !clear
      ? null
      : flattenGraph(graph, types, maxDepth: graphLevelsMax).$1;
  final links = <String, List<Link>>{};
  for (final l in flat?.links.values ?? const <Link>[]) {
    (links[l.from.node] ??= []).add(l);
  }
  return [
    for (final (:place, :node) in placed)
      for (final tool in _ticksOf(node).keys)
        TickedTool(place, _serverOf(node), tool, switch (node['type'] ==
                mcpBoxNodeTypeId
            ? _reached(place, flat, links)
            : null) {
          null => agents,
          final to => [
            for (final a in agents)
              if (to.contains(a.node)) a,
          ],
        }, alone: _alone(node)),
  ];
}

/// The agents the box at [place] is linked to, through the edges of subgraphs
/// too. Null when it is linked to none, or to anything else as well.
Set<String>? _reached(
  String place,
  Graph? flat,
  Map<String, List<Link>> links,
) {
  final found = <String>{}, seen = <String>{place};
  final todo = [place];
  while (todo.isNotEmpty) {
    for (final l in links[todo.removeLast()] ?? const <Link>[]) {
      final to = flat!.nodes[l.to.node]!;
      if (to.typeId == passNodeTypeId) {
        if (seen.add(to.id)) todo.add(to.id);
      } else if (to.typeId == agentNodeTypeId &&
          agentToolSockets.contains(l.to.socket)) {
        found.add(to.id);
      } else {
        return null;
      }
    }
  }
  return found.isEmpty ? null : found;
}
