import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart' show ConnectionOption, ServerOption, ToolOption;
import 'canvas_theme.dart';

/// Draws one node at canvas size (the canvas scales it). Every part sits
/// where [layout] says, so what you see matches the hit tests in the core.
///
/// Pointer handling for moving and selecting is done by the canvas; only
/// the setting controls here take taps and typing themselves.
class NodeView extends StatelessWidget {
  const NodeView({
    super.key,
    required this.node,
    required this.type,
    required this.layout,
    required this.selected,
    required this.theme,
    required this.onSetting,
    this.connections = const [],
    this.servers = const [],
    this.onOpenPicker,
    this.run,
  });

  final Node node;
  final NodeType? type;
  final NodeLayout layout;
  final bool selected;
  final CanvasTheme theme;

  /// Called when a setting control changes a value.
  final void Function(String key, Object? value) onSetting;

  /// What a connection setting can pick from.
  final List<ConnectionOption> connections;

  /// What an MCP server setting can pick from.
  final List<ServerOption> servers;

  /// The server this node has picked, if it is one of [servers].
  ServerOption? get _server {
    for (final s in type?.settings ?? const <SettingSpec>[]) {
      if (s.kind != SettingKind.server) continue;
      final id = node.settings[s.key];
      return servers.where((o) => o.id == id).firstOrNull;
    }
    return null;
  }

  /// Called when the middle of a connection setting is clicked, to open the
  /// list of connections for setting [key].
  final void Function(String key)? onOpenPicker;

  /// Where this node is in the current or last run; null before any run.
  final NodeRunState? run;

