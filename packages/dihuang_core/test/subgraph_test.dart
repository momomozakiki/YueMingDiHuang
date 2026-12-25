import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

NodeTypeRegistry registry() {
  final r = NodeTypeRegistry()..register(connectionNodeType());
  for (final t in [...agentNodeTypes(), ...subgraphNodeTypes()]) {
    r.register(t);
  }
  return r;
}

const _list = ModelListSpec(path: '/v1/models', list: 'data', id: 'id');

final local = Connection(
  id: 'eng',
  name: 'Engine',
  engine: 'test',
  hosted: false,
  baseUrl: 'http://127.0.0.1:9',
  models: _list,
  model: 'm1',
);

/// Prompt n1 and Connection n2 into Agent n3, Agent n3 into Output n4.
GraphEditor agentGraph({String prompt = 'Hi'}) {
  final e = GraphEditor(Graph(), registry());
  final r = e.apply([
    AddNode(
      promptNodeTypeId,
      const CanvasPoint(0, 0),
      settings: {'text': prompt},
    ),
    const AddNode(
      connectionNodeTypeId,
      CanvasPoint(0, 200),
      settings: {'connection': 'eng'},
    ),
    const AddNode(agentNodeTypeId, CanvasPoint(300, 0)),
    const AddNode(outputNodeTypeId, CanvasPoint(600, 0)),
    const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
    const AddLink(SocketRef('n2', 'connection'), SocketRef('n3', 'connection')),
    const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
  ]);
  expect(r.problems, isEmpty);
  return e;
}

/// A graph with one Graph input ("Question", text) into one Graph output
/// ("Answer", text), in graph-file form.
Map<String, Object?> passThrough({String type = 'text'}) {
  final inner = GraphEditor(Graph(), registry());
  final r = inner.apply([
    AddNode(
      graphInputTypeId,
      const CanvasPoint(0, 0),
      settings: {'name': 'Question', 'type': type},
    ),
    AddNode(
      graphOutputTypeId,
      const CanvasPoint(300, 0),
      settings: {'name': 'Answer', 'type': type},
    ),
    const AddLink(SocketRef('n1', 'value'), SocketRef('n2', 'value')),
  ]);
  expect(r.problems, isEmpty);
  return graphToJson(inner.graph);
}

/// Each link as "from type.socket -> to type.socket", sorted: the shape of
/// a graph without its ids.
List<String> shape(Graph g) => [
  for (final l in g.links.values)
    '${g.nodes[l.from.node]!.typeId}.${l.from.socket} -> '
        '${g.nodes[l.to.node]!.typeId}.${l.to.socket}',
]..sort();

String fileWithoutCounters(Graph g) {
  final json = Map<String, Object?>.from(graphToJson(g))..remove('next');
  return json.toString();
}

/// Answers each chat with "echo: " and the user's text.
Future<ChatResult> echo(
  Connection c,
  ChatRequest request, {
  ChatLimits limits = const ChatLimits(),
  ReadEnvironment? readEnvironment,
  void Function(ChatPiece piece)? onPiece,
  StopSignal? stop,
}) async => ChatResult.ok(
  content: 'echo: ${request.messages.last.content}',
  outputTokens: 1,
);

Future<(RunResult, Map<String, NodeRunState>)> run(
  Graph g, {
  RunLimits limits = const RunLimits(),
}) async {
  final states = <String, NodeRunState>{};
  final result = await runGraph(
    graph: g,
    types: registry(),
    connectionById: (id) => id == 'eng' ? local : null,
    approvals: RunApprovals(),
    approve: (_) async => true,
    limits: limits,
    readEnvironment: (_) => null,
    chat: echo,
    onNode: (id, s) => states[id] = s,
  );
  return (result, states);
}

/// The most levels of subgraphs that a file may have.
const graphLevels = 100;

