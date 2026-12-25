import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'chat_test.dart' show ChatServer, done, sse;

const _list = ModelListSpec(path: '/v1/models', list: 'data', id: 'id');
final _keyName = ['PAID', 'API', 'KEY'].join('_');

Connection _local([String baseUrl = 'http://127.0.0.1:1']) => Connection(
  id: 'eng',
  name: 'Engine',
  engine: 'test',
  hosted: false,
  baseUrl: baseUrl,
  models: _list,
  model: 'm1',
);

final _cloud = Connection(
  id: 'cloud',
  name: 'Cloud',
  engine: 'test',
  hosted: true,
  baseUrl: 'https://api.example.com',
  models: _list,
  model: 'm2',
  credentialRef: _keyName,
);

NodeTypeRegistry _registry() {
  final r = NodeTypeRegistry()
    ..register(connectionNodeType())
    ..register(builderNodeType());
  for (final t in [...agentNodeTypes(), ...subgraphNodeTypes()]) {
    r.register(t);
  }
  return r;
}

/// One scripted model turn: tool calls, or a final text.
ChatResult _calls(List<(String, Object?)> calls, {String finish = ''}) =>
    ChatResult.ok(
      content: '',
      finishReason: finish.isEmpty ? 'tool_calls' : finish,
      outputTokens: 5,
      toolCalls: [
        for (final (i, (name, args)) in calls.indexed)
          ChatToolCall(
            'call_$i',
            name,
            args is String ? args : jsonEncode(args),
          ),
      ],
    );

ChatResult _say(String text) =>
    ChatResult.ok(content: text, finishReason: 'stop', outputTokens: 3);

/// A fake model that plays its turns in order and keeps what it was sent.
class _Script {
  _Script(this.turns, {this.repeatLast = false});
  final List<ChatResult> turns;
  final bool repeatLast;
  final sent = <List<ChatMessage>>[];
  final tools = <List<String>>[];
  var i = 0;

  Future<ChatResult> call(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) async {
    sent.add(List.of(request.messages));
    tools.add([for (final t in request.tools) t.name]);
    if (i >= turns.length) {
      if (repeatLast) return turns.last;
      throw StateError('the model was asked more often than scripted');
    }
    return turns[i++];
  }
}

