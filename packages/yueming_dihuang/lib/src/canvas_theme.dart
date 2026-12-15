import 'package:flutter/widgets.dart';

/// Colours of the canvas. The defaults suit a dark app.
class CanvasTheme {
  const CanvasTheme({
    this.background = const Color(0xFF1B1C1F),
    this.minorLine = const Color(0x22FFFFFF),
    this.majorLine = const Color(0x40FFFFFF),
    this.controlBackground = const Color(0xE62A2C31),
    this.controlText = const Color(0xFFE6E1D6),
  });

  final Color background, minorLine, majorLine;
  final Color controlBackground, controlText;
}
