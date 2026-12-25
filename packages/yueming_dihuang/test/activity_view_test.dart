import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

ToolStep step(
  int id, {
  StepStatus status = StepStatus.done,
  bool changes = false,
  String note = '',
}) => ToolStep(
  id: id,
  round: id,
  name: 'tool$id',
  server: 'Store',
  note: note,
  sent: '{"q":"sent $id"}',
  returned: 'back $id',
  status: status,
  changes: changes,
  took: const Duration(milliseconds: 20),
  at: DateTime(2026),
);

final style = ActivityStyle.canvas(const CanvasTheme());

Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: SizedBox(width: 420, height: 500, child: child)),
  ),
);

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  testWidgets('the line shows the newest step, then a summary, and opens', (
    tester,
  ) async {
    var taps = 0;
    Widget line(List<ToolStep> steps, {bool live = false}) => Align(
      alignment: Alignment.topCenter,
      child: ActivityLine(
        steps: steps,
        live: live,
        open: false,
        onTap: () => taps++,
        style: style,
      ),
    );
    await pump(tester, line(const [], live: true));
    expect(key('activity-head'), findsNothing);
    await pump(
      tester,
      line([step(1), step(2, status: StepStatus.running)], live: true),
    );
    expect(find.text('Using tool2 on Store'), findsOneWidget);
    expect(find.text('step 2'), findsOneWidget);
    expect(find.textContaining('tool1'), findsNothing);
    await tester.tap(key('activity-head'));
    expect(taps, 1);
    await pump(tester, line([step(1), step(2)]));
    expect(find.text('2 tool calls'), findsOneWidget);
    expect(find.text('40 ms'), findsOneWidget);
  });

  testWidgets('a step opens to what was sent and what came back', (
    tester,
  ) async {
    await pump(
      tester,
      ActivityTranscript(
        steps: [
          step(1, note: 'I will look first.'),
          step(2, changes: true),
          step(3, status: StepStatus.failed),
        ],
        style: style,
      ),
    );
    expect(find.text('I will look first.'), findsOneWidget);
    expect(find.text('back 1'), findsNothing);
    await tester.tap(key('activity-open-1'));
    await tester.pump();
    expect(find.text('{"q":"sent 1"}'), findsOneWidget);
    expect(find.text('back 1'), findsOneWidget);
    expect(find.text('Response'), findsOneWidget);

    await tester.tap(key('activity-filter-problems'));
    await tester.pump();
    expect(key('activity-step-3'), findsOneWidget);
    expect(key('activity-step-1'), findsNothing);
    await tester.tap(key('activity-all'));
    await tester.pump();
    expect(find.text('What happened'), findsOneWidget);
  });

  testWidgets('contents that weren\'t kept are said so', (tester) async {
    await pump(
      tester,
      ActivityTranscript(steps: [step(1).withoutContents()], style: style),
    );
    await tester.tap(key('activity-open-1'));
    await tester.pump();
    expect(find.textContaining('wasn\'t kept'), findsOneWidget);
    expect(key('activity-copy-1'), findsNothing);
  });
}
