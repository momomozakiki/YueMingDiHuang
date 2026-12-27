// What the line, the rows and the transcript share. Only the style is for
// those outside this package.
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
class Press extends StatelessWidget {
  const Press({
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

/// The sign of a step and its colour, so it also reads without colour.
(String, Color) markOf(StepStatus status, ActivityStyle s) => switch (status) {
  StepStatus.asking => ('?', s.accent),
  StepStatus.running => ('●', s.working),
  StepStatus.done => ('✓', s.done),
  StepStatus.failed || StepStatus.unknown => ('!', s.problem),
  StepStatus.notRun => ('–', s.muted),
};

class Sign extends StatelessWidget {
  const Sign(this.mark, {super.key});
  final (String, Color) mark;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 18,
    child: Text(
      mark.$1,
      style: TextStyle(color: mark.$2, fontWeight: FontWeight.w700),
    ),
  );
}

TextStyle mutedOf(ActivityStyle s) => TextStyle(color: s.muted, fontSize: 12.5);

/// A word to press.
class Word extends StatelessWidget {
  const Word({
    super.key,
    required this.text,
    required this.style,
    required this.onTap,
  });
  final String text;
  final ActivityStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Press(
    label: text,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Text(text, style: TextStyle(color: style.accent, fontSize: 13)),
    ),
  );
}

/// What [s] sent, on one line. A step never changes, so it is worked out once:
/// it can be long, and a row is drawn often.
String briefOf(ToolStep s) => _briefs[s] ??= stepBrief(s);
final _briefs = Expando<String>();

/// What a step sent and what came back. With [whole] and [onWhole], a long
/// text is cut in the middle until the rest is asked for.
class StepDetails extends StatelessWidget {
  const StepDetails(
    this.step, {
    required this.style,
    required this.copied,
    required this.onCopied,
    required this.copyKey,
    required this.keys,
    required this.at,
    this.server = '',
    this.whole,
    this.onWhole,
    super.key,
  });
  final ToolStep step;
  final ActivityStyle style;
  final bool copied;
  final VoidCallback onCopied;
  final Key copyKey;

  /// What the keys of its buttons start with, and the place of the step.
  final String keys, at;

  /// The server's name, where the row doesn't say it.
  final String server;
  final bool Function(String part)? whole;
  final void Function(String part, bool open)? onWhole;

