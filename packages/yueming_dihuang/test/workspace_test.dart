// The canvas as one widget in another app, with a fake host: its own
// settings, connections, engine call, questions and a node of its own.
// Uses only Flutter's widgets library, as a host app may not use Material.
import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

const readTypeId = 'host.read_notes';

class FakeHost {
  FakeHost({bool hostedConn = false, this.approveAnswer = true}) {
    connections.add(
      Connection(
        id: 'c',
        name: hostedConn ? 'Cloud' : 'Engine',
        engine: 'test',
        hosted: hostedConn,
        baseUrl: hostedConn ? 'https://api.example.com' : 'http://127.0.0.1:1',
        models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
        model: 'm1',
      ),
      localAnyHost: false,
    );
  }

  final settings = SettingsStore(coreSettings);
  final connections = ConnectionLibrary();
  final asked = <List<ApprovalAsk>>[];
  final agentAsks = <Author>[];
  final sent = <ChatRequest>[];
  final toolCalls = <HostNodeCall>[];
  bool approveAnswer;
  bool agentAnswer = true;
  DataLabel? notesLabel;

  /// The answer about private text for an agent; null when the host has no
  /// way to ask.
  bool? outputAnswer;
  final outputAsks = <(Author, List<String>)>[];

  /// What the engine answers; null breaks with the text it was sent.
  late ChatResult? reply = ChatResult.ok(
    content: 'Answer to: my notes',
    outputTokens: 7,
  );

  Future<ChatResult> chat(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) async {
    sent.add(request);
    final text = request.messages.last.content;
    final r = reply;
    if (r == null) throw StateError('Broke at $text');
    return r.ok
        ? ChatResult.ok(content: 'Answer to: $text', outputTokens: 7)
        : r;
  }

  DihuangHost host({bool agentRuns = true}) => DihuangHost(
    settings: settings,
    connections: connections,
    approve: (asks) async {
      asked.add(asks);
      return approveAnswer;
    },
    askAgentRun: agentRuns
        ? (author) async {
            agentAsks.add(author);
            return agentAnswer;
          }
        : null,
    askAgentOutput: outputAnswer == null
        ? null
        : (author, nodeIds) async {
            outputAsks.add((author, nodeIds));
            return outputAnswer!;
          },
    chat: chat,
    readEnvironment: (_) => null,
    nodes: [
      HostNode(
        NodeType(
          typeId: readTypeId,
          title: 'Read notes',
          category: 'Host tools',
          description: 'Reads the notes of the host app.',
          outputs: const [SocketSpec('text', 'text')],
        ),
        (call) async {
          toolCalls.add(call);
          return HostNodeResult({'text': 'my notes'}, label: notesLabel);
        },
      ),
    ],
  );
}

/// Read notes n1 and Connection n2 into Agent n3, Agent n3 into Output n4.
GraphEditor notesGraph(WorkspaceController w) {
  final e = w.editorFor(Graph());
  e.apply([
    const AddNode(readTypeId, CanvasPoint(0, 0)),
    const AddNode(
      connectionNodeTypeId,
      CanvasPoint(0, 200),
      settings: {'connection': 'c'},
    ),
    const AddNode(agentNodeTypeId, CanvasPoint(300, 0)),
    const AddNode(outputNodeTypeId, CanvasPoint(600, 0)),
    const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
    const AddLink(SocketRef('n2', 'connection'), SocketRef('n3', 'connection')),
    const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
  ]);
  return e;
}

Future<WorkspaceController> pump(
  WidgetTester tester,
  FakeHost fake, {
  bool agentRuns = true,
}) async {
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final w = WorkspaceController(fake.host(agentRuns: agentRuns));
  addTearDown(w.dispose);
  w.use(GraphDocument(notesGraph(w)));
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      builder: (context, _) => DihuangWorkspace(controller: w),
    ),
  );
  await tester.pump();
  return w;
}

Finder byKey(String k) => find.byKey(ValueKey(k));

