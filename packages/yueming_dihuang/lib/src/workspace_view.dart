import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_theme.dart';
import 'dashboard_panel.dart';
import 'node_canvas.dart';
import 'node_library.dart';
import 'workspace.dart';

/// The whole canvas for any app: the node library, the canvas with the
/// subgraph path, the run and build lines, and the Dashboard. It uses only
/// Flutter's widgets, so it sits in a Material, Cupertino or plain app.
///
/// With [runButtons] it shows its own Run, Stop and Build buttons; an app
/// with a toolbar of its own leaves them out and calls the controller.
class DihuangWorkspace extends StatelessWidget {
  const DihuangWorkspace({
    super.key,
    required this.controller,
    this.runButtons = true,
    this.onManageConnections,
    this.theme = const CanvasTheme(),
    this.autofocus = true,
  });

  final WorkspaceController controller;
  final bool runButtons;

  /// Opens the host's connections page from a Connection node.
  final VoidCallback? onManageConnections;
  final CanvasTheme theme;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => DefaultTextStyle(
    style: TextStyle(color: theme.controlText, fontSize: 13),
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        return Column(
          children: [
            if (runButtons) _RunButtons(controller: c, theme: theme),
            if (c.running || c.lastRun != null)
              _RunLine(controller: c, theme: theme),
            if (c.building != null || c.lastBuild != null)
              _BuildLine(controller: c, theme: theme),
            Expanded(child: _work(c)),
          ],
        );
      },
    ),
  );

  Widget _work(WorkspaceController c) => Row(
    children: [
      if (c.library)
        NodeLibrary(
          // Hidden types stay registered, so older files still open, but
          // are not offered.
          types: c.types.all.where((t) => t.category != 'Demo' && !t.hidden),
          onPick: c.canvas.addNodeInView,
          theme: theme,
        ),
      Expanded(
        child: Stack(
          children: [
            Positioned.fill(
              child: NodeCanvas(
                controller: c.canvas,
                theme: theme,
                autofocus: autofocus,
                onManageConnections: onManageConnections,
                onOpenSubgraph: c.openSubgraph,
                onLeave: c.path.isEmpty ? null : c.leaveSubgraph,
              ),
            ),
            if (c.path.isNotEmpty)
              Positioned(
                left: 12,
                top: 12,
                child: _PathBar(controller: c, theme: theme),
              ),
            Positioned(
              left: 12,
              bottom: 12,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WorkspaceButton(
                    key: const ValueKey('dihuang-library-toggle'),
                    label: c.library ? 'Hide nodes' : 'Nodes',
                    onTap: c.toggleLibrary,
                    theme: theme,
                  ),
                  // Once shown, the Dashboard has its own Hide, and the
                  // canvas keeps the room for its zoom buttons.
                  if (!c.showDashboard) ...[
                    const SizedBox(width: 8),
                    WorkspaceButton(
                      key: const ValueKey('dihuang-dashboard-toggle'),
                      label: 'Dashboard',
                      onTap: c.toggleDashboard,
                      theme: theme,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      if (c.showDashboard)
        ValueListenableBuilder<int>(
          valueListenable: c.dashboardTick,
          builder: (context, _, _) => DashboardPanel(
            summary: c.dashboardSummary(),
            onPick: c.point,
            onHide: c.toggleDashboard,
            theme: theme,
          ),
        ),
    ],
  );
}

/// A small text button in the canvas's colours, made of plain widgets.
class WorkspaceButton extends StatelessWidget {
  const WorkspaceButton({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.theme = const CanvasTheme(),
  });

  final String label;

  /// Null shows the button greyed out.
  final VoidCallback? onTap;
  final bool primary;
  final CanvasTheme theme;

  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: primary ? theme.selectedBorder : theme.controlBackground,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: theme.nodeBorder),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: !on
                    ? theme.mutedText
                    : primary
                    ? theme.background
                    : theme.controlText,
                fontWeight: primary ? FontWeight.w600 : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RunButtons extends StatelessWidget {
  const _RunButtons({required this.controller, required this.theme});
  final WorkspaceController controller;
  final CanvasTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Container(
      color: theme.nodeTitle,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          if (c.running)
            WorkspaceButton(
              key: const ValueKey('dihuang-stop'),
              label: 'Stop',
              onTap: c.stopRun,
              theme: theme,
            )
          else
            WorkspaceButton(
              key: const ValueKey('dihuang-run'),
              label: 'Run',
              onTap: c.run,
              primary: true,
              theme: theme,
            ),
          const SizedBox(width: 8),
          if (c.building != null)
            WorkspaceButton(
              key: const ValueKey('dihuang-build-stop'),
              label: 'Stop build',
              onTap: c.stopBuild,
              theme: theme,
            )
          else if (c.hasBuilder)
            ListenableBuilder(
              // Which Builder to use follows the selection.
              listenable: c.canvas,
              builder: (context, _) {
                final id = c.builderToUse();
                return WorkspaceButton(
                  key: const ValueKey('dihuang-build'),
                  label: id == null ? 'Build (select a Builder)' : 'Build',
                  onTap: id == null ? null : c.runBuilder,
                  theme: theme,
                );
              },
            ),
        ],
      ),
    );
  }
}

/// A coloured line under the top bar with a message, buttons and the
/// problems, each of which goes to its node when clicked.
class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.prefix,
    required this.text,
    required this.color,
    required this.theme,
    required this.problems,
    required this.onPoint,
    this.actions = const [],
    this.below,
  });

  final String prefix;
  final String text;
  final Color color;
  final CanvasTheme theme;
  final List<GraphProblem> problems;
  final void Function(List<String> ids) onPoint;
  final List<Widget> actions;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Container(
    color: color,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(text, key: ValueKey('dihuang-$prefix-status-text')),
            ),
            for (final a in actions) ...[const SizedBox(width: 8), a],
          ],
        ),
        for (final (i, p) in problems.indexed)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey('dihuang-$prefix-problem-$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onPoint(p.ids),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('• ${p.message}'),
              ),
            ),
          ),
        ?below,
      ],
    ),
  );
}

