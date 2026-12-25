import 'dart:math' as math;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'activity_view.dart';
import 'canvas_theme.dart';
import 'dashboard_panel.dart';
import 'node_canvas.dart';
import 'node_library.dart';
import 'panel_edge.dart';
import 'workspace.dart';

/// The whole canvas for any app: the node library, the canvas with the
/// subgraph path, the run and build lines, and the Dashboard. It uses only
/// Flutter's widgets, so it sits in a Material, Cupertino or plain app.
///
/// With [runButtons] it shows its own Run, Stop and Build buttons; an app
/// with a toolbar of its own leaves them out and calls the controller.
class DihuangWorkspace extends StatefulWidget {
  const DihuangWorkspace({
    super.key,
    required this.controller,
    this.runButtons = true,
    this.onManageConnections,
    this.onManageServers,
    this.theme = const CanvasTheme(),
    this.autofocus = true,
  });

  final WorkspaceController controller;
  final bool runButtons;

  /// Opens the host's connections page from a Connection node.
  final VoidCallback? onManageConnections;

  /// The same for its list of MCP servers.
  final VoidCallback? onManageServers;
  final CanvasTheme theme;
  final bool autofocus;

  /// The canvas is never made narrower or lower than this by a panel, as
  /// long as the panels can still give way.
  static const canvasMinWidth = 400.0;
  static const canvasMinHeight = 200.0;

  @override
  State<DihuangWorkspace> createState() => _DihuangWorkspaceState();
}

/// The panels whose border can be dragged, each with its size's setting.
enum _Panel {
  nodes('canvas.nodes_width'),
  dashboard('dashboard.width'),
  plan('canvas.plan_height');

  const _Panel(this.setting);
  final String setting;
}

class _DihuangWorkspaceState extends State<DihuangWorkspace> {
  WorkspaceController get _c => widget.controller;
  CanvasTheme get _theme => widget.theme;

  /// The panel being dragged, its size at the start and its size now. The
  /// setting is saved once, when the drag ends.
  _Panel? _dragged;
  double _from = 0, _now = 0;

  final _planScroll = ScrollController();

  /// The agent whose transcript is open.
  String? _transcript;

  @override
  void dispose() {
    _planScroll.dispose();
    super.dispose();
  }

  double _saved(_Panel p) => (_c.settings.value(p.setting) as num).toDouble();
  double _wanted(_Panel p) => _dragged == p ? _now : _saved(p);
  double _min(_Panel p) => _c.settings.def(p.setting)!.min!.toDouble();
  double _max(_Panel p) => _c.settings.def(p.setting)!.max!.toDouble();

  void _keep(_Panel p) {
    final size = _now.round();
    setState(() => _dragged = null);
    // Unchanged writes nothing, so the change log gets no empty line.
    if (size == _saved(p).round()) return;
    _c.settings.change(p.setting, size, author: Author.owner);
  }

  void _reset(_Panel p) {
    if (_c.settings.isDefault(p.setting)) return;
    _c.settings.reset(p.setting, author: Author.owner);
  }

  /// The border that sizes [p], shown at [size] now and at most [most]. A
  /// panel after its border ([grows] -1) grows when dragged back.
  Widget _edge(
    _Panel p, {
    required String key,
    required String label,
    required double Function() size,
    required double most,
    int grows = 1,
    bool vertical = true,
    VoidCallback? onEnd,
  }) => PanelEdge(
    key: ValueKey(key),
    label: label,
    vertical: vertical,
    theme: _theme,
    onStart: () => setState(() {
      _dragged = p;
      _from = _now = size();
    }),
    onDrag: (moved) => setState(() {
      final top = most < _min(p) ? _min(p) : most;
      _now = (_from + moved * grows).clamp(_min(p), top);
    }),
    onEnd: onEnd ?? () => _keep(p),
    onCancel: () => setState(() => _dragged = null),
    onReset: () => _reset(p),
  );