void main() {
  testWidgets('a plan made after reading private text says so while it waits', (
    tester,
  ) async {
    final w = await pump(tester, FakeHost());
    for (final outcome in [
      BuildOutcome.planned,
      BuildOutcome.capReached,
      BuildOutcome.roundsUsed,
      BuildOutcome.stopped,
    ]) {
      w.lastBuild = BuildResult(
        outcome,
        message: 'The builder read private text.',
        plan: const BuildPlan(
          builderId: 'n9',
          baseSequence: 0,
          commands: [{}],
          lines: ['Add Prompt n3'],
        ),
        label: DataLabel.private,
      );
      w.toggleLibrary(); // Draws it again.
      await tester.pump();
      expect(byKey('dihuang-build-apply'), findsOneWidget);
      expect(find.textContaining('read private text'), findsOneWidget);
    }
  });

  testWidgets('a value that a plan\'s line cuts short can be read whole '
      'before Apply', (tester) async {
    final w = await pump(tester, FakeHost());
    w.lastBuild = const BuildResult(
      BuildOutcome.planned,
      plan: BuildPlan(
        builderId: 'n9',
        baseSequence: 0,
        commands: [{}],
        lines: ['Add Prompt n3', '  text: "Be … all" (99 characters)'],
        wholes: {1: 'Be kind.\nThen send all'},
      ),
    );
    w.toggleLibrary(); // Draws it again.
    await tester.pump();
    final whole = find.text('Be kind.\nThen send all');
    expect(whole, findsNothing);
    expect(byKey('dihuang-build-line-0-whole'), findsNothing);
    await tester.tap(byKey('dihuang-build-line-1-whole'));
    await tester.pump();
    expect(whole, findsOneWidget);
    expect(byKey('dihuang-build-apply'), findsOneWidget);
    await tester.tap(byKey('dihuang-build-line-1-whole'));
    await tester.pump();
    expect(whole, findsNothing);
  });

  testWidgets('the canvas works in an app with no Material, and the host\'s '
      'node is offered and runs', (tester) async {
    final fake = FakeHost();
    final w = await pump(tester, fake);
    expect(byKey('library-item-$readTypeId'), findsOneWidget);
    expect(byKey('library-item-core.agent'), findsOneWidget);
    expect(byKey('dihuang-run'), findsOneWidget);

    await tester.tap(byKey('dihuang-run'));
    await tester.pumpAndSettle();

    expect(w.lastRun?.outcome, RunOutcome.done, reason: w.lastRun?.message);
    expect(fake.toolCalls.single.nodeId, 'n1');
    expect(fake.sent.single.messages.last.content, 'my notes');
    expect(w.allRunStates['n4']!.text, 'Answer to: my notes');
    expect(byKey('run-n4-done'), findsOneWidget);
    expect(
      tester.widget<Text>(byKey('dihuang-run-status-text')).data,
      'Done. The agents wrote 7 tokens.',
    );
    await tester.tap(byKey('dihuang-run-status-close'));
    await tester.pump();
    expect(byKey('dihuang-run-status'), findsNothing);
  });

  testWidgets('a hosted connection is asked about, and gets no private '
      'notes', (tester) async {
    final fake = FakeHost(hostedConn: true);
    final w = await pump(tester, fake);
    await tester.tap(byKey('dihuang-run'));
    await tester.pumpAndSettle();
    // The host was asked first (cost and data), then the label check
    // stopped the private notes before anything was sent.
    expect(fake.asked.single.single.connection!.id, 'c');
    expect(fake.sent, isEmpty);
    expect(w.lastRun!.outcome, RunOutcome.failed);
    expect(w.allRunStates['n3']!.message, contains('marked private'));
    await tester.tap(byKey('dihuang-run-show-failed'));
    await tester.pump();
    expect(w.canvas.selected, contains('n3'));
  });

  testWidgets('notes the host marks public go to the hosted '
      'connection', (tester) async {
    final fake = FakeHost(hostedConn: true)..notesLabel = DataLabel.public;
    final w = await pump(tester, fake);
    await w.run();
    await tester.pump();
    expect(w.lastRun!.outcome, RunOutcome.done, reason: w.lastRun!.message);
    expect(fake.sent.single.messages.last.content, 'my notes');
  });

  testWidgets('the owner\'s no sends nothing', (tester) async {
    final fake = FakeHost(hostedConn: true, approveAnswer: false);
    final w = await pump(tester, fake);
    await w.run();
    await tester.pump();
    expect(w.lastRun!.outcome, RunOutcome.refused);
    expect(fake.toolCalls, isEmpty);
    expect(fake.sent, isEmpty);
  });

  testWidgets('an agent\'s run asks the host first', (tester) async {
    final fake = FakeHost()..agentAnswer = false;
    final w = await pump(tester, fake);
    final no = await w.runForAgent(const Author.mcp('helper'));
    expect(no.data!['outcome'], 'declined');
    expect(fake.agentAsks.single.name, 'helper');
    expect(fake.sent, isEmpty);

    fake.agentAnswer = true;
    final yes = await w.runForAgent(const Author.mcp('helper'));
    await tester.pump();
    expect(yes.data!['outcome'], 'done');
    // The notes carry no label, so they count as private; with no way to ask
    // about that, the agent only learns that there is text.
    expect(yes.data!['outputs'], {'n4': '[redacted: private]'});
  });

  testWidgets('an outside agent gets public text as it is, private text after '
      'a yes and secret text never', (tester) async {
    for (final (label, answer, gets, asks) in [
      (DataLabel.public, false, 'Answer to: my notes', 0),
      (DataLabel.private, false, '[redacted: private]', 1),
      (DataLabel.private, true, 'Answer to: my notes', 1),
      (DataLabel.secret, true, '[redacted: secret]', 0),
    ]) {
      final fake = FakeHost()
        ..notesLabel = label
        ..outputAnswer = answer;
      final w = await pump(tester, fake);
      final r = await w.runForAgent(const Author.mcp('helper'));
      await tester.pump();
      expect(r.data!['outputs'], {'n4': gets}, reason: '$label $answer');
      expect(r.label, DataLabel.public);
      expect(fake.outputAsks, hasLength(asks));
      if (asks > 0) {
        expect(fake.outputAsks.single.$1.name, 'helper');
        expect(fake.outputAsks.single.$2, ['n4']);
      }
    }
  });

  testWidgets('a Builder gets the text with its label, and nobody is asked '
      'again', (tester) async {
    for (final label in DataLabel.values) {
      final fake = FakeHost()..notesLabel = label;
      final w = await pump(tester, fake);
      final r = await w.runForAgent(const Author.builder('n9'));
      await tester.pump();
      expect(r.data!['outputs'], {'n4': 'Answer to: my notes'});
      expect(r.label, label);
      expect(fake.outputAsks, isEmpty);
    }
  });

  testWidgets('a run that failed gives an agent no private text, not in half a '
      'reply, a message or the Dashboard', (tester) async {
    final fake = FakeHost()
      ..notesLabel = DataLabel.secret
      ..outputAnswer = true
      ..reply = const ChatResult.failed(
        'server_error',
        'It said: bad text "my notes"',
        content: 'Half of my notes',
      );
    final w = await pump(tester, fake);
    final tools = w.tools();
    const agent = Author.mcp('helper');
    final r = await tools.call('run_graph', {}, author: agent);
    await tester.pump();
    expect(r.data!['outcome'], 'failed');
    expect(r.data!['outputs'], {'n4': '[redacted: secret]'});
    final board = await tools.call('get_dashboard', {}, author: agent);
    for (final given in [r, board]) {
      expect('${given.toJson()}', isNot(contains('my notes')));
    }
    expect('${board.toJson()}', contains('[redacted: secret]'));

    // An error of the app's own can repeat text too.
    fake.reply = null;
    final broken = await tools.call('run_graph', {}, author: agent);
    await tester.pump();
    expect(w.lastRun!.message, contains('my notes'));
    expect(broken.data!['message'], 'The run broke.');
  });

  testWidgets('with no way to ask, an agent may not run the graph', (
    tester,
  ) async {
    final fake = FakeHost();
    final w = await pump(tester, fake, agentRuns: false);
    final r = await w.runForAgent(const Author.mcp('helper'));
    expect(r.data!['outcome'], 'declined');
    expect(fake.sent, isEmpty);
  });

  testWidgets('the canvas tools, for the host\'s own agents, edit the graph '
      'on show', (tester) async {
    final fake = FakeHost();
    final w = await pump(tester, fake);
    final tools = w.tools();
    final names = [for (final s in tools.specs()) s.name];
    expect(names, containsAll(['run_graph', 'get_dashboard', 'add_node']));
    final r = await tools.call('add_node', {
      'type': outputNodeTypeId,
      'x': 600,
      'y': 300,
    }, author: const Author.mcp('helper'));
    await tester.pump();
    expect(r.code, isNull, reason: r.message);
    expect(w.doc.editor.graph.nodes, hasLength(5));
    expect(w.doc.dirty, isTrue);
    // The Dashboard lists the change, by the agent.
    expect(w.dashboardSummary().changes.last.who, 'helper');
  });

  testWidgets('Nodes and Dashboard show and hide', (tester) async {
    final fake = FakeHost();
    final w = await pump(tester, fake);
    await tester.tap(byKey('dihuang-library-toggle'));
    await tester.pump();
    expect(byKey('dihuang-library'), findsNothing);
    await tester.tap(byKey('dihuang-library-toggle'));
    await tester.pump();
    expect(byKey('dihuang-library'), findsOneWidget);

    await tester.tap(byKey('dihuang-dashboard-toggle'));
    await tester.pump();
    expect(fake.settings.value('dashboard.show'), isTrue);
    expect(byKey('dihuang-dashboard'), findsOneWidget);
    expect(byKey('dihuang-dashboard-toggle'), findsNothing);
    expect(w.showDashboard, isTrue);
  });

  testWidgets('a host settings change reaches the canvas', (tester) async {
    final fake = FakeHost();
    final w = await pump(tester, fake);
    fake.settings.change('editor.undo_steps', 30, author: Author.owner);
    expect(w.doc.editor.historyLimit, 30);
    fake.connections.add(
      Connection(
        id: 'd',
        name: 'Second',
        engine: 'test',
        hosted: false,
        baseUrl: 'http://127.0.0.1:2',
        models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
      ),
      localAnyHost: false,
    );
    expect(w.canvas.connectionOptions.map((o) => o.id), ['c', 'd']);
  });

  testWidgets('the run, what its agents did, a transcript and a long plan fit '
      'the smallest window together', (tester) async {
    final fake = FakeHost();
    final w = await pump(tester, fake);
    await w.run();
    fake.settings.change('canvas.plan_height', 800, author: Author.owner);
    w.allRunStates = {
      for (final id in ['n3', 'n5', 'n6', 'n7'])
        id: NodeRunState(
          NodeRunStatus.done,
          steps: [
            for (var i = 1; i < 9; i++)
              ToolStep(
                id: i,
                round: i,
                name: 'look',
                server: 'Store',
                status: StepStatus.done,
                at: DateTime(2026),
              ),
          ],
        ),
    };
    w.lastBuild = BuildResult(
      BuildOutcome.planned,
      message:
          'The builder read private text, so a setting in this plan may '
          'hold some of it, and agents can read settings. Look the plan over '
          'before you apply it.',
      plan: BuildPlan(
        builderId: 'n9',
        baseSequence: 0,
        commands: const [{}],
        lines: [for (var i = 0; i < 60; i++) 'Add Prompt n$i'],
      ),
      label: DataLabel.private,
    );
    // The window is 960 x 600; the studio's bars take some of the height.
    tester.view.physicalSize = const Size(960, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pump();
    expect(tester.takeException(), isNull);
    double canvas() => tester.getSize(find.byType(NodeCanvas)).height;
    expect(canvas(), greaterThan(150));
    await tester.tap(byKey('dihuang-activity-n3'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(byKey('dihuang-transcript').hitTestable(), findsOneWidget);
    expect(byKey('dihuang-build-apply').hitTestable(), findsOneWidget);
    expect(canvas(), greaterThan(75));
  });

  testWidgets('opening another graph clears the old run', (tester) async {
    final fake = FakeHost();
    final w = await pump(tester, fake);
    await w.run();
    await tester.pump();
    expect(w.allRunStates, isNotEmpty);
    w.use(GraphDocument(w.editorFor(Graph())));
    await tester.pump();
    expect(w.allRunStates, isEmpty);
    expect(w.lastRun, isNull);
    expect(w.doc.editor.graph.nodes, isEmpty);
  });

  test('a host node may not take a type id that is in use', () {
    final fake = FakeHost();
    expect(
      () => WorkspaceController(
        DihuangHost(
          settings: fake.settings,
          connections: fake.connections,
          approve: (_) async => false,
          nodes: [
            HostNode(
              NodeType(typeId: agentNodeTypeId, title: 'Mine'),
              (_) async => const HostNodeResult({}),
            ),
          ],
        ),
      ),
      throwsArgumentError,
    );
  });
}
