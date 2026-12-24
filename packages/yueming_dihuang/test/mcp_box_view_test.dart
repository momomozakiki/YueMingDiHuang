import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'support.dart';

String d(String s) => s.padRight(64, '0');
KnownTool tool(String name, {bool reads = true, String look = 'a'}) =>
    KnownTool(
      name: name,
      about: 'About $name',
      readOnly: reads,
      digest: d(look),
    );

const docs = ToolServer(
  id: 'docs',
  name: 'Docs',
  kind: 'other',
  address: 'https://example.com/mcp',
  label: DataLabel.public,
);

class Session implements ToolSession {
  Session(this.server);
  final ToolServer server;
  @override
  List<OfferedTool> get offered => [
    for (final t in server.tools) OfferedTool(t, t.about, const {}),
  ];
  @override
  Future<ToolAnswer> call(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) async => ToolAnswer('$name gave ${time.inSeconds}');
  @override
  Future<void> close() async {}
}

class World {
  World(List<ToolServer> servers) {
    for (final s in servers) {
      expect(library.add(s, localAnyHost: false), isEmpty);
    }
    connections.add(
      Connection(
        id: 'm',
        name: 'Model',
        engine: 'test',
        hosted: false,
        baseUrl: 'http://127.0.0.1:1',
        models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
        model: 'm1',
      ),
      localAnyHost: false,
    );
  }
  final library = ServerLibrary();
  final connections = ConnectionLibrary();
  final settings = SettingsStore(coreSettings);
  final managed = <String>[];
  final asked = <ToolAsk>[];
  final replies = <ChatResult>[];
  late final WorkspaceController w;

  Map<String, Object?> get box => w.doc.editor.graph.nodes['n1']!.settings;
  Map<String, String> get ticks => pickedTools(box['tools']);

  Future<void> pump(WidgetTester tester) async {
    w = WorkspaceController(
      DihuangHost(
        settings: settings,
        connections: connections,
        approve: (_) async => true,
        servers: ServerAccess(
          library: library,
          open: (s) async => Session(library.byId(s.id)!),
          ask: (a, _) async {
            asked.add(a);
            return true;
          },
          problem: (_) => null,
        ),
        chat: (
          c,
          request, {
          limits = const ChatLimits(),
          readEnvironment,
          onPiece,
          stop,
        }) async => replies.removeAt(0),
      ),
    );
    addTearDown(w.dispose);
    w.library = false;
    w.doc.editor.applyOne(
      const AddNode(mcpBoxNodeTypeId, CanvasPoint(200, 80)),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: NodeCanvas(
          controller: w.canvas,
          showMinimap: false,
          onManageConnections: () => managed.add('connections'),
          onManageServers: () => managed.add('servers'),
        ),
      ),
    );
  }
}

Finder key(String k) => find.byKey(ValueKey(k));
Future<void> tapKey(WidgetTester t, String k) async =>
    click(t, t.getCenter(key(k)));
Finder within(String k, String text) =>
    find.descendant(of: key(k), matching: find.textContaining(text));

