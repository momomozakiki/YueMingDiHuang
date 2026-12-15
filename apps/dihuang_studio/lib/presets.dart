import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';

/// The connection presets bundled with the app, in the order the
/// Connections page offers them. Keep in step with `pubspec.yaml`.
const connectionPresetFiles = [
  'presets/connections/deepseek.json',
  'presets/connections/ollama.json',
  'presets/connections/sglang.json',
];

/// The presets as connections. A preset that can't be read is left out and
/// its problems returned, so a broken file never stops the app.
Future<(List<Connection>, List<GraphProblem>)> loadConnectionPresets(
  AssetBundle bundle,
) async {
  final presets = <Connection>[];
  final problems = <GraphProblem>[];
  for (final file in connectionPresetFiles) {
    try {
      final (c, found) = Connection.fromJson(
        jsonDecode(await bundle.loadString(file)),
      );
      problems.addAll(found);
      if (c != null) presets.add(c);
    } on Object {
      problems.add(
        GraphProblem(
          'bad_preset',
          'A connection preset could not be read.',
          ids: [file],
        ),
      );
    }
  }
  return (presets, problems);
}