const _blue = Color(0xFF233042);
const _green = Color(0xFF243A26);
const _amber = Color(0xFF3B3322);
const _red = Color(0xFF402626);
const _calm = Color(0xFF2C2D31);

class _RunLine extends StatelessWidget {
  const _RunLine({required this.controller, required this.theme});
  final WorkspaceController controller;
  final CanvasTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final r = c.lastRun;
    final failed = [
      for (final e in c.allRunStates.entries)
        if (e.value.status == NodeRunStatus.failed) e.key,
    ];
    final (String text, Color color) = switch (r?.outcome) {
      null => ('Running…', _blue),
      RunOutcome.done => (
        r!.outputTokens == null
            ? 'Done.'
            : 'Done. The agents wrote ${r.outputTokens} tokens.',
        _green,
      ),
      RunOutcome.cantRun => (
        'Can\'t run yet. Click a problem to see its node.',
        _amber,
      ),
      RunOutcome.refused || RunOutcome.stopped => (r!.message, _calm),
      RunOutcome.failed => (r!.message, _red),
    };
    return _Line(
      key: const ValueKey('dihuang-run-status'),
      prefix: 'run',
      text: text,
      color: color,
      theme: theme,
      problems: r?.problems ?? const [],
      onPoint: c.point,
      actions: [
        if (r?.outcome == RunOutcome.failed && failed.isNotEmpty)
          WorkspaceButton(
            key: const ValueKey('dihuang-run-show-failed'),
            label: 'Show',
            onTap: () => c.point(failed),
            theme: theme,
          ),
        if (r != null)
          WorkspaceButton(
            key: const ValueKey('dihuang-run-status-close'),
            label: 'Close',
            onTap: c.closeRunStatus,
            theme: theme,
          ),
      ],
    );
  }
}

class _BuildLine extends StatelessWidget {
  const _BuildLine({required this.controller, required this.theme});
  final WorkspaceController controller;
  final CanvasTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final r = c.lastBuild;
    final plan = r?.plan;
    final pending =
        plan != null &&
        r!.outcome != BuildOutcome.applied &&
        r.outcome != BuildOutcome.failed;
    final (String text, Color color) = switch (r?.outcome) {
      null => ('Builder ${c.building} is working…', _blue),
      BuildOutcome.planned => (
        'Builder ${plan!.builderId} made a plan. Look it over, then Apply or '
                'Discard. ${r!.message}'
            .trim(),
        _blue,
      ),
      BuildOutcome.applied => (r!.message, _green),
      BuildOutcome.nothingToDo => (r!.message, _calm),
      BuildOutcome.cantBuild => (
        'Can\'t build yet. Click a problem to see its node.',
        _amber,
      ),
      BuildOutcome.refused || BuildOutcome.stopped => (r!.message, _calm),
      BuildOutcome.capReached ||
      BuildOutcome.roundsUsed => (r!.message, _amber),
      BuildOutcome.failed => (r!.message, _red),
    };
    return _Line(
      key: const ValueKey('dihuang-build-status'),
      prefix: 'build',
      text: text,
      color: color,
      theme: theme,
      problems: r?.problems ?? const [],
      onPoint: c.point,
      actions: [
        if (pending) ...[
          WorkspaceButton(
            key: const ValueKey('dihuang-build-discard'),
            label: 'Discard',
            onTap: c.discardPlan,
            theme: theme,
          ),
          WorkspaceButton(
            key: const ValueKey('dihuang-build-apply'),
            label: 'Apply',
            onTap: c.applyPlan,
            primary: true,
            theme: theme,
          ),
        ] else if (r != null)
          WorkspaceButton(
            key: const ValueKey('dihuang-build-status-close'),
            label: 'Close',
            onTap: c.discardPlan,
            theme: theme,
          ),
      ],
      below: pending
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: ListView(
                key: const ValueKey('dihuang-build-plan'),
                shrinkWrap: true,
                children: [
                  for (final (i, line) in plan.lines.indexed)
                    Text(
                      line.startsWith(' ') ? '    ${line.trim()}' : line,
                      key: ValueKey('dihuang-build-line-$i'),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color:
                            line.startsWith('Remove') ||
                                line.startsWith('Unlink')
                            ? const Color(0xFFE8A0A0)
                            : null,
                      ),
                    ),
                ],
              ),
            )
          : null,
    );
  }
}

/// Where the view is, inside subgraphs: "Main graph › Subgraph n5 › …". A
/// click on a level goes back to it; Esc goes one level out.
class _PathBar extends StatelessWidget {
  const _PathBar({required this.controller, required this.theme});
  final WorkspaceController controller;
  final CanvasTheme theme;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final names = c.pathNames;
    final last = names.length - 1;
    return Container(
      key: const ValueKey('dihuang-path'),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFF1B2330),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < names.length; i++) ...[
            if (i > 0) Text('›', style: TextStyle(color: theme.mutedText)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: i == last
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        names[i],
                        key: ValueKey('dihuang-path-$i'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    )
                  : WorkspaceButton(
                      key: ValueKey('dihuang-path-$i'),
                      label: names[i],
                      onTap: () => c.openPath(c.path.sublist(0, i)),
                      theme: theme,
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
