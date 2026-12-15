import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

/// The Dashboard panel on its own, drawn from summaries made by hand.
void main() {
  final picked = <List<String>>[];

  Future<void> pump(WidgetTester tester, DashboardSummary s) async {
    picked.clear();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: 500,
            child: DashboardPanel(
              summary: s,
              onPick: picked.add,
              timeOf: (_) => '09:41:00',
            ),
          ),
        ),
      ),
    );
  }

  String textOf(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(ValueKey(key))).data!;

  DashboardSummary summary({
    List<DashboardAgent> agents = const [],
    Map<NodeRunStatus, int> counts = const {},
    int tokens = 0,
    List<DashboardChange> changes = const [],
  }) => DashboardSummary(
    agents: agents,
    statusCounts: counts,
    runNodes: counts.values.fold(0, (a, b) => a + b),
    outputTokens: tokens,
    changes: changes,
  );

  testWidgets('an empty file says so and shows no progress', (tester) async {
    await pump(tester, summary());
    expect(textOf(tester, 'dihuang-dashboard-counts'), 'No agents yet.');
    expect(
      find.byKey(const ValueKey('dihuang-dashboard-levels')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('dihuang-dashboard-progress')),
      findsNothing,
    );
    expect(find.text('No changes yet.'), findsOneWidget);
    expect(find.byKey(const ValueKey('dihuang-dashboard-hide')), findsNothing);
  });

  testWidgets('progress, tokens and each agent\'s state, tokens and time', (
    tester,
  ) async {
    await pump(
      tester,
      summary(
        agents: const [
          DashboardAgent(
            id: 'n3',
            title: 'Writer',
            kind: AgentNodeKind.agent,
            status: NodeRunStatus.done,
            outputTokens: 1234567,
            took: Duration(milliseconds: 2500),
          ),
          DashboardAgent(
            id: 'n5/n2',
            title: 'Checker',
            kind: AgentNodeKind.agent,
            status: NodeRunStatus.running,
          ),
          DashboardAgent(
            id: 'n7',
            title: 'Builder',
            kind: AgentNodeKind.builder,
            took: Duration(seconds: 75),
            status: NodeRunStatus.failed,
          ),
        ],
        counts: const {
          NodeRunStatus.done: 3,
          NodeRunStatus.running: 1,
          NodeRunStatus.waiting: 1,
        },
        tokens: 1234567,
      ),
    );
    expect(textOf(tester, 'dihuang-dashboard-counts'), '2 agents · 1 builder');
    expect(textOf(tester, 'dihuang-dashboard-levels'), 'Top: 2 · Level 1: 1');
    expect(
      textOf(tester, 'dihuang-dashboard-progress'),
      'Working: 3 of 5 nodes',
    );
    expect(
      textOf(tester, 'dihuang-dashboard-states'),
      '1 waiting · 1 running · 3 done',
    );
    expect(
      textOf(tester, 'dihuang-dashboard-tokens'),
      '1,234,567 output tokens',
    );
    expect(find.text('n3 · done · 1,234,567 tok · 2.5 s'), findsOneWidget);
    expect(find.text('n5/n2 · running'), findsOneWidget);
    expect(find.text('n7 · failed · 1 min 15 s'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('dihuang-dashboard-agent-n5/n2')),
    );
    expect(picked, [
      ['n5/n2'],
    ]);
  });

  testWidgets('changes say who, what, when and where; one that touched no '
      'node can\'t be clicked', (tester) async {
    final at = DateTime(2026, 12, 15, 9, 41);
    await pump(
      tester,
      summary(
        changes: [
          DashboardChange(
            sequence: 9,
            kind: GraphEventKind.undo,
            author: Author.owner,
            label: 'Move',
            at: at,
            nodes: const ['n2'],
          ),
          DashboardChange(
            sequence: 8,
            kind: GraphEventKind.edit,
            author: const Author.mcp('claude-code'),
            label: 'Add Prompt',
            at: at,
            path: const ['n5'],
            nodes: const ['n5/n9'],
          ),
          DashboardChange(
            sequence: 7,
            kind: GraphEventKind.edit,
            author: const Author.builder('n4'),
            label: 'Unlink',
            at: at,
          ),
        ],
      ),
    );
    expect(find.text('You: Undo: Move'), findsOneWidget);
    expect(find.text('claude-code: Add Prompt'), findsOneWidget);
    expect(find.text('09:41:00 · in n5'), findsOneWidget);
    expect(find.text('Builder n4: Unlink'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dihuang-dashboard-change-8')));
    await tester.tap(find.byKey(const ValueKey('dihuang-dashboard-change-7')));
    expect(picked, [
      ['n5/n9'],
    ]);
  });
}
