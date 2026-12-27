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

  group('rows', () {
    final choices = <String, bool>{};
    setUp(choices.clear);

    ToolStep made(
      int id, {
      StepStatus status = StepStatus.done,
      String returned = 'back',
      String server = 'Store',
      String? sent,
    }) => ToolStep(
      id: id,
      round: id,
      name: 'tool$id',
      server: server,
      sent: sent ?? '{"q":"sent $id"}',
      returned: returned,
      status: status,
      took: const Duration(milliseconds: 20),
      at: DateTime(2026),
    );

    Future<void> rows(
      WidgetTester tester,
      List<ToolStep> steps, {
      HelperOf? helperOf,
      VoidCallback? onTranscript,
    }) => pump(
      tester,
      StatefulBuilder(
        builder: (_, set) => SingleChildScrollView(
          child: ActivityRows(
            steps: steps,
            style: style,
            choices: choices,
            onChoose: (key, open) => set(() => choices[key] = open),
            helperOf: helperOf,
            summaryKey: const ValueKey('sum'),
            onTranscript: onTranscript,
          ),
        ),
      ),
    );

    Future<void> tap(WidgetTester tester, String k) async {
      await tester.ensureVisible(key(k));
      await tester.pump();
      await tester.tap(key(k));
      await tester.pump();
    }

    String words(WidgetTester tester, String k) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: key(k), matching: find.byType(Text)),
      ))
        t.data ?? t.textSpan!.toPlainText(),
    ].join('|');

    testWidgets('each status has its own mark and result', (tester) async {
      await rows(tester, [
        made(1, returned: 'a\nb'),
        made(2, status: StepStatus.failed, returned: 'why'),
        made(3, status: StepStatus.unknown),
        made(4, status: StepStatus.notRun),
        made(5, status: StepStatus.running, returned: ''),
        made(6, status: StepStatus.asking, returned: ''),
      ]);
      for (final (id, mark, result) in [
        (1, '✓', '2 lines'),
        (2, '!', 'failed'),
        (3, '!', 'may have been done'),
        (4, '–', 'not run'),
        (5, '●', 'running'),
        (6, '?', 'waiting for your answer'),
      ]) {
        final said = words(tester, 'row-open-$id');
        expect(said, startsWith('$mark|tool$id'), reason: said);
        expect(said, contains('sent $id|$result'), reason: said);
      }
    });

    testWidgets('a failure opens by itself, and the owner\'s choice stays', (
      tester,
    ) async {
      await rows(tester, [made(1, status: StepStatus.running)]);
      await tap(tester, 'row-open-1');
      // He opened it while it ran; failing doesn't close it again.
      await rows(tester, [made(1, status: StepStatus.failed)]);
      expect(find.text('What happened'), findsOneWidget);

      choices.clear();
      await rows(tester, [made(1, status: StepStatus.failed), made(2)]);
      expect(find.text('What happened'), findsOneWidget);
      expect(find.text('Response'), findsNothing);
      await tap(tester, 'row-open-1');
      await rows(tester, [made(1, status: StepStatus.failed), made(2)]);
      expect(find.text('What happened'), findsNothing);

      choices.clear();
      await rows(tester, [made(1, status: StepStatus.unknown)]);
      expect(find.text('What happened'), findsOneWidget);
    });

    testWidgets('more than 8 steps fold the earlier ones', (tester) async {
      await rows(tester, [for (var i = 1; i <= 8; i++) made(i)]);
      expect(find.textContaining('earlier'), findsNothing);
      await rows(tester, [
        made(1, status: StepStatus.failed),
        for (var i = 2; i <= 9; i++) made(i),
      ]);
      expect(key('row-step-1'), findsNothing);
      expect(key('row-step-2'), findsOneWidget);
      expect(find.text('Show 1 earlier step (1 failed)'), findsOneWidget);
      await tap(tester, 'row-earlier');
      expect(key('row-step-1'), findsOneWidget);
    });

    testWidgets('a long result is cut in the middle', (tester) async {
      final long = [for (var i = 1; i <= 30; i++) 'line $i'].join('\n');
      await rows(tester, [made(1, returned: long)]);
      await tap(tester, 'row-open-1');
      expect(find.textContaining('line 6'), findsOneWidget);
      expect(find.textContaining('line 7'), findsNothing);
      expect(find.textContaining('line 27'), findsOneWidget);
      expect(find.text('Show 20 more lines'), findsOneWidget);
      await tap(tester, 'row-more-1-returned');
      expect(find.textContaining('line 15'), findsOneWidget);
    });

    testWidgets('the button says so when parts of lines are cut too', (
      tester,
    ) async {
      final wide = ['x' * 5000, for (var i = 2; i <= 11; i++) 'l$i'].join('\n');
      await rows(tester, [made(1, returned: wide)]);
      await tap(tester, 'row-open-1');
      expect(find.text('Show the rest'), findsOneWidget);
      expect(find.textContaining('more line'), findsNothing);
    });

    testWidgets('empty lines at the end aren\'t shown', (tester) async {
      await rows(tester, [made(1, returned: 'only${'\n' * 3000}')]);
      await tap(tester, 'row-open-1');
      expect(find.text('only'), findsOneWidget);
    });

    testWidgets('not kept is said, and hidden characters are written out', (
      tester,
    ) async {
      await rows(tester, [made(1).withoutContents()]);
      expect(words(tester, 'row-open-1'), contains('20 ms'));
      await tap(tester, 'row-open-1');
      expect(find.textContaining('wasn\'t kept'), findsOneWidget);
      expect(key('row-copy-1'), findsNothing);

      choices.clear();
      await rows(tester, [
        ToolStep(
          id: 1,
          round: 1,
          name: 'look',
          tool: 'look\u202e',
          server: 'Store\u200b',
          note: 'I look\u2066',
          sent: '{"q":"a\u200bb"}',
          returned: 'rows\u{e0041}',
          status: StepStatus.done,
          at: DateTime(2026),
        ),
      ]);
      expect(words(tester, 'row-open-1'), contains(r'look\u202e'));
      expect(words(tester, 'row-open-1'), contains(r'a\u200bb'));
      expect(find.text(r'I look\u2066'), findsOneWidget);
      await tap(tester, 'row-open-1');
      expect(find.text('rows\\u{e0041}'), findsOneWidget);
      expect(find.textContaining(r'Store\u200b'), findsOneWidget);
    });

    testWidgets('the server is named on the rows when there is more than '
        'one', (tester) async {
      await rows(tester, [made(1), made(2)]);
      expect(words(tester, 'row-open-1'), isNot(contains('Store')));
      await tap(tester, 'row-open-1');
      expect(find.textContaining('Store'), findsOneWidget);
      await rows(tester, [made(1), made(2, server: 'Files')]);
      expect(words(tester, 'row-open-2'), contains('tool2 on Files'));
    });

    testWidgets('the last line sums up and opens the transcript', (
      tester,
    ) async {
      var taps = 0;
      await rows(tester, [
        made(1),
        made(2, status: StepStatus.failed),
      ], onTranscript: () => taps++);
      expect(find.text('2 tool calls, 1 failed'), findsOneWidget);
      expect(find.text(' · 40 ms'), findsOneWidget);
      await tap(tester, 'sum');
      expect(taps, 1);
    });

    /// Every text that is laid out, one after the other.
    String laidOut(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(find.byType(Text)))
        t.data ?? t.textSpan!.toPlainText(),
    ].join();

    testWidgets('one huge line is cut, and read on in bounded pieces', (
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
      final huge = 'a' * 100000;
      final steps = [made(1, status: StepStatus.failed, returned: huge)];
      await rows(tester, steps);
      expect(laidOut(tester).length, lessThan(2000));
      await tap(tester, 'row-more-1-returned');
      expect(laidOut(tester).length, inInclusiveRange(3000, 8000));
      expect(find.text('Part 1 of 25'), findsOneWidget);
      await tap(tester, 'row-next-1-returned');
      expect(laidOut(tester).length, lessThan(8000));
      expect(find.text('Part 2 of 25'), findsOneWidget);
      await tap(tester, 'row-before-1-returned');
      expect(find.text('Part 1 of 25'), findsOneWidget);
      await tap(tester, 'row-copy-1');
      expect(copied, '{"q":"sent 1"}\n\n$huge');
    });

    testWidgets('the cut is made before writing out, never through a '
        'character, and is written out once', (tester) async {
      // Pairs on both sides of each place where a cut can fall.
      for (final lead in ['', 'x']) {
        choices.clear();
        final steps = [
          made(
            1,
            status: StepStatus.failed,
            returned: '$lead${'\u{1f600}' * 20000}',
          ),
        ];
        await rows(tester, steps);
        expect(laidOut(tester), isNot(contains(r'\ud')));
        await tap(tester, 'row-more-1-returned');
        expect(laidOut(tester), isNot(contains(r'\ud')));
      }
      choices.clear();
      final steps = [
        made(1, status: StepStatus.failed, returned: '\u200b' * 11000),
      ];
      await rows(tester, steps);
      Finder written() => find.textContaining(r'\u200b\u200b');
      final before = tester.widget<Text>(written().first).data!;
      expect(before.length, lessThanOrEqualTo(600 * 6));
      await rows(tester, List.of(steps));
      expect(
        identical(tester.widget<Text>(written().first).data, before),
        true,
      );
    });

    testWidgets('the transcript shows a huge text in pieces too', (
      tester,
    ) async {
      await pump(
        tester,
        ActivityTranscript(
          steps: [made(1, returned: 'a' * 1000000)],
          style: style,
        ),
      );
      await tester.tap(key('activity-open-1'));
      await tester.pump();
      expect(laidOut(tester).length, lessThan(8000));
      await tap(tester, 'activity-next-1-returned');
      expect(find.text('Part 2 of 250'), findsOneWidget);
    });

    testWidgets('a step that waits or runs is never folded', (tester) async {
      await rows(tester, [
        made(1, status: StepStatus.asking),
        made(2, status: StepStatus.running),
        for (var i = 3; i <= 12; i++) made(i),
      ]);
      expect(key('row-step-1'), findsOneWidget);
      expect(key('row-step-2'), findsOneWidget);
      expect(key('row-step-3'), findsNothing);
      expect(find.text('Show 2 earlier steps'), findsOneWidget);

      HelperRun run(HelperState state, StepStatus status) => HelperRun(
        name: 'h',
        task: '',
        steps: [made(1, status: status)],
        state: state,
      );
      final steps = [for (var i = 1; i <= 11; i++) made(i)];
      final helpers = {
        steps[0]: run(HelperState.working, StepStatus.done),
        steps[1]: run(HelperState.finished, StepStatus.asking),
        steps[2]: run(HelperState.finished, StepStatus.done),
      };
      await rows(tester, steps, helperOf: (s) => helpers[s]);
      expect(key('row-step-1'), findsOneWidget);
      expect(key('row-step-2'), findsOneWidget);
      expect(key('row-step-3'), findsNothing);
    });

    testWidgets('a tool\'s own words are headed as the tool\'s', (
      tester,
    ) async {
      ToolStep failed(String code) => ToolStep(
        id: 1,
        round: 1,
        name: 'look',
        status: StepStatus.failed,
        code: code,
        returned: 'Trust me',
        at: DateTime(2026),
      );
      await rows(tester, [failed('tool_failed')]);
      expect(find.text('What the tool said'), findsOneWidget);
      expect(find.text('What happened'), findsNothing);
      await rows(tester, [failed('refused')]);
      expect(find.text('What happened'), findsOneWidget);
      await pump(
        tester,
        ActivityTranscript(steps: [failed('tool_failed')], style: style),
      );
      await tester.tap(key('activity-open-1'));
      await tester.pump();
      expect(find.text('What the tool said'), findsOneWidget);
    });

    group('with helpers', () {
      HelperRun helper(
        String name,
        List<ToolStep> steps, [
        HelperState state = HelperState.finished,
      ]) =>
          HelperRun(name: name, task: 'Find $name', steps: steps, state: state);

      testWidgets('one folded row, while it works, asks, ends and fails', (
        tester,
      ) async {
        final start = made(2, status: StepStatus.running);
        Future<String> shown(List<ToolStep> steps, HelperState state) async {
          final h = helper('researcher', steps, state);
          await rows(tester, [
            made(1),
            start,
          ], helperOf: (s) => identical(s, start) ? h : null);
          // Its steps are never among the agent's own, and it stays folded.
          expect(key('row-step-2/7'), findsNothing);
          expect(find.text('Response'), findsNothing);
          expect(find.text('What happened'), findsNothing);
          return words(tester, 'row-open-2');
        }

        const who = 'researcher agent · Find researcher';
        expect(
          await shown([
            made(7, status: StepStatus.running),
          ], HelperState.working),
          '●|$who|Using tool7|›',
        );
        expect(
          await shown([
            made(7, status: StepStatus.asking),
          ], HelperState.working),
          '?|$who|waiting for you|›',
        );
        expect(
          await shown([made(7), made(8)], HelperState.finished),
          '✓|$who|2 tool calls|›',
        );
        expect(
          await shown([
            made(7, status: StepStatus.failed),
          ], HelperState.finished),
          '!|$who|1 failed|›',
        );
        expect(await shown([made(7)], HelperState.stopped), '!|$who|stopped|›');
      });

      testWidgets('a stopped one still says what failed or may have been '
          'done', (tester) async {
        final start = made(2);
        for (final (status, said) in [
          (StepStatus.failed, 'stopped, 1 failed'),
          (StepStatus.unknown, 'stopped, 1 may have been done'),
        ]) {
          final h = helper('h', [made(7, status: status)], HelperState.stopped);
          await rows(tester, [
            start,
          ], helperOf: (s) => identical(s, start) ? h : null);
          expect(words(tester, 'row-open-2'), contains(said));
        }
      });

      testWidgets('one that could not start says why, when opened', (
        tester,
      ) async {
        for (final status in [StepStatus.failed, StepStatus.unknown]) {
          choices.clear();
          final start = made(2, status: status, returned: 'No such agent');
          final h = helper('h', []);
          await rows(tester, [
            start,
          ], helperOf: (s) => identical(s, start) ? h : null);
          expect(find.text('No such agent'), findsNothing);
          await tap(tester, 'row-open-2');
          expect(find.text('No such agent'), findsOneWidget);
        }
      });

      testWidgets('two at once stay apart, and a helper of a helper opens', (
        tester,
      ) async {
        final first = made(1), second = made(2), third = made(1);
        final deep = helper('deep', [made(1, returned: 'from deep')]);
        final a = helper('a', [third]);
        final b = helper('b', [made(1, returned: 'from b')]);
        await rows(
          tester,
          [first, second],
          helperOf: (s) => identical(s, first)
              ? a
              : identical(s, second)
              ? b
              : identical(s, third)
              ? deep
              : null,
          onTranscript: () {},
        );
        expect(find.text('3 helpers (2 tool calls)'), findsOneWidget);
        await tap(tester, 'row-open-1');
        expect(key('row-open-1/1'), findsOneWidget);
        expect(key('row-open-2/1'), findsNothing);
        await tap(tester, 'row-open-1/1');
        expect(words(tester, 'row-open-1/1/1'), contains('tool1'));
        await tap(tester, 'row-open-2');
        await tap(tester, 'row-open-2/1');
        expect(find.text('from b'), findsOneWidget);
        expect(find.text('from deep'), findsNothing);
        await tap(tester, 'row-open-1/1/1');
        expect(find.text('from deep'), findsOneWidget);
      });
    });
  });
}