  @override
  Widget build(BuildContext context) => DefaultTextStyle(
    style: TextStyle(color: _theme.controlText, fontSize: 13),
    child: ListenableBuilder(
      listenable: _c,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final c = _c;
          // The plan gives way to the lines on what the agents did.
          final planRoom = box.maxHeight - _agentLinesHeight(_agentsOf(c));
          return Column(
            children: [
              if (widget.runButtons) _RunButtons(controller: c, theme: _theme),
              if (c.running || c.lastRun != null)
                _RunLine(controller: c, theme: _theme),
              ..._activity(c, box.maxHeight),
              if (c.building != null || c.lastBuild != null)
                _BuildLine(
                  controller: c,
                  theme: _theme,
                  scroll: _planScroll,
                  planHeight: _planHeight(planRoom),
                  edge: _planEdge(planRoom),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => _work(c, box.maxWidth),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );

  // ---- what the agents did ----------------------------------------------------

  /// The agents that used tools in this run or the last.
  List<MapEntry<String, NodeRunState>> _agentsOf(WorkspaceController c) => [
    if (c.running || c.lastRun != null)
      for (final e in c.allRunStates.entries)
        if (e.value.steps.isNotEmpty) e,
  ];

  /// Many agents scroll, so the canvas keeps its room.
  static const _agentLinesMost = 120.0;

  /// About how high the lines of [agents] are together.
  double _agentLinesHeight(List<Object> agents) =>
      math.min(_agentLinesMost, agents.length * 38);

  /// A line for each of the agents that used tools, and the transcript of the
  /// one that was clicked.
  List<Widget> _activity(WorkspaceController c, double height) {
    final agents = _agentsOf(c);
    if (agents.isEmpty) return const [];
    final style = ActivityStyle.canvas(_theme);
    final open = agents.where((e) => e.key == _transcript).firstOrNull;
    final plan = c.building != null || c.lastBuild != null
        ? _planHeight(height - _agentLinesHeight(agents))
        : 0.0;
    final room =
        height -
        DihuangWorkspace.canvasMinHeight -
        _linesHeight -
        _agentLinesHeight(agents) -
        plan;
    return [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: _agentLinesMost),
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (final MapEntry(key: id, value: s) in agents)
                ActivityLine(
                  key: ValueKey('dihuang-activity-$id'),
                  who: agents.length == 1 ? '' : shownName(id),
                  steps: s.steps,
                  live: s.status == NodeRunStatus.running,
                  stopped: s.status == NodeRunStatus.stopped,
                  open: id == open?.key,
                  onTap: () => setState(
                    () => _transcript = id == _transcript ? null : id,
                  ),
                  style: style,
                ),
            ],
          ),
        ),
      ),
      if (open != null)
        Container(
          key: const ValueKey('dihuang-transcript'),
          height: room.clamp(80, 300),
          color: style.background,
          child: ActivityTranscript(
            key: ValueKey('dihuang-transcript-${open.key}'),
            steps: open.value.steps,
            live: open.value.status == NodeRunStatus.running,
            style: style,
            onClose: () => setState(() => _transcript = null),
          ),
        ),
    ];
  }

  // ---- the plan's height ----------------------------------------------------

  /// The lines above the canvas, without the plan, take about this much.
  static const _linesHeight = 120.0;

  double _planMost(double height) =>
      (height - DihuangWorkspace.canvasMinHeight - _linesHeight).clamp(
        _min(_Panel.plan),
        _max(_Panel.plan),
      );

  double _planHeight(double height) =>
      _wanted(_Panel.plan).clamp(_min(_Panel.plan), _planMost(height));

  Widget _planEdge(double height) {
    // The plan's list: how high it is now, and how high all its lines are.
    double shown() => _planScroll.position.viewportDimension;
    double whole() => shown() + _planScroll.position.maxScrollExtent;
    return _edge(
      _Panel.plan,
      key: 'dihuang-plan-edge',
      label: 'Height of the plan',
      vertical: false,
      size: shown,
      most: _planMost(height),
      onEnd: () {
        // A short plan shows whole below the height kept, so dragging past
        // its end must not lower that height for the next, longer plan.
        if (_now >= whole() && _now < _saved(_Panel.plan)) {
          setState(() => _dragged = null);
        } else {
          _keep(_Panel.plan);
        }
      },
    );
  }

  // ---- the panels beside the canvas ------------------------------------------

  Widget _work(WorkspaceController c, double width) {
    const edge = PanelEdge.thickness;
    final nodesShown = c.library, dashboardShown = c.showDashboard;
    var nodes = nodesShown ? _wanted(_Panel.nodes) : 0.0;
    var dashboard = dashboardShown ? _wanted(_Panel.dashboard) : 0.0;
    final room =
        width -
        DihuangWorkspace.canvasMinWidth -
        (nodesShown ? edge : 0) -
        (dashboardShown ? edge : 0);
    // In a small window the panels give way, down to their smallest, and
    // come back when there is room: the kept sizes don't change.
    double shrink(_Panel p, double size, double other) {
      final fits = room - other;
      return size <= fits ? size : fits.clamp(_min(p), size);
    }

    if (dashboardShown) dashboard = shrink(_Panel.dashboard, dashboard, nodes);
    if (nodesShown) nodes = shrink(_Panel.nodes, nodes, dashboard);
    double most(_Panel p, double other) {
      final fits = room - other, max = _max(p);
      return fits < max ? fits : max;
    }

    return Row(
      children: [
        if (nodesShown) ...[
          NodeLibrary(
            // Hidden types stay registered, so older files still open, but
            // are not offered.
            types: c.types.all.where((t) => t.category != 'Demo' && !t.hidden),
            onPick: c.canvas.addNodeInView,
            theme: _theme,
            width: nodes,
          ),
          _edge(
            _Panel.nodes,
            key: 'dihuang-library-edge',
            label: 'Width of the Nodes list',
            size: () => nodes,
            most: most(_Panel.nodes, dashboard),
          ),
        ],
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: NodeCanvas(
                  controller: c.canvas,
                  theme: _theme,
                  autofocus: widget.autofocus,
                  onManageConnections: widget.onManageConnections,
                  onManageServers: widget.onManageServers,
                  onOpenSubgraph: c.openSubgraph,
                  onLeave: c.path.isEmpty ? null : c.leaveSubgraph,
                ),
              ),
              if (c.path.isNotEmpty)
                Positioned(
                  left: 12,
                  top: 12,
                  child: _PathBar(controller: c, theme: _theme),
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
                      theme: _theme,
                    ),
                    // Once shown, the Dashboard has its own Hide, and the
                    // canvas keeps the room for its zoom buttons.
                    if (!c.showDashboard) ...[
                      const SizedBox(width: 8),
                      WorkspaceButton(
                        key: const ValueKey('dihuang-dashboard-toggle'),
                        label: 'Dashboard',
                        onTap: c.toggleDashboard,
                        theme: _theme,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (dashboardShown) ...[
          _edge(
            _Panel.dashboard,
            key: 'dihuang-dashboard-edge',
            label: 'Width of the Dashboard',
            size: () => dashboard,
            most: most(_Panel.dashboard, nodes),
            grows: -1,
          ),
          ValueListenableBuilder<int>(
            valueListenable: c.dashboardTick,
            builder: (context, _, _) => DashboardPanel(
              summary: c.dashboardSummary(),
              onPick: c.point,
              onHide: c.toggleDashboard,
              theme: _theme,
              width: dashboard,
            ),
          ),
        ],
      ],
    );
  }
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
  const _BuildLine({
    required this.controller,
    required this.theme,
    required this.scroll,
    required this.planHeight,
    required this.edge,
  });
  final WorkspaceController controller;
  final CanvasTheme theme;

  /// The plan's scrolling, its most height, and the border that sizes it.
  final ScrollController scroll;
  final double planHeight;
  final Widget edge;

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
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: planHeight),
                  child: ListView(
                    key: const ValueKey('dihuang-build-plan'),
                    controller: scroll,
                    shrinkWrap: true,
                    children: [
                      for (final (i, line) in plan.lines.indexed)
                        _PlanLine(
                          key: ValueKey((plan, i)),
                          name: 'dihuang-build-line-$i',
                          line: line,
                          whole: plan.wholes[i],
                          theme: theme,
                        ),
                    ],
                  ),
                ),
                edge,
              ],
            )
          : null,
    );
  }
}

