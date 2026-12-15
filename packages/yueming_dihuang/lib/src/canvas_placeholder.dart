import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';

/// Stands in for the canvas until stage 1b. It shows which graph format the
/// app will read, which proves the two packages are wired together.
class CanvasPlaceholder extends StatelessWidget {
  const CanvasPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const Center(
    child: Text(
      'Canvas comes in stage 1b ($graphFormatName v$graphFormatVersion)',
    ),
  );
}
