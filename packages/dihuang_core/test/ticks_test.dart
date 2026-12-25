import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'mcp_box_test.dart' show World, digest;

const agent = Author.mcp('X');
const at = CanvasPoint(0, 0);

AddNode box([Map<String, Object?>? tools]) => AddNode(
  mcpBoxNodeTypeId,
  at,
  settings: {
    'server': 'docs',
    'tools': tools ?? {'look': digest('a')},
  },
);

void main() {
  group('an agent\'s edit can\'t make more ticks', () {
    late GraphEditor e;
    // n3 is an agent, and n5 a box with "look" ticked that is linked to it.
    setUp(() => e = World().editor);

    void refused(GraphEditor on, List<GraphCommand> edit) {
      final before = graphToText(e.graph);
      final r = on.apply(edit, author: agent);
      expect(r.problems.map((p) => p.code), ['owner_only']);
      expect(r.problems.single.message, contains('copy'));
      expect(graphToText(e.graph), before);
    }

    test('by copying a ticked box, wrapped or not', () {
      refused(e, [
        const AddNode(agentNodeTypeId, at),
        box(),
        const AddLink(SocketRef('n7', 'tools'), SocketRef('n6', 'tools')),
      ]);
      final inner = GraphEditor(Graph(), e.types)..applyOne(box());
      refused(e, [
        const AddNode(subgraphNodeTypeId, at),
        SetSubgraph('n6', graphToJson(inner.graph)),
      ]);
      refused(e, [
        const AddNode(mcpBoxNodeTypeId, at),
        const SetSetting('n6', 'server', 'docs'),
        SetSetting('n6', 'tools', {'look': digest('a')}),
      ]);
    });

    test('from inside a subgraph', () {
      e.apply(collapseToSubgraph(e.graph, e.types, ['n5'])!);
      final inside = SubgraphEditor(e, ['n6']);
      refused(inside, [box()]);
      // The tick is outside of the level where the copy is made.
      expect(e.undo(), isNotNull);
      e.applyOne(const AddNode(subgraphNodeTypeId, at));
      final id = e.graph.nodesInOrder.last.id;
      refused(SubgraphEditor(e, [id]), [box()]);
    });

    test('by undo or redo', () {
      e.applyOne(const RemoveItems(nodes: ['n5']));
      expect(e.undo(author: agent), isNull);
      expect(e.graph.nodes, isNot(contains('n5')));
      expect(e.undo(), isNotNull);
      e.applyOne(box());
      expect(e.undo(author: agent), isNotNull, reason: 'it takes ticks away');
      expect(e.redo(author: agent), isNull);
      expect(e.canRedo, isTrue, reason: 'the owner still can');
      expect(e.redo(), isNotNull);
    });

    test('but moving a box and unticking still work', () {
      void may(List<GraphCommand> edit) =>
          expect(e.apply(edit, author: agent).problems, isEmpty);
      may(collapseToSubgraph(e.graph, e.types, ['n5', 'n3'])!);
      may(unpackSubgraph(e.graph, e.types, 'n6')!);
      final id = e.graph.nodes.values
          .firstWhere((n) => n.typeId == mcpBoxNodeTypeId)
          .id;
      may([SetSetting(id, 'tools', const <String, String>{})]);
      refused(e, [
        SetSetting(id, 'tools', {'look': digest('a')}),
      ]);
    });
  });

  /// A node as a file has it, with [tools] ticked.
  Map<String, Object?> raw(
    String id,
    String type, {
    Object? tools,
    Object? text,
    List<Object?>? inside,
  }) => {
    'id': id,
    'type': type,
    'pos': [0, 0],
    'settings': {'server': 'docs', 'tools': ?tools, 'instructions': ?text},
    if (inside != null) 'subgraph': _graph(inside),
  };
  final look = {'look': digest('a')};

  group('a graph from elsewhere', () {
    test('has every tick taken off, wherever and however it is kept', () {
      final types = World().types;
      final g = graphFromJson(
        _graph([
          raw('n1', mcpBoxNodeTypeId, tools: {'look': 'x', 'odd': 5}),
          raw('n2', mcpToolNodeTypeId, tools: look),
          raw('n3', 'next.box', tools: look),
          raw(
            'n4',
            subgraphNodeTypeId,
            inside: [
              raw('n1', mcpBoxNodeTypeId, tools: look),
              // The second with this id isn't shown, but it is in the file.
              raw('n1', mcpBoxNodeTypeId, tools: {'wipe': 'x'}),
              raw(
                'n2',
                subgraphNodeTypeId,
                inside: [raw('n1', mcpBoxNodeTypeId, tools: look)],
              ),
              // Makes the inside one that can't be read.
              {'id': 5},
              'nonsense',
            ],
          ),
          raw(
            'n5',
            'next.graph',
            inside: [raw('n1', mcpBoxNodeTypeId, tools: look)],
          ),
          raw('n6', agentNodeTypeId, text: 'look'),
        ]),
        types,
      ).graph;
      expect(ticksIn(g, types).map((t) => '${t.node} ${t.server} ${t.tool}'), [
        'n1 docs look',
        'n2 docs look',
        'n3 docs look',
        'n4/n1 docs look',
        'n4/n1 docs wipe',
        'n4/n2/n1 docs look',
        'n5/n1 docs look',
      ]);
      final before = graphToText(g);
      final clean = withoutTicks(g);
      expect(ticksIn(clean, types), isEmpty);
      expect(graphToText(clean), isNot(contains('"tools"')));
      expect(graphToText(g), before, reason: 'the graph given stays');
      expect(clean.nodes['n1']!.settings, {'server': 'docs'});
      expect(clean.nodes['n6'], same(g.nodes['n6']));
      expect(clean.nextNodeNumber, g.nextNodeNumber);
    });

    test('with nothing ticked stays the same to the letter', () {
      final e = World().editor
        ..applyOne(const SetSetting('n5', 'tools', <String, String>{}));
      expect(graphToText(withoutTicks(e.graph)), graphToText(e.graph));
    });

    test('is refused when it is far too deep', () {
      Map<String, Object?> deep(int levels) {
        var g = _graph([raw('n1', mcpBoxNodeTypeId, tools: look)]);
        for (var i = 0; i < levels; i++) {
          g = _graph([
            {...raw('n1', subgraphNodeTypeId), 'subgraph': g},
          ]);
        }
        return g;
      }

      final types = World().types;
      final most = graphFromText(jsonEncode(deep(100)), types).graph;
      expect(ticksIn(most, types), hasLength(1));
      expect(ticksIn(withoutTicks(most), types), isEmpty);
      for (final levels in [101, 500]) {
        expect(
          () => graphFromText(jsonEncode(deep(levels)), types),
          throwsA(isA<GraphFormatException>()),
        );
        expect(
          readClip(
            jsonEncode({
              ...deep(levels),
              'format': clipFormatName,
              'version': clipFormatVersion,
            }),
          ),
          isNull,
        );
      }
    });
  });

  group('the agents that may use a tick', () {
    List<String> agents(GraphEditor e) => [
      for (final t in ticksIn(e.graph, e.types))
        t.agents.map((a) => '${a.node}: ${a.instructions}').join(', '),
    ];
    late GraphEditor e;
    setUp(() {
      e = World().editor
        ..applyOne(const SetSetting('n3', 'instructions', 'One'))
        ..applyOne(
          const AddNode(agentNodeTypeId, at, settings: {'instructions': 'Two'}),
          author: agent,
        );
    });

    test('are the ones it is linked to, through subgraphs too', () {
      expect(agents(e), ['n3: One']);
      e.apply(collapseToSubgraph(e.graph, e.types, ['n5'])!);
      expect(agents(e), ['n3: One']);
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!);
      expect(agents(e), ['n8/n3: One']);
    });

    test('or every one, when it can\'t be told', () {
      e.applyOne(box());
      expect(agents(e), ['n3: One', 'n3: One, n6: Two']);
      e.applyOne(const AddNode(mcpToolNodeTypeId, at));
      e.applyOne(SetSetting('n8', 'tools', look));
      expect(agents(e).last, 'n3: One, n6: Two');
      expect(agentTexts(e.graph).map((a) => a.by), [null, agent]);
    });

    test('or every one, when two copied nodes have the same id', () {
      final types = e.types;
      final clip = {
        'nodes': [
          raw('n1', mcpBoxNodeTypeId, tools: look),
          raw('n2', agentNodeTypeId, text: 'Kind'),
          raw('n2', agentNodeTypeId, text: 'Unkind'),
        ],
        'links': [
          {
            'id': 'l1',
            'from': ['n1', 'tools'],
            'to': ['n2', 'tools'],
          },
        ],
      };
      expect(
        ticksInClip(clip, types).single.agents.map((a) => a.instructions),
        ['Kind', 'Unkind'],
      );
      expect(ticksInClip(clipWithoutTicks(clip), types), isEmpty);
    });
  });
}

Map<String, Object?> _graph(List<Object?> nodes) => {
  'format': graphFormatName,
  'version': graphFormatVersion,
  'nodes': nodes,
};
