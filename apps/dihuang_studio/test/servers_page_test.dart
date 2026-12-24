import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/key_store.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'connections_test.dart'
    show addFromPreset, boxProblem, byKey, tapKey, textOf, type;
import 'pretend_server.dart';

const secret = 'pretend-key-for-tests-1234';

late MemoryStorage disk;
late MemoryKeyVault vault;
late List<ToolServer> asked;
ServerReport found = const ServerReport.ok(tools: []);

KnownTool tool(String name, {bool reads = true, String look = 'a'}) =>
    KnownTool(
      name: name,
      about: 'About $name.',
      readOnly: reads,
      digest: look * 64,
    );

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  Size size = const Size(1280, 1100),
  bool real = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    DihuangStudio(
      key: UniqueKey(),
      storage: disk,
      vault: vault,
      serverTester: real
          ? null
          : (s, limits) async {
              asked.add(s);
              return found;
            },
      readEnvironment: (name) => name == 'DOCS_KEY' ? 'from-the-pc-1' : null,
      mcpPort: 0,
    ),
  );
  await tester.pumpAndSettle();
  final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
  s.openConnections().ignore();
  await tester.pumpAndSettle();
  return s;
}

String resultText(WidgetTester tester, String id) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(of: byKey('result-$id'), matching: find.byType(Text)),
  ))
    t.data!,
].join('\n');

class _RealHttp extends HttpOverrides {}

Map<String, Object?> saved([int i = 0]) =>
    ((jsonDecode(disk.servers!) as Map)['servers'] as List)[i]
        as Map<String, Object?>;