void main() {
  testWidgets('picking a server ticks what only reads, in one undo step', (
    tester,
  ) async {
    final x = World([
      docs.copyWith(
        readOnly: false,
        tools: [tool('look'), tool('write', reads: false)],
      ),
      docs.copyWith(id: 'more', name: 'More', tools: [tool('find')]),
    ]);
    await x.pump(tester);
    expect(find.text('Pick a server to see its tools.'), findsOneWidget);
    await tapKey(tester, 'connection-server-open');
    expect(find.text('Pick an MCP server'), findsOneWidget);
    await tapKey(tester, 'picker-docs');
    expect(x.box['server'], 'docs');
    expect(x.ticks, {'look': d('a')});
    expect(key('ticked-look'), findsOneWidget);
    expect(key('ticked-write'), findsNothing);
    expect(within('tool-write', 'asks you each time'), findsOneWidget);

    await tapKey(tester, 'tool-write');
    expect(x.ticks.keys, {'look', 'write'});
    // Picking the same one again keeps the ticks.
    await tapKey(tester, 'connection-server-open');
    await tapKey(tester, 'picker-docs');
    expect(x.ticks.keys, {'look', 'write'});
    await tapKey(tester, 'tool-look');
    expect(x.ticks.keys, {'write'});

    await tapKey(tester, 'connection-server-more');
    expect(x.box['server'], 'more');
    expect(x.ticks.keys, {'find'});
    x.w.canvas.undo();
    await tester.pump();
    expect(x.box['server'], 'docs');
    expect(x.ticks.keys, {'write'});
  });

  testWidgets('a tool that changed, is gone or isn\'t allowed says so', (
    tester,
  ) async {
    final x = World([
      docs.copyWith(tools: [tool('look'), tool('old')]),
    ]);
    await x.pump(tester);
    await tapKey(tester, 'connection-server-more');
    x.library.change(
      docs.copyWith(
        tools: [
          tool('look', look: 'b'),
          tool('write', reads: false),
        ],
      ),
      localAnyHost: false,
    );
    await tester.pump();
    expect(x.ticks, {'look': d('a'), 'old': d('a')});
    expect(within('tool-look', 'changed; read it'), findsOneWidget);
    expect(within('tool-write', 'this server is read only'), findsOneWidget);
    await tapKey(tester, 'tool-write');
    expect(x.ticks, hasLength(2), reason: 'it can\'t be ticked');
    await tapKey(tester, 'tool-look');
    expect(x.ticks['look'], d('b'));
    expect(key('ticked-look'), findsOneWidget);
    await tester.drag(key('tool-write'), const Offset(0, -60));
    await tester.pump();
    expect(within('tool-old', 'gone from the server'), findsOneWidget);
    await tapKey(tester, 'tool-old');
    expect(x.ticks.keys, {'look'});
    expect(key('tool-old'), findsNothing);
  });

  testWidgets('with no servers it says where to add one', (tester) async {
    final x = World([]);
    await x.pump(tester);
    await tapKey(tester, 'connection-server-open');
    expect(within('picker-empty', 'No MCP servers yet'), findsOneWidget);
    await tapKey(tester, 'picker-manage');
    expect(x.managed, ['servers']);
    x.library.add(docs, localAnyHost: false);
    await tester.pump();
    await tapKey(tester, 'connection-server-more');
    expect(find.textContaining('No tools known yet'), findsOneWidget);
  });

  testWidgets('a run uses the box, with the limits in Settings', (
    tester,
  ) async {
    final x = World([
      docs.copyWith(tools: [tool('look')]),
    ]);
    await x.pump(tester);
    await tapKey(tester, 'connection-server-more');
    x.settings.change('tools.call_seconds', 7, author: Author.owner);
    x.w.doc.editor.apply([
      const AddNode(
        promptNodeTypeId,
        CanvasPoint(0, 400),
        settings: {'text': 'Hi'},
      ),
      const AddNode(
        connectionNodeTypeId,
        CanvasPoint(0, 700),
        settings: {'connection': 'm'},
      ),
      const AddNode(agentNodeTypeId, CanvasPoint(500, 80)),
      const AddNode(outputNodeTypeId, CanvasPoint(900, 80)),
      const AddLink(SocketRef('n2', 'text'), SocketRef('n4', 'prompt')),
      const AddLink(
        SocketRef('n3', 'connection'),
        SocketRef('n4', 'connection'),
      ),
      const AddLink(SocketRef('n1', 'tools'), SocketRef('n4', 'tools')),
      const AddLink(SocketRef('n4', 'reply'), SocketRef('n5', 'text')),
    ]);
    x.replies.addAll([
      const ChatResult.ok(
        content: '',
        toolCalls: [ChatToolCall('c', 'look', '{}')],
      ),
      const ChatResult.ok(content: 'Done with it'),
    ]);
    final r = await tester.runAsync(x.w.run);
    await tester.pump();
    expect(r!.outcome, RunOutcome.done, reason: r.message);
    expect(x.w.allRunStates['n5']!.text, 'Done with it');
    expect(key('run-n1-done'), findsOneWidget);
    // An agent's check sees the same servers.
    final check = await x.w.tools().call(
      'check_graph',
      const {},
      author: const Author.mcp('X'),
    );
    expect(check.toJson()['can_run'], isTrue, reason: '${check.toJson()}');
    final list = await x.w.tools().call(
      'list_connections',
      const {},
      author: const Author.mcp('X'),
    );
    expect('${list.toJson()}', contains('{id: docs, name: Docs}'));
    expect('${list.toJson()}', isNot(contains('example.com')));
  });

  testWidgets('a node for one tool takes one tick', (tester) async {
    final x = World([
      docs.copyWith(tools: [tool('look'), tool('find')]),
    ]);
    await x.pump(tester);
    x.w.doc.editor.apply([
      const RemoveItems(nodes: ['n1']),
      const AddNode(mcpToolNodeTypeId, CanvasPoint(200, 80)),
    ]);
    await tester.pump();
    Map<String, String> ticks() =>
        pickedTools(x.w.doc.editor.graph.nodes['n2']!.settings['tools']);
    await tapKey(tester, 'connection-server-more');
    expect(ticks(), isEmpty);
    await tapKey(tester, 'tool-look');
    await tapKey(tester, 'tool-find');
    expect(ticks().keys, ['find']);
    await tapKey(tester, 'tool-find');
    expect(ticks(), isEmpty);
  });

  test('without servers the box can\'t be added, but a file opens', () {
    expect(coreNodeTypes(servers: false)[mcpBoxNodeTypeId]!.hidden, isTrue);
    expect(coreNodeTypes()[mcpBoxNodeTypeId]!.hidden, isFalse);
  });
}