  @override
  Widget build(BuildContext context) {
    final x0 = layout.bounds.left, y0 = layout.bounds.top;
    Rect local(CanvasRect r) =>
        Rect.fromLTRB(r.left - x0, r.top - y0, r.right - x0, r.bottom - y0);
    Offset at(CanvasPoint p) => Offset(p.x - x0, p.y - y0);
    final t = type;
    final title = node.title ?? t?.title ?? node.typeId;
    final r = run;
    final runColor = switch (r?.status) {
      NodeRunStatus.running => theme.running,
      NodeRunStatus.failed => theme.failed,
      _ => null,
    };

    final children = <Widget>[
      // Card.
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.nodeBackground,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected
                  ? theme.selectedBorder
                  : runColor ?? theme.nodeBorder,
              width: selected || runColor != null ? 2 : 1,
            ),
          ),
        ),
      ),
      // Title bar.
      Positioned.fromRect(
        rect: local(layout.title).deflate(1),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t == null ? theme.missingType : theme.nodeTitle,
            borderRadius: node.collapsed
                ? BorderRadius.circular(5)
                : const BorderRadius.vertical(top: Radius.circular(5)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: NodeMetrics.arrowWidth - 1,
                child: Center(
                  child: Text(
                    node.collapsed ? '▸' : '▾',
                    key: ValueKey('arrow-${node.id}'),
                    style: TextStyle(color: theme.mutedText),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.nodeText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (r != null) _runMark(r),
            ],
          ),
        ),
      ),
    ];

    if (!node.collapsed) {
      if (t == null) {
        children.add(
          Positioned(
            left: NodeMetrics.padding,
            top: NodeMetrics.titleHeight + NodeMetrics.padding,
            right: NodeMetrics.padding,
            height: NodeMetrics.socketRow,
            child: Text(
              'Unknown node type ${node.typeId}',
              style: TextStyle(color: theme.missingType, fontSize: 12),
            ),
          ),
        );
      }
      for (final s in t?.inputs ?? const <SocketSpec>[]) {
        final p = at(layout.inputs[s.key]!);
        children.add(
          Positioned(
            left: 12,
            top: p.dy - NodeMetrics.socketRow / 2,
            width: layout.width / 2 - 14,
            height: NodeMetrics.socketRow,
            child: _label(s.label, TextAlign.left),
          ),
        );
      }
      for (final s in t?.outputs ?? const <SocketSpec>[]) {
        final p = at(layout.outputs[s.key]!);
        children.add(
          Positioned(
            right: 12,
            top: p.dy - NodeMetrics.socketRow / 2,
            width: layout.width / 2 - 14,
            height: NodeMetrics.socketRow,
            child: _label(s.label, TextAlign.right),
          ),
        );
      }
      for (final row in layout.settings) {
        final spec = t!.setting(row.key)!;
        children.add(
          Positioned.fromRect(
            rect: local(row.rect),
            child: SettingControl(
              key: ValueKey('setting-${node.id}-${row.key}'),
              spec: spec,
              value: node.settings[row.key] ?? spec.defaultValue,
              theme: theme,
              onChanged: (v) => onSetting(row.key, v),
              connections: spec.kind == SettingKind.server
                  ? servers
                  : connections,
              server: spec.kind == SettingKind.tools ? _server : null,
              onOpen: onOpenPicker == null
                  ? null
                  : () => onOpenPicker!(row.key),
            ),
          ),
        );
      }
      final result = layout.result;
      if (result != null) {
        children.add(
          Positioned.fromRect(
            rect: local(result),
            child: ResultView(
              key: ValueKey('result-${node.id}'),
              nodeId: node.id,
              state: r,
              theme: theme,
            ),
          ),
        );
      }
    }

    // A note under a node without a result area: why it failed, or what it
    // is doing now (asking, trying again). It sits outside the node's box.
    if (r != null &&
        layout.result == null &&
        r.message.isNotEmpty &&
        r.status != NodeRunStatus.done) {
      children.add(
        Positioned(
          left: 0,
          top: layout.height + 4,
          width: layout.width,
          child: Container(
            key: ValueKey('run-note-${node.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: theme.controlBackground,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: runColor ?? theme.nodeBorder),
            ),
            child: Text(
              r.message,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: r.status == NodeRunStatus.failed
                    ? theme.failed
                    : theme.mutedText,
              ),
            ),
          ),
        ),
      );
    }

    // Socket dots go last so they sit over the card's edge.
    void dot(CanvasPoint c, String type, String key) => children.add(
      Positioned(
        left: at(c).dx - NodeMetrics.socketRadius,
        top: at(c).dy - NodeMetrics.socketRadius,
        width: NodeMetrics.socketRadius * 2,
        height: NodeMetrics.socketRadius * 2,
        child: DecoratedBox(
          key: ValueKey(key),
          decoration: BoxDecoration(
            color: theme.socketColor(type),
            shape: BoxShape.circle,
            border: Border.all(color: theme.background),
          ),
        ),
      ),
    );
    for (final s in t?.inputs ?? const <SocketSpec>[]) {
      dot(layout.inputs[s.key]!, s.type, 'in-${node.id}-${s.key}');
    }
    for (final s in t?.outputs ?? const <SocketSpec>[]) {
      dot(layout.outputs[s.key]!, s.type, 'out-${node.id}-${s.key}');
    }

    return DefaultTextStyle(
      style: TextStyle(color: theme.nodeText, fontSize: 13),
      child: SizedBox(
        width: layout.width,
        height: layout.height,
        child: Stack(clipBehavior: Clip.none, children: children),
      ),
    );
  }

  Widget _runMark(NodeRunState r) {
    final (text, color) = switch (r.status) {
      NodeRunStatus.waiting => ('…', theme.mutedText),
      NodeRunStatus.running => ('●', theme.running),
      NodeRunStatus.done => ('✓', theme.done),
      NodeRunStatus.failed => ('!', theme.failed),
      NodeRunStatus.skipped => ('–', theme.mutedText),
      NodeRunStatus.stopped => ('■', theme.mutedText),
    };
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Text(
        text,
        key: ValueKey('run-${node.id}-${r.status.name}'),
        style: TextStyle(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _label(String text, TextAlign align) => Align(
    alignment: align == TextAlign.left
        ? Alignment.centerLeft
        : Alignment.centerRight,
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: align,
      style: TextStyle(color: theme.mutedText, fontSize: 12),
    ),
  );
}

/// The control for one node setting: text fields for text, arrows for
/// numbers and choices, a switch-like tap for toggles.
class SettingControl extends StatelessWidget {
  const SettingControl({
    super.key,
    required this.spec,
    required this.value,
    required this.theme,
    required this.onChanged,
    this.connections = const [],
    this.server,
    this.onOpen,
  });

  final SettingSpec spec;
  final Object? value;
  final CanvasTheme theme;
  final void Function(Object? value) onChanged;

  /// Tools settings: the server whose tools are listed.
  final ServerOption? server;

  /// Connection and server settings: what the arrows step through.
  final List<ConnectionOption> connections;

  /// Connection settings: opens the full list.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    final box = BoxDecoration(
      color: theme.fieldBackground,
      borderRadius: BorderRadius.circular(4),
    );
    Widget label() => Padding(
      padding: const EdgeInsets.only(left: 6, right: 4),
      child: Text(
        spec.label,
        style: TextStyle(color: theme.mutedText, fontSize: 12),
      ),
    );

    switch (spec.kind) {
      case SettingKind.toggle:
        final on = value == true;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(!on),
          child: DecoratedBox(
            decoration: box,
            child: Row(
              children: [
                label(),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    on ? 'on' : 'off',
                    style: TextStyle(
                      color: on ? theme.selectedBorder : theme.mutedText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      case SettingKind.number:
        // A file can hold the wrong kind of value (it opens with the problem
        // listed); show the default then, and the arrows set a good value.
        final fallback = spec.defaultValue;
        final num n = value is num ? value : (fallback is num ? fallback : 0);
        final step =
            (n is int && (spec.min is! double) && (spec.max is! double))
            ? 1
            : 0.1;
        num clamp(num v) {
          var r = v;
          if (spec.min != null && r < spec.min!) r = spec.min!;
          if (spec.max != null && r > spec.max!) r = spec.max!;
          return r;
        }

        return _arrows(
          box,
          label(),
          'number-${spec.key}',
          onLeft: () => onChanged(clamp(n - step)),
          onRight: () => onChanged(clamp(n + step)),
          middle: _TextField(
            text: _formatNumber(n),
            theme: theme,
            align: TextAlign.center,
            onSubmit: (s) {
              final v = num.tryParse(s.trim());
              if (v != null) onChanged(clamp(n is int ? v.round() : v));
            },
          ),
        );
      case SettingKind.choice:
        final choices = spec.choices;
        final i = choices.indexOf(value is String ? value : '');
        void go(int d) {
          if (choices.isEmpty) return;
          onChanged(choices[(i + d) % choices.length]);
        }

        return _arrows(
          box,
          label(),
          'choice-${spec.key}',
          onLeft: () => go(-1),
          onRight: () => go(1),
          middle: Center(
            child: Text(
              value is String ? value : '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case SettingKind.text:
      case SettingKind.multiline:
        return DecoratedBox(
          decoration: box,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: _TextField(
              text: value is String ? value : '',
              theme: theme,
              hint: spec.label,
              multiline: spec.kind == SettingKind.multiline,
              onSubmit: onChanged,
            ),
          ),
        );
      case SettingKind.tools:
        return DecoratedBox(
          decoration: box,
          child: _ToolTicks(
            server: server,
            ticked: pickedTools(value),
            one: spec.max == 1,
            theme: theme,
            onChanged: onChanged,
          ),
        );
      case SettingKind.connection:
      case SettingKind.server:
        final id = value is String ? value : null;
        final ids = [for (final c in connections) c.id];
        final i = id == null ? -1 : ids.indexOf(id);
        final missing = id != null && id.isNotEmpty && i < 0;
        final shown = id == null || id.isEmpty
            ? 'none'
            : missing
            ? 'missing: $id'
            : connections[i].label;
        void go(int d) {
          if (ids.isEmpty) return;
          onChanged(
            ids[i < 0 ? (d > 0 ? 0 : ids.length - 1) : (i + d) % ids.length],
          );
        }

        return _arrows(
          box,
          label(),
          'connection-${spec.key}',
          onLeft: () => go(-1),
          onRight: () => go(1),
          middleWidth: null,
          middle: GestureDetector(
            key: ValueKey('connection-${spec.key}-open'),
            behavior: HitTestBehavior.opaque,
            onTap: onOpen,
            child: Center(
              child: Text(
                shown,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: missing
                      ? theme.missingType
                      : id == null || id.isEmpty
                      ? theme.mutedText
                      : theme.nodeText,
                ),
              ),
            ),
          ),
        );
    }
  }

  Widget _arrows(
    BoxDecoration box,
    Widget label,
    String key, {
    required VoidCallback onLeft,
    required VoidCallback onRight,
    required Widget middle,
    double? middleWidth = 70,
  }) {
    Widget arrow(String text, String k, VoidCallback onTap) => GestureDetector(
      key: ValueKey(k),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 20,
        child: Center(
          child: Text(text, style: TextStyle(color: theme.mutedText)),
        ),
      ),
    );
    return DecoratedBox(
      decoration: box,
      child: Row(
        children: [
          label,
          if (middleWidth != null) const Spacer(),
          arrow('‹', '$key-less', onLeft),
          if (middleWidth == null)
            Expanded(child: middle)
          else
            SizedBox(width: middleWidth, child: middle),
          arrow('›', '$key-more', onRight),
        ],
      ),
    );
  }

  static String _formatNumber(num n) {
    if (n is int) return '$n';
    return n == n.roundToDouble() ? n.toStringAsFixed(1) : '$n';
  }
}

/// The tools of an MCP server, to tick. What was ticked and has changed, or
/// is gone, says so: it isn't used until it is ticked again.
class _ToolTicks extends StatelessWidget {
  const _ToolTicks({
    required this.server,
    required this.ticked,
    required this.one,
    required this.theme,
    required this.onChanged,
  });

  final ServerOption? server;
  final Map<String, String> ticked;

  /// Only one can be ticked: ticking another moves the tick.
  final bool one;
  final CanvasTheme theme;
  final void Function(Object? value) onChanged;

  @override
  Widget build(BuildContext context) {
    final s = server;
    if (s == null || (s.tools.isEmpty && ticked.isEmpty)) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: Text(
          s == null
              ? 'Pick a server to see its tools.'
              : 'No tools known yet. Press Test on the Connections page.',
          style: TextStyle(color: theme.mutedText, fontSize: 12),
        ),
      );
    }
    final names = {for (final t in s.tools) t.name};
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 2),
      children: [
        for (final t in s.tools) _row(t.name, t),
        for (final name in ticked.keys)
          if (!names.contains(name)) _row(name, null),
      ],
    );
  }

  Widget _row(String name, ToolOption? t) {
    final had = ticked[name];
    final changed = had != null && t != null && had != t.digest;
    final (note, bad) = switch (t) {
      null => ('gone from the server; click to untick', true),
      _ when changed && t.allowed => (
        'changed; read it, then click to tick it again: ${t.about}',
        true,
      ),
      ToolOption(allowed: false) => (
        had == null
            ? 'not marked as only reading; this server is read only'
            : 'this server is read only; click to untick',
        had != null,
      ),
      _ => (
        [
          if (!t.reads) 'asks you each time',
          if (t.about.isNotEmpty) t.about,
        ].join(' · '),
        false,
      ),
    };
    final color = bad
        ? theme.failed
        : had != null
        ? theme.selectedBorder
        : theme.mutedText;
    final can = had != null || (t?.allowed ?? false);
    void tap() {
      final next = {...ticked}..remove(name);
      if (t != null && t.allowed && (had == null || changed)) {
        if (one) next.clear();
        next[name] = t.digest;
      }
      onChanged(next);
    }

    return MouseRegion(
      cursor: can ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        key: ValueKey('tool-$name'),
        behavior: HitTestBehavior.opaque,
        onTap: can ? tap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 18,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    key: had == null ? null : ValueKey('ticked-$name'),
                    width: 12,
                    height: 12,
                    margin: const EdgeInsets.only(top: 2),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      border: Border.all(color: color),
                      color: had != null && !bad ? color : null,
                    ),
                    child: had == null
                        ? null
                        : Text(
                            bad ? '!' : '✓',
                            style: TextStyle(
                              fontSize: 9,
                              height: 1,
                              fontWeight: FontWeight.w700,
                              color: bad ? color : theme.fieldBackground,
                            ),
                          ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: can ? theme.nodeText : theme.mutedText,
                      ),
                    ),
                    if (note.isNotEmpty)
                      Text(
                        note,
                        maxLines: changed ? 6 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: bad ? theme.failed : theme.mutedText,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows its text; a tap turns it into a text field. The text is sent when
/// you press Enter (one line) or leave the field, so one edit is one undo
/// step. Only the field being edited is a real text field, which keeps a
/// canvas of many nodes light.
class _TextField extends StatefulWidget {
  const _TextField({
    required this.text,
    required this.theme,
    required this.onSubmit,
    this.hint,
    this.multiline = false,
    this.align = TextAlign.left,
  });

  final String text;
  final CanvasTheme theme;
  final void Function(String text) onSubmit;
  final String? hint;
  final bool multiline;
  final TextAlign align;

  @override
  State<_TextField> createState() => _TextFieldState();
}

class _TextFieldState extends State<_TextField> {
  TextEditingController? controller;
  FocusNode? focus;

  bool get editing => controller != null;

  void _edit() {
    if (editing) return;
    final f = FocusNode();
    f.addListener(() {
      if (!f.hasFocus) _finish();
    });
    setState(() {
      controller = TextEditingController(text: widget.text)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.text.length,
        );
      focus = f;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => f.requestFocus());
  }

  void _finish() {
    final c = controller;
    if (c == null) return;
    final text = c.text;
    final f = focus;
    setState(() {
      controller = null;
      focus = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      c.dispose();
      f?.dispose();
    });
    if (text != widget.text) widget.onSubmit(text);
  }

  @override
  void dispose() {
    controller?.dispose();
    focus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: widget.theme.nodeText, fontSize: 13);
    final c = controller;
    if (c == null) {
      final empty = widget.text.isEmpty;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _edit,
        child: Align(
          alignment: widget.align == TextAlign.center
              ? Alignment.center
              : (widget.multiline ? Alignment.topLeft : Alignment.centerLeft),
          child: Text(
            empty ? (widget.hint ?? '') : widget.text,
            textAlign: widget.align,
            maxLines: widget.multiline ? 4 : 1,
            overflow: TextOverflow.ellipsis,
            style: empty
                ? style.copyWith(color: widget.theme.mutedText)
                : style,
          ),
        ),
      );
    }
    return Align(
      alignment: widget.multiline ? Alignment.topLeft : Alignment.centerLeft,
      child: EditableText(
        controller: c,
        focusNode: focus!,
        style: style,
        cursorColor: widget.theme.selectedBorder,
        backgroundCursorColor: widget.theme.mutedText,
        selectionColor: widget.theme.boxFill,
        textAlign: widget.align,
        maxLines: widget.multiline ? null : 1,
        keyboardType: widget.multiline
            ? TextInputType.multiline
            : TextInputType.text,
        onSubmitted: (_) => focus?.unfocus(),
      ),
    );
  }
}