void main() {
  editorTests();
  group('Subgraph node', () {
    test('its sockets are the Graph input and output nodes inside it', () {
      final e = GraphEditor(Graph(), registry());
      e.apply([const AddNode(subgraphNodeTypeId, CanvasPoint(0, 0))]);
      final empty = e.types.typeOf(e.graph.nodes['n1']!)!;
      expect(empty.inputs, isEmpty);
      expect(empty.outputs, isEmpty);

      final r = e.apply([SetSubgraph('n1', passThrough())]);
      expect(r.problems, isEmpty);
      final t = e.types.typeOf(e.graph.nodes['n1']!)!;
      expect(
        [for (final s in t.inputs) (s.key, s.type, s.label)],
        [('n1', 'text', 'Question')],
      );
      expect(
        [for (final s in t.outputs) (s.key, s.type, s.label)],
        [('n2', 'text', 'Answer')],
      );
    });

    test('it saves inside the parent file and opens again', () {
      final e = GraphEditor(Graph(), registry());
      e.apply([
        const AddNode(subgraphNodeTypeId, CanvasPoint(0, 0)),
        SetSubgraph('n1', passThrough()),
      ]);
      final text = graphToText(e.graph);
      final back = graphFromText(text, registry()).graph;
      expect(back.nodes['n1']!.subgraph, e.graph.nodes['n1']!.subgraph);
      final t = registry().typeOf(back.nodes['n1']!)!;
      expect(t.inputs.single.label, 'Question');
    });

    test('a new inside removes links that no longer fit, and undo puts '
        'them back', () {
      final e = agentGraph();
      e.apply([
        const AddNode(subgraphNodeTypeId, CanvasPoint(0, 400)), // n5
        SetSubgraph('n5', passThrough()),
        const AddLink(SocketRef('n1', 'text'), SocketRef('n5', 'n1')),
        const AddLink(SocketRef('n5', 'n2'), SocketRef('n4', 'text')),
      ]);
      // n4's old link from the agent was replaced by the one from n5.
      expect(e.graph.linkInto(const SocketRef('n4', 'text'))!.from.node, 'n5');
      final before = fileWithoutCounters(e.graph);

      // Change the input to carry a connection: the text link no longer
      // fits, the output link still does.
      final r = e.apply([SetSubgraph('n5', passThrough(type: 'connection'))]);
      expect(r.problems, isEmpty);
      expect(e.graph.linkInto(const SocketRef('n5', 'n1')), isNull);
      expect(e.graph.linkInto(const SocketRef('n4', 'text')), isNull);

      e.undo();
      expect(fileWithoutCounters(e.graph), before);

      // An empty inside drops every link.
      e.apply([const SetSubgraph('n5', null)]);
      expect(e.graph.linksOf('n5'), isEmpty);
      e.undo();
      expect(fileWithoutCounters(e.graph), before);
    });

    test('only a Subgraph node takes an inside, and only a real graph', () {
      final e = agentGraph();
      e.apply([const AddNode(subgraphNodeTypeId, CanvasPoint(0, 400))]);
      expect(
        e.apply([SetSubgraph('n3', passThrough())]).problems.single.code,
        'not_subgraph',
      );
      expect(
        e
            .apply([
              const SetSubgraph('n5', {'nodes': 'no'}),
            ])
            .problems
            .single
            .code,
        'bad_subgraph',
      );
    });

    test('set_subgraph goes through the command file form', () {
      final cmd = SetSubgraph('n5', passThrough());
      final back = GraphCommand.fromJson(cmd.toJson()) as SetSubgraph;
      expect(back.node, 'n5');
      expect(back.graph, cmd.graph);
    });
  });

  group('no edit makes a file that won\'t open again', () {
    /// [levels] graphs inside each other, the last one empty.
    Map<String, Object?> nest(int levels) {
      var g = graphToJson(Graph(id: 'last'));
      for (var i = 1; i < levels; i++) {
        final outer = GraphEditor(Graph(id: 'g$i'), registry());
        outer.graph.nodes['n1'] = Node(
          id: 'n1',
          typeId: subgraphNodeTypeId,
          position: const CanvasPoint(0, 0),
          subgraph: g,
        );
        g = graphToJson(outer.graph);
      }
      return g;
    }

    /// Refuses [edit] and leaves everything as it was.
    void refused(GraphEditor root, EditResult Function() edit) {
      final before = graphToText(root.graph), steps = root.undoDepth;
      final r = edit();
      expect(r.problems.single.code, 'bad_subgraph');
      expect(r.problems.single.message, contains('100'));
      expect(graphToText(root.graph), before);
      expect(root.undoDepth, steps);
      expect(graphFromText(before, registry()).graph.nodes, isNotEmpty);
    }

    /// A Subgraph n1 whose inside has [levels] levels.
    GraphEditor holding(int levels) => GraphEditor(Graph(id: 'g'), registry())
      ..applyOne(const AddNode(subgraphNodeTypeId, CanvasPoint(0, 0)))
      ..applyOne(SetSubgraph('n1', nest(levels)));

    test('by packing the graph over and over', () {
      final e = GraphEditor(Graph(id: 'g'), registry())
        ..applyOne(const AddNode(outputNodeTypeId, CanvasPoint(0, 0)));
      List<GraphCommand> pack() =>
          collapseToSubgraph(e.graph, e.types, e.graph.nodes.keys)!;
      for (var i = 0; i < graphLevels; i++) {
        expect(
          e.apply(pack(), author: const Author.mcp('x')).problems,
          isEmpty,
        );
      }
      refused(e, () => e.apply(pack(), author: const Author.mcp('x')));
      refused(e, () => e.apply(pack()));
      while (e.undo() != null) {}
      while (e.redo() != null) {}
      expect(
        subgraphDepth(
          graphFromText(graphToText(e.graph), e.types).graph,
          e.types,
        ),
        graphLevels,
      );
    });

    test('from inside a subgraph', () {
      final e = holding(graphLevels);
      final deepest = SubgraphEditor(e, List.filled(graphLevels, 'n1'));
      expect(deepest.open, isTrue);
      expect(
        deepest
            .applyOne(const AddNode(subgraphNodeTypeId, CanvasPoint(0, 0)))
            .problems,
        isEmpty,
      );
      refused(
        e,
        () => deepest.apply(
          collapseToSubgraph(deepest.graph, deepest.types, ['n1'])!,
        ),
      );
    });

    test('by a paste, or by putting nodes back', () {
      final clip = readClip(copyNodesText(holding(graphLevels).graph, ['n1']))!;
      final e = holding(1);
      final inside = SubgraphEditor(e, ['n1']);
      const at = CanvasPoint(0, 0);
      refused(
        e,
        () => inside.apply(
          planPaste(inside.graph, inside.types, clip, at).commands,
        ),
      );
      expect(
        e.apply(planPaste(e.graph, e.types, clip, at).commands).problems,
        isEmpty,
        reason: 'at the top it fits',
      );
      refused(
        e,
        () => e.applyOne(
          RestoreItems(
            nodes: [
              Node(
                id: 'n9',
                typeId: subgraphNodeTypeId,
                position: at,
                subgraph: nest(graphLevels + 1),
              ),
            ],
          ),
        ),
      );
    });
  });

  group('Make and unpack', () {
    test('selected nodes become one Subgraph with the crossing links as '
        'sockets, as one undo step', () {
      final e = agentGraph();
      final before = fileWithoutCounters(e.graph);
      final cmds = collapseToSubgraph(e.graph, e.types, ['n3'])!;
      final r = e.apply(cmds);
      expect(r.problems, isEmpty);

      final s = e.graph.nodes['n5']!;
      expect(s.typeId, subgraphNodeTypeId);
      expect(s.position, const CanvasPoint(300, 0));
      expect(e.graph.nodes.keys.toSet(), {'n1', 'n2', 'n4', 'n5'});
      final t = e.types.typeOf(s)!;
      expect([for (final i in t.inputs) i.type], ['text', 'connection']);
      expect([for (final o in t.outputs) o.type], ['text']);
      expect(shape(e.graph), [
        '$connectionNodeTypeId.connection -> $subgraphNodeTypeId.'
            '${t.inputs[1].key}',
        '$promptNodeTypeId.text -> $subgraphNodeTypeId.${t.inputs[0].key}',
        '$subgraphNodeTypeId.${t.outputs[0].key} -> $outputNodeTypeId.text',
      ]);
      final inner = innerGraph(s, e.types);
      expect(inner.nodes['n3']!.typeId, agentNodeTypeId);
      expect(shape(inner), [
        '$agentNodeTypeId.reply -> $graphOutputTypeId.value',
        '$graphInputTypeId.value -> $agentNodeTypeId.connection',
        '$graphInputTypeId.value -> $agentNodeTypeId.prompt',
      ]);

      e.undo();
      expect(fileWithoutCounters(e.graph), before);
    });

    test('unpacking puts the same nodes and links back', () {
      final e = agentGraph();
      final shapeBefore = shape(e.graph);
      e.apply(collapseToSubgraph(e.graph, e.types, ['n2', 'n3'])!);
      expect(shape(e.graph), isNot(shapeBefore));
      final r = e.apply(unpackSubgraph(e.graph, e.types, 'n5')!);
      expect(r.problems, isEmpty);
      expect(shape(e.graph), shapeBefore);
      expect(e.graph.nodes.containsKey('n5'), isFalse);
      expect(
        [for (final n in e.graph.nodesInOrder) n.typeId]..sort(),
        [for (final n in agentGraph().graph.nodesInOrder) n.typeId]..sort(),
      );
    });

    test('one outside output feeding two selected nodes makes one input', () {
      final e = agentGraph();
      e.apply([
        const AddNode(agentNodeTypeId, CanvasPoint(300, 300)), // n5
        const AddLink(SocketRef('n1', 'text'), SocketRef('n5', 'prompt')),
        const AddLink(
          SocketRef('n2', 'connection'),
          SocketRef('n5', 'connection'),
        ),
      ]);
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3', 'n5'])!);
      final t = e.types.typeOf(e.graph.nodes['n6']!)!;
      expect(t.inputs, hasLength(2));
      expect(t.outputs, hasLength(1)); // only n3's reply goes outside
    });

    test('a copied Subgraph keeps its inside, and each copy changes on its '
        'own', () {
      final e = agentGraph();
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!); // n5
      final plan = planPaste(
        e.graph,
        e.types,
        readClip(copyNodesText(e.graph, ['n1', 'n2', 'n5']))!,
        const CanvasPoint(0, 600),
      );
      final r = e.apply(plan.commands);
      expect(r.problems, isEmpty);
      final copy = plan.nodes.last;
      expect(e.graph.nodes[copy]!.subgraph, e.graph.nodes['n5']!.subgraph);
      // Its links came along too.
      expect(e.graph.linksOf(copy), hasLength(2));

      SubgraphEditor(e, [
        copy,
      ]).apply([const SetSetting('n3', 'instructions', 'Only the copy.')]);
      expect(
        innerGraph(e.graph.nodes['n5']!, e.types).nodes['n3']!.settings,
        isNot(contains('instructions')),
      );
    });

    test('nothing to make from no nodes, nothing to unpack from a non-'
        'Subgraph', () {
      final e = agentGraph();
      expect(collapseToSubgraph(e.graph, e.types, ['n99']), isNull);
      expect(unpackSubgraph(e.graph, e.types, 'n3'), isNull);
    });
  });

  group('Runs', () {
    test(
      'a run goes through a Subgraph as if its nodes were in place',
      () async {
        final plain = agentGraph(prompt: 'Hello');
        final (r1, s1) = await run(plain.graph);
        expect(r1.outcome, RunOutcome.done, reason: r1.message);

        final e = agentGraph(prompt: 'Hello');
        e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!);
        final (r2, s2) = await run(e.graph);
        expect(r2.outcome, RunOutcome.done, reason: r2.message);
        expect(s2['n4']!.text, s1['n4']!.text);
        expect(s2['n4']!.text, 'echo: Hello');
        expect(s2['n5/n3']!.status, NodeRunStatus.done);
      },
    );

    test('nested subgraphs run, and an Output inside shows its text', () async {
      final e = agentGraph(prompt: 'Deep');
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!); // n5
      // An Output node inside, fed by the agent too.
      final inner = GraphEditor(
        innerGraph(e.graph.nodes['n5']!, e.types),
        e.types,
      );
      final out = 'n${inner.graph.nextNodeNumber}';
      inner.apply([
        const AddNode(outputNodeTypeId, CanvasPoint(700, 300)),
        AddLink(const SocketRef('n3', 'reply'), SocketRef(out, 'text')),
      ]);
      e.apply([SetSubgraph('n5', graphToJson(inner.graph))]);
      // Wrap the Subgraph in another one.
      e.apply(collapseToSubgraph(e.graph, e.types, ['n5'])!); // n6
      expect(subgraphDepth(e.graph, e.types), 2);

      final (r, s) = await run(e.graph);
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(s['n4']!.text, 'echo: Deep');
      expect(s['n6/n5/n3']!.status, NodeRunStatus.done);
      final shown = [
        for (final k in s.keys)
          if (k.startsWith('n6/n5/') &&
              k != 'n6/n5/n3' &&
              s[k]!.text == 'echo: Deep')
            k,
      ];
      expect(shown, hasLength(1));
    });

    test('the depth limit from Settings holds', () async {
      final e = agentGraph();
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!);
      e.apply(collapseToSubgraph(e.graph, e.types, ['n5'])!);
      e.apply(collapseToSubgraph(e.graph, e.types, ['n6'])!); // n7, 3 deep
      expect(subgraphDepth(e.graph, e.types), 3);

      var (r, _) = await run(
        e.graph,
        limits: const RunLimits(subgraphDepth: 2),
      );
      expect(r.outcome, RunOutcome.cantRun);
      expect(r.problems.first.code, 'too_deep');
      expect(r.problems.first.ids, ['n7']);
      expect(r.problems.first.message, contains('graph.subgraph_depth'));

      (r, _) = await run(e.graph, limits: const RunLimits(subgraphDepth: 3));
      expect(r.outcome, RunOutcome.done, reason: r.message);

      final store = SettingsStore(coreSettings);
      expect(RunLimits.of(store).subgraphDepth, 8);
    });

    test('an unlinked Subgraph input is named in the problem', () async {
      final e = agentGraph();
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!);
      final promptLink = e.graph.linkInto(
        SocketRef('n5', e.types.typeOf(e.graph.nodes['n5']!)!.inputs[0].key),
      )!;
      e.apply([
        RemoveItems(links: [promptLink.id]),
      ]);
      final (r, _) = await run(e.graph);
      expect(r.outcome, RunOutcome.cantRun);
      final p = r.problems.singleWhere((p) => p.code == 'missing_input');
      expect(p.message, startsWith('Subgraph n5 needs a link into its "'));
      expect(p.message, contains('input.'));
      expect(p.ids.first, 'n5');
    });

    test('a Graph input outside any subgraph says so', () async {
      final e = agentGraph();
      e.apply([
        const AddNode(graphInputTypeId, CanvasPoint(0, 600)), // n5
        const AddLink(SocketRef('n5', 'value'), SocketRef('n3', 'prompt')),
      ]);
      final (r, _) = await run(e.graph);
      expect(r.problems.map((p) => p.code), contains('outside_subgraph'));
    });
  });

  test('nested ids sort after their parent and before the next node', () {
    final g = Graph();
    for (final id in ['n10', 'n5/n2', 'n5', 'n6', 'n5/n10', 'n5/n2/n1']) {
      g.nodes[id] = Node(
        id: id,
        typeId: 'x',
        position: const CanvasPoint(0, 0),
      );
    }
    expect(
      [for (final n in g.nodesInOrder) n.id],
      ['n5', 'n5/n2', 'n5/n2/n1', 'n5/n10', 'n6', 'n10'],
    );
  });

  test('the hidden socket type is never offered', () {
    final types = registry();
    expect(types[passNodeTypeId]!.hidden, isTrue);
    expect(types[subgraphNodeTypeId]!.hidden, isFalse);
  });
}

