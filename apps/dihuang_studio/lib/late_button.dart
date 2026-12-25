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
    this.plain = false,
  }) : buttonKey = key,
       super(key: null);

  final ValueKey<String> buttonKey;

  /// Null keeps it off.
  final VoidCallback? onPressed;
  final Widget child;

  /// Drawn as a button that isn't the main one, such as one that drops work.
  final bool plain;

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
    // when that one is gone. The same for a screen that is put away, as the
    // chats are while the canvas is on show.
    final inFront =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (inFront) {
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
  Widget build(BuildContext context) {
    final onPressed = _ready ? widget.onPressed : null;
    return widget.plain
        ? TextButton(
            key: widget.buttonKey,
            onPressed: onPressed,
            child: widget.child,
          )
        : FilledButton(
            key: widget.buttonKey,
            onPressed: onPressed,
            child: widget.child,
          );
  }
}
