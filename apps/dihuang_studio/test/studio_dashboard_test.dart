import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'run_test.dart' show localEngine;

/// A model whose replies wait until the test says, so the Dashboard can be
/// seen mid-run. Each reply says how many tokens it wrote.
class Model {
  final _waiting = <Completer<ChatResult>>[];
  final List<ChatResult> script = [];

  Future<ChatResult> call(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) {
    if (script.isNotEmpty) return Future.value(script.removeAt(0));
    final done = Completer<ChatResult>();
    _waiting.add(done);
    return done.future;
  }

  void answer(String text, {int tokens = 0}) => _waiting
      .removeAt(0)
      .complete(
        ChatResult.ok(
          content: text,
          finishReason: 'stop',
          outputTokens: tokens,
        ),
      );
}

late Model model;

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final disk = MemoryStorage()
    ..connections =
        '{"format":"yueming_dihuang.connections","version":1,'
        '"connections":[${jsonEncode(localEngine.toJson())}]}';
  await tester.pumpWidget(
    DihuangStudio(storage: disk, chat: model.call, mcpPort: 0),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

Finder byKey(String k) => find.byKey(ValueKey(k));

String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(byKey(key)).data!;

Future<void> showDashboard(WidgetTester tester) async {
  await tester.tap(byKey('dihuang-dashboard-toggle'));
  await tester.pumpAndSettle();
}

/// Puts the starter's Agent n3 into Subgraph n5.
void makeSubgraph(DihuangStudioState s) {
  final e = s.doc.editor;
  expect(
    e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!).problems,
    isEmpty,
  );
}

