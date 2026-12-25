import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';

/// Colours of the activity line and the transcript.
class ActivityStyle {
  const ActivityStyle({
    required this.background,
    required this.field,
    required this.border,
    required this.text,
    required this.muted,
    required this.accent,
    required this.working,
    required this.done,
    required this.problem,
  });

  ActivityStyle.canvas(CanvasTheme t)
    : background = t.nodeTitle,
      field = t.fieldBackground,
      border = t.nodeBorder,
      text = t.controlText,
      muted = t.mutedText,
      accent = t.selectedBorder,
      working = t.running,
      done = t.done,
      problem = t.failed;

  final Color background, field, border, text, muted;

  /// What asks for the owner, and what can be pressed.
  final Color accent;
  final Color working, done, problem;
}

/// Something small to press, made of plain widgets.
class _Press extends StatelessWidget {
  const _Press({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.expanded,
    this.selected,
  });
  final String label;
  final VoidCallback onTap;
  final bool? expanded, selected;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    expanded: expanded,
    selected: selected,
    onTap: onTap,
    excludeSemantics: true,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: child,
      ),
    ),
  );
}

/// The one line for all the tools an agent used. It shows the newest step
/// while the agent works, and a summary afterwards; [onTap] opens the
/// transcript. Nothing is drawn when there are no steps.
class ActivityLine extends StatelessWidget {
  const ActivityLine({
    super.key,
    required this.steps,
    required this.live,
    required this.open,
    required this.onTap,
    required this.style,
    this.stopped = false,
    this.who = '',
  });

  final List<ToolStep> steps;
  final bool live, stopped, open;

  /// Whose steps these are, when that isn't plain from the place.
  final String who;
  final VoidCallback onTap;
  final ActivityStyle style;

  @override
  Widget build(BuildContext context) {
    final l = ActivitySummary.of(steps, live: live, stopped: stopped);
    if (l == null) return const SizedBox.shrink();
    final (sign, color) = switch (l.mark) {
      ActivityMark.working => ('●', style.working),
      ActivityMark.asking => ('?', style.accent),
      ActivityMark.done => ('✓', style.done),
      ActivityMark.problem => ('!', style.problem),
    };
    final head = who.isEmpty ? l.head : '$who: ${l.head}';
    return _Press(
      label: [head, l.text, l.right].where((t) => t.isNotEmpty).join(', '),
      expanded: open,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: style.background,
          border: Border.all(color: style.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: style.muted, fontSize: 13),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: Row(
            children: [
              SizedBox(
                width: 18,
                child: Text(
                  sign,
                  style: TextStyle(color: color, fontWeight: FontWeight.w700),
                ),
              ),
              // Together they take all the room, so what stands on the right
              // is at the edge, however short they are.
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      flex: 3,
                      child: Text(
                        head,
                        key: const ValueKey('activity-head'),
                        style: TextStyle(
                          color: style.text,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      flex: 2,
                      child: Text(l.text, key: const ValueKey('activity-text')),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(l.right, key: const ValueKey('activity-right')),
              const SizedBox(width: 8),
              Text(open ? '⌄' : '›'),
            ],
          ),
        ),
      ),
    );
  }
}

/// Every step of an agent, each of which opens to what was sent and what came
/// back. It fills the room it is given.
class ActivityTranscript extends StatefulWidget {
  const ActivityTranscript({
    super.key,
    required this.steps,
    required this.style,
    this.live = false,
    this.onClose,
  });

  final List<ToolStep> steps;
  final ActivityStyle style;

  /// While the agent works, the list stays at its newest step.
  final bool live;
  final VoidCallback? onClose;

  @override
  State<ActivityTranscript> createState() => _ActivityTranscriptState();
}

class _ActivityTranscriptState extends State<ActivityTranscript> {
  final _scroll = ScrollController();
  final _open = <int>{};
  ActivityFilter _filter = ActivityFilter.all;
  int? _copied;

  ActivityStyle get _s => widget.style;
  TextStyle get _muted => TextStyle(color: _s.muted, fontSize: 12.5);

