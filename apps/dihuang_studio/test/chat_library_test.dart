import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/chat_library.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Chats in real files: each in its own, never half written, and a damaged
/// one left alone.
void main() {
  late Directory dir;
  late DateTime now;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('dihuang_chats');
    now = DateTime(2026, 12, 24, 9);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  File file(String id) => File('${dir.path}/chats/$id.json');
  List<String> names() => [
    for (final f in Directory('${dir.path}/chats').listSync())
      f.uri.pathSegments.last,
  ]..sort();

  Future<ChatLibrary> open([StudioStorage? storage]) async {
    final l = ChatLibrary(storage ?? DiskStorage(dir), clock: () => now);
    await l.load();
    return l;
  }

  SavedChat say(SavedChat c, String text) => c.copyWith(
    updated: now,
    messages: [
      ...c.messages,
      SavedMessage.user(text, at: now),
    ],
  );

  test('each chat is one file, and all are back after a restart', () async {
    final l = await open();
    expect(l.all, isEmpty);
    final a = l.create(connection: 'local');
    l.put(say(a, 'First').copyWith(name: 'A'));
    now = now.add(const Duration(minutes: 1));
    final b = l.create();
    expect(b.id, isNot(a.id));
    l.put(say(b, 'Second').copyWith(name: 'B'));
    await l.flush();
    expect(names(), hasLength(2));

    final again = await open();
    expect([for (final c in again.all) c.name], ['B', 'A']);
    expect(again.byId(a.id)!.toJson(), l.byId(a.id)!.toJson());
    expect(again.problems, isEmpty);

    // The one used last comes first.
    now = now.add(const Duration(minutes: 1));
    again.put(say(again.byId(a.id)!, 'More'));
    expect(again.all.first.name, 'A');
    await again.flush();
  });

  test('an empty chat is not written, and there is only one', () async {
    final l = await open();
    final a = l.create();
    expect(l.create().id, a.id);
    l.put(a.copyWith(connection: 'other'));
    await l.flush();
    expect(Directory('${dir.path}/chats').existsSync(), isFalse);
    l.put(l.byId(a.id)!.copyWith(instructions: 'Be brief.'));
    await l.flush();
    expect(names(), hasLength(1));
    expect(l.create().id, isNot(a.id));
  });

  test(
    'a new chat has no tools ticked, also after an empty one that has',
    () async {
      final l = await open();
      final a = l.create();
      l.put(
        a.copyWith(
          tools: {
            'store': {'save': 'a' * 64},
          },
        ),
      );
      final b = l.create();
      expect(b.id, isNot(a.id));
      expect(b.tools, isEmpty);
      // Asked again and again, there is still only the one empty chat.
      for (var i = 0; i < 5; i++) {
        expect(l.create().id, b.id);
      }
      expect(l.all, hasLength(2));
      await l.flush();
      expect(
        (await open()).byId(a.id)!.tools,
        isNotEmpty,
        reason: 'ticks last',
      );
      // Its ticks are something to miss, so Undo brings them back.
      l.remove(a.id);
      expect(l.undoRemove()!.tools, isNotEmpty);
      // With the ticks gone it is an empty chat again, and no new one is made.
      l.remove(b.id);
      l.put(l.byId(a.id)!.copyWith(tools: const {}));
      expect(l.create().id, a.id);
      await l.flush();
    },
  );
  test('a save that stops in the middle leaves the chat as it was', () async {
    final l = await open();
    final a = l.create();
    l.put(say(a, 'Kept'));
    await l.flush();
    final before = file(a.id).readAsStringSync();
    // What a crash leaves: the file next to it, half written.
    File('${file(a.id).path}.123_0.writing').writeAsStringSync('{"for');
    final again = await open();
    expect(again.problems, isEmpty);
    expect(again.all.single.messages.single.text, 'Kept');
    expect(file(a.id).readAsStringSync(), before);
  });

  test('a damaged file is reported and left, and the others open', () async {
    final l = await open();
    l.put(say(l.create(), 'Good'));
    await l.flush();
    file('broken').writeAsStringSync('{"format":"yueming_dihuang.chat",');
    file('not-text').writeAsBytesSync([0xff, 0xfe, 0x00, 0xd8]);
    file('keyed').writeAsStringSync(
      SavedChat(
        id: 'keyed',
        created: now,
      ).toText().replaceFirst('"named"', '"api_key": "x", "named"'),
    );
    final bytes = [
      for (final f in ['broken', 'not-text', 'keyed'])
        file(f).readAsBytesSync(),
    ];
    final again = await open();
    expect(again.all.single.messages.single.text, 'Good');
    expect(again.problems, hasLength(3));
    expect(again.problems[0], startsWith('broken.json: It is damaged'));
    expect(again.problems[1], contains('Keys belong on the Connections'));
    expect(again.problems[2], startsWith('not-text.json: '));
    // Nothing the app does afterwards touches them.
    again.put(say(again.create(), 'New'));
    await again.flush();
    expect([
      for (final f in ['broken', 'not-text', 'keyed'])
        file(f).readAsBytesSync(),
    ], bytes);
  });

  test('a deleted chat is gone from disk, and Undo brings it back', () async {
    final l = await open();
    final a = l.create();
    l.put(say(a, 'Precious'));
    l.remove(a.id); // While the save is still under way.
    await l.flush();
    expect(names(), isEmpty);
    expect(l.all, isEmpty);
    // A reply that was still coming doesn't bring the file back.
    l.put(say(l.removed!, 'Late'));
    await l.flush();
    expect(names(), isEmpty);
    expect(l.undoRemove()!.messages, hasLength(2));
    await l.flush();
    expect((await open()).all.single.messages.last.text, 'Late');
    expect(l.removed, isNull);
    expect(l.undoRemove(), isNull);
  });

  test('a full disk is said, and said no more once a save works', () async {
    final disk = _FullDisk();
    final l = await open(disk);
    final a = l.create();
    disk.full = true;
    l.put(say(a, 'One').copyWith(name: 'Trip'));
    await l.flush();
    expect(l.saveProblem, contains('"Trip" couldn\'t be saved'));
    expect(l.byId(a.id)!.messages, hasLength(1), reason: 'still open');
    disk.full = false;
    l.put(say(l.byId(a.id)!, 'Two'));
    await l.flush();
    expect(l.saveProblem, isNull);
    expect(disk.chats[a.id], contains('Two'));
  });

  test(
    'a save that worked doesn\'t hide another chat\'s that didn\'t',
    () async {
      final disk = _FullDisk();
      final l = await open(disk);
      final a = l.create();
      disk.stuck.add(a.id);
      l.put(say(a, 'One').copyWith(name: 'Trip'));
      now = now.add(const Duration(minutes: 1));
      final b = l.create();
      l.put(say(b, 'Two').copyWith(name: 'Other'));
      await l.flush();
      expect(disk.chats.keys, [b.id]);
      expect(l.saveProblem, contains('"Trip" couldn\'t be saved'));
      expect(l.unsaved, ['Trip']);

      // The next save of any chat tries it again.
      disk.stuck.clear();
      l.put(say(l.byId(b.id)!, 'Three'));
      await l.flush();
      expect(disk.chats[a.id], contains('One'));
      expect(l.saveProblem, isNull);
      expect(l.unsaved, isEmpty);
    },
  );

  test('flush tries a failed save again', () async {
    final disk = _FullDisk();
    final l = await open(disk);
    final a = l.create();
    disk.failures = 1;
    l.put(say(a, 'Last words'));
    await l.flush();
    expect(disk.chats[a.id], contains('Last words'));
    expect(l.saveProblem, isNull);
  });

  test('flush gives up after a few tries', () async {
    final disk = _FullDisk()..full = true;
    final l = await open(disk);
    l.put(say(l.create(), 'One'));
    await l.flush().timeout(const Duration(seconds: 5));
    expect(disk.tries, inInclusiveRange(2, 5));
    expect(l.unsaved, hasLength(1));
  });

  test('a deleted chat that couldn\'t be saved is not tried again', () async {
    final disk = _FullDisk()..full = true;
    final l = await open(disk);
    final a = l.create();
    l.put(say(a, 'One').copyWith(name: 'Trip'));
    await Future<void>.delayed(Duration.zero);
    expect(l.saveProblem, contains('Trip'));
    l.remove(a.id);
    disk.full = false;
    l.put(say(l.create(), 'Two'));
    await l.flush();
    expect(disk.chats.keys, isNot(contains(a.id)));
    expect(l.saveProblem, isNull);
    expect(l.unsaved, isEmpty);
  });

  test('many changes at once end with the last one', () async {
    final l = await open();
    final a = l.create();
    for (var i = 0; i < 30; i++) {
      l.put(say(l.byId(a.id)!, 'm$i'));
    }
    await l.flush();
    expect(names(), hasLength(1));
    expect((await open()).all.single.messages, hasLength(30));
  });
}

class _FullDisk extends MemoryStorage {
  bool full = false;

  /// The chats that can't be written, and how many of the next writes fail.
  final stuck = <String>{};
  int failures = 0;
  int tries = 0;

  @override
  Future<void> writeChat(String id, String text) {
    tries++;
    return full || stuck.contains(id) || failures-- > 0
        ? Future.error(const FileSystemException('No space left'))
        : super.writeChat(id, text);
  }
}
