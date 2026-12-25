/// Who wrote the longer texts of nodes, such as an agent's instructions. The
/// owner's own aren't marked; those last written by an agent or a Builder
/// are, so that a question can say whose words an agent follows.
library;

import 'dart:convert';

import 'author.dart';
import 'commands.dart';
import 'graph.dart';
import 'node_json.dart';
import 'node_type.dart';

/// The marks of a node as a file has it.
Map<String, Author> writersOf(NodeJson node) =>
    writersFromJson(node['writtenBy'], _settings(node));

Map<Object?, Object?> _settings(NodeJson node) => switch (node['settings']) {
  final Map<Object?, Object?> s => s,
  _ => const {},
};

/// The commands that mark what an edit by the agent [author] wrote, and put
/// back every mark that it changed, left out or made up. [before] is the
/// graph's nodes before the edit, and [graph] is as the edit left it.
///
/// It compares the two and doesn't look at the commands, so no way of
/// wrapping an edit gets round it. A text stays the owner's only where it was,
/// or when its whole node went to another place, as into a subgraph.
List<GraphCommand> signTexts(
  Map<String, Node> before,
  Graph graph,
  NodeTypeRegistry types,
  Author author,
) {
  final after = placedNodesOf(graph);
  final was = <String, NodeJson>{};
  final here = {for (final p in after) (p.place, p.node['type'])};
  final moved = <String, List<Map<String, Author>>>{};
  for (final (:place, :node) in placedNodes([
    for (final n in before.values) n.toJson(),
  ])) {
    was.putIfAbsent(place, () => node);
    if (here.contains((place, node['type']))) continue;
    (moved[_look(node)] ??= []).add(writersOf(node));
  }
  // With a marked and an unmarked node alike, the marked one is used first.
  for (final marks in moved.values) {
    marks.sort((a, b) => a.length.compareTo(b.length));
  }

  final seen = <String>{};
  NodeJson sign(String place, NodeJson node) {
    final texts = _texts(node, types);
    final old = seen.add(place) ? was[place] : null;
    final Map<String, Author> marks;
    if (old != null && old['type'] == node['type']) {
      final oldTexts = _settings(old), oldMarks = writersOf(old);
      marks = {
        for (final MapEntry(:key, value: text) in texts.entries)
          key: ?(oldTexts[key] == text ? oldMarks[key] : author.signed),
      };
    } else {
      final from = moved[_look(node)];
      marks = from != null && from.isNotEmpty
          ? from.removeLast()
          : {for (final key in texts.keys) key: author.signed};
    }
    final json = marks.isEmpty ? null : writersToJson(marks);
    if (jsonEncode(json) == jsonEncode(node['writtenBy'])) return node;
    return {...node, 'writtenBy': json}
      ..removeWhere((k, v) => k == 'writtenBy' && v == null);
  }

  return [
    for (final MapEntry(key: id, value: n) in changedNodes(
      graph,
      sign,
      // What nobody touched keeps the marks it has, even where it can't be
      // read and so can't be set either.
      sameInside: (n) => identical(before[n.id]?.subgraph, n.subgraph),
    ).entries) ...[
      SetWriters(id, n.writers),
      if (n.subgraph != null) SetSubgraph(id, n.subgraph),
    ],
  ];
}

/// What tells that a node is the same one in another place.
String _look(NodeJson node) => jsonEncode([node['type'], _settings(node)]);

/// The longer texts of [node] that aren't empty or as they start. For a type
/// that this app doesn't know, every text counts.
Map<String, String> _texts(NodeJson node, NodeTypeRegistry types) {
  final type = types['${node['type']}'];
  return {
    for (final MapEntry(:key, :value) in _settings(node).entries)
      if (key is String && value is String && value.isNotEmpty)
        if (type == null ||
            switch (type.setting(key)) {
              null => true,
              final s =>
                s.kind == SettingKind.multiline && s.defaultValue != value,
            })
          key: value,
  };
}