void editorTests() {
  group('Editing inside', () {
    test('a change inside is one step on the file; undo works inside and '
        'out', () {
      final e = agentGraph();
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!); // n5
      final inside = SubgraphEditor(e, ['n5']);
      expect(inside.open, isTrue);
      expect(inside.graph.nodes['n3']!.typeId, agentNodeTypeId);
      final rootSteps = e.undoDepth;
      final fileBefore = fileWithoutCounters(e.graph);

      final events = <GraphEvent>[];
      inside.events.listen(events.add);
      final r = inside.apply([
        const MoveNodes({'n3': CanvasPoint(50, 60)}),
      ]);
      expect(r.problems, isEmpty);
      expect(inside.graph.nodes['n3']!.position, const CanvasPoint(50, 60));
      expect(
        innerGraph(e.graph.nodes['n5']!, e.types).nodes['n3']!.position,
        const CanvasPoint(50, 60),
      );
      expect(e.undoDepth, rootSteps + 1);
      expect(events.single.kind, GraphEventKind.edit);
      expect(events.single.commands.single['op'], 'move_nodes');

      // Undo from inside undoes the file's step.
      inside.undo();
      expect(fileWithoutCounters(e.graph), fileBefore);
      expect(inside.graph.nodes['n3']!.position, const CanvasPoint(300, 0));
      // Redo from outside shows inside too.
      e.redo();
      expect(inside.graph.nodes['n3']!.position, const CanvasPoint(50, 60));
      expect(events.map((v) => v.kind), [
        GraphEventKind.edit,
        GraphEventKind.undo,
        GraphEventKind.redo,
      ]);
    });

    test('a refused change inside changes nothing anywhere', () {
      final e = agentGraph();
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!);
      final inside = SubgraphEditor(e, ['n5']);
      final steps = e.undoDepth;
      final r = inside.apply([
        const RemoveItems(nodes: ['n99']),
      ]);
      expect(r.applied, isFalse);
      expect(e.undoDepth, steps);
    });

    test('removing a Graph input two levels down drops the links to it at '
        'every level', () {
      final e = agentGraph();
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!); // n5
      e.apply(collapseToSubgraph(e.graph, e.types, ['n5'])!); // n6
      final deep = SubgraphEditor(e, ['n6', 'n5']);
      final inputs = [
        for (final n in deep.graph.nodesInOrder)
          if (n.typeId == graphInputTypeId) n.id,
      ];
      expect(inputs, hasLength(2));
      final before = fileWithoutCounters(e.graph);
      final r = deep.apply([
        RemoveItems(nodes: [inputs.first]),
      ]);
      expect(r.problems, isEmpty);
      // The file still opens, and n6 lost one input's link outside.
      expect(
        graphFromText(graphToText(e.graph), e.types).graph.nodes,
        hasLength(4),
      );
      final n6 = e.types.typeOf(e.graph.nodes['n6']!)!;
      final linkedIn = [
        for (final i in n6.inputs)
          if (e.graph.linkInto(SocketRef('n6', i.key)) != null) i.key,
      ];
      expect(n6.inputs, hasLength(2)); // the middle level keeps its input
      expect(linkedIn, hasLength(2));
      final middle = SubgraphEditor(e, ['n6']);
      final n5 = e.types.typeOf(middle.graph.nodes['n5']!)!;
      expect(n5.inputs, hasLength(1));
      expect(
        middle.graph.links.values.where((l) => l.to.node == 'n5'),
        hasLength(1),
      );

      e.undo();
      expect(fileWithoutCounters(e.graph), before);
    });

    test('undo that takes the Subgraph away closes the view inside', () {
      final e = agentGraph();
      e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!);
      final inside = SubgraphEditor(e, ['n5']);
      expect(inside.open, isTrue);
      e.undo();
      expect(inside.open, isFalse);
      expect(
        inside
            .apply([
              const MoveNodes({'n3': CanvasPoint(1, 1)}),
            ])
            .problems
            .single
            .code,
        'subgraph_gone',
      );
      e.redo();
      expect(inside.open, isTrue);
    });
  });
}