  @override
  Widget build(BuildContext context) {
    final s = step;
    final muted = mutedOf(style);
    final where = [
      if (server.isNotEmpty) shownName(server),
      stepWhere(s),
    ].where((t) => t.isNotEmpty).join(', ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 0, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (where.isNotEmpty) Text(where, style: muted),
          if (!s.contentsKept)
            Text(
              'What was sent and came back wasn\'t kept, as set in Settings.',
              style: muted,
            )
          else ...[
            _block('Sent', 'sent', s.sent),
            if (s.returned.isNotEmpty)
              _block(
                // A tool's own words may not pass for the app's.
                s.status == StepStatus.done
                    ? 'Response'
                    : s.code == 'tool_failed'
                    ? 'What the tool said'
                    : 'What happened',
                'returned',
                s.returned,
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Word(
                key: copyKey,
                text: copied ? 'Copied' : 'Copy',
                style: style,
                onTap: () async {
                  await Clipboard.setData(
                    // As it is shown, so nothing unseen goes along.
                    ClipboardData(
                      text: showUnseen('${s.sent}\n\n${s.returned}'.trim()),
                    ),
                  );
                  onCopied();
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _block(String title, String part, String text) => _TextBlock(
    key: ValueKey(part),
    title: title,
    text: text,
    style: style,
    keyOf: (what) => ValueKey('$keys-$what-$at-$part'),
    folds: onWhole != null,
    whole: whole?.call(part) ?? false,
    onWhole: (open) => onWhole?.call(part, open),
  );
}

/// One text of a step. A tool can give back a megabyte on one line, which would
/// freeze the window, so only a bounded part of it is ever laid out: folded,
/// its start and end, and else one piece at a time. What is written out for the
/// unseen in it is kept until the text changes.
class _TextBlock extends StatefulWidget {
  const _TextBlock({
    super.key,
    required this.title,
    required this.text,
    required this.style,
    required this.keyOf,
    required this.folds,
    required this.whole,
    required this.onWhole,
  });
  final String title, text;
  final ActivityStyle style;
  final Key Function(String what) keyOf;

  /// Whether it can be folded, and whether the rest was asked for.
  final bool folds, whole;
  final void Function(bool open) onWhole;

  @override
  State<_TextBlock> createState() => _TextBlockState();
}

class _TextBlockState extends State<_TextBlock> {
  static const _first = 6, _last = 4, _head = 600, _tail = 400, _piece = 4000;
  static const _mono = TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: ['monospace'],
    fontSize: 12.5,
  );

  /// The start and the end that show while folded, and how many lines are
  /// between them, or 0 when parts of lines are left out too; an empty end
  /// when nothing is cut.
  (String, String, int)? _folded;

  /// Where each piece starts, and the one that is written out.
  List<int>? _starts;
  int _page = 0;
  (int, String)? _written;

  @override
  void didUpdateWidget(_TextBlock old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    _folded = _starts = _written = null;
    _page = 0;
  }

  /// [i], or the place before it when [i] is inside a character or a line
  /// break.
  static int _between(String text, int i) {
    if (i <= 0 || i >= text.length) return i;
    final before = text.codeUnitAt(i - 1), after = text.codeUnitAt(i);
    return (before & 0xfc00) == 0xd800 && (after & 0xfc00) == 0xdc00 ||
            before == 13 && after == 10
        ? i - 1
        : i;
  }

  static String _start(String t, int most) =>
      t.length <= most ? t : t.substring(0, _between(t, most));
  static String _end(String t, int most) =>
      t.length <= most ? t : t.substring(_between(t, t.length - most));

  /// Without the empty lines at its end where it folds, as they would count
  /// as lines to show.
  String get _text => widget.folds ? widget.text.trimRight() : widget.text;

  (String, String, int) _fold() {
    final text = _text;
    final lines = text.split(RegExp(r'\r?\n'));
    final hidden = lines.length - _first - _last;
    // Cut before anything is written out, which makes a text longer.
    if (hidden > 0) {
      final first = lines.take(_first).join('\n');
      final last = lines.skip(lines.length - _last).join('\n');
      return (
        showUnseen(_start(first, _head)),
        showUnseen(_end(last, _tail)),
        // A number of lines would say too little when parts of lines are out.
        first.length > _head || last.length > _tail ? 0 : hidden,
      );
    }
    if (text.length > _head + _tail) {
      return (
        showUnseen(_start(text, _head)),
        showUnseen(_end(text, _tail)),
        0,
      );
    }
    return (showUnseen(text), '', 0);
  }

  List<int> _pieces() {
    final text = _text;
    final starts = [0];
    while (text.length - starts.last > _piece) {
      starts.add(_between(text, starts.last + _piece));
    }
    return starts;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.style;
    final folded = widget.folds ? _folded ??= _fold() : null;
    final long = folded != null && folded.$2.isNotEmpty;
    final hidden = folded?.$3 ?? 0;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.title,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: s.field,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: long && !widget.whole
                  ? [
                      Text(folded.$1, style: _mono),
                      _more(
                        hidden > 0
                            ? 'Show $hidden more '
                                  '${hidden == 1 ? 'line' : 'lines'}'
                            : 'Show the rest',
                        true,
                      ),
                      Text(folded.$2, style: _mono),
                    ]
                  : [
                      ..._paged(),
                      if (long)
                        _more(
                          hidden > 0 ? 'Show fewer lines' : 'Show less',
                          false,
                        ),
                    ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _paged() {
    final starts = _starts ??= _pieces();
    final n = starts.length, page = _page;
    if (_written?.$1 != page) {
      final end = page + 1 < n ? starts[page + 1] : _text.length;
      _written = (page, showUnseen(_text.substring(starts[page], end)));
    }
    return [
      Text(_written!.$2, style: _mono),
      if (n > 1)
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (page > 0) _turn('before', 'Show the part before', -1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'Part ${page + 1} of $n',
                style: mutedOf(widget.style),
              ),
            ),
            if (page + 1 < n) _turn('next', 'Show the next part', 1),
          ],
        ),
    ];
  }

  Widget _turn(String what, String text, int by) => Word(
    key: widget.keyOf(what),
    text: text,
    style: widget.style,
    onTap: () => setState(() => _page += by),
  );

  Widget _more(String text, bool open) => Align(
    alignment: Alignment.centerLeft,
    child: Word(
      key: widget.keyOf('more'),
      text: text,
      style: widget.style,
      onTap: () => widget.onWhole(open),
    ),
  );
}
