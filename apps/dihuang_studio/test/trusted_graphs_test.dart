import 'dart:convert';
import 'dart:io';

import 'package:dihuang_studio/storage.dart';
import 'package:dihuang_studio/trusted_graphs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a text is known to the letter, also after a restart', () {
    final t = TrustedGraphs()..remember('{"a": 1}');
    final again = TrustedGraphs()..remember('early');
    expect(again.load(jsonEncode(t.toJson())), isTrue);
    expect(again.knows('{"a": 1}'), isTrue);
    expect(again.knows('early'), isTrue);
    expect(again.knows('{"a":1}'), isFalse);
  });

  test('the oldest goes when there are too many, not one used again', () {
    final t = TrustedGraphs();
    for (var i = 0; i < TrustedGraphs.most; i++) {
      t.remember('$i');
    }
    t
      ..remember('0')
      ..remember('new');
    expect(t.toJson()['graphs'], hasLength(TrustedGraphs.most));
    expect(t.knows('0'), isTrue);
    expect(t.knows('1'), isFalse);
    expect(t.knows('new'), isTrue);
  });

  test('a damaged list counts for nothing', () {
    final good = 'a' * 64;
    for (final text in [
      '',
      '[]',
      '{"format":"other","version":1,"graphs":["$good"]}',
      '{"format":"${TrustedGraphs.formatName}","version":2,"graphs":[]}',
      '{"format":"${TrustedGraphs.formatName}","version":1,"graphs":["$good",5]}',
    ]) {
      final t = TrustedGraphs()..remember('mine');
      expect(t.load(text), isFalse, reason: text);
      expect(t.toJson()['graphs'], hasLength(1));
      expect(t.knows('mine'), isTrue);
    }
  });

  test('it is kept in a file of its own', () async {
    final dir = await Directory.systemTemp.createTemp('dihuang_trusted');
    addTearDown(() => dir.delete(recursive: true));
    final disk = DiskStorage(dir);
    expect(await disk.readTrusted(), isNull);
    await disk.writeTrusted('one');
    disk.keepBeforeWrite(OwnFile.trusted);
    await disk.writeTrusted('two');
    expect(await disk.readTrusted(), 'two');
    expect([for (final f in dir.listSync()) f.uri.pathSegments.last]..sort(), [
      'trusted.json',
      'trusted.old.json',
    ]);
  });
}
