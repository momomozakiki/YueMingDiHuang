import 'dart:convert';

import 'commands.dart';
import 'graph.dart';
import 'graph_format.dart';
import 'node_json.dart';
import 'node_type.dart';
import 'problem.dart';

/// A graph read from a file, with what was wrong in it. The graph opens even
/// when [problems] is not empty; only an unreadable file throws.
class LoadResult {
  const LoadResult(this.graph, this.problems);
  final Graph graph;
  final List<GraphProblem> problems;
}

/// The graph as a JSON map, in a fixed key order so the same graph always
/// saves to the same text.
Map<String, Object?> graphToJson(Graph graph) => {
  'format': graphFormatName,
  'version': graphFormatVersion,
  'id': graph.id,
  'next': {
    'node': graph.nextNodeNumber,
    'link': graph.nextLinkNumber,
    'group': graph.nextGroupNumber,
  },
  'view': graph.view.toJson(),
  'nodes': [for (final n in graph.nodesInOrder) n.toJson()],
  'links': [for (final l in graph.linksInOrder) l.toJson()],
  if (graph.groups.isNotEmpty)
    'groups': [for (final g in graph.groupsInOrder) g.toJson()],
};

String graphToText(Graph graph) =>
    const JsonEncoder.withIndent('  ').convert(graphToJson(graph));

LoadResult graphFromText(String text, NodeTypeRegistry types) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException catch (e) {
    throw GraphFormatException('This file is not JSON (${e.message}).');
  }
  if (json is! Map) {
    throw const GraphFormatException('This file is not a graph.');
  }
  if (nestsTooDeep(json)) {
    throw const GraphFormatException(
      'This file has graphs more than $graphLevelsMax levels deep.',
    );
  }
  return graphFromJson(json.cast<String, Object?>(), types);
}

/// Reads a graph. Refuses another format or a newer version. Inside a good
/// file: a node of an unknown type is kept (it shows as missing and saves back
/// unchanged); a link that breaks a type rule is kept and reported; a link to
/// a node that isn't there, or a second link into one input, is dropped and
/// reported.
LoadResult graphFromJson(Map<String, Object?> json, NodeTypeRegistry types) {
  if (json['format'] != graphFormatName) {
    throw GraphFormatException('This file is not a $graphFormatName file.');
  }
  final version = json['version'];
  if (version is! int || version < 1) {
    throw const GraphFormatException('This file has no valid version number.');
  }
  if (version > graphFormatVersion) {
    throw GraphFormatException(
      'This file was saved by a newer version of the app (format $version; this app reads up to '
      '$graphFormatVersion). Update the app to open it.',
    );
  }
  final problems = <GraphProblem>[];
  final Graph graph;
  try {
    graph = Graph(
      id: json['id'] as String?,
      view: json['view'] == null
          ? const GraphView()
          : GraphView.fromJson((json['view'] as Map).cast()),
    );
    final next = (json['next'] as Map?)?.cast<String, Object?>();
    if (next != null) {
      graph.setCounters(
        node: next['node'] as int,
        link: next['link'] as int,
        group: (next['group'] as int?) ?? 1,
      );
    }

    for (final raw in (json['nodes'] as List? ?? const [])) {
      final node = Node.fromJson((raw as Map).cast());
      if (graph.nodes.containsKey(node.id)) {
        problems.add(
          GraphProblem(
            'duplicate_id',
            'Node id ${node.id} appears twice; the second was dropped.',
            ids: [node.id],
          ),
        );
        continue;
      }
      graph.nodes[node.id] = node;
      graph.reserveId(node.id);
      final type = types.typeOf(node);
      if (type == null) {
        problems.add(
          GraphProblem(
            'missing_type',
            'Node ${node.id} has type "${node.typeId}", which this app doesn\'t have. It is kept as is.',
            ids: [node.id],
          ),
        );
      } else {
        for (final e in node.settings.entries) {
          final spec = type.setting(e.key);
          final p = spec == null
              ? GraphProblem(
                  'no_setting',
                  '${type.title} has no setting "${e.key}"; it is kept as is.',
                  ids: [node.id, e.key],
                )
              : spec.check(e.value, node.id);
          if (p != null) problems.add(p);
        }
      }
    }

    // Inputs that already have a link: one set lookup per link, where
    // asking the graph each time looked through every link (n² on open).
    final taken = <SocketRef>{};
    for (final raw in (json['links'] as List? ?? const [])) {
      final link = Link.fromJson((raw as Map).cast());
      if (graph.links.containsKey(link.id)) {
        problems.add(
          GraphProblem(
            'duplicate_id',
            'Link id ${link.id} appears twice; the second was dropped.',
            ids: [link.id],
          ),
        );
        continue;
      }
      final missingEnds = [
        link.from.node,
        link.to.node,
      ].where((n) => !graph.nodes.containsKey(n));
      if (missingEnds.isNotEmpty) {
        problems.add(
          GraphProblem(
            'dangling_link',
            'Link ${link.id} goes to a node that isn\'t in the file; it was dropped.',
            ids: [link.id],
          ),
        );
        continue;
      }
      if (taken.contains(link.to)) {
        problems.add(
          GraphProblem(
            'input_taken',
            'Input ${link.to} has a second link (${link.id}); it was dropped.',
            ids: [link.id],
          ),
        );
        continue;
      }
      graph.links[link.id] = link;
      taken.add(link.to);
      graph.reserveId(link.id);
      final typesKnown =
          types.typeOf(graph.nodes[link.from.node]!) != null &&
          types.typeOf(graph.nodes[link.to.node]!) != null;
      if (typesKnown) {
        for (final p in checkLink(graph, types, link.from, link.to)) {
          problems.add(
            GraphProblem(
              'broken_link',
              'Link ${link.id} is kept but breaks a rule: ${p.message}',
              ids: [link.id, ...p.ids],
            ),
          );
        }
      }
    }
    for (final raw in (json['groups'] as List? ?? const [])) {
      final group = Group.fromJson((raw as Map).cast());
      if (graph.groups.containsKey(group.id)) {
        problems.add(
          GraphProblem(
            'duplicate_id',
            'Group id ${group.id} appears twice; the second was dropped.',
            ids: [group.id],
          ),
        );
        continue;
      }
      graph.groups[group.id] = group;
      graph.reserveId(group.id);
    }
  } on GraphFormatException {
    rethrow;
  } on Object catch (e) {
    // A wrong shape (a number where text should be, and so on).
    throw GraphFormatException('This graph file is damaged: $e');
  }
  return LoadResult(graph, problems);
}
