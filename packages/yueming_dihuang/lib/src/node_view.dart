import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

import 'canvas_controller.dart' show ConnectionOption;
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
    this.onOpenPicker,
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

  /// Called when the middle of a connection setting is clicked, to open the
  /// list of connections for setting [key].
  final void Function(String key)? onOpenPicker;

  @override
  Widget build(BuildContext context) {
    final x0 = layout.bounds.left, y0 = layout.bounds.top;
    Rect local(CanvasRect r) =>
        Rect.fromLTRB(r.left - x0, r.top - y0, r.right - x0, r.bottom - y0);
    Offset at(CanvasPoint p) => Offset(p.x - x0, p.y - y0);
    final t = type;
    final title = node.title ?? t?.title ?? node.typeId;

    final children = <Widget>[
      // Card.
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.nodeBackground,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected ? theme.selectedBorder : theme.nodeBorder,
              width: selected ? 2 : 1,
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
              connections: connections,
              onOpen: onOpenPicker == null
                  ? null
                  : () => onOpenPicker!(row.key),
            ),
          ),
        );
      }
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
    this.onOpen,
  });

  final SettingSpec spec;
  final Object? value;
  final CanvasTheme theme;
  final void Function(Object? value) onChanged;

  /// Connection settings: what the arrows step through.
  final List<ConnectionOption> connections;

  /// Connection settings: opens the full list.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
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
        final n = (value as num?) ?? 0;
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
        final i = choices.indexOf(value as String? ?? '');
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
              value as String? ?? '',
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
              text: value as String? ?? '',
              theme: theme,
              hint: spec.label,
              multiline: spec.kind == SettingKind.multiline,
              onSubmit: onChanged,
            ),
          ),
        );
      case SettingKind.connection:
        final id = value as String?;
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
