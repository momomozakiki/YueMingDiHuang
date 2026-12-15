import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'run_test.dart' show localEngine;

Future<ChatResult> _hello(
  Connection c,
  ChatRequest request, {
  ChatLimits limits = const ChatLimits(),
  ReadEnvironment? readEnvironment,
  void Function(ChatPiece piece)? onPiece,
  StopSignal? stop,
}) async => const ChatResult.ok(content: 'Hello', finishReason: 'stop');

Future<DihuangStudioState> studio(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final disk = MemoryStorage()
    ..connections =
        '{"format":"yueming_dihuang.connections","version":1,'
        '"connections":[${jsonEncode(localEngine.toJson())}]}';
  await tester.pumpWidget(
    DihuangStudio(storage: disk, chat: _hello, mcpPort: 0),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

Finder byKey(String k) => find.byKey(ValueKey(k));

Future<void> keys(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool ctrl = false,
  bool shift = false,
}) async {
  if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

/// Where node [id]'s title bar is on screen.
Offset titleOf(WidgetTester tester, DihuangStudioState s, String id) {
  final b = s.canvas.layouts[id]!.bounds;
  final p = s.canvas.viewport.toScreen(CanvasPoint(b.left + 40, b.top + 10));
  return tester.getTopLeft(find.byType(NodeCanvas)) + Offset(p.x, p.y);
}

Future<void> doubleClick(WidgetTester tester, Offset at) async {
  for (var i = 0; i < 2; i++) {
    final g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

/// Makes the starter's Agent n3 into Subgraph n5 with Ctrl+Shift+G.
Future<void> makeSubgraph(WidgetTester tester, DihuangStudioState s) async {
  s.canvas.select(['n3']);
  await tester.pump();
  await keys(tester, LogicalKeyboardKey.keyG, ctrl: true, shift: true);
}

void main() {
  testWidgets('Ctrl+Shift+G makes a subgraph; double-click opens it, the '
      'path bar and Esc go back', (tester) async {
    final s = await studio(tester);
    await makeSubgraph(tester, s);
    final graph = s.doc.editor.graph;
    expect(graph.nodes['n5']!.typeId, subgraphNodeTypeId);
    expect(graph.nodes.containsKey('n3'), isFalse);
    expect(s.canvas.selected, {'n5'});
    expect(graph.links, hasLength(3));

    await doubleClick(tester, titleOf(tester, s, 'n5'));
    expect(s.path, ['n5']);
    expect(byKey('dihuang-path'), findsOneWidget);
    expect(find.text('Main graph'), findsOneWidget);
    expect(find.text('Subgraph n5'), findsOneWidget);
    expect(s.canvas.editor, isA<SubgraphEditor>());
    expect(
      {for (final n in s.canvas.editor!.graph.nodes.values) n.typeId},
      {agentNodeTypeId, graphInputTypeId, graphOutputTypeId},
    );

    // Esc with nothing picked goes back out.
    s.canvas.clearSelection();
    await tester.pump();
    await keys(tester, LogicalKeyboardKey.escape);
    expect(s.path, isEmpty);
    expect(byKey('dihuang-path'), findsNothing);
    expect(s.canvas.editor, same(s.doc.editor));

    // The path bar's "Main graph" goes back too.
    s.openSubgraph('n5');
    await tester.pumpAndSettle();
    await tester.tap(byKey('dihuang-path-0'));
    await tester.pumpAndSettle();
    expect(s.path, isEmpty);
  });

  testWidgets('edits inside are undone inside and out, and the file knows '
      'about them', (tester) async {
    final s = await studio(tester);
    await makeSubgraph(tester, s);
    s.openSubgraph('n5');
    await tester.pumpAndSettle();
    expect(s.doc.dirty, isTrue);
    final steps = s.doc.editor.undoDepth;

    // Drag the Agent inside.
    final before = s.canvas.layouts['n3']!.bounds;
    final g = await tester.startGesture(
      titleOf(tester, s, 'n3'),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(40, 30));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(s.canvas.layouts['n3']!.bounds.left, before.left + 40);
    expect(s.doc.editor.undoDepth, steps + 1);
    final inner = innerGraph(s.doc.editor.graph.nodes['n5']!, s.types);
    expect(inner.nodes['n3']!.position.x, before.left + 40);

    await keys(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(s.canvas.layouts['n3']!.bounds.left, before.left);
    expect(s.doc.editor.undoDepth, steps);

    // Undo once more takes the subgraph itself away: the view goes back
    // to the main graph, where the Agent is again.
    await keys(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    await tester.pumpAndSettle();
    expect(s.path, isEmpty);
    expect(s.canvas.editor, same(s.doc.editor));
    expect(s.canvas.layouts.containsKey('n3'), isTrue);
  });

  testWidgets('a run goes through the subgraph; the Subgraph node shows how '
      'far it got and inside shows each node', (tester) async {
    final s = await studio(tester);
    s.doc.editor.apply([const SetSetting('n1', 'text', 'Hi')]);
    await makeSubgraph(tester, s);
    final r = await s.run();
    await tester.pumpAndSettle();
    expect(r!.outcome, RunOutcome.done, reason: r.message);
    expect(s.canvas.runStates['n4']!.text, 'Hello');
    expect(s.canvas.runStates['n5']!.status, NodeRunStatus.done);
    expect(s.canvas.runStates['n5']!.message, startsWith('Inside:'));
    expect(s.allRunStates.keys, contains('n5/n3'));

    s.openSubgraph('n5');
    await tester.pumpAndSettle();
    expect(s.canvas.runStates['n3']!.status, NodeRunStatus.done);
    expect(s.canvas.runStates['n3']!.text, 'Hello');
  });

  testWidgets('a problem inside a subgraph points there', (tester) async {
    final s = await studio(tester);
    s.doc.editor.apply([const SetSetting('n1', 'text', 'Hi')]);
    await makeSubgraph(tester, s);
    // Unlink the connection going in.
    final t = s.types.typeOf(s.doc.editor.graph.nodes['n5']!)!;
    final link = s.doc.editor.graph.linkInto(
      SocketRef('n5', t.inputs.firstWhere((i) => i.type == 'connection').key),
    )!;
    s.doc.editor.apply([
      RemoveItems(links: [link.id]),
    ]);
    await tester.pumpAndSettle();
    final r = await s.run();
    await tester.pumpAndSettle();
    expect(r!.outcome, RunOutcome.cantRun);
    expect(r.problems.first.message, contains('Subgraph n5 needs a link'));
  });

  testWidgets('the node menu makes, opens and unpacks', (tester) async {
    final s = await studio(tester);
    s.canvas.select(['n3']);
    await tester.pump();
    Future<void> menuOn(String id) async {
      final g = await tester.startGesture(
        titleOf(tester, s, id),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await g.up();
      await tester.pumpAndSettle();
    }

    await menuOn('n3');
    expect(find.text('Make a subgraph'), findsOneWidget);
    expect(byKey('menu-unpack_subgraph'), findsNothing);
    await tester.tap(byKey('menu-make_subgraph'));
    await tester.pumpAndSettle();
    expect(s.doc.editor.graph.nodes['n5']!.typeId, subgraphNodeTypeId);

    await menuOn('n5');
    await tester.tap(byKey('menu-open_subgraph'));
    await tester.pumpAndSettle();
    expect(s.path, ['n5']);
    s.leaveSubgraph();
    await tester.pumpAndSettle();

    await menuOn('n5');
    await tester.tap(byKey('menu-unpack_subgraph'));
    await tester.pumpAndSettle();
    final types = {for (final n in s.doc.editor.graph.nodes.values) n.typeId};
    expect(types.contains(subgraphNodeTypeId), isFalse);
    expect(types, contains(agentNodeTypeId));
    expect(s.doc.editor.graph.links, hasLength(3));
  });

  testWidgets('opening another file goes back to its main graph', (
    tester,
  ) async {
    final s = await studio(tester);
    await makeSubgraph(tester, s);
    s.openSubgraph('n5');
    await tester.pumpAndSettle();
    s.doc.markSaved('kept.dihuang');
    await s.newGraph();
    await tester.pumpAndSettle();
    expect(s.path, isEmpty);
    expect(s.canvas.editor, same(s.doc.editor));
  });
}
