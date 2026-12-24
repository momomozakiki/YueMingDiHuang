import 'package:flutter/widgets.dart';

/// Colours of the canvas. The defaults suit a dark app.
class CanvasTheme {
  const CanvasTheme({
    this.background = const Color(0xFF1B1C1F),
    this.minorLine = const Color(0x22FFFFFF),
    this.majorLine = const Color(0x40FFFFFF),
    this.controlBackground = const Color(0xE62A2C31),
    this.controlText = const Color(0xFFE6E1D6),
    this.nodeBackground = const Color(0xF0303238),
    this.nodeTitle = const Color(0xFF3D4048),
    this.nodeBorder = const Color(0xFF4A4D55),
    this.selectedBorder = const Color(0xFFD9B44A),
    this.nodeText = const Color(0xFFE6E1D6),
    this.mutedText = const Color(0xFF9A968C),
    this.fieldBackground = const Color(0xFF24262B),
    this.missingType = const Color(0xFFC0504D),
    this.boxFill = const Color(0x22D9B44A),
    this.boxBorder = const Color(0xAAD9B44A),
    this.groupFill = const Color(0x1A8FA6C8),
    this.groupTitle = const Color(0x338FA6C8),
    this.groupBorder = const Color(0x558FA6C8),
    this.running = const Color(0xFF6FA8DC),
    this.done = const Color(0xFF7FBF7F),
    this.failed = const Color(0xFFE06C66),
    this.socketColors = const {
      'text': Color(0xFF7FBF7F),
      'number': Color(0xFF6FA8DC),
      'bool': Color(0xFFE69F5C),
      'connection': Color(0xFFD9B44A),
      'tools': Color(0xFFB79AE0),
      'any': Color(0xFFB0B0B0),
    },
  });

  final Color background, minorLine, majorLine;
  final Color controlBackground, controlText;
  final Color nodeBackground, nodeTitle, nodeBorder, selectedBorder;
  final Color nodeText, mutedText, fieldBackground, missingType;
  final Color boxFill, boxBorder;
  final Color groupFill, groupTitle, groupBorder;

  /// Run states: a running node's border, a done mark, a failure.
  final Color running, done, failed;

  /// Socket colours by socket type. Other types get a colour made from
  /// their name, so a type always has the same colour.
  final Map<String, Color> socketColors;

  Color socketColor(String type) =>
      socketColors[type] ??
      HSLColor.fromAHSL(
        1,
        (type.codeUnits.fold(7, (h, c) => (h * 31 + c) % 360)).toDouble(),
        .45,
        .62,
      ).toColor();
}