  @override
  void didUpdateWidget(ActivityTranscript old) {
    super.didUpdateWidget(old);
    if (!widget.live || widget.steps.length <= old.steps.length) return;
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.pixels < p.maxScrollExtent - 40) return; // Scrolled up to read.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.steps;
    final shown = all.where(_filter.takes).toList();
    final every = shown.isNotEmpty && shown.every((s) => _open.contains(s.id));
    return DefaultTextStyle.merge(
      style: TextStyle(color: _s.text, fontSize: 13.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: const Text(
                      'Transcript',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                _word(
                  'activity-all',
                  every ? 'Close all' : 'Open all',
                  () => setState(
                    () => every
                        ? _open.clear()
                        : _open.addAll(shown.map((s) => s.id)),
                  ),
                ),
                if (widget.onClose case final close?)
                  _word('activity-close', 'Hide', close),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final f in ActivityFilter.values)
                  _chip(f, all.where(f.takes).length),
              ],
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text('No steps of this kind.', style: _muted),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                    itemCount: shown.length,
                    itemBuilder: (_, i) => _step(shown[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _word(String key, String text, VoidCallback onTap) => _Press(
    key: ValueKey(key),
    label: text,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Text(text, style: TextStyle(color: _s.accent, fontSize: 13)),
    ),
  );

  Widget _chip(ActivityFilter f, int count) {
    final on = f == _filter;
    return _Press(
      key: ValueKey('activity-filter-${f.name}'),
      label: '${f.label}, $count',
      selected: on,
      onTap: () => setState(() => _filter = f),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: on ? _s.field : null,
          border: Border.all(color: on ? _s.accent : _s.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text('${f.label} $count', style: const TextStyle(fontSize: 12)),
      ),
    );
  }

  Widget _step(ToolStep s) {
    final open = _open.contains(s.id);
    final (sign, color) = switch (s.status) {
      StepStatus.asking => ('?', _s.accent),
      StepStatus.running => ('●', _s.working),
      StepStatus.done => ('✓', _s.done),
      StepStatus.failed || StepStatus.unknown => ('!', _s.problem),
      StepStatus.notRun => ('–', _s.muted),
    };
    final brief = stepBrief(s);
    final took = s.took;
    return Column(
      key: ValueKey('activity-step-${s.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
            child: Text(showUnseen(s.note)),
          ),
        _Press(
          key: ValueKey('activity-open-${s.id}'),
          label: '${stepName(s)}, ${stepOutcome(s)}',
          expanded: open,
          onTap: () =>
              setState(() => open ? _open.remove(s.id) : _open.add(s.id)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: Text(
                    sign,
                    style: TextStyle(color: color, fontWeight: FontWeight.w700),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        stepName(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        [
                          stepOutcome(s),
                          brief,
                        ].where((t) => t != '').join('  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _muted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (took != null) Text(showTook(took), style: _muted),
                const SizedBox(width: 8),
                Text(open ? '⌄' : '›', style: _muted),
              ],
            ),
          ),
        ),
        if (open) _details(s),
      ],
    );
  }

  Widget _details(ToolStep s) {
    final where = stepWhere(s);
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 0, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (where.isNotEmpty) Text(where, style: _muted),
          if (!s.contentsKept)
            Text(
              'What was sent and came back wasn\'t kept, as set in Settings.',
              style: _muted,
            )
          else ...[
            _text('Sent', s.sent),
            if (s.returned.isNotEmpty)
              _text(
                s.status == StepStatus.done ? 'Response' : 'What happened',
                s.returned,
              ),
            Align(
              alignment: Alignment.centerRight,
              child: _word(
                'activity-copy-${s.id}',
                _copied == s.id ? 'Copied' : 'Copy',
                () async {
                  await Clipboard.setData(
                    // As it is shown, so nothing unseen goes along.
                    ClipboardData(
                      text: showUnseen('${s.sent}\n\n${s.returned}'.trim()),
                    ),
                  );
                  if (mounted) setState(() => _copied = s.id);
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _text(String title, String text) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _s.field,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            showUnseen(text),
            style: const TextStyle(
              fontFamily: 'Consolas',
              fontFamilyFallback: ['monospace'],
              fontSize: 12.5,
            ),
          ),
        ),
      ],
    ),
  );
}
