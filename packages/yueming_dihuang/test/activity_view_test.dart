import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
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
  testWidgets('the time stands at the right edge, also after a short text', (
    tester,
  ) async {
    await pump(
      tester,
      ActivityLine(
        steps: [step(1)],
        live: false,
        open: false,
        onTap: () {},
        style: style,
      ),
    );
    final line = tester.getRect(find.byType(ActivityLine));
    final time = tester.getRect(key('activity-right'));
    expect(line.right - time.right, lessThan(50));
  });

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

  testWidgets('what can\'t be seen is written out, and copied like that', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pump(
      tester,
      ActivityTranscript(
        steps: [
          ToolStep(
            id: 1,
            round: 1,
            name: 'look',
            tool: 'look\u202e',
            server: 'Store\u200b',
            note: 'I look\u2066',
            // What a model wrote that was no JSON is kept as it came.
            sent: '{"half\u200b":',
            returned: 'rows\u{e0041}\nmore',
            status: StepStatus.done,
            at: DateTime(2026),
          ),
        ],
        style: style,
      ),
    );
    await tester.tap(key('activity-open-1'));
    await tester.pump();
    for (final shown in [
      r'look\u202e on Store\u200b',
      r'I look\u2066',
      r'{"half\u200b":',
      'rows\\u{e0041}\nmore',
    ]) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    await tester.tap(key('activity-copy-1'));
    await tester.pump();
    expect(copied, '{"half\\u200b":\n\nrows\\u{e0041}\nmore');
  });
}
