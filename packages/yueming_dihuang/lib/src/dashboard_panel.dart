import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';

/// A compact side panel: how many Agent and Builder nodes the file has and
/// at which level, how far the current or last run or build got, each
/// agent's state, tokens and time, and the recent changes with who made
/// each. A click on an agent or a change calls [onPick] with ids in the
/// whole file ("n5/n2" inside Subgraph n5), so the app can open the right
/// level and pick the nodes.
///
/// It draws [summary] as given: the app rebuilds it when something changes,
/// so it never polls.
class DashboardPanel extends StatelessWidget {
  const DashboardPanel({
    super.key,
    required this.summary,
    required this.onPick,
    this.onHide,
    this.theme = const CanvasTheme(),
    this.width = 260,
    this.timeOf = _clock,
  });

  final DashboardSummary summary;
  final void Function(List<String> ids) onPick;

  /// Shows a Hide button when set.
  final VoidCallback? onHide;
  final CanvasTheme theme;
  final double width;

  /// How a change's time is written; tests pass a fixed one.
  final String Function(DateTime at) timeOf;

  static String _clock(DateTime at) {
    final t = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = theme;
    final s = summary;
    final text = TextStyle(color: t.nodeText, fontSize: 13);
    final muted = TextStyle(color: t.mutedText, fontSize: 12);
    final heading = text.copyWith(fontSize: 12, color: t.mutedText);
    return Container(
      key: const ValueKey('dihuang-dashboard'),
      width: width,
      color: t.controlBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text('Dashboard', style: text.copyWith(fontSize: 14)),
                ),
                if (onHide != null)
                  _Tap(
                    key: const ValueKey('dihuang-dashboard-hide'),
                    onTap: onHide!,
                    child: Text('Hide', style: muted),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              _counts(s),
              key: const ValueKey('dihuang-dashboard-counts'),
              style: text,
            ),
          ),
          if (s.agents.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
              child: Text(
                _levels(s),
                key: const ValueKey('dihuang-dashboard-levels'),
                style: muted,
              ),
            ),
          if (s.runNodes > 0) _progress(s, text, muted),
          const SizedBox(height: 6),
          Expanded(
            child: ListView(
              key: const ValueKey('dihuang-dashboard-list'),
              padding: const EdgeInsets.only(bottom: 10),
              children: [
                if (s.agents.isNotEmpty) _heading('Agents', heading),
                for (final a in s.agents) _agent(a, text, muted),
                _heading('Recent changes', heading),
                if (s.changes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text('No changes yet.', style: muted),
                  ),
                for (final c in s.changes) _change(c, text, muted),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _counts(DashboardSummary s) {
    String n(int count, String one) => '$count $one${count == 1 ? '' : 's'}';
    if (s.agents.isEmpty) return 'No agents yet.';
    return '${n(s.agentCount, 'agent')} · ${n(s.builderCount, 'builder')}';
  }

  static String _levels(DashboardSummary s) => [
    for (final e in s.byLevel.entries)
      e.key == 0 ? 'Top: ${e.value}' : 'Level ${e.key}: ${e.value}',
  ].join(' · ');

  Widget _heading(String label, TextStyle style) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
    child: Text(label.toUpperCase(), style: style),
  );

  Widget _progress(DashboardSummary s, TextStyle text, TextStyle muted) {
    final finished =
        s.runNodes -
        s.count(NodeRunStatus.waiting) -
        s.count(NodeRunStatus.running);
    final parts = [
      for (final st in NodeRunStatus.values)
        if (s.count(st) > 0) '${s.count(st)} ${st.name}',
    ];
    final failed =
        s.count(NodeRunStatus.failed) > 0 || s.count(NodeRunStatus.stopped) > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.working
                ? 'Working: $finished of ${s.runNodes} nodes'
                : 'Last run: $finished of ${s.runNodes} nodes',
            key: const ValueKey('dihuang-dashboard-progress'),
            style: text,
          ),
          const SizedBox(height: 4),
          _Bar(
            value: s.runNodes == 0 ? 0 : finished / s.runNodes,
            color: failed
                ? theme.failed
                : s.working
                ? theme.running
                : theme.done,
            background: theme.fieldBackground,
          ),
          const SizedBox(height: 4),
          Text(
            parts.join(' · '),
            key: const ValueKey('dihuang-dashboard-states'),
            style: muted,
          ),
          Text(
            '${_number(s.outputTokens)} output tokens',
            key: const ValueKey('dihuang-dashboard-tokens'),
            style: muted,
          ),
        ],
      ),
    );
  }

  Widget _agent(DashboardAgent a, TextStyle text, TextStyle muted) {
    final status = a.status;
    final color = switch (status) {
      null || NodeRunStatus.waiting => theme.mutedText,
      NodeRunStatus.running => theme.running,
      NodeRunStatus.done => theme.done,
      NodeRunStatus.failed || NodeRunStatus.stopped => theme.failed,
      NodeRunStatus.skipped => theme.nodeBorder,
    };
    final detail = [
      if (status == null) 'not run' else status.name,
      if (a.outputTokens != null) '${_number(a.outputTokens!)} tok',
      if (a.took != null) _seconds(a.took!),
    ].join(' · ');
    return _Tap(
      key: ValueKey('dihuang-dashboard-agent-${a.id}'),
      onTap: () => onPick([a.id]),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.title, style: text, overflow: TextOverflow.ellipsis),
                  Text(
                    '${a.id} · $detail',
                    style: muted,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _change(DashboardChange c, TextStyle text, TextStyle muted) {
    final where = c.path.isEmpty ? '' : ' · in ${c.path.join('/')}';
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${c.who}: ${c.what}',
            style: text,
            overflow: TextOverflow.ellipsis,
          ),
          Text('${timeOf(c.at)}$where', style: muted),
        ],
      ),
    );
    final key = ValueKey('dihuang-dashboard-change-${c.sequence}');
    if (c.nodes.isEmpty) return KeyedSubtree(key: key, child: row);
    return _Tap(key: key, onTap: () => onPick(c.nodes), child: row);
  }

  static String _seconds(Duration d) {
    final ms = d.inMilliseconds;
    if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)} s';
    return '${d.inMinutes} min ${d.inSeconds % 60} s';
  }

  static String _number(int n) {
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }
}

class _Tap extends StatelessWidget {
  const _Tap({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: child,
    ),
  );
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.value,
    required this.color,
    required this.background,
  });
  final double value;
  final Color color, background;

  @override
  Widget build(BuildContext context) => Container(
    height: 4,
    color: background,
    alignment: Alignment.centerLeft,
    child: FractionallySizedBox(
      widthFactor: value.clamp(0, 1),
      child: Container(color: color),
    ),
  );
}
