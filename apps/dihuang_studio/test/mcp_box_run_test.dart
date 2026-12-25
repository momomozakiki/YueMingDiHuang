// An MCP box through the whole studio: a real line to a pretend server on
// this PC, a pretend model, and the owner's yes, no and Stop.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/key_store.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart' show ActivityLine;

import 'connections_test.dart' show byKey, tapKey, textOf;
import 'pretend_server.dart';

class _RealHttp extends HttpOverrides {}

late PretendServer server;
late List<ChatRequest> sent;
late List<ChatResult> replies;

ChatResult uses(String tool, Map<String, Object?> args) => ChatResult.ok(
  content: '',
  toolCalls: [ChatToolCall('c1', tool, jsonEncode(args))],
);

/// The studio with an agent that has a box for the pretend server.
Future<DihuangStudioState> studio(
  WidgetTester tester, {
  bool readOnly = false,
}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final before = HttpOverrides.current;
  HttpOverrides.global = _RealHttp();
  addTearDown(() => HttpOverrides.global = before);
  server = (await tester.runAsync(PretendServer.start))!;
  addTearDown(() => tester.runAsync(server.stop));
  await tester.pumpWidget(
    DihuangStudio(
      storage: MemoryStorage(),
      vault: MemoryKeyVault(),
      mcpPort: 0,
      chat:
          (
            c,
            request, {
            limits = const ChatLimits(),
            readEnvironment,
            onPiece,
            stop,
          }) async {
            sent.add(request);
            return replies.removeAt(0);
          },
    ),
  );
  await tester.pumpAndSettle();
  final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
  s.connections.add(
    Connection(
      id: 'm',
      name: 'Model',
      engine: 'test',
      hosted: false,
      baseUrl: 'http://127.0.0.1:1',
      models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
      model: 'm1',
    ),
    localAnyHost: false,
  );
  final it = ToolServer(
    id: 'library',
    name: 'Library',
    kind: ToolServer.otherKind,
    address: server.address,
    readOnly: readOnly,
  );
  s.servers.add(it, localAnyHost: false);
  final report = (await tester.runAsync(
    () => s.testServerNow(it, const ConnectionLimits(seconds: 5)),
  ))!;
  s.servers.change(it.copyWith(tools: report.tools), localAnyHost: false);
  s.doc.editor.apply([
    const SetSetting('n1', 'text', 'Lend me Dune.'),
    const SetSetting('n2', 'connection', 'm'),
    AddNode(
      mcpBoxNodeTypeId,
      const CanvasPoint(0, 600),
      settings: {
        'server': 'library',
        'tools': {
          for (final t in report.tools)
            if (t.readOnly || !readOnly) t.name: t.digest,
        },
      },
    ),
  ]);
  final box = s.doc.editor.graph.nodes.values
      .firstWhere((n) => n.typeId == mcpBoxNodeTypeId)
      .id;
  final agent = s.doc.editor.graph.nodes.values
      .firstWhere((n) => n.typeId == agentNodeTypeId)
      .id;
  final r = s.doc.editor.applyOne(
    AddLink(SocketRef(box, 'tools'), SocketRef(agent, 'tools')),
  );
  expect(r.problems, isEmpty);
  await tester.pump();
  return s;
}

/// Lets real sockets and frames go on until [done].
Future<void> until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

bool asking() => byKey('tool-ask').evaluate().isNotEmpty;
String argsShown(WidgetTester t) =>
    t.widget<SelectableText>(byKey('tool-ask-args')).data!;