/// One line of a plan. When it cuts a value short, a click on "Show all" shows
/// all of it in a box of its own, where no part of it looks like a line.
class _PlanLine extends StatefulWidget {
  const _PlanLine({
    super.key,
    required this.name,
    required this.line,
    required this.whole,
    required this.theme,
  });

  /// The key of the line's text.
  final String name;
  final String line;
  final String? whole;
  final CanvasTheme theme;

  @override
  State<_PlanLine> createState() => _PlanLineState();
}

class _PlanLineState extends State<_PlanLine>
    with AutomaticKeepAliveClientMixin {
  bool _open = false;

  // An open one stays open when it is scrolled out of view.
  @override
  bool get wantKeepAlive => _open;

  void _toggle() {
    setState(() => _open = !_open);
    updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final line = widget.line, whole = widget.whole;
    const style = TextStyle(fontFamily: 'monospace', fontSize: 12);
    final text = Text(
      line.startsWith(' ') ? '    ${line.trim()}' : line,
      key: ValueKey(widget.name),
      style: line.startsWith('Remove') || line.startsWith('Unlink')
          ? style.copyWith(color: const Color(0xFFE8A0A0))
          : style,
    );
    if (whole == null) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        text,
        Padding(
          padding: const EdgeInsets.only(left: 28, top: 2, bottom: 4),
          child: WorkspaceButton(
            key: ValueKey('${widget.name}-whole'),
            label: _open ? 'Show less' : 'Show all of it',
            onTap: _toggle,
            theme: widget.theme,
          ),
        ),
        if (_open)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(left: 28, bottom: 6),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: widget.theme.background,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: widget.theme.nodeBorder),
            ),
            child: Text(whole, style: style),
          ),
      ],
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