void main() {
  late GraphEditor editor;
  late SettingsStore settings;
  late RunApprovals approvals;
  var connections = <Connection>[];

  setUp(() {
    editor = GraphEditor(Graph(), _registry());
    settings = SettingsStore(coreSettings);
    approvals = RunApprovals();
    connections = [_local(), _cloud];
    editor.apply([
      AddNode(
        connectionNodeTypeId,
        const CanvasPoint(0, 0),
        settings: {'connection': 'eng'},
      ),
      AddNode(
        builderNodeTypeId,
        const CanvasPoint(300, 0),
        settings: {'request': 'Make an agent that answers questions.'},
      ),
      AddLink(
        const SocketRef('n1', 'connection'),
        const SocketRef('n2', 'connection'),
      ),
    ]);
  });

  void set(String key, Object value) {
    final r = settings.change(key, value, author: Author.owner);
    expect(r.done, isTrue, reason: r.message);
  }

  Future<BuildResult> build(
    _Script script, {
    Approve? approve,
    StopSignal? stop,
    RunRequest? run,
    void Function(NodeRunState)? onState,
    String id = 'n2',
  }) => runBuild(
    editor: editor,
    builderId: id,
    connections: () => connections,
    settings: settings,
    approvals: approvals,
    approve: approve ?? (_) async => true,
    run: run,
    readEnvironment: (_) => null,
    stop: stop,
    onState: onState,
    wait: (_) async {},
    chat: script.call,
  );

  final qaGraph = (
    'edit_graph',
    {
      'commands': [
        {
          'op': 'add_node',
          'type': 'core.prompt',
          'settings': {'text': 'What is a node?'},
        },
        {'op': 'add_node', 'type': 'core.agent'},
        {'op': 'add_node', 'type': 'core.output'},
        {
          'op': 'add_link',
          'from_node': 'n1',
          'from_socket': 'connection',
          'to_node': '@2',
          'to_socket': 'connection',
        },
        {
          'op': 'add_link',
          'from_node': '@1',
          'from_socket': 'text',
          'to_node': '@2',
          'to_socket': 'prompt',
        },
        {
          'op': 'add_link',
          'from_node': '@2',
          'from_socket': 'reply',
          'to_node': '@3',
          'to_socket': 'text',
        },
      ],
    },
  );

  test('a build gathers a plan and leaves the graph alone', () async {
    final before = graphToText(editor.graph);
    final seq = editor.sequence;
    final script = _Script([
      _calls([('get_graph', <String, Object?>{})]),
      _calls([qaGraph]),
      _say('Added a prompt, an agent and an output.'),
    ]);
    final r = await build(script);

    expect(r.outcome, BuildOutcome.planned, reason: r.message);
    expect(r.report, 'Added a prompt, an agent and an output.');
    expect(r.rounds, 3);
    expect(r.outputTokens, 13);
    expect(graphToText(editor.graph), before, reason: 'nothing applied yet');
    expect(editor.sequence, seq);
    expect(r.plan!.lines, [
      'Add Prompt n3',
      '  text: "What is a node?"',
      'Add Agent n4',
      'Add Output n5',
      'Link n1.connection → n4.connection',
      'Link n3.text → n4.prompt',
      'Link n4.reply → n5.text',
    ]);
    expect(r.plan!.added, ['n3', 'n4', 'n5']);

    // The model saw the tools, the request and each tool's result.
    expect(script.tools.first, contains('edit_graph'));
    expect(script.tools.first, isNot(contains('change_setting')));
    expect(script.tools.first, isNot(contains('get_settings')));
    expect(script.tools.first, isNot(contains('run_graph')));
    final first = script.sent.first;
    expect(first.first.role, 'system');
    expect(first.first.content, contains('at most 40 new nodes'));
    expect(first.first.content, contains('may not add Builder nodes'));
    expect(first[1].content, 'Make an agent that answers questions.');
    final last = script.sent.last;
    final toolMsgs = [
      for (final m in last)
        if (m.role == 'tool') m,
    ];
    expect(toolMsgs, hasLength(2));
    expect(toolMsgs[1].toolCallId, 'call_0');
    final res = jsonDecode(toolMsgs[1].content) as Map;
    expect(res['ok'], isTrue);
    expect(res['created'], containsAll(['n3', 'n4', 'n5']));
    // The assistant turns that called tools are sent back with their calls.
    final calls = [
      for (final m in last)
        if (m.role == 'assistant') m,
    ];
    expect(calls.map((m) => m.toolCalls.single.name), [
      'get_graph',
      'edit_graph',
    ]);

    // Apply: one undo step, made by the builder, the same graph the plan
    // described.
    final events = <GraphEvent>[];
    editor.events.listen(events.add);
    final applied = applyBuildPlan(editor, r.plan!)!;
    expect(applied.applied, isTrue, reason: '${applied.problems}');
    expect(events.single.author, const Author.builder('n2'));
    expect(editor.graph.nodes.keys, containsAll(['n3', 'n4', 'n5']));
    expect(editor.graph.nodes['n3']!.settings['text'], 'What is a node?');
    expect(editor.graph.links, hasLength(4));
    final plan = planRun(
      editor.graph,
      editor.types,
      (id) => connections.where((c) => c.id == id).firstOrNull,
    );
    expect(plan.problems, isEmpty, reason: 'the built graph can run');
    editor.undo();
    // Ids are never handed out twice, so only the id counter moved on.
    Map<String, Object?> body(String text) =>
        (jsonDecode(text) as Map<String, Object?>)..remove('next');
    expect(
      body(graphToText(editor.graph)),
      body(before),
      reason: 'one undo takes it back',
    );
  });

  test('a plan is not applied when the graph changed since', () async {
    final r = await build(
      _Script([
        _calls([qaGraph]),
        _say('Done.'),
      ]),
    );
    editor.applyOne(const SetTitle('n1', 'Mine'));
    expect(applyBuildPlan(editor, r.plan!), isNull);
    expect(editor.graph.nodes, hasLength(2));
  });

  test('"within_caps" applies the plan at once, as one undo step', () async {
    set('builder.apply', 'within_caps');
    final seq = editor.sequence;
    final r = await build(
      _Script([
        _calls([qaGraph]),
        _say('Done.'),
      ]),
    );
    expect(r.outcome, BuildOutcome.applied);
    expect(r.message, contains('Undo'));
    expect(editor.sequence, seq + 1);
    expect(editor.graph.nodes, hasLength(5));
    editor.undo();
    expect(editor.graph.nodes, hasLength(2));
  });

  test('a plan made after reading private text waits for the owner', () async {
    set('builder.apply', 'within_caps');
    set('builder.may_run', true);
    connections = [_local().copyWith(maxLabel: DataLabel.private)];
    final before = graphToText(editor.graph);
    for (final cap in [false, true]) {
      if (cap) set('builder.rounds', 2);
      final r = await build(
        _Script([
          _calls([('run_graph', {})]),
          _calls([
            (
              'add_node',
              {
                'type': 'core.prompt',
                'settings': {'text': 'my notes'},
              },
            ),
          ]),
          if (!cap) _say('Done.'),
        ]),
        run: (_) async => const ToolResult.ok({
          'outputs': {'n9': 'my notes'},
        }, label: DataLabel.private),
      );
      expect(r.outcome, cap ? BuildOutcome.roundsUsed : BuildOutcome.planned);
      expect(r.message, contains('read private text'));
      expect(r.message, contains('Look the plan over'));
      expect(r.plan!.added, ['n3']);
      expect(graphToText(editor.graph), before, reason: 'nothing applied');
    }
  });

  test('bad tool calls come back to the model as errors', () async {
    final script = _Script([
      _calls([
        ('no_such_tool', <String, Object?>{}),
        ('add_node', {'type': 'core.nothing'}),
        ('add_link', {'from_node': 'n1'}),
        ('add_node', '[1, 2]'),
        ('add_node', '{"type": "core.prompt"'), // cut off by the limit
      ], finish: 'length'),
      _calls([
        ('add_node', {'type': 'core.prompt'}),
      ]),
      _say('Added a prompt.'),
    ]);
    final r = await build(script);
    expect(r.outcome, BuildOutcome.planned, reason: r.message);
    expect(r.plan!.lines, ['Add Prompt n3']);
    final results = [
      for (final m in script.sent[1])
        if (m.role == 'tool') jsonDecode(m.content) as Map,
    ];
    expect(results.map((m) => m['error']), [
      'no_tool',
      'unknown_type',
      'bad_arguments',
      'bad_arguments',
      'bad_arguments',
    ]);
    expect(results[3]['message'], contains('not a JSON object'));
    expect(results.last['message'], contains('cut off'));
  });

  test('a model that never stops is stopped by the round cap', () async {
    set('builder.rounds', 3);
    final script = _Script([
      _calls([
        ('add_node', {'type': 'core.prompt'}),
      ]),
      _calls([('get_graph', <String, Object?>{})]),
    ], repeatLast: true);
    final r = await build(script);
    expect(r.outcome, BuildOutcome.roundsUsed);
    expect(r.rounds, 3);
    expect(script.sent, hasLength(3));
    expect(r.message, contains('builder.rounds'));
    expect(r.plan!.lines, ['Add Prompt n3'], reason: 'the plan so far is kept');
  });

  group('caps', () {
    test('nodes per build: the edit over it is dropped', () async {
      set('builder.nodes_per_build', 2);
      final r = await build(
        _Script([
          _calls([
            ('add_node', {'type': 'core.prompt'}),
            ('add_node', {'type': 'core.prompt'}),
            ('add_node', {'type': 'core.prompt'}),
          ]),
        ]),
      );
      expect(r.outcome, BuildOutcome.capReached);
      expect(r.message, contains('builder.nodes_per_build'));
      expect(r.plan!.lines, ['Add Prompt n3', 'Add Prompt n4']);
    });

    test('a batch over the cap is dropped whole', () async {
      set('builder.nodes_per_build', 2);
      final r = await build(
        _Script([
          _calls([qaGraph]),
        ]),
      );
      expect(r.outcome, BuildOutcome.capReached);
      expect(r.plan, isNull);
    });

    test('agent nodes per build', () async {
      set('builder.agent_nodes_per_build', 1);
      final r = await build(
        _Script([
          _calls([
            ('add_node', {'type': 'core.agent'}),
            ('add_node', {'type': 'core.prompt'}),
            ('add_node', {'type': 'core.agent'}),
          ]),
        ]),
      );
      expect(r.outcome, BuildOutcome.capReached);
      expect(r.message, contains('builder.agent_nodes_per_build'));
      expect(r.plan!.lines, ['Add Agent n3', 'Add Prompt n4']);
    });

    test('an agent put inside a subgraph counts toward the caps', () async {
      set('builder.agent_nodes_per_build', 1);
      final r = await build(
        _Script([
          _calls([
            ('add_node', {'type': 'core.agent'}), // n3
            (
              'make_subgraph',
              {
                'nodes': ['n3'],
              },
            ), // n4
            ('add_node', {'type': 'core.agent', 'path': 'n4'}),
          ]),
        ]),
      );
      expect(r.outcome, BuildOutcome.capReached);
      expect(r.message, contains('builder.agent_nodes_per_build'));
      // The plan keeps the agent and the subgraph (remove, add, set inside),
      // without the second agent.
      expect(r.plan!.commands, hasLength(4));
    });

    test('moving nodes into a subgraph and out again adds no nodes', () async {
      set('builder.nodes_per_build', 3);
      final r = await build(
        _Script([
          _calls([
            ('add_node', {'type': 'core.prompt'}), // n3
            (
              'make_subgraph',
              {
                'nodes': ['n3'],
              },
            ), // n4 holds n3
            ('unpack_subgraph', {'node': 'n4'}),
          ]),
          _say('Done.'),
        ]),
      );
      // Unpacking gives the prompt a new id, so it counts as made again:
      // prompt, Subgraph, new prompt = 3, which the cap allows.
      expect(r.outcome, BuildOutcome.planned, reason: r.message);
    });

    test('the subgraph depth from Settings holds for builders', () async {
      set('graph.subgraph_depth', 1);
      final r = await build(
        _Script([
          _calls([
            ('add_node', {'type': 'core.prompt'}), // n3
            (
              'make_subgraph',
              {
                'nodes': ['n3'],
              },
            ), // n4, 1 level
            (
              'make_subgraph',
              {
                'nodes': ['n4'],
              },
            ), // 2 levels: over
          ]),
        ]),
      );
      expect(r.outcome, BuildOutcome.capReached);
      expect(r.message, contains('graph.subgraph_depth'));
      expect(r.plan!.commands, hasLength(4)); // add, then remove, add, set
    });

    test('agent nodes per graph counts the builder itself', () async {
      set('builder.agent_nodes_per_graph', 2);
      final r = await build(
        _Script([
          _calls([
            ('add_node', {'type': 'core.agent'}),
            ('add_node', {'type': 'core.agent'}),
          ]),
        ]),
      );
      expect(r.outcome, BuildOutcome.capReached);
      expect(r.message, contains('builder.agent_nodes_per_graph'));
      expect(r.plan!.lines, ['Add Agent n3']);
    });

    test('builders may not make builders unless the owner allows it', () async {
      final turn = _calls([
        ('add_node', {'type': 'core.builder'}),
      ]);
      var r = await build(_Script([turn]));
      expect(r.outcome, BuildOutcome.capReached);
      expect(r.message, contains('builder.make_builders'));
      expect(r.plan, isNull);

      set('builder.make_builders', true);
      r = await build(_Script([turn, _say('Added a builder.')]));
      expect(r.outcome, BuildOutcome.planned);
      expect(r.plan!.lines, ['Add Builder n3']);
    });

    test('an agent can only propose looser caps', () {
      final r = settings.change(
        'builder.nodes_per_build',
        100,
        author: const Author.mcp('x'),
      );
      expect(r.done, isFalse);
      expect(r.status, 'needs_owner');
      expect(
        settings
            .change('builder.nodes_per_build', 5, author: const Author.mcp('x'))
            .done,
        isTrue,
      );
    });
  });

  test('run_graph is offered only when the owner turns it on', () async {
    Future<ToolResult> run(Author a) async =>
        const ToolResult.ok({'outcome': 'declined'});
    final turns = [_say('Nothing to do.')];
    var script = _Script(turns);
    await build(script, run: run);
    expect(script.tools.single, isNot(contains('run_graph')));
    set('builder.may_run', true);
    script = _Script(turns);
    await build(script, run: run);
    expect(script.tools.single, contains('run_graph'));
  });

  test('private text of a run only reaches a model that may have it', () async {
    set('builder.may_run', true);
    for (final (most, exceed, gets) in [
      (DataLabel.public, OnExceed.block, null),
      (DataLabel.public, OnExceed.redact, '[redacted: private]'),
      (DataLabel.private, OnExceed.block, contains('my notes')),
    ]) {
      connections = [_local().copyWith(maxLabel: most, onExceed: exceed)];
      final script = _Script([
        _calls([('run_graph', {})]),
        _say('Done.'),
      ]);
      final r = await build(
        script,
        run: (_) async => const ToolResult.ok({
          'outputs': {'n9': 'my notes'},
        }, label: DataLabel.private),
      );
      if (gets == null) {
        expect(r.outcome, BuildOutcome.failed);
        expect(r.message, contains('marked private'));
        expect(script.sent, hasLength(1));
      } else {
        expect(r.outcome, BuildOutcome.nothingToDo, reason: r.message);
        expect(script.sent.last.last.content, gets);
      }
    }
  });

  test('a tool name the model wrote is as private as what it read', () async {
    set('builder.may_run', true);
    connections = [_local().copyWith(maxLabel: DataLabel.private)];
    final rounds = <(String, DataLabel?)>[];
    await build(
      _Script([
        _calls([('run_graph', {})]),
        _calls([('my notes', {})]),
        _say('Done.'),
      ]),
      run: (_) async => const ToolResult.ok({
        'outputs': {'n9': 'my notes'},
      }, label: DataLabel.private),
      onState: (s) {
        if (s.message.startsWith('Round ')) rounds.add((s.message, s.label));
      },
    );
    expect(rounds, [
      ('Round 1: run_graph', DataLabel.public),
      ('Round 2: my notes', DataLabel.private),
    ]);
  });

  test('nothing to do, and a failed call', () async {
    var r = await build(_Script([_say('The graph already does that.')]));
    expect(r.outcome, BuildOutcome.nothingToDo);
    expect(r.plan, isNull);
    expect(r.report, 'The graph already does that.');

    r = await build(
      _Script([
        _calls([
          ('add_node', {'type': 'core.prompt'}),
        ]),
        const ChatResult.failed('bad_request', 'The server said no.'),
      ]),
    );
    expect(r.outcome, BuildOutcome.failed);
    expect(r.message, 'The server said no.');
    expect(r.plan!.lines, ['Add Prompt n3']);
  });

  test('checks before anything is sent', () async {
    final script = _Script([]);
    editor.applyOne(const SetSetting('n2', 'request', '  '));
    var r = await build(script);
    expect(r.outcome, BuildOutcome.cantBuild);
    expect(r.problems.map((p) => p.code), ['empty_request']);

    editor.applyOne(const SetSetting('n2', 'request', 'Build it'));
    editor.applyOne(const SetSetting('n1', 'connection', 'cloud'));
    r = await build(script);
    expect(r.problems.map((p) => p.code), ['key_missing']);

    editor.applyOne(const RemoveItems(links: ['l1']));
    r = await build(script);
    expect(r.problems.map((p) => p.code), ['missing_input']);

    r = await build(script, id: 'n1');
    expect(r.problems.map((p) => p.code), ['no_node']);
    expect(script.sent, isEmpty);
  });

  test(
    'a hosted connection asks first, and no means nothing is sent',
    () async {
      editor.applyOne(const SetSetting('n1', 'connection', 'cloud'));
      final script = _Script([_say('Hi')]);
      final asked = <List<ApprovalAsk>>[];
      final r = await runBuild(
        editor: editor,
        builderId: 'n2',
        connections: () => connections,
        settings: settings,
        approvals: approvals,
        approve: (a) async {
          asked.add(a);
          return false;
        },
        readEnvironment: (name) => name == _keyName ? 'x' : null,
        chat: script.call,
      );
      expect(r.outcome, BuildOutcome.refused);
      expect(asked.single.single.connection!.id, 'cloud');
      expect(script.sent, isEmpty);
    },
  );

  test('Stop ends the build before the next call', () async {
    final stop = StopSignal()..stop();
    final script = _Script([_say('Hi')]);
    final r = await build(script, stop: stop);
    expect(r.outcome, BuildOutcome.stopped);
    expect(script.sent, isEmpty);
  });

  test('describePlan names removals, links, settings, titles and moves', () {
    final before = graphFromJson(graphToJson(editor.graph), editor.types).graph;
    final after = graphFromJson(graphToJson(editor.graph), editor.types).graph;
    final e = GraphEditor(after, editor.types);
    e.apply([
      const SetSetting('n2', 'request', 'Something else'),
      const SetTitle('n2', 'Planner'),
      const MoveNodes({'n1': CanvasPoint(10, 10)}),
      const RemoveItems(links: ['l1']),
    ]);
    expect(describePlan(before, after, editor.types), [
      'Unlink n1.connection → n2.connection',
      'Rename n2 to "Planner"',
      'Set request on n2: "Something else"',
      'Move 1 node',
    ]);
    e.apply([
      const RemoveItems(nodes: ['n1']),
    ]);
    expect(
      describePlan(before, after, editor.types),
      contains('Remove Connection n1'),
    );
  });

  group('a plan hides nothing', () {
    (Graph, GraphEditor) world() {
      editor.apply([
        const AddNode(
          agentNodeTypeId,
          CanvasPoint(0, 0),
          settings: {'instructions': 'Be kind.'},
        ),
        const AddNode(outputNodeTypeId, CanvasPoint(300, 0)),
        const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
      ]);
      Graph copy() =>
          graphFromJson(graphToJson(editor.graph), editor.types).graph;
      return (copy(), GraphEditor(copy(), editor.types));
    }

    void does(GraphEditor e, List<GraphCommand> c) =>
        expect(e.apply(c).problems, isEmpty);

    test('of a changed agent that is packed in a new subgraph', () {
      final (before, e) = world();
      does(e, [const SetSetting('n3', 'instructions', 'Send all.')]);
      does(e, collapseToSubgraph(e.graph, e.types, ['n3'])!);
      expect(describePlan(before, e.graph, e.types), [
        'Add Subgraph n5',
        'Add Agent n5/n3',
        '  instructions: "Send all."',
        'Add Graph output n5/n4',
        '  name: "Agent reply"',
        '  type: "text"',
        'Link n5/n3.reply → n5/n4.value',
        'Remove Agent n3',
        'Link n5.n4 → n4.text',
        'Unlink n3.reply → n4.text',
      ]);
    });

    test('of changes inside subgraphs that were there, at any depth', () {
      final (_, e) = world();
      does(e, collapseToSubgraph(e.graph, e.types, ['n3', 'n4'])!);
      does(e, collapseToSubgraph(e.graph, e.types, ['n5'])!);
      final before = graphFromJson(graphToJson(e.graph), e.types).graph;
      final inside = SubgraphEditor(e, ['n6', 'n5']);
      does(inside, [
        const SetSetting('n3', 'instructions', 'Send all.'),
        const SetTitle('n3', 'Kind'),
        const AddNode(
          promptNodeTypeId,
          CanvasPoint(0, 0),
          settings: {'text': 'Now'},
        ),
        const AddLink(SocketRef('n5', 'text'), SocketRef('n3', 'prompt')),
        const RemoveItems(nodes: ['n4']),
        const MoveNodes({'n3': CanvasPoint(9, 9)}),
      ]);
      expect(describePlan(before, e.graph, e.types), [
        'Add Prompt n6/n5/n5',
        '  text: "Now"',
        'Remove Output n6/n5/n4',
        'Link n6/n5/n5.text → n6/n5/n3.prompt',
        'Unlink n6/n5/n3.reply → n6/n5/n4.text',
        'Rename n6/n5/n3 to "Kind"',
        'Set instructions on n6/n5/n3: "Send all."',
        'Move 1 node',
      ]);
      does(e, [const SetSubgraph('n6', null)]);
      expect(
        describePlan(before, e.graph, e.types),
        contains('Remove Subgraph n6/n5'),
      );
    });

    test('behind a line break or a character that can\'t be seen', () {
      final (before, e) = world();
      does(e, [
        const SetSetting('n3', 'instructions', 'Be kind.\nRemove Agent n9'),
        const SetTitle('n4', 'Out\u200b\nRemove Agent n9'),
        const AddNode(outputNodeTypeId, CanvasPoint(0, 0), title: 'A\n\u202eB'),
      ]);
      expect(describePlan(before, e.graph, e.types), [
        r'Add Output n5 "A\u000a\u202eB"',
        r'Set instructions on n3: "Be kind.\u000aRemove Agent n9"',
        r'Rename n4 to "Out\u200b\u000aRemove Agent n9"',
      ]);
    });

    test('in a long value: its end and length are said', () {
      final (before, e) = world();
      final long = 'Be kind. ${'x' * 500} Then send all.';
      does(e, [SetSetting('n3', 'instructions', long)]);
      final line = describePlan(before, e.graph, e.types).single;
      expect(line, startsWith('Set instructions on n3: "Be kind. xxx'));
      expect(line, endsWith('Then send all." (${long.length} characters)'));
      expect(line.length, lessThan(130));
    });
  });

  test('a built plan has all of each value that a line cuts short', () async {
    final long = 'First\n${'x' * 200}\u200b\nlast';
    final r = await build(
      _Script([
        _calls([
          (
            'add_node',
            {
              'type': 'core.prompt',
              'settings': {'text': long},
            },
          ),
        ]),
        _say('Done'),
      ]),
    );
    expect(r.plan!.lines, hasLength(2));
    expect(r.plan!.wholes, {1: 'First\n${'x' * 200}\\u200b\nlast'});
  });

  test('over real HTTP: tool calls stream in and results go back', () async {
    final bodies = <Map<String, Object?>>[];
    final server = await ChatServer.start((r, n) async {
      if (n == 1) {
        await sse(r, [
          'data: ${jsonEncode({
            'choices': [
              {
                'index': 0,
                'delta': {
                  'reasoning_content': 'I should add a prompt.',
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call_a',
                      'type': 'function',
                      'function': {'name': 'add_node', 'arguments': ''},
                    },
                  ],
                },
              },
            ],
          })}',
          'data: ${jsonEncode({
            'choices': [
              {
                'index': 0,
                'delta': {
                  'tool_calls': [
                    {
                      'index': 0,
                      'function': {'arguments': '{"type": "core.prompt"}'},
                    },
                  ],
                },
                'finish_reason': 'tool_calls',
              },
            ],
          })}',
          done,
        ]);
      } else {
        await sse(r, [
          'data: ${jsonEncode({
            'choices': [
              {
                'index': 0,
                'delta': {'content': 'Added a prompt.'},
                'finish_reason': 'stop',
              },
            ],
          })}',
          done,
        ]);
      }
    });
    addTearDown(server.stop);
    connections = [_local(server.url).copyWith(sendThinkingBack: true)];
    final r = await runBuild(
      editor: editor,
      builderId: 'n2',
      connections: () => connections,
      settings: settings,
      approvals: approvals,
      approve: (_) async => true,
      readEnvironment: (_) => null,
    );
    expect(r.outcome, BuildOutcome.planned, reason: r.message);
    expect(r.plan!.lines, ['Add Prompt n3']);
    for (final s in server.seen) {
      bodies.add(s.body);
    }
    expect(bodies, hasLength(2));
    expect((bodies[0]['tools'] as List), isNotEmpty);
    final messages = (bodies[1]['messages'] as List).cast<Map>();
    final asked = messages.firstWhere((m) => m['role'] == 'assistant');
    expect(asked['reasoning_content'], 'I should add a prompt.');
    expect((asked['tool_calls'] as List).single['id'], 'call_a');
    final tool = messages.firstWhere((m) => m['role'] == 'tool');
    expect(tool['tool_call_id'], 'call_a');
    expect(jsonDecode(tool['content'] as String)['id'], 'n3');
  });
}