void main() {
  setUp(() {
    rootBundle.clear();
    disk = MemoryStorage();
    vault = MemoryKeyVault();
    asked = [];
    found = ServerReport.ok(
      tools: [tool('find-library'), tool('read-docs')],
      title: 'Docs 1',
    );
  });

  testWidgets('add Context7, test it, and see its tools', (tester) async {
    await studio(tester);
    await addFromPreset(tester, 'server-context7');
    expect(textOf(tester, 'server-state-context7'), 'Not tested');
    expect(textOf(tester, 'key-state-context7'), 'None added');
    expect(textOf(tester, 'key-hint-context7'), contains('works without one'));
    expect(byKey('key-text-context7'), findsNothing);
    expect(saved()['address'], 'https://mcp.context7.com/mcp');
    expect(saved()['label'], 'public');
    expect(saved()['read_only'], true);

    await tapKey(tester, 'test-context7');
    expect(asked.single.id, 'context7');
    expect(textOf(tester, 'server-state-context7'), 'Ready');
    expect(
      resultText(tester, 'context7'),
      'mcp.context7.com answers\nIt works without a key\n2 tools found',
    );
    expect(textOf(tester, 'mark-context7-find-library'), 'Reads');
    expect((saved()['tools']! as List).length, 2);
  });

  testWidgets('tools that could not be read back are not saved, and the owner '
      'is told', (tester) async {
    await studio(tester);
    await addFromPreset(tester, 'server-context7');
    await tapKey(tester, 'test-context7');
    final before = disk.servers;
    found = ServerReport.ok(tools: [tool('sk-${'a1b2c3d4' * 3}')]);
    await tapKey(tester, 'test-context7');
    expect(find.textContaining('Not saved: "tools"'), findsOneWidget);
    expect(disk.servers, before);
    final again = await studio(tester);
    expect(again.servers.all.single.tools, hasLength(2));
  });

  testWidgets('changing tools are left out until the owner says so', (
    tester,
  ) async {
    found = ServerReport.ok(tools: [tool('look'), tool('write', reads: false)]);
    final s = await studio(tester);
    await addFromPreset(tester, 'server-context7');
    await tapKey(tester, 'test-context7');
    expect(byKey('mark-context7-write'), findsNothing);
    expect(textOf(tester, 'tools-hidden-context7'), startsWith('1 tool isn'));
    await tester.tap(find.text('Read and change'));
    await tester.pumpAndSettle();
    expect(textOf(tester, 'mark-context7-write'), 'Changes things');
    expect(saved()['read_only'], false);
    expect(s.servers.all.single.allowed, hasLength(2));
  });

  testWidgets('GitHub needs its token, and its own switch follows Access', (
    tester,
  ) async {
    final s = await studio(tester);
    await addFromPreset(tester, 'server-github');
    expect(textOf(tester, 'key-hint-github'), contains('fine-grained token'));
    expect(
      find.textContaining('own read-only switch is on too'),
      findsOneWidget,
    );
    expect(saved()['address'], 'https://api.githubcopilot.com/mcp/');
    expect(saved()['label'], 'private');
    await tapKey(tester, 'test-github');
    expect(resultText(tester, 'github'), contains('answers'));
    await tester.tap(find.text('Read and change'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Press Test to list them'), findsOneWidget);
    expect(byKey('result-github'), findsNothing, reason: 'it may list more');
    expect(s.servers.byId('github')!.readOnly, isFalse);
  });

  testWidgets('a tool that is new or has changed is pointed out', (
    tester,
  ) async {
    await studio(tester);
    await addFromPreset(tester, 'server-context7');
    await tapKey(tester, 'test-context7');
    expect(resultText(tester, 'context7'), isNot(contains('since')));
    found = ServerReport.ok(
      tools: [
        tool('find-library', look: 'b'),
        tool('extra'),
      ],
    );
    await tapKey(tester, 'test-context7');
    expect(
      resultText(tester, 'context7'),
      allOf(
        contains('New since the last test: extra'),
        contains('Changed since the last test: find-library'),
        contains('Gone since the last test: read-docs'),
      ),
    );
  });

  testWidgets('a key goes to the key store, for its address only', (
    tester,
  ) async {
    final s = await studio(tester);
    await addFromPreset(tester, 'server-context7');
    await tapKey(tester, 'key-add-context7');
    await tester.enterText(byKey('key-text-context7'), secret);
    await tapKey(tester, 'key-save-context7');
    expect(textOf(tester, 'key-state-context7'), contains('saved'));
    expect(vault.values.keys.single, 'yueming_dihuang.server.context7');
    expect(disk.servers, isNot(contains(secret)));
    expect(find.textContaining(secret), findsNothing);
    expect(await s.keys.keyFor(s.servers.all.single), secret);

    // Another address: its tools are forgotten and the key isn't sent there.
    await tapKey(tester, 'test-context7');
    await type(tester, 'address', 'https://other.example.com/mcp');
    expect(textOf(tester, 'server-state-context7'), 'Needs its key again');
    expect(textOf(tester, 'key-help-context7'), contains('mcp.context7.com'));
    expect(await s.keys.keyFor(s.servers.all.single), isNull);
    expect(saved().containsKey('tools'), isFalse);

    await tapKey(tester, 'delete-context7');
    expect(textOf(tester, 'delete-text'), contains('saved key is deleted'));
    await tapKey(tester, 'delete-confirm');
    expect(vault.values, isEmpty);
    expect((jsonDecode(disk.servers!) as Map)['servers'], isEmpty);
  });

  testWidgets('a connection and a server with one id keep their own keys', (
    tester,
  ) async {
    final s = await studio(tester);
    final c = Connection(
      id: 'same',
      name: 'C',
      engine: 'other',
      hosted: true,
      baseUrl: 'https://example.com',
      keyStored: true,
      models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
    );
    const t = ToolServer(
      id: 'same',
      name: 'T',
      kind: 'other',
      address: 'https://example.com/mcp',
      keyStored: true,
    );
    await s.keys.save(c, 'key-of-the-model');
    await s.keys.save(t, 'key-of-the-server');
    expect(await s.keys.keyFor(c), 'key-of-the-model');
    expect(await s.keys.keyFor(t), 'key-of-the-server');
    await s.keys.delete(t);
    expect(await s.keys.keyFor(c), 'key-of-the-model');
    expect(await s.keys.keyFor(t), isNull);
  });

  testWidgets('add another server by its address', (tester) async {
    await studio(tester);
    await addFromPreset(tester, 'server-other');
    await tester.enterText(byKey('other-address'), 'http://example.com/mcp');
    await tapKey(tester, 'other-add');
    expect(textOf(tester, 'other-problem'), contains('https://'));
    await tester.enterText(byKey('other-name'), 'My tools');
    await tester.enterText(byKey('other-address'), 'http://127.0.0.1:9/mcp');
    await tapKey(tester, 'other-add');
    expect(saved()['id'], 'my-tools');
    expect(saved()['label'], 'private');
    expect(find.text('Stays on this PC'), findsOneWidget);
    await addFromPreset(tester, 'server-other');
    await tapKey(tester, 'other-cancel');
    expect(byKey('server-pane-my-tools'), findsOneWidget);
  });

  testWidgets('name, limit, privacy and a key from the PC are saved', (
    tester,
  ) async {
    await studio(tester);
    await addFromPreset(tester, 'server-context7');
    await type(tester, 'name', 'Docs');
    await tester.enterText(byKey('field-per-minute'), '1001');
    await tester.pump();
    expect(boxProblem(tester, 'per-minute'), contains('1 to 1,000'));
    await type(tester, 'per-minute', '12');
    await tester.ensureVisible(byKey('label-context7'));
    await tester.tap(find.text('Secret'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'advanced-context7');
    await type(tester, 'env', 'DOCS_KEY');
    expect(textOf(tester, 'key-state-context7'), 'From DOCS_KEY');
    await type(tester, 'env', 'NOT_SET');
    expect(textOf(tester, 'server-state-context7'), 'Needs a key');
    expect(saved(), containsPair('name', 'Docs'));
    expect(saved(), containsPair('per_minute', 12));
    expect(saved(), containsPair('label', 'secret'));
    expect(saved(), containsPair('credential_ref', 'NOT_SET'));

    await tapKey(tester, 'on-context7');
    expect(textOf(tester, 'server-state-context7'), 'Off');
    await tapKey(tester, 'test-context7');
    expect(asked, isEmpty);

    // All of it is there after a restart.
    final again = await studio(tester);
    expect(again.servers.all.single.name, 'Docs');
    expect(again.servers.all.single.enabled, isFalse);
  });

  testWidgets('models and servers are in one list, one picked at a time', (
    tester,
  ) async {
    await studio(tester);
    expect(find.text('MCP servers'), findsNothing);
    await addFromPreset(tester, 'ollama');
    await addFromPreset(tester, 'server-context7');
    await addFromPreset(tester, 'server-context7');
    expect(find.text('Context7 2'), findsWidgets);
    expect(byKey('server-pane-context7-2'), findsOneWidget);
    await tapKey(tester, 'connection-ollama');
    expect(byKey('connection-pane-ollama'), findsOneWidget);
    expect(byKey('server-pane-context7-2'), findsNothing);
    await tapKey(tester, 'server-context7');
    expect(byKey('server-pane-context7'), findsOneWidget);
  });

  testWidgets('a file that can\'t be read is said, copied and left out', (
    tester,
  ) async {
    disk.servers = '{"format":"yueming_dihuang.servers","version":9}';
    final before = disk.servers;
    await tester.pumpWidget(
      DihuangStudio(key: UniqueKey(), storage: disk, vault: vault, mcpPort: 0),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('MCP servers could not be read'), findsOne);
    expect(disk.servers, before);
    final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
    s.servers.add(
      const ToolServer(
        id: 'a',
        name: 'A',
        kind: 'other',
        address: 'https://example.com/mcp',
      ),
    );
    expect(disk.oldServers, before);
    expect(saved()['id'], 'a');
  });

  testWidgets('a long list starts short, in the smallest window too', (
    tester,
  ) async {
    found = ServerReport.ok(
      tools: [for (var i = 0; i < 60; i++) tool('a-tool-with-a-long-name-$i')],
      skipped: 2,
    );
    await studio(tester, size: const Size(960, 600));
    await addFromPreset(tester, 'server-context7');
    await tapKey(tester, 'test-context7');
    expect(resultText(tester, 'context7'), contains('2 more can\'t be used'));
    expect(byKey('mark-context7-a-tool-with-a-long-name-30'), findsNothing);
    await tapKey(tester, 'tools-all-context7');
    expect(byKey('mark-context7-a-tool-with-a-long-name-59'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with a real line to a pretend server', (tester) async {
    // Lets this test reach the server on this PC.
    final fake = HttpOverrides.current;
    HttpOverrides.global = _RealHttp();
    addTearDown(() => HttpOverrides.global = fake);
    late PretendServer server;
    await tester.runAsync(() async {
      server = await PretendServer.start();
      server.key = secret;
    });
    final s = await studio(tester, real: true);
    await addFromPreset(tester, 'server-other');
    await tester.enterText(byKey('other-address'), server.address);
    await tapKey(tester, 'other-add');
    const id = 'other-mcp-server';

    Future<void> test() async {
      await tester.ensureVisible(byKey('test-$id'));
      await tester.tap(byKey('test-$id'));
      for (var i = 0; i < 200 && s.serverReports[id] == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pumpAndSettle();
    }

    await test();
    expect(textOf(tester, 'server-state-$id'), 'Needs a key');
    await tapKey(tester, 'key-add-$id');
    await tester.enterText(byKey('key-text-$id'), secret);
    await tapKey(tester, 'key-save-$id');
    await test();
    expect(textOf(tester, 'server-state-$id'), 'Ready');
    expect(resultText(tester, id), contains('The key is accepted'));
    expect(byKey('mark-$id-find-book'), findsOneWidget);
    expect(byKey('mark-$id-lend-book'), findsNothing);
    expect(server.calls, isEmpty);
    expect(disk.servers, isNot(contains(secret)));
    await tester.runAsync(server.stop);
  });
}
