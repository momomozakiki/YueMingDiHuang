import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'activity_parts.dart';

/// The tools an agent used, one row for each, in the place where the agent
/// speaks. A helper it started is one folded row, with its own steps inside.
///
/// Which rows are open is kept by the one that shows them: [choices] holds
/// what the owner chose, by the place of a step, and his choice wins over how
/// a row starts out.
class ActivityRows extends StatefulWidget {
  const ActivityRows({
    super.key,
    required this.steps,
    required this.style,
    required this.choices,
    required this.onChoose,
    this.helperOf,
    this.noteBuilder,
    this.onTranscript,
    this.summaryKey,
    this.transcriptOpen = false,
    this.stopped = false,
    this.outOfRounds = false,
  });

  final List<ToolStep> steps;
  final ActivityStyle style;
  final Map<String, bool> choices;
  final void Function(String key, bool open) onChoose;
  final HelperOf? helperOf;

  /// Draws what the model said before a step; plain text without it.
  final Widget Function(BuildContext context, String note)? noteBuilder;

  /// With it, a last line sums up and opens the transcript.
  final VoidCallback? onTranscript;
  final Key? summaryKey;
  final bool transcriptOpen, stopped, outOfRounds;

  /// The most steps shown before the earlier ones fold.
  static const most = 8;

  @override
  State<ActivityRows> createState() => _ActivityRowsState();
}

class _ActivityRowsState extends State<ActivityRows> {
  String? _copied;

  /// Counting the lines of a long answer is done once for each step.
  static final _results = Expando<String>();

  ActivityStyle get _s => widget.style;

  /// Server names go on the rows only when there is more than one to tell
  /// apart, with those of the helpers.
  bool _manyServers() {
    final seen = <String>{};
    void look(List<ToolStep> steps) {
      for (final s in steps) {
        if (s.server.isNotEmpty) seen.add(s.server);
        final h = widget.helperOf?.call(s);
        if (h != null) look(h.steps);
      }
    }

    look(widget.steps);
    return seen.length > 1;
  }

  bool _open(String key, {bool or = false}) => widget.choices[key] ?? or;

