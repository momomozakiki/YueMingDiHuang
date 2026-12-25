import 'dart:convert';

import 'tool_step.dart';
import 'unseen.dart';

/// How the activity line looks at a glance.
enum ActivityMark { working, asking, done, problem }

/// The one line that stands for all the tools an agent used: the newest step
/// while it works, and a summary afterwards.
class ActivitySummary {
  const ActivitySummary(this.mark, this.head, this.text, this.right);

  final ActivityMark mark;

  /// What it does or did, what with, and the step or the time.
  final String head, text, right;

  /// The line for [steps], or null when there are none. [live] while the
  /// agent works, and [stopped] when the owner ended it.
  static ActivitySummary? of(
    List<ToolStep> steps, {
    required bool live,
    bool stopped = false,
  }) {
    final last = steps.lastOrNull;
    if (last == null) return null;
    if (live) {
      final (mark, head) = switch (last.status) {
        StepStatus.asking => (
          ActivityMark.asking,
          'Waiting for you: ${stepName(last)}',
        ),
        StepStatus.running => (ActivityMark.working, 'Using ${stepName(last)}'),
        _ => (ActivityMark.working, 'Used ${stepName(last)}'),
      };
      return ActivitySummary(mark, head, stepBrief(last), 'step ${last.id}');
    }
    int count(bool Function(ToolStep s) which) => steps.where(which).length;
    final unknown = count((s) => s.status == StepStatus.unknown);
    final failed = count((s) => s.status == StepStatus.failed);
    final no = count((s) => s.answer == StepAnswer.no);
    final kept = count((s) => s.status == StepStatus.notRun) - no;
    final calls = steps.length == 1
        ? '1 tool call'
        : '${steps.length} tool calls';
    return ActivitySummary(
      stopped || unknown > 0 || last.status == StepStatus.failed
          ? ActivityMark.problem
          : ActivityMark.done,
      stopped ? 'Stopped after $calls' : calls,
      [
        if (unknown > 0) '$unknown may have been done',
        if (failed > 0) '$failed failed',
        if (no > 0) '$no refused by you',
        if (kept > 0) '$kept not run',
      ].join(', '),
      showTook(
        steps.fold(Duration.zero, (a, s) => a + (s.took ?? Duration.zero)),
      ),
    );
  }
}

/// Which steps a transcript shows.
enum ActivityFilter {
  all('All'),
  changes('Changes'),
  problems('Problems');

  const ActivityFilter(this.label);
  final String label;

  bool takes(ToolStep s) => switch (this) {
    all => true,
    changes => s.changes,
    problems =>
      s.status == StepStatus.failed ||
          s.status == StepStatus.unknown ||
          s.status == StepStatus.notRun,
  };
}

/// The tool of [s] with its server, with nothing in the names unseen.
String stepName(ToolStep s) {
  final tool = shownName(s.tool, max: 128);
  return s.server.isEmpty ? tool : '$tool on ${shownName(s.server)}';
}

/// What [s] sent, on one short line with nothing in it unseen.
String stepBrief(ToolStep s, {int most = 120}) {
  Object? json;
  try {
    json = readArguments(s.sent);
  } on FormatException {
    json = s.sent;
  }
  String plain(Object? v) => v is String ? v : jsonEncode(v);
  final words = switch (json) {
    Map<String, Object?>(length: 1) => plain(json.values.single),
    final Map<String, Object?> m => [
      for (final e in m.entries) '${e.key}: ${plain(e.value)}',
    ].join(', '),
    _ => plain(json),
  }.replaceAll(RegExp(r'[ \t\r\n]+'), ' ').trim();
  // Cut first, so a long text isn't gone through for one line of it.
  final text = showUnseen(
    String.fromCharCodes(words.runes.take(most + 1)),
    oneLine: true,
  );
  final letters = text.runes;
  return letters.length <= most
      ? text
      : '${String.fromCharCodes(letters.take(most - 1)).trimRight()}…';
}

/// How [s] went, in a few words.
String stepOutcome(ToolStep s) => switch (s.status) {
  StepStatus.asking => 'waiting for your answer',
  StepStatus.running => 'running',
  StepStatus.done => 'done',
  StepStatus.failed => 'failed',
  StepStatus.unknown => 'may have been done',
  StepStatus.notRun when s.answer == StepAnswer.no => 'you said no',
  StepStatus.notRun when s.code == 'stopped' => 'stopped before it was sent',
  StepStatus.notRun => 'not run',
};

/// Where [s] went and what it could do there.
String stepWhere(ToolStep s) => [
  if (s.server.isNotEmpty) s.online ? 'On the internet' : 'On this PC',
  if (s.server.isNotEmpty) s.changes ? 'may change things' : 'reads only',
  if (s.answer == StepAnswer.yes) 'you said yes',
].join(', ');

/// [d] for a person: `38 ms`, `2.1 s` or `1 min 5 s`.
String showTook(Duration d) {
  if (d.inMilliseconds < 1000) return '${d.inMilliseconds} ms';
  if (d.inMilliseconds < 59950) {
    return '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
  }
  final s = (d.inMilliseconds / 1000).round();
  return '${s ~/ 60} min ${s % 60} s';
}
