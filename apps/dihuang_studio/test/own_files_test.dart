import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/key_store.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The studio on real files, some of them damaged or locked: the rest still
/// loads, the owner is told, and nothing is written over before it is kept.
late Directory dir;

File file(String name) => File('${dir.path}${Platform.pathSeparator}$name');

/// Lets real files and the app's own timers move on until [done].
Future<void> until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: 'it never came');
}

/// Long enough for a write to be over, or to have gone wrong.
Future<void> aWhile(WidgetTester tester) async {
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<DihuangStudioState> open(
  WidgetTester tester, {
  void Function(DihuangStudioState s)? atOnce,
  StudioStorage? storage,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    DihuangStudio(
      key: UniqueKey(),
      storage: storage ?? DiskStorage(dir),
      vault: MemoryKeyVault(),
      mcpPort: 0,
    ),
  );
  final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
  atOnce?.call(s);
  // The presets come last, so everything before them is over.
  await until(tester, () => s.presets.isNotEmpty);
  await tester.pumpAndSettle();
  return s;
}

/// Closes the messages on screen and gives back what they said.
Future<String> said(WidgetTester tester) async {
  final all = StringBuffer();
  while (find.byKey(const ValueKey('studio-message')).evaluate().isNotEmpty) {
    for (final t in tester.widgetList<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('studio-message')).last,
        matching: find.byType(Text),
      ),
    )) {
      all.writeln(t.data);
    }
    await tester.tap(find.text('OK').last);
    await tester.pumpAndSettle();
  }
  return '$all';
}

const docs = ToolServer(
  id: 'docs',
  name: 'Docs',
  kind: 'other',
  address: 'https://example.com/mcp',
);
Connection local(String id) => Connection(
  id: id,
  name: id,
  engine: 'ollama',
  hosted: false,
  baseUrl: 'http://127.0.0.1:11434',
  models: const ModelListSpec(path: '/api/tags', list: 'models', id: 'name'),
);

String connectionsText(List<String> ids) {
  final l = ConnectionLibrary();
  for (final id in ids) {
    expect(l.add(local(id), localAnyHost: false), isEmpty);
  }
  return jsonEncode(l.toJson());
}

String settingsText() {
  final s = SettingsStore(coreSettings)
    ..change('files.autosave_seconds', 7, author: Author.owner);
  return jsonEncode(s.stateToJson());
}

/// As Notepad saves "UTF-16 LE".
List<int> utf16(String text) => [
  0xff,
  0xfe,
  for (final c in text.codeUnits) ...[c & 0xff, c >> 8],
];

