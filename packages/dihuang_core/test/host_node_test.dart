import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

// A host app's own node, as YuemingSGLang would add for one of its tools:
// it reads a "file" and gives its text, which is private unless it says.
const readTypeId = 'host.read_file';

NodeType readType() => NodeType(
  typeId: readTypeId,
  title: 'Read file',
  category: 'Host tools',
  inputs: const [SocketSpec('hint', 'text')],
  outputs: const [SocketSpec('text', 'text')],
  settings: const [
    SettingSpec('file', SettingKind.text, label: 'File', defaultValue: 'a.txt'),
  ],
);

Connection conn({
  required bool hosted,
  DataLabel? maxLabel,
  OnExceed onExceed = OnExceed.block,
}) => Connection(
  id: 'c',
  name: hosted ? 'Cloud' : 'Engine',
  engine: 'test',
  hosted: hosted,
  baseUrl: hosted ? 'https://api.example.com' : 'http://127.0.0.1:1',
  models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
  model: 'm1',
  maxLabel: maxLabel,
  onExceed: onExceed,
);

NodeTypeRegistry registry() {
  final r = NodeTypeRegistry()
    ..register(connectionNodeType())
    ..register(readType());
  for (final t in agentNodeTypes()) {
    r.register(t);
  }
  for (final t in subgraphNodeTypes()) {
    r.register(t);
  }
  return r;
}

/// Read file n1 and Connection n2 into Agent n3 (with instructions), Agent
/// n3 into Output n4; Read file n1 also into Output n5.
GraphEditor toolGraph({String instructions = 'Sum it up.'}) {
  final e = GraphEditor(Graph(), registry());
  e.apply([
    const AddNode(readTypeId, CanvasPoint(0, 0), settings: {'file': 'b.txt'}),
    const AddNode(
      connectionNodeTypeId,
      CanvasPoint(0, 200),
      settings: {'connection': 'c'},
    ),
    AddNode(
      agentNodeTypeId,
      const CanvasPoint(300, 0),
      settings: {'instructions': instructions},
    ),
    const AddNode(outputNodeTypeId, CanvasPoint(600, 0)),
    const AddNode(outputNodeTypeId, CanvasPoint(600, 300)),
    const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
    const AddLink(SocketRef('n2', 'connection'), SocketRef('n3', 'connection')),
    const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
    const AddLink(SocketRef('n1', 'text'), SocketRef('n5', 'text')),
  ]);
  return e;
}

class Fake {
  final requests = <ChatRequest>[];
  Future<ChatResult> call(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) async {
    requests.add(request);
    return const ChatResult.ok(content: 'Short.', outputTokens: 3);
  }
}

