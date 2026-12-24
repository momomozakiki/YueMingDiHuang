import 'package:material_ui/material_ui.dart';

/// A text box that saves when it is left or on Enter. A text with a problem
/// is shown with the problem and isn't saved.
class SavingBox extends StatefulWidget {
  const SavingBox({
    super.key,
    required this.boxes,
    required this.name,
    required this.label,
    required this.value,
    required this.problem,
    required this.onSave,
    this.help,
    this.hint,
    this.wrong,
    this.warns = false,
    this.lines = false,
    this.title = false,
  });

  final Set<SavingBoxState> boxes;
  final String name, label, value;
  final String? Function(String text) problem;
  final void Function(String text) onSave;
  final String? help, hint;

  /// What is wrong with [value] itself.
  final String? wrong;

  /// Shows [help] as a warning.
  final bool warns;

  /// Several lines, each kept exactly as it is typed.
  final bool lines;

  /// Shown as a heading that can be typed in, without a frame or a label.
  final bool title;

  @override
  State<SavingBox> createState() => SavingBoxState();
}

class SavingBoxState extends State<SavingBox> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  String? _problem;

  /// True from a save until more is typed.
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    widget.boxes.add(this);
    _focus.addListener(() {
      if (!_focus.hasFocus) save();
    });
  }

  @override
  void didUpdateWidget(SavingBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    // What is being typed stays when the value changes meanwhile, as when an
    // agent renames a chat.
    if (!_saved && _focus.hasFocus && _typed != oldWidget.value) return;
    if (oldWidget.value != widget.value && _typed != widget.value) {
      _text.text = widget.value;
      _problem = null;
    }
  }

  @override
  void dispose() {
    widget.boxes.remove(this);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  String get _typed => widget.lines ? _text.text : _text.text.trim();

  /// Puts the cursor in it, with all of its text picked.
  void edit() {
    _focus.requestFocus();
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
  }

  void save() {
    final t = _text.text;
    if (_typed == widget.value) return;
    if (widget.problem(t) != null) return;
    _saved = true;
    widget.onSave(t);
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: ValueKey('field-${widget.name}'),
    controller: _text,
    focusNode: _focus,
    minLines: 1,
    maxLines: widget.lines ? 6 : 1,
    style: widget.title ? Theme.of(context).textTheme.titleMedium : null,
    decoration: InputDecoration(
      isDense: widget.title,
      labelText: widget.title ? null : widget.label,
      helperText: widget.help,
      helperMaxLines: 2,
      hintText: widget.hint,
      helperStyle: widget.warns
          ? TextStyle(color: Theme.of(context).colorScheme.primary)
          : null,
      errorText: _problem ?? (_typed == widget.value ? widget.wrong : null),
      errorMaxLines: 3,
      border: widget.title ? InputBorder.none : const OutlineInputBorder(),
    ),
    onChanged: (t) {
      _saved = false;
      final p = _typed == widget.value ? null : widget.problem(t);
      if (p != _problem) setState(() => _problem = p);
    },
    onSubmitted: (_) => save(),
  );
}
