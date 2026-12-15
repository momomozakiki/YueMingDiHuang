import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'demo.dart';

void main() {
  runApp(const DihuangStudio());
}

/// The studio app. It shows a small demo graph whose nodes you can select,
/// move, collapse, edit, delete and link; the full add-node menu, files,
/// the Settings page and the dashboard arrive in later stages.
class DihuangStudio extends StatefulWidget {
  const DihuangStudio({super.key});

  @override
  State<DihuangStudio> createState() => _DihuangStudioState();
}

class _DihuangStudioState extends State<DihuangStudio> {
  final settings = SettingsStore(coreSettings);
  late final canvas = CanvasController(
    prefs: CanvasPrefs.fromStore(settings),
    editor: demoEditor(),
  );

  @override
  void dispose() {
    canvas.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'YueMingDiHuang Studio',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xFF8A6D1F),
      brightness: Brightness.dark,
    ),
    home: Scaffold(body: NodeCanvas(controller: canvas, autofocus: true)),
  );
}
