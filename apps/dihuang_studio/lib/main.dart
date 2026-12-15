import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

void main() {
  runApp(const DihuangStudio());
}

/// The studio app. Stage 0 shows the canvas placeholder; the canvas, the
/// Settings page and the dashboard arrive in later stages.
class DihuangStudio extends StatelessWidget {
  const DihuangStudio({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'YueMingDiHuang Studio',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xFF8A6D1F),
      brightness: Brightness.dark,
    ),
    home: const Scaffold(body: CanvasPlaceholder()),
  );
}
