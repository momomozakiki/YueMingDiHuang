import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_example_host/main.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Finder byKey(String k) => find.byKey(ValueKey(k));

Future<(HostServices, ExampleHostState)> start(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final host = HostServices();
  await tester.pumpWidget(ExampleHost(host: host));
  await tester.pump();
  return (host, tester.state<ExampleHostState>(find.byType(ExampleHost)));
}

void main() {
  testWidgets('the chat page stays, and the canvas page runs with the '
      'host\'s engine and nodes', (tester) async {
    final (host, app) = await start(tester);
    expect(find.text('The host app\'s chat page stays as it is.'), findsOne);
    await tester.tap(byKey('to-canvas'));
    await tester.pumpAndSettle();
    expect(byKey('library-item-example.clock'), findsOneWidget);
    expect(byKey('library-item-example.note'), findsOneWidget);

    await tester.tap(byKey('dihuang-run'));
    await tester.pumpAndSettle();
    final w = app.workspace;
    expect(w.lastRun!.outcome, RunOutcome.done, reason: w.lastRun!.message);
    expect(host.sent.single, startsWith('It is '));
    expect(w.allRunStates['n4']!.text, startsWith('Echo: It is '));
    expect(byKey('run-n4-done'), findsOneWidget);
  });

  testWidgets('the private note goes to the local engine, but not to a '
      'hosted one, and the host\'s dialog asks first', (tester) async {
    final (host, app) = await start(tester);
    await tester.tap(byKey('to-canvas'));
    await tester.pumpAndSettle();
    final w = app.workspace;
    // Swap the Clock for My note.
    w.doc.editor.apply([
      const RemoveItems(nodes: ['n1']),
      const AddNode('example.note', CanvasPoint(80, 80)),
      const AddLink(SocketRef('n5', 'text'), SocketRef('n3', 'prompt')),
    ]);
    await tester.pump();
    await w.run();
    await tester.pumpAndSettle();
    expect(w.lastRun!.outcome, RunOutcome.done, reason: w.lastRun!.message);
    expect(host.sent.single, host.note);
    expect(w.allRunStates['n4']!.label, DataLabel.private);

    host.connections.add(
      Connection(
        id: 'cloud',
        name: 'Cloud',
        engine: 'echo',
        hosted: true,
        baseUrl: 'https://api.example.com',
        models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
        model: 'big',
      ),
      localAnyHost: false,
    );
    w.doc.editor.apply([const SetSetting('n2', 'connection', 'cloud')]);
    await tester.pump();
    final run = w.run();
    await tester.pumpAndSettle();
    expect(find.text('Send this run?'), findsOneWidget);
    await tester.tap(byKey('host-yes'));
    await tester.pumpAndSettle();
    await run;
    expect(w.lastRun!.outcome, RunOutcome.failed);
    expect(host.sent, hasLength(1)); // nothing more was sent
    expect(w.allRunStates['n3']!.message, contains('marked private'));
  });

  testWidgets('an agent run asks through the host\'s dialog', (tester) async {
    final (host, app) = await start(tester);
    await tester.tap(byKey('to-canvas'));
    await tester.pumpAndSettle();
    final r = app.workspace.runForAgent(const Author.mcp('helper'));
    await tester.pumpAndSettle();
    expect(find.text('helper asks to run the graph.'), findsOneWidget);
    await tester.tap(byKey('host-no'));
    await tester.pumpAndSettle();
    expect((await r).data!['outcome'], 'declined');
    expect(host.sent, isEmpty);
  });

  testWidgets('private text for an agent asks through the host\'s dialog', (
    tester,
  ) async {
    final (_, app) = await start(tester);
    await tester.tap(byKey('to-canvas'));
    await tester.pumpAndSettle();
    app.workspace.doc.editor.apply([
      const RemoveItems(nodes: ['n1']),
      const AddNode('example.note', CanvasPoint(80, 80)),
      const AddLink(SocketRef('n5', 'text'), SocketRef('n3', 'prompt')),
    ]);
    final r = app.workspace.runForAgent(const Author.mcp('helper'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('host-yes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('A yes sends it to helper'), findsOneWidget);
    await tester.tap(byKey('host-no'));
    await tester.pumpAndSettle();
    expect((await r).data!['outputs'], {'n4': '[redacted: private]'});
  });
}