void main() {
  setUp(() async {
    // What it keeps belongs to the test before, whose clock has stopped.
    rootBundle.clear();
    dir = await Directory.systemTemp.createTemp('dihuang_own_files');
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  const broken = '{"format":"yueming_dihuang.connections","version":1,"conn';

  void add(DihuangStudioState s, String name) => switch (name) {
    'connections' => s.connections.add(local('new'), localAnyHost: false),
    'servers' => s.servers.add(docs, localAnyHost: false),
    _ => s.settings.change('files.autosave_seconds', 9, author: Author.owner),
  };
  bool written(String name) {
    final f = file('$name.json');
    try {
      return f.readAsStringSync().contains(switch (name) {
        'connections' => '"new"',
        'servers' => '"docs"',
        _ => '"files.autosave_seconds": 9',
      });
    } on FileSystemException {
      return false;
    }
  }

  for (final name in ['connections', 'servers', 'settings']) {
    testWidgets('a damaged $name.json is said and kept before it is written '
        'over, next to an earlier copy', (tester) async {
      file('$name.json').writeAsStringSync(broken);
      file('$name.old.json').writeAsStringSync('an earlier copy');
      final s = await open(tester);
      expect(await said(tester), contains(name));
      expect(file('$name.json').readAsStringSync(), broken);
      add(s, name);
      await until(tester, () => written(name));
      expect(file('$name.old.json').readAsStringSync(), 'an earlier copy');
      expect(file('$name.old-2.json').readAsStringSync(), broken);
      expect(file('$name.old-3.json').existsSync(), isFalse);
    });
  }

  testWidgets('a damaged connections.json is kept when there is no copy yet', (
    tester,
  ) async {
    file('connections.json').writeAsStringSync(broken);
    final s = await open(tester);
    await said(tester);
    add(s, 'connections');
    await until(tester, () => written('connections'));
    expect(file('connections.old.json').readAsStringSync(), broken);
  });

  for (final name in [
    'connections.json',
    'servers.json',
    'settings.json',
    'mcp_token.txt',
    'recovery.json',
  ]) {
    testWidgets('$name in UTF-16: the rest still loads, the owner is told, and '
        'its bytes stay', (tester) async {
      file('connections.json').writeAsStringSync(connectionsText(['mine']));
      file('servers.json').writeAsStringSync(
        jsonEncode((ServerLibrary()..add(docs, localAnyHost: false)).toJson()),
      );
      file('settings.json').writeAsStringSync(settingsText());
      file('mcp_token.txt').writeAsStringSync('kept-token');
      final chat = SavedChat(
        id: 'a',
        created: DateTime(2026, 12, 25),
      ).copyWith(name: 'Trip', named: true);
      file('chats${Platform.pathSeparator}a.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(chat.toText());
      final bytes = utf16('{"some": "text"}');
      file(name).writeAsBytesSync(bytes);

      final s = await open(tester);
      expect(await said(tester), contains(name));
      expect(s.connections.all, hasLength(name == 'connections.json' ? 0 : 1));
      expect(s.servers.all, hasLength(name == 'servers.json' ? 0 : 1));
      expect(
        s.settings.value('files.autosave_seconds'),
        name == 'settings.json' ? 30 : 7,
      );
      expect(s.mcpToken, name == 'mcp_token.txt' ? '' : 'kept-token');
      expect(s.chats.all.single.name, 'Trip');
      expect(file(name).readAsBytesSync(), bytes);

      final own = name.split('.').first;
      if (const ['connections', 'servers', 'settings'].contains(own)) {
        add(s, own);
        await until(tester, () => written(own));
        expect(file('$own.old.json').readAsBytesSync(), bytes);
      }
      if (own == 'recovery') {
        final answer = tester.binding.handleRequestAppExit();
        await until(tester, () => !file(name).existsSync());
        await aWhile(tester);
        expect(await answer, AppExitResponse.exit);
        expect(file('recovery.old.json').readAsBytesSync(), bytes);
      }
    });
  }

  testWidgets('MCP doesn\'t write a new token over one it can\'t read', (
    tester,
  ) async {
    final bytes = utf16('kept-token');
    file('mcp_token.txt').writeAsBytesSync(bytes);
    final s = await open(tester);
    await said(tester);
    // As MCP does when it starts; the owner's New token does write.
    await tester.runAsync(() async {
      s.settings.change('mcp.enabled', true, author: Author.owner);
      await s.syncMcp();
    });
    await aWhile(tester);
    expect(s.mcpToken, hasLength(43));
    expect(file('mcp_token.txt').readAsBytesSync(), bytes);
    await tester.runAsync(s.newMcpTokenNow);
    expect(file('mcp_token.txt').readAsStringSync(), s.mcpToken);
    await tester.runAsync(() async {
      s.settings.change('mcp.enabled', false, author: Author.owner);
      await s.syncMcp();
    });
    await aWhile(tester);
  });

  testWidgets(
    'a locked file is not written over; once free, it is kept first',
    (tester) async {
      file('settings.json').writeAsStringSync(settingsText());
      file('connections.json').writeAsStringSync(connectionsText(['mine']));
      final before = file('settings.json').readAsStringSync();
      final lock = file('settings.json').openSync(mode: FileMode.append)
        ..lockSync();
      addTearDown(() {
        try {
          lock.closeSync();
        } on FileSystemException {
          // Closed below.
        }
      });
      final s = await open(tester);
      expect(await said(tester), contains('settings.json can\'t be read'));
      expect(s.connections.all.single.id, 'mine');

      s.settings.change('files.autosave', false, author: Author.owner);
      await aWhile(tester);
      expect(await said(tester), contains('couldn\'t be copied first'));
      lock
        ..unlockSync()
        ..closeSync();
      expect(file('settings.json').readAsStringSync(), before);

      add(s, 'settings');
      await until(tester, () => written('settings'));
      expect(file('settings.old.json').readAsStringSync(), before);
    },
    skip: !Platform.isWindows,
  ); // Elsewhere a lock doesn't keep readers out.

  testWidgets(
    'what is changed before its file has loaded joins what is in it',
    (tester) async {
      file('connections.json').writeAsStringSync(connectionsText(['mine']));
      file('servers.json').writeAsStringSync(
        jsonEncode((ServerLibrary()..add(docs, localAnyHost: false)).toJson()),
      );
      file('settings.json').writeAsStringSync(settingsText());
      final s = await open(
        tester,
        atOnce: (s) {
          s.connections.add(local('early'), localAnyHost: false);
          s.servers.add(
            docs.copyWith(id: 'early', name: 'Early'),
            localAnyHost: false,
          );
          s.settings.change('files.autosave', false, author: Author.owner);
        },
      );
      await aWhile(tester);
      expect([for (final c in s.connections.all) c.id], ['mine', 'early']);
      for (final (name, texts) in [
        ('connections.json', ['"mine"', '"early"']),
        ('servers.json', ['"docs"', '"early"']),
        (
          'settings.json',
          ['"files.autosave": false', '"files.autosave_seconds": 7'],
        ),
      ]) {
        final now = file(name).readAsStringSync();
        for (final t in texts) {
          expect(now, contains(t), reason: name);
        }
      }
    },
  );

  testWidgets('an entry with a key doesn\'t keep the other damaged ones from '
      'being kept', (tester) async {
    final entry =
        ((jsonDecode(connectionsText(['mine'])) as Map)['connections'] as List)
                .single
            as Map;
    file('connections.json').writeAsStringSync(
      jsonEncode({
        'format': 'yueming_dihuang.connections',
        'version': 1,
        'connections': [
          entry,
          {...entry, 'id': 'leaky', 'api_key': 'hunter2'},
          {...entry, 'id': 'damaged', 'engine': 5},
        ],
      }),
    );
    final s = await open(tester);
    await said(tester);
    expect([for (final c in s.connections.all) c.id], ['mine']);
    add(s, 'connections');
    await until(tester, () => written('connections'));
    final copy = file('connections.old.json').readAsStringSync();
    expect(copy, contains('"damaged"'));
    expect(copy, isNot(contains('hunter2')));
  });

  testWidgets('closing tries the app\'s own files again, and asks about those '
      'that can\'t be saved', (tester) async {
    for (final n in ['', for (var i = 2; i <= 10; i++) '-$i']) {
      file('servers.old$n.json').writeAsStringSync('copy $n');
    }
    file('servers.json').writeAsStringSync(broken);
    final s = await open(tester);
    await said(tester);
    add(s, 'servers');
    await until(
      tester,
      () => find.textContaining('10 old copies').evaluate().isNotEmpty,
    );
    expect(await said(tester), contains('10 old copies'));
    final ask = find.byKey(const ValueKey('chats-unsaved'));

    var answer = tester.binding.handleRequestAppExit();
    await until(tester, () => ask.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.textContaining('your MCP servers'), findsOneWidget);
    expect(find.textContaining('10 old copies'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chats-stay')));
    await tester.pumpAndSettle();
    expect(await answer, AppExitResponse.cancel);
    expect(file('servers.json').readAsStringSync(), broken);

    // With room for a copy again, closing alone saves it.
    file('servers.old-10.json').deleteSync();
    answer = tester.binding.handleRequestAppExit();
    await until(tester, () => written('servers'));
    await aWhile(tester);
    expect(ask, findsNothing);
    expect(await answer, AppExitResponse.exit);
    expect(file('servers.old-10.json').readAsStringSync(), broken);
  });

  testWidgets('closing with a chat that can\'t be saved asks first', (
    tester,
  ) async {
    final disk = _BadDisk();
    final s = await open(tester, storage: disk);
    final a = s.chats.create();
    disk.bad.add(a.id);
    s.chats.put(a.copyWith(name: 'Trip', named: true));
    final b = s.chats.create();
    s.chats.put(b.copyWith(name: 'Other', named: true));

    var answer = tester.binding.handleRequestAppExit();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chats-unsaved')), findsOneWidget);
    expect(find.textContaining('lost: Trip'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chats-stay')));
    await tester.pumpAndSettle();
    expect(await answer, AppExitResponse.cancel);

    answer = tester.binding.handleRequestAppExit();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    disk.bad.clear();
    await tester.tap(find.byKey(const ValueKey('chats-again')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(await answer, AppExitResponse.exit);
    expect(disk.chats[a.id], contains('Trip'));

    // Nothing left to ask, or the owner lets it go.
    disk.bad.add(a.id);
    s.chats.put(s.chats.byId(a.id)!.copyWith(name: 'Trip 2'));
    answer = tester.binding.handleRequestAppExit();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pump(LateButton.wait);
    await tester.tap(find.byKey(const ValueKey('chats-drop')));
    await tester.pumpAndSettle();
    expect(await answer, AppExitResponse.exit);
  });
}

class _BadDisk extends MemoryStorage {
  /// The chats that can't be written.
  final bad = <String>{};

  @override
  Future<void> writeChat(String id, String text) => bad.contains(id)
      ? Future.error(const FileSystemException('No space left'))
      : super.writeChat(id, text);
}
