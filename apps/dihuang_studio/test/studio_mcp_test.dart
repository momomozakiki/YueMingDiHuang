import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';

import 'run_test.dart' show FakeChat, localEngine;

late MemoryStorage disk;
late FakeChat chat;

Future<DihuangStudioState> studio(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  disk.connections =
      '{"format":"yueming_dihuang.connections","version":1,'
      '"connections":[${_json(localEngine)}]}';
  await tester.pumpWidget(
    DihuangStudio(storage: disk, chat: chat.call, mcpPort: 0),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

String _json(Connection c) => jsonEncode(c.toJson());

/// Switches MCP on or off as the owner does on the Settings page, and
/// waits for the server for real.
Future<void> mcpOn(WidgetTester tester, DihuangStudioState s, bool on) async {
  await tester.runAsync(() async {
    s.settings.change('mcp.enabled', on, author: Author.owner);
    await s.syncMcp();
  });
  await tester.pump();
}

/// Real sockets, in place of the test's HTTP stand-in.
class _RealHttp extends HttpOverrides {}

Finder byKey(String k) => find.byKey(ValueKey(k));

void main() {
  setUp(() {
    rootBundle.clear();
    disk = MemoryStorage();
    chat = FakeChat();
  });

  testWidgets('MCP is off until the owner turns it on', (tester) async {
    final s = await studio(tester);
    expect(s.mcp.running, isFalse);
    expect(byKey('studio-mcp'), findsNothing);
    expect(disk.mcpToken, isNull);
  });

  testWidgets('an agent edits the open graph live, and the owner can undo '
      'it', (tester) async {
    final s = await studio(tester);
    await mcpOn(tester, s, true);
    expect(s.mcp.running, isTrue, reason: s.mcp.error);
    expect(s.mcpToken, hasLength(43));
    expect(disk.mcpToken, s.mcpToken);
    expect(byKey('studio-mcp'), findsOneWidget);

    await tester.tap(byKey('studio-mcp'));
    await tester.pumpAndSettle();
    final command = tester.widget<SelectableText>(byKey('mcp-command')).data!;
    expect(command, contains('http://127.0.0.1:${s.mcp.port}/mcp'));
    expect(command, contains('Bearer ${s.mcpToken}'));
    await tester.tap(byKey('mcp-close'));
    await tester.pumpAndSettle();

    final before = s.doc.editor.graph.nodes.length;
    // Widget tests turn HTTP off; this client talks to the real server.
    await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        final c = McpClient(
          const Implementation(name: 'claude-code', version: '2.0.0'),
          options: const McpClientOptions(protocol: McpProtocol.stable),
        );
        await c.connect(
          StreamableHttpClientTransport(
            Uri.parse('http://127.0.0.1:${s.mcp.port}/mcp'),
            opts: StreamableHttpClientTransportOptions(
              requestInit: {
                'headers': {'Authorization': 'Bearer ${s.mcpToken}'},
              },
            ),
          ),
        );
        final r = await c.callTool(
          const CallToolRequest(
            name: 'add_node',
            arguments: {'type': outputNodeTypeId, 'x': 720, 'y': 400},
          ),
        );
        expect(r.isError, isFalse);
        await c.close();
      }, _RealHttp()),
    );
    await tester.pumpAndSettle();
    final graph = s.doc.editor.graph;
    expect(graph.nodes.length, before + 1);
    final id = graph.nodesInOrder.last.id;
    expect(s.canvas.layouts.containsKey(id), isTrue);
    expect(s.doc.dirty, isTrue);
    expect(s.doc.editor.undoLabel, isNotNull);
    expect(find.textContaining('claude-code'), findsNothing);
    expect(find.text('MCP · 1'), findsOneWidget);

    s.doc.editor.undo();
    await tester.pumpAndSettle();
    expect(graph.nodes.length, before);
    expect(s.canvas.layouts.containsKey(id), isFalse);

    await mcpOn(tester, s, false);
    expect(s.mcp.running, isFalse);
    expect(byKey('studio-mcp'), findsNothing);
  });

  testWidgets('an agent lists and renames chats over MCP, once the owner '
      'lets it', (tester) async {
    final penang = SavedChat(
      id: '20261224-090500-aaaa',
      created: DateTime(2026, 12, 24, 9, 5),
      name: 'Trip',
      named: true,
      messages: [
        SavedMessage.user('Only between us', at: DateTime(2026, 12, 24, 9, 5)),
      ],
    );
    disk.chats[penang.id] = penang.toText();
    final s = await studio(tester);
    s.showChat();
    await tester.pumpAndSettle();
    await mcpOn(tester, s, true);

    /// One visit of the agent: a client of its own that calls each tool.
    Future<List<CallToolResult>> visit(
      List<(String, Map<String, dynamic>)> calls,
    ) async {
      final got = <CallToolResult>[];
      await tester.runAsync(
        () => HttpOverrides.runWithHttpOverrides(() async {
          final c = McpClient(
            const Implementation(name: 'claude-code', version: '2.0.0'),
            options: const McpClientOptions(protocol: McpProtocol.stable),
          );
          await c.connect(
            StreamableHttpClientTransport(
              Uri.parse('http://127.0.0.1:${s.mcp.port}/mcp'),
              opts: StreamableHttpClientTransportOptions(
                requestInit: {
                  'headers': {'Authorization': 'Bearer ${s.mcpToken}'},
                },
              ),
            ),
          );
          final names = [for (final t in (await c.listTools()).tools) t.name];
          expect(names, containsAll(['get_graph', 'list_chats']));
          for (final (name, args) in calls) {
            got.add(
              await c.callTool(CallToolRequest(name: name, arguments: args)),
            );
          }
          await c.close();
        }, _RealHttp()),
      );
      await tester.pumpAndSettle();
      return got;
    }

    String text(CallToolResult r) => (r.content.single as TextContent).text;
    final rename = (
      'rename_chat',
      {'id': penang.id, 'title': 'Penang by train'},
    );

    // MCP is on for the canvas, and the chats are still closed.
    for (final r in await visit([('list_chats', {}), rename])) {
      expect(r.isError, isTrue);
      expect(text(r), contains('chats_off'));
      expect(text(r), isNot(contains('Trip')));
    }
    expect(s.chats.byId(penang.id)!.name, 'Trip');

    s.settings.change('chat.agent_access', true, author: Author.owner);
    final [list, done] = await visit([('list_chats', {}), rename]);
    expect(text(list), contains('"title":"Trip"'));
    expect(text(list), contains(penang.id));
    expect(text(list), isNot(contains('between us')));
    expect(done.isError, isFalse);
    expect(find.text('Renamed by claude-code'), findsOneWidget);
    expect(disk.chats[penang.id], contains('"name": "Penang by train"'));
    await tester.tap(byKey('chat-rename-undo-${penang.id}'));
    await tester.pumpAndSettle();
    expect(s.chats.byId(penang.id)!.name, 'Trip');

    // Read only: it may list them, not rename them.
    s.settings.change('mcp.access', 'read_only', author: Author.owner);
    await tester.pumpAndSettle();
    final [still] = await visit([('list_chats', {})]);
    expect(still.isError, isFalse);
    expect(s.chats.byId(penang.id)!.name, 'Trip');
    await mcpOn(tester, s, false);
  });

  testWidgets('the token is kept, and New token replaces it', (tester) async {
    disk.mcpToken = 'kept-token-from-last-time';
    final s = await studio(tester);
    await mcpOn(tester, s, true);
    expect(s.mcpToken, 'kept-token-from-last-time');
    await tester.tap(byKey('studio-mcp'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('mcp-new-token'));
    await tester.pumpAndSettle();
    expect(s.mcpToken, isNot('kept-token-from-last-time'));
    expect(disk.mcpToken, s.mcpToken);
    expect(
      tester.widget<SelectableText>(byKey('mcp-command')).data,
      contains(s.mcpToken),
    );
    await tester.tap(byKey('mcp-close'));
    await tester.pumpAndSettle();
    await mcpOn(tester, s, false);
  });

  testWidgets('an agent turning MCP on is only a proposal', (tester) async {
    final s = await studio(tester);
    final r = await s.mcp.tools.call('change_setting', {
      'key': 'mcp.enabled',
      'value': true,
    }, author: const Author.mcp('agent'));
    expect(r.data!['proposed'], isA<int>());
    expect(s.settings.value('mcp.enabled'), isFalse);
    expect(s.mcp.running, isFalse);
  });

  testWidgets('a run an agent asks for waits for the owner', (tester) async {
    final s = await studio(tester);
    const agent = Author.mcp('claude-code');

    var asked = s.mcp.tools.call('run_graph', {}, author: agent);
    await tester.pumpAndSettle();
    expect(byKey('mcp-run-dialog'), findsOneWidget);
    expect(find.textContaining('claude-code asks to run'), findsOneWidget);
    await tester.tap(byKey('mcp-run-no'));
    await tester.pumpAndSettle();
    expect((await asked).data!['outcome'], 'declined');
    expect(chat.calls, isEmpty);

    asked = s.mcp.tools.call('run_graph', {}, author: agent);
    await tester.pumpAndSettle();
    await tester.pump(LateButton.wait);
    await tester.tap(byKey('mcp-run-yes'));
    await tester.pump();
    await tester.pump();
    expect(chat.calls, hasLength(1));
    chat.answer('Hello there, friend, from here.');
    await tester.pumpAndSettle();
    final r = (await asked).data!;
    expect(r['outcome'], 'done');
    expect(r['outputs'], {'n4': 'Hello there, friend, from here.'});
  });

  testWidgets('private text of a run waits for a second yes', (tester) async {
    final s = await studio(tester);
    for (final yes in [false, true]) {
      final asked = s.workspace.host.askAgentOutput!(
        const Author.mcp('claude-code'),
        ['n4'],
      );
      await tester.pumpAndSettle();
      expect(find.text('Give private text to claude-code?'), findsOneWidget);
      expect(find.textContaining('the AI model it uses'), findsOneWidget);
      if (yes) {
        await tester.pump(LateButton.wait);
        await tester.tap(byKey('mcp-output-yes'));
      } else {
        // Enter alone never sends it.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      }
      await tester.pumpAndSettle();
      expect(await asked, yes);
    }
  });
}
