import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'run_test.dart' show localEngine;

/// A model that plays its turns in order, at once.
class _Script {
  _Script(this.turns);
  final List<ChatResult> turns;
  var asked = 0;

  Future<ChatResult> call(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) async => turns[asked++];
}

ChatResult _tools(String name, Map<String, Object?> args) => ChatResult.ok(
  content: '',
  finishReason: 'tool_calls',
  toolCalls: [ChatToolCall('call_1', name, jsonEncode(args))],
);

ChatResult _say(String text) =>
    ChatResult.ok(content: text, finishReason: 'stop');

/// A second Output fed by the Agent: n6 and its link.
final _secondOutput = _tools('edit_graph', {
  'commands': [
    {'op': 'add_node', 'type': 'core.output', 'x': 720, 'y': 420},
    {
      'op': 'add_link',
      'from_node': 'n3',
      'from_socket': 'reply',
      'to_node': '@1',
      'to_socket': 'text',
    },
  ],
});

late MemoryStorage disk;

Future<DihuangStudioState> studio(
  WidgetTester tester,
  List<ChatResult> turns,
) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  disk.connections =
      '{"format":"yueming_dihuang.connections","version":1,'
      '"connections":[${jsonEncode(localEngine.toJson())}]}';
  await tester.pumpWidget(
    DihuangStudio(storage: disk, chat: _Script(turns).call, mcpPort: 0),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

/// Adds Builder n5 with [request], fed by the starter's Connection n2.
Future<void> addBuilder(
  WidgetTester tester,
  DihuangStudioState s, {
  String request = 'Show the reply twice.',
}) async {
  s.doc.editor.apply([
    AddNode(
      builderNodeTypeId,
      const CanvasPoint(400, 420),
      settings: {'request': request},
    ),
    AddLink(
      const SocketRef('n2', 'connection'),
      SocketRef('n${s.doc.editor.graph.nextNodeNumber}', 'connection'),
    ),
  ]);
  await tester.pumpAndSettle();
}

Finder byKey(String k) => find.byKey(ValueKey(k));

void main() {
  setUp(() {
    rootBundle.clear();
    disk = MemoryStorage();
  });

  testWidgets('Build shows a plan, and Apply makes it one undo step', (
    tester,
  ) async {
    final s = await studio(tester, [
      _secondOutput,
      _say('Added a second Output for the reply.'),
    ]);
    expect(byKey('studio-build'), findsNothing, reason: 'no Builder yet');
    await addBuilder(tester, s);
    expect(byKey('studio-build'), findsOneWidget);

    final nodes = s.doc.editor.graph.nodes.length;
    final seq = s.doc.editor.sequence;
    await tester.tap(byKey('studio-build'));
    await tester.pumpAndSettle();

    expect(
      s.lastBuild!.outcome,
      BuildOutcome.planned,
      reason: s.lastBuild!.message,
    );
    expect(s.doc.editor.graph.nodes.length, nodes, reason: 'not applied yet');
    expect(s.doc.editor.sequence, seq);
    expect(find.text('Add Output n6'), findsOneWidget);
    expect(find.text('Link n3.reply → n6.text'), findsOneWidget);
    expect(
      find.textContaining('Added a second Output for the reply.'),
      findsOneWidget,
      reason: 'the report shows on the Builder',
    );

    await tester.tap(byKey('dihuang-build-apply'));
    await tester.pumpAndSettle();
    final graph = s.doc.editor.graph;
    expect(graph.nodes['n6']?.typeId, outputNodeTypeId);
    expect(s.doc.editor.sequence, seq + 1, reason: 'one step');
    expect(s.canvas.selected, {'n6'}, reason: 'the new node is picked');
    expect(find.textContaining('Undo'), findsOneWidget);
    expect(byKey('dihuang-build-apply'), findsNothing);

    s.doc.editor.undo();
    await tester.pumpAndSettle();
    expect(graph.nodes.length, nodes);
  });

  testWidgets('Discard drops the plan and changes nothing', (tester) async {
    final s = await studio(tester, [_secondOutput, _say('Done.')]);
    await addBuilder(tester, s);
    final before = graphToText(s.doc.editor.graph);
    await tester.tap(byKey('studio-build'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('dihuang-build-discard'));
    await tester.pumpAndSettle();
    expect(byKey('dihuang-build-status'), findsNothing);
    expect(graphToText(s.doc.editor.graph), before);
  });

  testWidgets('a plan made before an edit is not applied', (tester) async {
    final s = await studio(tester, [_secondOutput, _say('Done.')]);
    await addBuilder(tester, s);
    await tester.tap(byKey('studio-build'));
    await tester.pumpAndSettle();
    s.doc.editor.applyOne(const SetTitle('n1', 'Question'));
    await tester.pumpAndSettle();
    final nodes = s.doc.editor.graph.nodes.length;
    await tester.tap(byKey('dihuang-build-apply'));
    await tester.pumpAndSettle();
    expect(s.doc.editor.graph.nodes.length, nodes);
    expect(find.textContaining('graph changed'), findsOneWidget);
  });

  testWidgets('with two Builders, Build waits until one is selected', (
    tester,
  ) async {
    final s = await studio(tester, [_say('Nothing to do.')]);
    await addBuilder(tester, s);
    await addBuilder(tester, s);
    expect(tester.widget<TextButton>(byKey('studio-build')).onPressed, isNull);
    s.canvas.select(['n6']);
    await tester.pumpAndSettle();
    expect(s.builderToUse(), 'n6');
    await tester.tap(byKey('studio-build'));
    await tester.pumpAndSettle();
    expect(s.lastBuild!.outcome, BuildOutcome.nothingToDo);
    expect(find.text('The builder made no changes.'), findsWidgets);
    await tester.tap(byKey('dihuang-build-status-close'));
    await tester.pumpAndSettle();
    expect(byKey('dihuang-build-status'), findsNothing);
  });

  testWidgets('a Builder with no request says so and sends nothing', (
    tester,
  ) async {
    final s = await studio(tester, []);
    await addBuilder(tester, s, request: '');
    await tester.tap(byKey('studio-build'));
    await tester.pumpAndSettle();
    expect(s.lastBuild!.outcome, BuildOutcome.cantBuild);
    expect(byKey('dihuang-build-problem-0'), findsOneWidget);
    expect(find.textContaining('has no request'), findsWidgets);
  });
}