  @override
  Widget build(BuildContext context) {
    if (widget.steps.isEmpty) return const SizedBox.shrink();
    return DefaultTextStyle.merge(
      style: TextStyle(color: _s.text, fontSize: 13.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._rows(context, widget.steps, '', _manyServers()),
          if (widget.onTranscript case final open?) _summary(open),
        ],
      ),
    );
  }

  /// The rows of [steps], whose places start with [path]: empty for the agent
  /// itself, and the place of its step for a helper.
  List<Widget> _rows(
    BuildContext context,
    List<ToolStep> steps,
    String path,
    bool many,
  ) {
    final over = steps.length - ActivityRows.most;
    final early = Set<ToolStep>.identity()
      ..addAll(steps.take(over < 0 ? 0 : over).where((s) => !_waits(s)));
    final key = '${path}earlier';
    final all = _open(key);
    return [
      if (early.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: Word(
            key: ValueKey('row-$key'),
            text: all ? 'Hide earlier steps' : _earlier(early.toList()),
            style: _s,
            onTap: () => widget.onChoose(key, !all),
          ),
        ),
      for (final s in steps)
        if (all || !early.contains(s)) _row(context, s, '$path${s.id}', many),
    ];
  }

  /// True while [s] still works or waits for the owner, itself or in a helper:
  /// such a step is never folded away.
  bool _waits(ToolStep s) {
    if (s.status.isOpen) return true;
    final h = widget.helperOf?.call(s);
    return h != null &&
        (h.state == HelperState.working ||
            HelperTally.of([s], widget.helperOf).asking);
  }

  String _earlier(List<ToolStep> hidden) {
    var failed = 0, unknown = 0;
    for (final s in hidden) {
      final inside = HelperTally.of([s], widget.helperOf);
      final helper = widget.helperOf?.call(s) != null;
      if (helper ? inside.failed > 0 : s.status == StepStatus.failed) failed++;
      if (helper ? inside.unknown > 0 : s.status == StepStatus.unknown) {
        unknown++;
      }
    }
    final bad = [
      if (failed > 0) '$failed failed',
      if (unknown > 0) '$unknown may have been done',
    ].join(', ');
    final n = hidden.length;
    return 'Show $n earlier ${n == 1 ? 'step' : 'steps'}'
        '${bad.isEmpty ? '' : ' ($bad)'}';
  }

  Widget _row(BuildContext context, ToolStep s, String at, bool many) {
    final helper = widget.helperOf?.call(s);
    return Column(
      key: ValueKey('row-step-$at'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.note.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Sign(('–', _s.muted)),
                Expanded(
                  child:
                      widget.noteBuilder?.call(context, s.note) ??
                      Text(showUnseen(s.note)),
                ),
              ],
            ),
          ),
        if (helper == null)
          ..._tool(s, at, many)
        else
          ..._helper(context, s, helper, at, many),
      ],
    );
  }

  List<Widget> _tool(ToolStep s, String at, bool many) {
    // A problem shows itself; the rest waits to be asked for.
    final open = _open(
      at,
      or: s.status == StepStatus.failed || s.status == StepStatus.unknown,
    );
    final name = many ? stepName(s) : shownName(s.tool, max: 128);
    final brief = briefOf(s);
    final result = _results[s] ??= stepResult(s);
    return [
      _line(
        at,
        open: open,
        mark: markOf(s.status, _s),
        name: name,
        brief: brief,
        result: result,
        bad: s.status == StepStatus.failed || s.status == StepStatus.unknown,
      ),
      if (open) _details(s, at),
    ];
  }

  Widget _details(ToolStep s, String at) => StepDetails(
    s,
    style: _s,
    server: s.server,
    keys: 'row',
    at: at,
    copied: _copied == at,
    copyKey: ValueKey('row-copy-$at'),
    onCopied: () {
      if (mounted) setState(() => _copied = at);
    },
    whole: (part) => _open('$at:$part'),
    onWhole: (part, all) => widget.onChoose('$at:$part', all),
  );

  /// A helper is always folded, so it is plain whose calls are whose.
  List<Widget> _helper(
    BuildContext context,
    ToolStep s,
    HelperRun h,
    String at,
    bool many,
  ) {
    final open = _open(at);
    final inside = HelperTally.of([s], widget.helperOf);
    final last = h.steps.lastOrNull;
    final failed = [
      if (inside.failed > 0) '${inside.failed} failed',
      if (inside.unknown > 0) '${inside.unknown} may have been done',
    ].join(', ');
    final (mark, result, bad) = switch (h.state) {
      _ when inside.asking => (('?', _s.accent), 'waiting for you', false),
      HelperState.stopped => (
        ('!', _s.problem),
        ['stopped', if (failed.isNotEmpty) failed].join(', '),
        true,
      ),
      HelperState.working => (
        ('●', _s.working),
        [_doing(last), if (failed.isNotEmpty) failed].join(', '),
        failed.isNotEmpty,
      ),
      HelperState.finished when failed.isNotEmpty => (
        ('!', _s.problem),
        failed,
        true,
      ),
      HelperState.finished => (
        ('✓', _s.done),
        inside.calls == 1 ? '1 tool call' : '${inside.calls} tool calls',
        false,
      ),
    };
    return [
      _line(
        at,
        open: open,
        mark: mark,
        name: '${shownName(h.name)} agent',
        gap: ' · ',
        brief: shownName(h.task, max: 120),
        result: result,
        bad: bad,
      ),
      if (open)
        Container(
          margin: const EdgeInsets.only(left: 8),
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: _s.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // When starting it went wrong, this is all there may be to see.
              if (s.status == StepStatus.failed ||
                  s.status == StepStatus.unknown)
                _details(s, at),
              ..._rows(context, h.steps, '$at/', many),
            ],
          ),
        ),
    ];
  }

  String _doing(ToolStep? last) {
    if (last == null) return 'starting';
    final helper = widget.helperOf?.call(last);
    final name = helper == null
        ? shownName(last.tool, max: 128)
        : '${shownName(helper.name)} agent';
    return last.status.isOpen ? 'Using $name' : 'Used $name';
  }

  Widget _line(
    String at, {
    required bool open,
    required (String, Color) mark,
    required String name,
    required String brief,
    required String result,
    required bool bad,
    String gap = '  ',
  }) => Press(
    key: ValueKey('row-open-$at'),
    label: [name, brief, result].where((t) => t.isNotEmpty).join(', '),
    expanded: open,
    onTap: () => widget.onChoose(at, !open),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Sign(mark),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: name,
                    style: TextStyle(color: _s.muted),
                  ),
                  if (brief.isNotEmpty)
                    TextSpan(
                      text: '$gap$brief',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          // It can name a helper's tool, so it may not push the row too wide.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(
              result,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mutedOf(_s).copyWith(color: bad ? _s.problem : null),
            ),
          ),
          const SizedBox(width: 8),
          Text(open ? '⌄' : '›', style: mutedOf(_s)),
        ],
      ),
    ),
  );

  Widget _summary(VoidCallback onTap) {
    final l = ActivitySummary.of(
      widget.steps,
      live: false,
      stopped: widget.stopped,
      outOfRounds: widget.outOfRounds,
      helperOf: widget.helperOf,
    )!;
    final words = [l.head, l.text].where((t) => t.isNotEmpty).join(', ');
    return Press(
      key: widget.summaryKey,
      label: '$words, ${l.right}, Transcript',
      expanded: widget.transcriptOpen,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(child: Text(words, style: mutedOf(_s))),
                  Text(' · ${l.right}', style: mutedOf(_s)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'Transcript',
              style: TextStyle(color: _s.accent, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
