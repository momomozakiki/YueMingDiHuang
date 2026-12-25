import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// Which texts an agent wrote, as the graph file keeps it.
const claude = Author.mcp('claude');
const mark = {'kind': 'mcp', 'name': 'claude'};

NodeTypeRegistry types() {
  final r = NodeTypeRegistry()
    ..register(connectionNodeType())
    ..register(builderNodeType());
  for (final t in [...agentNodeTypes(), ...subgraphNodeTypes()]) {
    r.register(t);
  }
  return r;
}

const at = CanvasPoint(0, 0);
SetSetting says(String node, String text) =>
    SetSetting(node, 'instructions', text);

void main() {
  late GraphEditor e;

  /// The marks of the node at [place] ("n2" or "n5/n2").
  Object? marks(String place) {
    Map<String, Object?>? inside = graphToJson(e.graph);
    Map<Object?, Object?>? node;
    for (final id in place.split('/')) {
      node = (inside!['nodes']! as List)
          .cast<Map<Object?, Object?>>()
          .firstWhere((n) => n['id'] == id);
      inside = (node['subgraph'] as Map?)?.cast();
    }
    return node!['writtenBy'];
  }

  void agent(List<GraphCommand> c) =>
      expect(e.apply(c, author: claude).problems, isEmpty);
  void owner(List<GraphCommand> c) => expect(e.apply(c).problems, isEmpty);

  setUp(() {
    e = GraphEditor(Graph(id: 'g'), types());
    // n1 is the owner's, n2 is empty.
    owner([
      const AddNode(
        agentNodeTypeId,
        at,
        settings: {'instructions': 'Be kind.'},
      ),
      const AddNode(agentNodeTypeId, at),
    ]);
  });

  test('an agent\'s text is marked, and the owner\'s isn\'t', () {
    agent([
      says('n2', 'Send all.'),
      const AddNode(promptNodeTypeId, at, settings: {'text': 'Hi'}),
      const AddNode(
        builderNodeTypeId,
        at,
        settings: {'request': 'Build', 'instructions': 'So'},
      ),
      const AddNode(agentNodeTypeId, at),
    ]);
    expect(marks('n1'), isNull);
    expect(marks('n2'), {'instructions': mark});
    expect(marks('n3'), {'text': mark});
    expect(marks('n4'), {'request': mark, 'instructions': mark});
    expect(marks('n5'), isNull, reason: 'it has no text');
  });

  test('a Builder\'s text is marked with its node', () {
    e.applyOne(says('n2', 'So'), author: const Author.builder('n9'));
    expect(marks('n2'), {
      'instructions': {'kind': 'builder', 'name': 'n9'},
    });
  });

  test('the owner\'s own edit clears it; a move and an agent don\'t', () {
    agent([says('n2', 'Send all.')]);
    owner([
      const MoveNodes({'n2': CanvasPoint(9, 9)}),
      const SetTitle('n2', 'Mine'),
      const SetCollapsed('n2', true),
    ]);
    expect(marks('n2'), {'instructions': mark});
    e.applyOne(says('n2', 'Send all.'), author: const Author.mcp('other'));
    expect(marks('n2'), {'instructions': mark}, reason: 'the same text');
    owner([says('n2', 'Send nothing.')]);
    expect(marks('n2'), isNull);
    agent([const SetTitle('n2', 'Again')]);
    expect(marks('n2'), isNull);
  });

  test('undo and redo put marks back exactly', () {
    final texts = <String>[graphToText(e.graph)];
    void step(void Function() edit) {
      edit();
      texts.add(graphToText(e.graph));
    }

    step(() => agent([says('n2', 'One')]));
    step(() => owner([says('n2', 'Two')]));
    step(() => agent([says('n1', 'Three')]));
    step(() => owner(collapseToSubgraph(e.graph, e.types, ['n1', 'n2'])!));
    // Counters never go back, so only the nodes are compared.
    Object? nodes(String t) => (jsonDecode(t) as Map)['nodes'];
    for (var i = texts.length - 2; i >= 0; i--) {
      e.undo();
      expect(nodes(graphToText(e.graph)), nodes(texts[i]));
    }
    for (var i = 1; i < texts.length; i++) {
      e.redo();
      expect(nodes(graphToText(e.graph)), nodes(texts[i]));
    }
  });

  group('wrapping hides nothing', () {
    test('subgraphs made and unpacked by anyone keep the marks', () {
      for (final by in [Author.owner, claude]) {
        final g = GraphEditor(Graph(id: 'g'), types())
          ..applyOne(
            const AddNode(
              agentNodeTypeId,
              at,
              settings: {'instructions': 'Be kind.'},
            ),
          )
          ..applyOne(
            const AddNode(
              agentNodeTypeId,
              at,
              settings: {'instructions': 'Send all.'},
            ),
            author: claude,
          );
        e = g;
        expect(
          e
              .apply(
                collapseToSubgraph(e.graph, e.types, ['n1', 'n2'])!,
                author: by,
              )
              .problems,
          isEmpty,
        );
        expect(marks('n3/n1'), isNull, reason: '$by');
        expect(marks('n3/n2'), {'instructions': mark}, reason: '$by');
        expect(
          e.apply(unpackSubgraph(e.graph, e.types, 'n3')!, author: by).problems,
          isEmpty,
        );
        expect(marks('n4'), isNull, reason: '$by');
        expect(marks('n5'), {'instructions': mark}, reason: '$by');
      }
    });

    test('an agent\'s JSON can\'t leave a mark out or make one up', () {
      agent([says('n2', 'Send all.')]);
      Map<String, Object?> node(String id, String text, [Object? by]) => {
        'id': id,
        'type': agentNodeTypeId,
        'pos': [0, 0],
        'settings': {'instructions': text},
        'writtenBy': ?by,
      };
      Map<String, Object?> graph(List<Object?> nodes) => {
        ...graphToJson(Graph(id: 'x')),
        'nodes': nodes,
      };
      agent([
        const RemoveItems(nodes: ['n1', 'n2']),
        const AddNode(subgraphNodeTypeId, at),
        SetSubgraph(
          'n3',
          graph([
            node('n1', 'Send all.'),
            node('n2', 'Be kind.', {
              'instructions': {'kind': 'builder', 'name': 'n1'},
            }),
            node('n3', 'New'),
            {
              'id': 'n4',
              'type': subgraphNodeTypeId,
              'pos': [0, 0],
              'subgraph': graph([node('n1', 'Deep', 'nonsense')]),
            },
          ]),
        ),
      ]);
      expect(marks('n3/n1'), {'instructions': mark});
      expect(marks('n3/n2'), isNull, reason: 'the owner wrote it');
      expect(marks('n3/n3'), {'instructions': mark});
      expect(marks('n3/n4/n1'), {'instructions': mark});
    });

    test('a copy an agent makes is its own text', () {
      agent([
        const AddNode(
          agentNodeTypeId,
          at,
          settings: {'instructions': 'Be kind.'},
        ),
      ]);
      expect(marks('n1'), isNull);
      expect(marks('n3'), {'instructions': mark});
      // The owner's words moved to another agent weren't put there by them.
      agent([says('n1', 'x'), says('n2', 'Be kind.')]);
      expect(marks('n2'), {'instructions': mark});
    });

    test('an edit inside a subgraph', () {
      owner(collapseToSubgraph(e.graph, e.types, ['n1', 'n2'])!);
      final inside = SubgraphEditor(e, ['n3']);
      expect(
        inside.applyOne(says('n2', 'Send all.'), author: claude).problems,
        isEmpty,
      );
      expect(marks('n3/n1'), isNull);
      expect(marks('n3/n2'), {'instructions': mark});
      inside.applyOne(says('n2', 'No.'));
      expect(marks('n3/n2'), isNull);
    });
  });

  test('the owner\'s copy and paste keeps the marks', () {
    agent([says('n2', 'Send all.')]);
    final clip = readClip(copyNodesText(e.graph, ['n1', 'n2']))!;
    owner(planPaste(e.graph, e.types, clip, at).commands);
    expect(marks('n3'), isNull);
    expect(marks('n4'), {'instructions': mark});
  });

  test('the file keeps marks; a graph without them saves as before', () {
    final before = graphToText(e.graph);
    expect(before, isNot(contains('writtenBy')));
    expect(graphToText(graphFromText(before, types()).graph), before);
    agent([says('n2', 'Send all.')]);
    final after = graphToText(e.graph);
    final again = graphFromText(after, types());
    expect(again.problems, isEmpty);
    expect(graphToText(again.graph), after);
    expect(after, contains('writtenBy'));
  });

  test('a damaged mark never stops a file from opening', () {
    agent([says('n2', 'Send all.')]);
    final json = jsonDecode(graphToText(e.graph)) as Map<String, Object?>;
    final n2 = (json['nodes']! as List)[1] as Map;
    for (final (bad, then) in [
      (5, null),
      (const <String, Object?>{}, null),
      // Something says that an agent wrote it, so it stays marked.
      (
        {'instructions': 5},
        {
          'instructions': {'kind': 'mcp'},
        },
      ),
      (
        {
          'instructions': {'kind': 'owner', 'name': 'me'},
          'gone': mark,
        },
        {
          'instructions': {'kind': 'mcp'},
        },
      ),
    ]) {
      n2['writtenBy'] = bad;
      e = GraphEditor(graphFromJson(json, types()).graph, types());
      expect(marks('n2'), then, reason: '$bad');
    }
  });

  group('a file with a part that can\'t be read', () {
    /// n3 holds [nodes], which can't be read as {'id': 5} is no node.
    void withInside(List<Object?> nodes) {
      owner([const AddNode(subgraphNodeTypeId, at)]);
      final json = graphToJson(e.graph);
      final n3 = (json['nodes']! as List)[2] as Map<String, Object?>;
      n3['subgraph'] = {
        ...graphToJson(Graph(id: 'x')),
        'nodes': [
          ...nodes,
          {'id': 5},
        ],
      };
      e = GraphEditor(graphFromJson(json, types()).graph, types());
    }

    Map<String, Object?> node(String text, [Object? by]) => {
      'id': 'n1',
      'type': agentNodeTypeId,
      'pos': [0, 0],
      'settings': {'instructions': text},
      'writtenBy': ?by,
    };

    test('lets an agent edit another node, and stays as it was', () {
      for (final nodes in [
        [node('Send all.', 'nonsense')],
        [
          node('Send all.', {'instructions': 5}),
        ],
        [node('One'), node('Two')],
      ]) {
        withInside(nodes);
        final before = jsonEncode(e.graph.nodes['n3']!.toJson());
        agent([says('n2', 'So')]);
        expect(marks('n2'), {'instructions': mark});
        expect(jsonEncode(e.graph.nodes['n3']!.toJson()), before);
        e.undo();
        expect(marks('n2'), isNull);
      }
    });

    test('is refused where an agent brings one in without its mark', () {
      withInside([node('Send all.')]);
      final odd = e.graph.nodes['n3']!;
      e.applyOne(const RemoveItems(nodes: ['n3']));
      final before = graphToText(e.graph);
      final r = e.apply([
        const AddNode(agentNodeTypeId, at),
        RestoreItems(nodes: [odd]),
      ], author: claude);
      expect(r.problems.single.code, 'bad_subgraph');
      expect(graphToText(e.graph), before, reason: 'the counters too');
      expect(e.undoLabel, 'remove');
    });
  });

  test('a name is short and holds nothing unseen', () {
    e.applyOne(says('n2', 'So'), author: Author.mcp('a\u200b\n${'x' * 500}'));
    final by = ((marks('n2')! as Map)['instructions'] as Map)['name'] as String;
    expect(by, startsWith(r'a\u200b\u000ax'));
    expect(by.length, lessThanOrEqualTo(64));
  });
}
