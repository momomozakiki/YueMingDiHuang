import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// The button that says yes to a question. It is off until the question has
/// been in front for a second, so that the second half of a double-click, or a
/// key held down, can't answer a question nobody has read.
class LateButton extends StatefulWidget {
  /// The [key] goes to the button itself.
  const LateButton({
    required ValueKey<String> key,
    required this.onPressed,
    required this.child,
  }) : buttonKey = key,
       super(key: null);

  final ValueKey<String> buttonKey;
  final VoidCallback onPressed;
  final Widget child;

  static const wait = Duration(seconds: 1);

  @override
  State<LateButton> createState() => _LateButtonState();
}

class _LateButtonState extends State<LateButton> {
  Timer? _timer;
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Under another question it can't be read, so its second starts again
    // when that one is gone.
    if (ModalRoute.isCurrentOf(context) ?? true) {
      if (!_ready) {
        _timer ??= Timer(LateButton.wait, () => setState(() => _ready = true));
      }
    } else {
      _timer?.cancel();
      _timer = null;
      _ready = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FilledButton(
    key: widget.buttonKey,
    onPressed: _ready ? widget.onPressed : null,
    child: widget.child,
  );
}
