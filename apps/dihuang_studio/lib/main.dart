import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'demo.dart';

void main() {
  runApp(const DihuangStudio());
}

/// The studio app. It shows a small demo graph whose nodes you can select,
/// move, collapse, edit, delete, link, copy and group, with the node library
/// on the left; files, the Settings page and the dashboard arrive in later
/// stages.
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

  bool library = true;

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
    home: Scaffold(
      body: Row(
        children: [
          if (library)
            NodeLibrary(
              types: canvas.editor!.types.all,
              onPick: canvas.addNodeInView,
            ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: NodeCanvas(controller: canvas, autofocus: true),
                ),
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: FilledButton.tonal(
                    key: const ValueKey('studio-library-toggle'),
                    onPressed: () => setState(() => library = !library),
                    child: Text(library ? 'Hide nodes' : 'Nodes'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
