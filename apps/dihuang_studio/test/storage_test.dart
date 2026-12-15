import 'dart:io';

import 'package:dihuang_studio/storage.dart';
import 'package:flutter_test/flutter_test.dart';

// Audit BUG-1: two saves of the same file at once shared one temp file, so
// one could fail, lose the newer text or leave a mix of both.
void main() {
  late Directory dir;
  late DiskStorage storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('dihuang_storage');
    storage = DiskStorage(dir);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test(
    'two saves at once: no error, and the last one asked for wins',
    () async {
      final long = 'a' * 200000, short = 'b' * 50;
      final failures = <Object>[];
      for (var round = 0; round < 20; round++) {
        try {
          await Future.wait([
            storage.writeSettings(long),
            storage.writeSettings(short),
          ]);
        } on Object catch (e) {
          failures.add(e);
        }
        final saved = await storage.readSettings() ?? '';
        // Compared by length and letters so a failure stays short to read.
        expect(
          (
            length: saved.length,
            mixed: saved.contains('a') && saved.contains('b'),
          ),
          (length: short.length, mixed: false),
          reason: 'round $round',
        );
      }
      expect(failures, isEmpty);
    },
  );

  test('many saves of one file in a row end with the last', () async {
    await Future.wait([
      for (var i = 0; i < 30; i++) storage.writeRecovery('copy $i ${'x' * i}'),
    ]);
    expect(await storage.readRecovery(), 'copy 29 ${'x' * 29}');
  });

  test('a save leaves no temp file behind', () async {
    await Future.wait([
      storage.writeConnections('[1]'),
      storage.writeConnections('[2]'),
    ]);
    final names = [for (final f in dir.listSync()) f.uri.pathSegments.last];
    expect(names, ['connections.json']);
  });

  test('saves of different files do not wait on each other', () async {
    await Future.wait([
      storage.writeSettings('s'),
      storage.writeRecovery('r'),
      storage.writeConnections('c'),
    ]);
    expect(await storage.readSettings(), 's');
    expect(await storage.readRecovery(), 'r');
    expect(await storage.readConnections(), 'c');
  });

  test('a failed save does not stop the next one', () async {
    final file = '${dir.path}${Platform.pathSeparator}graph.json';
    // A folder where the file should go makes the first save fail.
    await Directory(file).create();
    await expectLater(storage.writeFile(file, 'one'), throwsA(anything));
    await Directory(file).delete();
    await storage.writeFile(file, 'two');
    expect(await storage.readFile(file), 'two');
  });
}
