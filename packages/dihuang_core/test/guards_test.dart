// Repository guards (plan: "Repository layout"). They read the source files of
// every package and app, so a rule broken anywhere in the repo fails here.
import 'dart:io';

import 'package:test/test.dart';

/// The repository root: the first folder above the working directory that
/// holds both `packages/` and `LICENSE`.
Directory _repoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (Directory('${dir.path}/packages').existsSync() &&
        File('${dir.path}/LICENSE').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'repository root not found above ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

/// Every `.dart` file under [folder], skipping generated and build output.
List<File> _dartFiles(Directory folder) {
  if (!folder.existsSync()) return const [];
  return folder
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where(
        (f) => !f.path.contains(
          '${Platform.pathSeparator}.dart_tool${Platform.pathSeparator}',
        ),
      )
      .where(
        (f) => !f.path.contains(
          '${Platform.pathSeparator}build${Platform.pathSeparator}',
        ),
      )
      .toList();
}

/// The `lib`, `test` and `bin` folders of every package and app, by owner name.
Map<String, List<Directory>> _sourceFolders(Directory root) {
  final owners = <String, List<Directory>>{};
  for (final group in ['packages', 'apps']) {
    final dir = Directory('${root.path}/$group');
    if (!dir.existsSync()) continue;
    for (final owner in dir.listSync().whereType<Directory>()) {
      final name = owner.uri.pathSegments.where((s) => s.isNotEmpty).last;
      owners[name] = [
        for (final sub in ['lib', 'test', 'bin'])
          Directory('${owner.path}/$sub'),
      ];
    }
  }
  return owners;
}

/// "path:line: text" for each line of [files] that matches [pattern].
List<String> _hits(Iterable<File> files, RegExp pattern, Directory root) => [
  for (final f in files)
    for (final (i, line) in f.readAsLinesSync().indexed)
      if (pattern.hasMatch(line))
        '${f.path.substring(root.path.length + 1)}:${i + 1}: ${line.trim()}',
];

void main() {
  final root = _repoRoot();
  final folders = _sourceFolders(root);

  test('the repository has both packages and the studio app', () {
    expect(
      folders.keys,
      containsAll(['dihuang_core', 'yueming_dihuang', 'dihuang_studio']),
    );
  });

  test('dihuang_core imports no Flutter', () {
    final files = _dartFiles(
      Directory('${root.path}/packages/dihuang_core/lib'),
    );
    expect(files, isNotEmpty);
    final hits = _hits(
      files,
      RegExp(r'''import\s+['"](package:flutter|package:material_ui|dart:ui)'''),
      root,
    );
    expect(hits, isEmpty, reason: 'dihuang_core must stay pure Dart');
  });

  test('no engine name in any package library', () {
    // Engine names live only in connection presets and the studio app's preset
    // loader, never in packages/*/lib (plan: ground rule 5).
    final files = [
      for (final entry in folders.entries)
        if (File('${root.path}/packages/${entry.key}/pubspec.yaml')
            .existsSync())
          ..._dartFiles(Directory('${root.path}/packages/${entry.key}/lib')),
    ];
    final hits = _hits(
      files,
      RegExp(r'deepseek|ollama|sglang', caseSensitive: false),
      root,
    );
    expect(
      hits,
      isEmpty,
      reason: 'engine names belong in presets, not in package code',
    );
  });

  test("no file imports another package's src folder", () {
    final hits = <String>[];
    for (final entry in folders.entries) {
      final own = entry.key;
      final files = [for (final d in entry.value) ..._dartFiles(d)];
      final other = RegExp(r'''import\s+['"]package:(\w+)/src/''');
      for (final f in files) {
        for (final (i, line) in f.readAsLinesSync().indexed) {
          final m = other.firstMatch(line);
          if (m != null && m.group(1) != own) {
            hits.add(
              '${f.path.substring(root.path.length + 1)}:${i + 1}: ${line.trim()}',
            );
          }
        }
      }
    }
    expect(
      hits,
      isEmpty,
      reason: 'import a package through its barrel file only',
    );
  });
}
