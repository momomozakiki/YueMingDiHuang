import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

ToolStep step(
  int id, {
  StepStatus status = StepStatus.done,
  StepAnswer answer = StepAnswer.notAsked,
  String sent = '{"q":"rows"}',
  String server = 'Store',
  String? code,
  int ms = 20,
  bool changes = false,
  bool online = false,
}) => ToolStep(
  id: id,
  round: id,
  name: 'look',
  server: server,
  sent: sent,
  status: status,
  answer: answer,
  code: code,
  took: Duration(milliseconds: ms),
  at: DateTime(2026),
  changes: changes,
  online: online,
);

void main() {
  (ActivityMark, String, String, String)? line(
    List<ToolStep> steps, {
    bool live = false,
    bool stopped = false,
  }) => switch (ActivitySummary.of(steps, live: live, stopped: stopped)) {
    null => null,
    final l => (l.mark, l.head, l.text, l.right),
  };

  test('no tools, no line', () {
    expect(line([]), isNull);
    expect(line([], live: true), isNull);
  });

  test('while it works, the newest step only', () {
    expect(line([step(1), step(2, status: StepStatus.running)], live: true), (
      ActivityMark.working,
      'Using look on Store',
      'rows',
      'step 2',
    ));
    expect(line([step(1, status: StepStatus.asking)], live: true), (
      ActivityMark.asking,
      'Waiting for you: look on Store',
      'rows',
      'step 1',
    ));
    expect(line([step(1)], live: true)!.$2, 'Used look on Store');
  });

  test('afterwards, how many and how they went', () {
    expect(line([step(1)]), (ActivityMark.done, '1 tool call', '', '20 ms'));
    expect(
      line([
        step(1, status: StepStatus.failed, ms: 2140),
        step(2, status: StepStatus.notRun, answer: StepAnswer.no, ms: 0),
        step(3, status: StepStatus.notRun, code: 'no_tool', ms: 0),
        step(4, ms: 2860),
      ]),
      (
        ActivityMark.done,
        '4 tool calls',
        '1 failed, 1 refused by you, 1 not run',
        '5.0 s',
      ),
    );
  });

  test('a problem is one that nothing put right', () {
    expect(
      line([step(1), step(2, status: StepStatus.failed)])!.$1,
      ActivityMark.problem,
    );
    expect(
      line([step(1, status: StepStatus.unknown, changes: true), step(2)]),
      (ActivityMark.problem, '2 tool calls', '1 may have been done', '40 ms'),
    );
    expect(line([step(1)], stopped: true)!.$2, 'Stopped after 1 tool call');
  });

  test('what was sent fits on one line', () {
    String brief(String sent) => stepBrief(step(1, sent: sent), most: 20);
    expect(brief('{}'), '');
    expect(brief('{"sql":"SELECT 1\\n  FROM t"}'), 'SELECT 1 FROM t');
    expect(brief('{"a":1,"b":"x"}'), 'a: 1, b: x');
    expect(brief('{"half":'), '{"half":');
    expect(brief('{"q":"${'中' * 30}"}'), '${'中' * 19}…');
  });

  test('nothing in the line is unseen', () {
    final s = ToolStep(
      id: 1,
      round: 1,
      name: 'look',
      tool: 'look\u202e',
      server: 'Store\n\u200b',
      sent: argumentsText({'q': 'a\u200bb\u{e0041}\u3164'}),
      at: DateTime(2026),
    );
    expect(stepName(s), r'look\u202e on Store\u000a\u200b');
    expect(stepBrief(s), r'a\u200bb\u{e0041}\u3164');
    final l = ActivitySummary.of([s], live: true)!;
    expect(showUnseen('${l.head}${l.text}'), '${l.head}${l.text}');
  });

  test('arguments nested without end are shown as they came', () {
    final deep = '{"a":${'[' * 5000}${']' * 5000}}';
    expect(stepBrief(step(1, sent: deep)), startsWith('{"a":[[['));
  });

  test('filters', () {
    final all = [
      step(1),
      step(2, changes: true),
      step(3, status: StepStatus.notRun),
      step(4, status: StepStatus.unknown, changes: true),
    ];
    List<int> ids(ActivityFilter f) => [
      for (final s in all.where(f.takes)) s.id,
    ];
    expect(ids(ActivityFilter.all), [1, 2, 3, 4]);
    expect(ids(ActivityFilter.changes), [2, 4]);
    expect(ids(ActivityFilter.problems), [3, 4]);
  });

  test('where it went, how it went and how long', () {
    expect(stepWhere(step(1)), 'On this PC, reads only');
    expect(
      stepWhere(step(1, online: true, changes: true, answer: StepAnswer.yes)),
      'On the internet, may change things, you said yes',
    );
    expect(stepWhere(step(1, server: '')), '');
    expect(
      stepOutcome(step(1, status: StepStatus.notRun, answer: StepAnswer.no)),
      'you said no',
    );
    expect(showTook(const Duration(milliseconds: 999)), '999 ms');
    expect(showTook(const Duration(milliseconds: 59940)), '59.9 s');
    expect(showTook(const Duration(milliseconds: 59960)), '1 min 0 s');
    expect(showTook(const Duration(seconds: 65)), '1 min 5 s');
  });
}