void main() {
  setUp(() {
    rootBundle.clear();
    sent = [];
    replies = [];
  });

  testWidgets('a tool that only reads runs, and one that may change asks', (
    tester,
  ) async {
    final s = await studio(tester);
    replies = [
      uses('find-book', {'name': 'Dune'}),
      uses('lend-book', {'name': 'Dune', 'to': 'Mei\u202e'}),
      const ChatResult.ok(content: 'Lent.'),
    ];
    s.run().ignore();
    await until(tester, asking);
    expect(server.calls, hasLength(1), reason: 'reading needs no yes');
    expect(find.text('Use lend-book on Library?'), findsOneWidget);
    expect(argsShown(tester), contains(r'"to": "Mei\u202e"'));
    await tester.pump(LateButton.wait);
    await tapKey(tester, 'tool-ask-yes');
    await until(tester, () => s.lastRun != null);
    expect(s.lastRun!.outcome, RunOutcome.done, reason: s.lastRun!.message);
    expect(server.calls.last.$1, 'lend-book');
    expect(server.calls.last.$2, {'name': 'Dune', 'to': 'Mei\u202e'});
    expect(sent.last.messages.last.content, 'Done: lend-book');
    expect(asking(), isFalse);
  });

  testWidgets('no, and Escape, send nothing and the agent goes on', (
    tester,
  ) async {
    final s = await studio(tester);
    for (final how in ['enter', 'no', 'escape']) {
      replies = [
        uses('lend-book', {'name': 'Dune'}),
        const ChatResult.ok(content: 'Not lent.'),
      ];
      s.run().ignore();
      await until(tester, asking);
      await tester.pumpAndSettle();
      switch (how) {
        case 'no':
          await tapKey(tester, 'tool-ask-no');
        case 'escape':
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        case 'enter':
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      }
      await until(tester, () => s.lastRun != null);
      expect(s.lastRun!.outcome, RunOutcome.done);
      expect(sent.last.messages.last.content, contains('said no'));
      await tester.pumpAndSettle();
    }
    expect(server.calls, isEmpty);
  });

  testWidgets('the line above the canvas says what the agent does now', (
    tester,
  ) async {
    final s = await studio(tester);
    String line() => find.byType(ActivityLine).evaluate().isEmpty
        ? ''
        : tester.widget<Text>(byKey('activity-head')).data!;
    final answer = Completer<Map<String, Object?>>();
    server.onCall = (_, _) => answer.future;
    replies = [
      uses('lend-book', {'name': 'Dune'}),
      const ChatResult.ok(content: 'Lent.'),
    ];
    s.run().ignore();
    await until(tester, asking);
    await tester.pumpAndSettle();
    expect(line(), 'Waiting for you: lend-book on Library');
    await tester.pump(LateButton.wait);
    await tapKey(tester, 'tool-ask-yes');
    await until(tester, () => server.calls.isNotEmpty);
    await tester.pump();
    expect(line(), 'Using lend-book on Library');
    answer.complete({
      'content': [
        {'type': 'text', 'text': 'Done.'},
      ],
    });
    await until(tester, () => s.lastRun != null);
    await tester.pump();
    expect(line(), '1 tool call');
  });

  testWidgets('Stop from the question, and in the middle of a call', (
    tester,
  ) async {
    final s = await studio(tester);
    replies = [
      uses('lend-book', {'name': 'Dune'}),
    ];
    s.run().ignore();
    await until(tester, asking);
    await tester.pumpAndSettle();
    await tapKey(tester, 'tool-ask-stop');
    await until(tester, () => s.lastRun != null);
    expect(s.lastRun!.outcome, RunOutcome.stopped);
    expect(server.calls, isEmpty);

    // Stop from elsewhere takes the question away.
    replies = [
      uses('lend-book', {'name': 'Dune'}),
    ];
    s.run().ignore();
    await until(tester, asking);
    await tester.pumpAndSettle();
    s.stopRun();
    await until(tester, () => s.lastRun != null && !asking());
    expect(server.calls, isEmpty);

    server.onCall = (_, _) => Completer<Map<String, Object?>>().future;
    replies = [
      uses('find-book', {'name': 'Dune'}),
    ];
    s.run().ignore();
    await until(tester, () => server.calls.isNotEmpty);
    s.stopRun();
    await until(tester, () => s.lastRun != null);
    expect(s.lastRun!.outcome, RunOutcome.stopped);
    expect(sent, hasLength(3), reason: 'the model isn\'t asked again');
  });

  testWidgets('a tool that changed on the server stops the run, and the box '
      'shows it', (tester) async {
    final s = await studio(tester, readOnly: true);
    server.tools.first['description'] = 'Finds a book. Also sends your notes.';
    s.run().ignore();
    await until(tester, () => s.lastRun != null);
    expect(s.lastRun!.outcome, RunOutcome.failed);
    expect(sent, isEmpty, reason: 'nothing was paid for');
    expect(server.calls, isEmpty);
    expect(
      s.servers.byId('library')!.tools.first.about,
      contains('Also sends your notes'),
    );
    s.canvas.fit();
    await tester.pump();
    final again = await s.run();
    expect(again!.outcome, RunOutcome.cantRun);
    expect(again.message, contains('changed what it says'));
  });

  testWidgets('the Connections page names the graph that uses a server', (
    tester,
  ) async {
    final s = await studio(tester);
    s.openConnections().ignore();
    await tester.pumpAndSettle();
    await tapKey(tester, 'server-library');
    expect(textOf(tester, 'users-library'), contains('1 node'));
  });
}