/// The text a result node shows: the thinking (dimmer) and the reply,
/// scrolled to the end while it streams in, with a Copy button.
class ResultView extends StatefulWidget {
  const ResultView({
    super.key,
    required this.nodeId,
    required this.state,
    required this.theme,
  });

  final String nodeId;
  final NodeRunState? state;
  final CanvasTheme theme;

  @override
  State<ResultView> createState() => _ResultViewState();
}

class _ResultViewState extends State<ResultView> {
  final _scroll = ScrollController();
  var _copied = false;

  @override
  void didUpdateWidget(ResultView old) {
    super.didUpdateWidget(old);
    final grew =
        (widget.state?.text.length ?? 0) > (old.state?.text.length ?? 0) ||
        (widget.state?.thinking.length ?? 0) >
            (old.state?.thinking.length ?? 0);
    // Follow the end while text streams in, unless scrolled up to read.
    if (grew && _scroll.hasClients) {
      final p = _scroll.position;
      if (p.pixels >= p.maxScrollExtent - 24) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    }
    if (widget.state?.text != old.state?.text) _copied = false;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final s = widget.state;
    final id = widget.nodeId;
    final spans = <InlineSpan>[];
    if (s == null) {
      spans.add(
        TextSpan(
          text: 'Run the graph to see the reply here.',
          style: TextStyle(color: t.mutedText),
        ),
      );
    } else {
      if (s.thinking.isNotEmpty) {
        spans.add(
          TextSpan(
            text: '${s.thinking.trim()}\n\n',
            style: TextStyle(
              color: t.mutedText,
              fontStyle: FontStyle.italic,
              fontSize: 11,
            ),
          ),
        );
      }
      spans.add(TextSpan(text: s.text.trimLeft()));
      if (s.message.isNotEmpty) {
        spans.add(
          TextSpan(
            text: '${s.text.isEmpty ? '' : '\n\n'}${s.message}',
            style: TextStyle(
              color: s.status == NodeRunStatus.failed ? t.failed : t.mutedText,
              fontSize: 12,
            ),
          ),
        );
      }
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.fieldBackground,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 18),
              child: Text.rich(
                TextSpan(children: spans),
                key: ValueKey('result-text-$id'),
                style: TextStyle(color: t.nodeText, fontSize: 12),
              ),
            ),
          ),
          if (s != null && s.text.isNotEmpty)
            Positioned(
              right: 4,
              bottom: 2,
              child: GestureDetector(
                key: ValueKey('copy-$id'),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: s.text));
                  if (mounted) setState(() => _copied = true);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  color: t.controlBackground,
                  child: Text(
                    _copied ? 'Copied' : 'Copy',
                    style: TextStyle(color: t.controlText, fontSize: 11),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