void main() {
  setUp(() => model = Model());

  testWidgets('the Dashboard button shows and hides it, and the choice is '
      'kept as a setting', (tester) async {
    final s = await studio(tester);
    expect(byKey('dihuang-dashboard'), findsNothing);
    expect(find.text('Dashboard'), findsOneWidget);

    await showDashboard(tester);
    expect(byKey('dihuang-dashboard'), findsOneWidget);
    expect(s.settings.value('dashboard.show'), isTrue);
    expect(byKey('dihuang-dashboard-toggle'), findsNothing);
    expect(textOf(tester, 'dihuang-dashboard-counts'), '1 agent · 0 builders');
    expect(textOf(tester, 'dihuang-dashboard-levels'), 'Top: 1');
    expect(byKey('dihuang-dashboard-agent-n3'), findsOneWidget);
    expect(find.text('No changes yet.'), findsOneWidget);

    await tester.tap(byKey('dihuang-dashboard-hide'));
    await tester.pumpAndSettle();
    expect(byKey('dihuang-dashboard'), findsNothing);
    expect(s.settings.value('dashboard.show'), isFalse);
    expect(byKey('dihuang-dashboard-toggle'), findsOneWidget);
  });

  testWidgets('counts agents inside subgraphs by level, and a click opens '
      'the subgraph and picks the agent', (tester) async {
    final s = await studio(tester);
    await showDashboard(tester);
    makeSubgraph(s);
    s.doc.editor.apply([AddNode(builderNodeTypeId, const CanvasPoint(0, 600))]);
    await tester.pumpAndSettle();
    expect(textOf(tester, 'dihuang-dashboard-counts'), '1 agent · 1 builder');
    expect(textOf(tester, 'dihuang-dashboard-levels'), 'Top: 1 · Level 1: 1');

    await tester.tap(byKey('dihuang-dashboard-agent-n5/n3'));
    await tester.pumpAndSettle();
    expect(s.path, ['n5']);
    expect(s.canvas.selected, {'n3'});

    // An agent at the top goes back out.
    await tester.tap(byKey('dihuang-dashboard-agent-n6'));
    await tester.pumpAndSettle();
    expect(s.path, isEmpty);
    expect(s.canvas.selected, {'n6'});
  });

  testWidgets('shows a run live: waiting, running, done, tokens and time', (
    tester,
  ) async {
    final s = await studio(tester);
    await showDashboard(tester);
    s.doc.editor.apply([const SetSetting('n1', 'text', 'Hi')]);
    makeSubgraph(s);
    await tester.pumpAndSettle();

    final running = s.run();
    await tester.pump();
    await tester.pump();
    expect(
      textOf(tester, 'dihuang-dashboard-progress'),
      startsWith('Working:'),
    );
    expect(textOf(tester, 'dihuang-dashboard-states'), contains('2 running'));
    expect(
      find.descendant(
        of: byKey('dihuang-dashboard-agent-n5/n3'),
        matching: find.textContaining('running'),
      ),
      findsOneWidget,
    );

    model.answer('Hello there', tokens: 1234);
    final r = await running;
    await tester.pumpAndSettle();
    expect(r!.outcome, RunOutcome.done, reason: r.message);
    final summary = s.dashboardSummary();
    expect(
      textOf(tester, 'dihuang-dashboard-progress'),
      'Last run: ${summary.runNodes} of ${summary.runNodes} nodes',
    );
    expect(textOf(tester, 'dihuang-dashboard-tokens'), '1,234 output tokens');
    expect(
      find.descendant(
        of: byKey('dihuang-dashboard-agent-n5/n3'),
        matching: find.textContaining('done · 1,234 tok · '),
      ),
      findsOneWidget,
    );
    expect(summary.agents.single.took, isNotNull);

    // An outside agent reads the same through MCP.
    final read = await s.mcp.tools.call(
      'get_dashboard',
      {},
      author: const Author.mcp('claude-code'),
      readOnly: true,
    );
    expect(read.ok, isTrue);
    expect(read.data!['run'], containsPair('output_tokens', 1234));
    expect(read.data!['run'], containsPair('working', false));
  });

  testWidgets('who made what: the owner, an MCP agent inside a subgraph and '
      'a Builder, newest first; a click goes to the change', (tester) async {
    final s = await studio(tester);
    await showDashboard(tester);
    makeSubgraph(s);
    final made = await s.mcp.tools.call('add_node', {
      'type': promptNodeTypeId,
      'path': 'n5',
      'title': 'Note',
    }, author: const Author.mcp('claude-code'));
    expect(made.ok, isTrue, reason: made.message);
    await tester.pumpAndSettle();

    final changes = s.dashboardSummary().changes;
    expect([for (final c in changes) c.who], ['claude-code', 'You']);
    final top = changes.first;
    expect(
      find.descendant(
        of: byKey('dihuang-dashboard-change-${top.sequence}'),
        matching: find.textContaining('claude-code: Add Prompt'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: byKey('dihuang-dashboard-change-${top.sequence}'),
        matching: find.textContaining('in n5'),
      ),
      findsOneWidget,
    );

    await tester.tap(byKey('dihuang-dashboard-change-${top.sequence}'));
    await tester.pumpAndSettle();
    expect(s.path, ['n5']);
    expect(s.canvas.selected, {made.data!['id']});

    // A Builder's plan, applied, is its change.
    s.leaveSubgraph();
    model.script.addAll([
      ChatResult.ok(
        content: '',
        finishReason: 'tool_calls',
        outputTokens: 40,
        toolCalls: [
          ChatToolCall(
            'c1',
            'add_node',
            jsonEncode({'type': outputNodeTypeId, 'x': 900, 'y': 600}),
          ),
        ],
      ),
      const ChatResult.ok(
        content: 'Added an Output.',
        finishReason: 'stop',
        outputTokens: 2,
      ),
    ]);
    s.doc.editor.apply([
      AddNode(
        builderNodeTypeId,
        const CanvasPoint(400, 420),
        settings: {'request': 'Add an Output.'},
      ),
      const AddLink(
        SocketRef('n2', 'connection'),
        SocketRef('n6', 'connection'),
      ),
    ]);
    await tester.pumpAndSettle();
    final b = await s.runBuilder('n6');
    expect(b!.outcome, BuildOutcome.planned, reason: b.message);
    s.applyPlan();
    await tester.pumpAndSettle();
    final after = s.dashboardSummary();
    expect(after.changes.first.who, 'Builder n6');
    final builder = after.agents.firstWhere((a) => a.id == 'n6');
    expect(builder.status, NodeRunStatus.done);
    expect(builder.outputTokens, 42);
  });

  testWidgets('keeps as many changes as the setting says, and forgets them '
      'for another file', (tester) async {
    final s = await studio(tester);
    await showDashboard(tester);
    s.settings.change('dashboard.changes_kept', 5, author: Author.owner);
    for (var i = 0; i < 8; i++) {
      s.doc.editor.apply([
        AddNode(promptNodeTypeId, CanvasPoint(0, 600 + i * 200.0)),
      ]);
    }
    await tester.pumpAndSettle();
    expect(s.dashboardSummary().changes, hasLength(5));
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'dihuang-dashboard-change-',
            ),
      ),
      findsNWidgets(5),
    );

    s.doc.markSaved('kept.dihuang');
    await s.newGraph();
    await tester.pumpAndSettle();
    expect(s.dashboardSummary().changes, isEmpty);
    expect(find.text('No changes yet.'), findsOneWidget);
  });

  testWidgets('fits the smallest window, 960 by 600, with both side panels '
      'open and a long run on show', (tester) async {
    final s = await studio(tester, size: const Size(960, 600));
    await showDashboard(tester);
    expect(byKey('dihuang-library'), findsOneWidget);
    s.doc.editor.apply([const SetSetting('n1', 'text', 'Hi')]);
    makeSubgraph(s);
    for (var i = 0; i < 12; i++) {
      s.doc.editor.apply([
        AddNode(agentNodeTypeId, CanvasPoint(0, 600 + i * 300.0)),
      ], author: const Author.mcp('an agent with a rather long name, to test'));
    }
    final running = s.run();
    await tester.pump();
    model.answer('Hello', tokens: 9);
    await running;
    await tester.pumpAndSettle();
    // No overflow was reported while laying it out, and the list scrolls.
    expect(tester.takeException(), isNull);
    final list = byKey('dihuang-dashboard-list');
    expect(tester.getSize(list).height, greaterThan(200));
    await tester.drag(list, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The zoom buttons are not covered by the buttons under the canvas.
    final zoom = tester.getRect(find.text('100%'));
    final nodes = tester.getRect(byKey('dihuang-library-toggle'));
    expect(nodes.right, lessThan(zoom.left));
  });
}
