import 'dart:convert';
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

  test(
    'a save waits a moment for a file that another program has open',
    () async {
      await storage.writeSettings('one');
      // A file open without the right to replace it, as a virus scanner has it.
      final held = File('${dir.path}/settings.json').openSync();
      final save = storage.writeSettings('two');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      held.closeSync();
      await save;
      expect(await storage.readSettings(), 'two');
    },
    skip: !Platform.isWindows,
  );

  group('keeping a file before it is written over', () {
    File file(String name) => File('${dir.path}/$name');

    test('each one that differs gets a copy, up to a limit, and then nothing '
        'is written', () async {
      for (var i = 1; i <= DiskStorage.maxCopies; i++) {
        file('servers.json').writeAsStringSync('broken $i');
        for (var twice = 0; twice < 2; twice++) {
          storage.keepBeforeWrite(OwnFile.servers);
          await storage.writeServers('broken $i');
        }
      }
      expect(file('servers.old.json').readAsStringSync(), 'broken 1');
      expect(file('servers.old-10.json').readAsStringSync(), 'broken 10');

      file('servers.json').writeAsStringSync('one more');
      storage.keepBeforeWrite(OwnFile.servers);
      for (var again = 0; again < 2; again++) {
        await expectLater(
          storage.writeServers('new'),
          throwsA(isA<NotKeptException>()),
        );
      }
      expect(file('servers.json').readAsStringSync(), 'one more');
      expect(dir.listSync(), hasLength(11));
    });

    test('a whole file is kept once, and not at every start', () async {
      for (final text in ['one', 'two', 'three']) {
        storage.keepBeforeWrite(OwnFile.connections, firstOnly: true);
        await storage.writeConnections(text);
        await storage.writeConnections('$text, again');
      }
      expect(file('connections.old.json').readAsStringSync(), 'one, again');
      expect(dir.listSync(), hasLength(2));
    });

    test('a key in it isn\'t copied, in UTF-16 either', () async {
      final shaped = ['sk', 'fakeSTORAGE0123456789abcdef'].join('-');
      final text = '{"id": "mine", "api_key": "plainvalue", "x": "$shaped';
      for (final bytes in [
        utf8.encode(text),
        [
          0xff,
          0xfe,
          for (final c in text.codeUnits) ...[c, 0],
        ],
      ]) {
        file('connections.json').writeAsBytesSync(bytes);
        storage.keepBeforeWrite(OwnFile.connections);
        await storage.writeConnections('new');
        final copy = file('connections.old.json').readAsStringSync();
        expect(copy, contains('"id": "mine"'));
        expect(copy, isNot(contains('plainvalue')));
        expect(copy, isNot(contains(shaped)));
        file('connections.old.json').deleteSync();
      }
    });
  });
}