void main() {
  late Map<String, NodeRunState> states;
  late List<HostNodeCall> calls;
  late Fake chat;

  setUp(() {
    states = {};
    calls = [];
    chat = Fake();
  });

  Future<RunResult> run(
    GraphEditor e,
    Connection c, {
    HostNodeResult Function(HostNodeCall)? answer,
    RunLimits limits = const RunLimits(),
    bool yes = true,
    StopSignal? stop,
  }) => runGraph(
    graph: e.graph,
    types: e.types,
    connectionById: (id) => id == c.id ? c : null,
    approvals: RunApprovals(),
    approve: (_) async => yes,
    limits: limits,
    stop: stop,
    readEnvironment: (_) => 'k',
    chat: chat.call,
    onNode: (id, s) => states[id] = s,
    hostNodes: {
      readTypeId: (call) async {
        calls.add(call);
        call.progress('Reading ${call.settings['file']}…');
        return (answer ??
            (c) => HostNodeResult({'text': 'Notes in ${c.settings['file']}'}))(
          call,
        );
      },
    },
  );

  group('host nodes', () {
    test('a host node runs, and its text goes on along links', () async {
      final r = await run(toolGraph(), conn(hosted: false));
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(calls.single.nodeId, 'n1');
      expect(calls.single.settings, {'file': 'b.txt'});
      expect(calls.single.inputs, {'hint': ''});
      expect(states['n1']!.text, 'Notes in b.txt');
      expect(states['n5']!.text, 'Notes in b.txt');
      expect(chat.requests.single.messages.last.content, 'Notes in b.txt');
      expect(states['n4']!.text, 'Short.');
    });

    test('without its runner, a host node type can\'t run', () async {
      final e = toolGraph();
      final r = await runGraph(
        graph: e.graph,
        types: e.types,
        connectionById: (_) => conn(hosted: false),
        approvals: RunApprovals(),
        approve: (_) async => true,
        readEnvironment: (_) => 'k',
        chat: chat.call,
      );
      expect(r.outcome, RunOutcome.cantRun);
      expect(r.problems.first.code, 'cant_run_node');
      expect(r.problems.first.ids, ['n1']);
      expect(chat.requests, isEmpty);
    });

    test('a failed host node stops what needs it', () async {
      final r = await run(
        toolGraph(),
        conn(hosted: false),
        answer: (_) => const HostNodeResult.failed('No such file.'),
      );
      expect(r.outcome, RunOutcome.failed);
      expect(r.message, 'Read file n1 failed.');
      expect(states['n1']!.status, NodeRunStatus.failed);
      expect(states['n1']!.message, 'No such file.');
      expect(states['n3']!.status, NodeRunStatus.skipped);
      expect(chat.requests, isEmpty);
    });

    test('a host node that throws fails in plain words', () async {
      final r = await run(
        toolGraph(),
        conn(hosted: false),
        answer: (_) => throw StateError('disk gone'),
      );
      expect(r.outcome, RunOutcome.failed);
      expect(states['n1']!.message, contains('Read file n1 broke'));
      expect(chat.requests, isEmpty);
    });

    test('Stop during a host node stops the run', () async {
      final stop = StopSignal();
      final r = await run(
        toolGraph(),
        conn(hosted: false),
        stop: stop,
        answer: (c) {
          stop.stop();
          return const HostNodeResult({'text': 'x'});
        },
      );
      expect(r.outcome, RunOutcome.stopped);
      expect(states['n1']!.status, NodeRunStatus.stopped);
      expect(chat.requests, isEmpty);
    });

    test('a host node inside a subgraph runs too', () async {
      final e = toolGraph();
      final before = e.graph.nodes.keys.toSet();
      expect(
        e.apply(collapseToSubgraph(e.graph, e.types, ['n1'])!).problems,
        isEmpty,
      );
      final sub = e.graph.nodes.keys.toSet().difference(before).single;
      final r = await run(e, conn(hosted: false));
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(calls.single.nodeId, '$sub/n1');
      expect(chat.requests.single.messages.last.content, 'Notes in b.txt');
    });

    test('the host node gets the text linked in, and its label', () async {
      final e = toolGraph();
      e.apply([
        const AddNode(
          promptNodeTypeId,
          CanvasPoint(-300, 0),
          settings: {'text': 'look for dates'},
        ),
        const AddLink(SocketRef('n6', 'text'), SocketRef('n1', 'hint')),
      ]);
      await run(e, conn(hosted: false));
      expect(calls.single.inputs, {'hint': 'look for dates'});
      expect(calls.single.inputLabel, DataLabel.public);
    });
  });

  group('data labels', () {
    test('unlabelled tool text is private, so a hosted connection does not '
        'get it', () async {
      final r = await run(toolGraph(), conn(hosted: true));
      expect(r.outcome, RunOutcome.failed);
      expect(chat.requests, isEmpty);
      expect(
        states['n3']!.message,
        'Not sent to Cloud: the text is marked private, and Cloud only takes '
        'public text. To send it, raise its data label on the Connections '
        'page.',
      );
      expect(states['n4']!.status, NodeRunStatus.failed);
      expect(states['n1']!.label, DataLabel.private);
    });

    test('a local connection takes private text', () async {
      final r = await run(toolGraph(), conn(hosted: false));
      expect(r.outcome, RunOutcome.done);
      expect(states['n3']!.label, DataLabel.private);
      expect(states['n4']!.label, DataLabel.private);
    });

    test('text the host marks public goes to a hosted connection', () async {
      final r = await run(
        toolGraph(),
        conn(hosted: true),
        answer: (_) => const HostNodeResult({
          'text': 'Open data',
        }, label: DataLabel.public),
      );
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(chat.requests.single.messages.last.content, 'Open data');
      expect(states['n4']!.label, DataLabel.public);
    });

    test('the owner allows it by raising the connection\'s label', () async {
      final r = await run(
        toolGraph(),
        conn(hosted: true, maxLabel: DataLabel.private),
      );
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(chat.requests.single.messages.last.content, 'Notes in b.txt');
    });

    test('secret text stays out even when private is allowed', () async {
      final r = await run(
        toolGraph(),
        conn(hosted: true, maxLabel: DataLabel.private),
        answer: (_) =>
            const HostNodeResult({'text': 's'}, label: DataLabel.secret),
      );
      expect(r.outcome, RunOutcome.failed);
      expect(chat.requests, isEmpty);
      expect(states['n3']!.message, contains('marked secret'));
    });

    test('redact sends a marker in place of the text, and the '
        'instructions', () async {
      final r = await run(
        toolGraph(),
        conn(hosted: true, onExceed: OnExceed.redact),
      );
      expect(r.outcome, RunOutcome.done, reason: r.message);
      final sent = chat.requests.single.messages;
      expect(sent.first.content, 'Sum it up.');
      expect(sent.last.content, '[redacted: private]');
      expect(sent.map((m) => m.content).join(), isNot(contains('Notes')));
      // Only the marker went: the reply is public.
      expect(states['n3']!.label, DataLabel.public);
      expect(states['n3']!.message, contains('1 part(s) left out'));
    });

    test('a tool cannot make text less private than what went in', () async {
      final e = toolGraph();
      // Read file n6 feeds the hint of Read file n1; n1 says "public".
      e.apply([
        const AddNode(readTypeId, CanvasPoint(-300, 0)),
        const AddLink(SocketRef('n6', 'text'), SocketRef('n1', 'hint')),
      ]);
      final r = await run(
        e,
        conn(hosted: true),
        answer: (c) => c.nodeId == 'n1'
            ? const HostNodeResult({'text': 'x'}, label: DataLabel.public)
            : const HostNodeResult({'text': 'y'}),
      );
      expect(calls.last.inputLabel, DataLabel.private);
      expect(r.outcome, RunOutcome.failed);
      expect(chat.requests, isEmpty);
    });

    test('the unlabelled setting decides how unlabelled text counts', () async {
      final s = SettingsStore(coreSettings);
      expect(RunLimits.of(s).unlabelled, DataLabel.private);
      s.change('runs.unlabelled_label', 'public', author: Author.owner);
      final r = await run(
        toolGraph(),
        conn(hosted: true),
        limits: RunLimits.of(s),
      );
      expect(r.outcome, RunOutcome.done, reason: r.message);
    });

    test('an agent may not loosen the unlabelled setting', () {
      final s = SettingsStore(coreSettings);
      final r = s.change(
        'runs.unlabelled_label',
        'public',
        author: const Author.mcp('bot'),
      );
      expect(r.done, isFalse);
      // Stricter is fine.
      expect(
        s
            .change(
              'runs.unlabelled_label',
              'secret',
              author: const Author.mcp('bot'),
            )
            .done,
        isTrue,
      );
      expect(s.value('runs.unlabelled_label'), 'secret');
    });

    test('the owner\'s own prompt is public, as before', () async {
      final e = GraphEditor(Graph(), registry());
      e.apply([
        const AddNode(
          promptNodeTypeId,
          CanvasPoint(0, 0),
          settings: {'text': 'Hi'},
        ),
        const AddNode(
          connectionNodeTypeId,
          CanvasPoint(0, 200),
          settings: {'connection': 'c'},
        ),
        const AddNode(agentNodeTypeId, CanvasPoint(300, 0)),
        const AddNode(outputNodeTypeId, CanvasPoint(600, 0)),
        const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
        const AddLink(
          SocketRef('n2', 'connection'),
          SocketRef('n3', 'connection'),
        ),
        const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
      ]);
      final r = await run(e, conn(hosted: true));
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(states['n4']!.label, DataLabel.public);
    });
  });
}
