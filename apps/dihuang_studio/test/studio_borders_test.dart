// The borders between the canvas and its panels: drag them, double-click for
// the normal size, and the size is still there after a restart.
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

late MemoryStorage disk;

/// The turns the Builder's model plays, one a call.
late List<ChatResult> turns;

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  disk.connections =
      '{"format":"yueming_dihuang.connections","version":1,'
      '"connections":[${jsonEncode(localEngine.toJson())}]}';
  await tester.pumpWidget(
    DihuangStudio(
      key: UniqueKey(),
      storage: disk,
      chat: (
        Connection c,
        ChatRequest request, {
        ChatLimits limits = const ChatLimits(),
        ReadEnvironment? readEnvironment,
        void Function(ChatPiece piece)? onPiece,
        StopSignal? stop,
      }) async => turns.removeAt(0),
      mcpPort: 0,
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

Finder byKey(String k) => find.byKey(ValueKey(k));

const nodesEdge = 'dihuang-library-edge';
const dashboardEdge = 'dihuang-dashboard-edge';
const planEdge = 'dihuang-plan-edge';

double nodesWidth(WidgetTester t) => t.getSize(find.byType(NodeLibrary)).width;
double dashboardWidth(WidgetTester t) =>
    t.getSize(find.byType(DashboardPanel)).width;
double canvasWidth(WidgetTester t) => t.getSize(find.byType(NodeCanvas)).width;
double canvasHeight(WidgetTester t) =>
    t.getSize(find.byType(NodeCanvas)).height;
double planHeight(WidgetTester t) =>
    t.getSize(byKey('dihuang-build-plan')).height;

/// Drags a border with a mouse in a few moves, as a hand does.
Future<void> drag(WidgetTester tester, String key, Offset by) async {
  final g = await tester.startGesture(
    tester.getCenter(byKey(key)),
    kind: PointerDeviceKind.mouse,
  );
  for (var i = 0; i < 5; i++) {
    await g.moveBy(by / 5);
    await tester.pump();
  }
  await g.up();
  await tester.pumpAndSettle();
}

Future<void> doubleClick(WidgetTester tester, String key) async {
  await tester.tap(byKey(key), kind: PointerDeviceKind.mouse);
  await tester.pump(const Duration(milliseconds: 80));
  await tester.tap(byKey(key), kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
}

Future<void> showNodes(WidgetTester tester) async {
  if (find.byType(NodeLibrary).evaluate().isNotEmpty) return;
  await tester.tap(byKey('dihuang-library-toggle'));
  await tester.pumpAndSettle();
}

Future<void> showDashboard(WidgetTester tester) async {
  await tester.tap(byKey('dihuang-dashboard-toggle'));
  await tester.pumpAndSettle();
}

/// A Builder's plan of [lines] new notes, waiting for Apply or Discard.
Future<void> makePlan(
  WidgetTester tester,
  DihuangStudioState s, {
  required int lines,
}) async {
  turns = [
    ChatResult.ok(
      content: '',
      finishReason: 'tool_calls',
      toolCalls: [
        ChatToolCall(
          'call_1',
          'edit_graph',
          jsonEncode({
            'commands': [
              for (var i = 0; i < lines; i++)
                {
                  'op': 'add_node',
                  'type': 'core.output',
                  'x': 720,
                  'y': 420 + i * 60,
                },
            ],
          }),
        ),
      ],
    ),
    ChatResult.ok(content: 'Done.', finishReason: 'stop'),
  ];
  s.doc.editor.apply([
    const AddNode(
      builderNodeTypeId,
      CanvasPoint(400, 420),
      settings: {'request': 'Add outputs.'},
    ),
    AddLink(
      const SocketRef('n2', 'connection'),
      SocketRef('n${s.doc.editor.graph.nextNodeNumber}', 'connection'),
    ),
  ]);
  await tester.pumpAndSettle();
  await tester.tap(byKey('studio-build'));
  await tester.pumpAndSettle();
  expect(s.lastBuild!.outcome, BuildOutcome.planned);
}

void main() {
  setUp(() {
    rootBundle.clear();
    disk = MemoryStorage();
    turns = [];
  });

  testWidgets('dragging the Nodes border sizes it, and it is kept', (
    tester,
  ) async {
    var s = await studio(tester);
    await showNodes(tester);
    expect(nodesWidth(tester), 240);
    await drag(tester, nodesEdge, const Offset(85, 0));
    expect(nodesWidth(tester), 325);
    expect(s.settings.value('canvas.nodes_width'), 325);

    s = await studio(tester);
    await showNodes(tester);
    expect(nodesWidth(tester), 325, reason: 'after a restart');
  });

  testWidgets('dragging the Dashboard border to the left makes it wider', (
    tester,
  ) async {
    await studio(tester);
    await showDashboard(tester);
    expect(dashboardWidth(tester), 260);
    await drag(tester, dashboardEdge, const Offset(-90, 0));
    expect(dashboardWidth(tester), 350);

    final s = await studio(tester);
    expect(s.settings.value('dashboard.width'), 350);
    expect(dashboardWidth(tester), 350, reason: 'after a restart');
  });

  testWidgets('a border stops at each end', (tester) async {
    await studio(tester, size: const Size(1920, 1000));
    await showNodes(tester);
    await drag(tester, nodesEdge, const Offset(-230, 0));
    expect(nodesWidth(tester), 160);
    await drag(tester, nodesEdge, const Offset(900, 0));
    expect(nodesWidth(tester), 600);
    await showDashboard(tester);
    await drag(tester, dashboardEdge, const Offset(250, 0));
    expect(dashboardWidth(tester), 200);
    await drag(tester, dashboardEdge, const Offset(-900, 0));
    expect(dashboardWidth(tester), 600);
    expect(canvasWidth(tester), greaterThanOrEqualTo(400));
  });

  testWidgets('past its end, the border waits for the pointer to come back', (
    tester,
  ) async {
    await studio(tester);
    await showNodes(tester);
    final g = await tester.startGesture(
      tester.getCenter(byKey(nodesEdge)),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(-200, 0));
    await tester.pump();
    expect(nodesWidth(tester), 160);
    await g.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(nodesWidth(tester), 160, reason: 'the pointer is still past it');
    await g.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(nodesWidth(tester), 200, reason: 'under the pointer again');
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets('one drag is one change, and a click changes nothing', (
    tester,
  ) async {
    final s = await studio(tester);
    await showNodes(tester);
    int changes() =>
        s.settings.log.where((e) => e.key == 'canvas.nodes_width').length;
    await drag(tester, nodesEdge, const Offset(50, 0));
    expect(changes(), 1);
    expect(s.settings.log.last.author, Author.owner);
    await tester.tap(byKey(nodesEdge), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    final g = await tester.startGesture(
      tester.getCenter(byKey(nodesEdge)),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(40, 0));
    await tester.pump();
    await g.moveBy(const Offset(-40, 0));
    await g.up();
    await tester.pumpAndSettle();
    expect(changes(), 1);
  });

  testWidgets('a double-click brings the normal size back', (tester) async {
    final s = await studio(tester);
    await showNodes(tester);
    await showDashboard(tester);
    await drag(tester, nodesEdge, const Offset(60, 0));
    await drag(tester, dashboardEdge, const Offset(-60, 0));
    await doubleClick(tester, nodesEdge);
    await doubleClick(tester, dashboardEdge);
    expect(nodesWidth(tester), 240);
    expect(dashboardWidth(tester), 260);
    expect(s.settings.isDefault('canvas.nodes_width'), isTrue);
    expect(s.settings.isDefault('dashboard.width'), isTrue);
    final lines = s.settings.log.length;
    await doubleClick(tester, nodesEdge);
    expect(s.settings.log.length, lines, reason: 'already normal');
  });

  testWidgets('in a small window the canvas keeps its room, and the kept '
      'sizes come back in a big one', (tester) async {
    final s = await studio(tester, size: const Size(1600, 900));
    await showNodes(tester);
    await showDashboard(tester);
    await drag(tester, nodesEdge, const Offset(200, 0));
    await drag(tester, dashboardEdge, const Offset(-200, 0));
    expect([nodesWidth(tester), dashboardWidth(tester)], [440, 460]);

    tester.view.physicalSize = const Size(960, 600);
    await tester.pumpAndSettle();
    expect(canvasWidth(tester), greaterThanOrEqualTo(400));
    expect(nodesWidth(tester), greaterThanOrEqualTo(160));
    expect(dashboardWidth(tester), greaterThanOrEqualTo(200));
    expect(s.settings.value('canvas.nodes_width'), 440);
    // A drag here can't push the canvas under its room either.
    await drag(tester, nodesEdge, const Offset(300, 0));
    expect(canvasWidth(tester), greaterThanOrEqualTo(400));

    tester.view.physicalSize = const Size(1600, 900);
    await tester.pumpAndSettle();
    expect(dashboardWidth(tester), 460);
  });

  testWidgets('dragging under a plan sizes it, and it is kept', (tester) async {
    var s = await studio(tester);
    await makePlan(tester, s, lines: 40);
    expect(planHeight(tester), 180);
    await drag(tester, planEdge, const Offset(0, 90));
    expect(planHeight(tester), 270);
    expect(s.settings.value('canvas.plan_height'), 270);
    await drag(tester, planEdge, const Offset(0, -260));
    expect(planHeight(tester), 60);
    await drag(tester, planEdge, const Offset(0, 700));
    expect(canvasHeight(tester), greaterThanOrEqualTo(200));
    await doubleClick(tester, planEdge);
    expect(planHeight(tester), 180);
    await drag(tester, planEdge, const Offset(0, 40));

    s = await studio(tester);
    await makePlan(tester, s, lines: 40);
    expect(planHeight(tester), 220, reason: 'after a restart');
  });

  testWidgets('a short plan does not lower the height kept for a long one', (
    tester,
  ) async {
    final s = await studio(tester);
    await makePlan(tester, s, lines: 3);
    final short = planHeight(tester);
    expect(short, lessThan(100));
    await drag(tester, planEdge, const Offset(0, 40));
    expect(planHeight(tester), short, reason: 'there is no more to show');
    expect(s.settings.value('canvas.plan_height'), 180);
  });

  testWidgets('no border shows for a panel that is hidden', (tester) async {
    await studio(tester);
    await showNodes(tester);
    expect(byKey(nodesEdge), findsOneWidget);
    expect(byKey(dashboardEdge), findsNothing);
    expect(byKey(planEdge), findsNothing);
    await tester.tap(byKey('dihuang-library-toggle'));
    await tester.pumpAndSettle();
    expect(byKey(nodesEdge), findsNothing);
  });
}
