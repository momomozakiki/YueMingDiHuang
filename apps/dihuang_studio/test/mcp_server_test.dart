import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/mcp_server.dart';
import 'package:dihuang_studio/starter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';

NodeTypeRegistry _types() {
  final r = NodeTypeRegistry()..register(connectionNodeType());
  for (final t in agentNodeTypes()) {
    r.register(t);
  }
  return r;
}

void main() {
  late GraphEditor editor;
  late StudioMcpServer server;
  var limits = const McpLimits(enabled: true);
  var token = newMcpToken();
  final clients = <McpClient>[];

  setUp(() async {
    editor = GraphEditor(Graph(), _types());
    limits = const McpLimits(enabled: true);
    token = newMcpToken();
    server = StudioMcpServer(
      tools: CanvasTools(editor: () => editor, connections: () => []),
      limits: () => limits,
      token: () => token,
    );
    await server.start(0);
    expect(server.running, isTrue, reason: server.error);
  });

  tearDown(() async {
    for (final c in clients) {
      await c.close();
    }
    clients.clear();
    await server.stop();
  });

  Uri url() => Uri.parse('http://127.0.0.1:${server.port}/mcp');

  Future<McpClient> connect({
    String? bearer,
    String name = 'test-agent',
  }) async {
    final c = McpClient(
      Implementation(name: name, version: '1.0.0'),
      options: const McpClientOptions(protocol: McpProtocol.stable),
    );
    final t = StreamableHttpClientTransport(
      url(),
      opts: StreamableHttpClientTransportOptions(
        requestInit: {
          'headers': {'Authorization': 'Bearer ${bearer ?? token}'},
        },
      ),
    );
    await c.connect(t);
    clients.add(c);
    return c;
  }

  Future<Map<String, dynamic>> call(
    McpClient c,
    String name, [
    Map<String, dynamic> args = const {},
  ]) async {
    final r = await c.callTool(CallToolRequest(name: name, arguments: args));
    final text = (r.content.single as TextContent).text;
    return jsonDecode(text) as Map<String, dynamic>;
  }

  test('a real MCP client lists the tools and builds a graph', () async {
    final c = await connect();
    final tools = (await c.listTools()).tools.map((t) => t.name).toSet();
    expect(tools, containsAll(['get_graph', 'edit_graph', 'add_link']));
    final events = <GraphEvent>[];
    editor.events.listen(events.add);
    final r = await call(c, 'edit_graph', {
      'commands': [
        {'op': 'add_node', 'type': promptNodeTypeId},
        {'op': 'add_node', 'type': outputNodeTypeId},
        {
          'op': 'add_link',
          'from_node': '@1',
          'from_socket': 'text',
          'to_node': '@2',
          'to_socket': 'text',
        },
      ],
    });
    expect(r['ok'], isTrue, reason: '$r');
    expect(editor.graph.nodes.keys, ['n1', 'n2']);
    expect(editor.graph.links, hasLength(1));
    // One undo step, named after the agent as it introduced itself.
    expect(events.single.author, const Author.mcp('test-agent'));
    expect(server.clients, ['test-agent']);
    editor.undo();
    expect(editor.graph.nodes, isEmpty);
  });

  test('a refused edit comes back as an error and changes nothing', () async {
    final c = await connect();
    final raw = await c.callTool(
      const CallToolRequest(name: 'add_node', arguments: {'type': 'nope'}),
    );
    expect(raw.isError, isTrue);
    final r = jsonDecode((raw.content.single as TextContent).text) as Map;
    expect(r['error'], 'unknown_type');
    expect(editor.graph.nodes, isEmpty);
  });

  test('a wrong or missing token is turned away', () async {
    await expectLater(connect(bearer: 'wrong'), throwsA(anything));
    final http = HttpClient();
    final req = await http.postUrl(url());
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'}));
    final res = await req.close();
    expect(res.statusCode, anyOf(401, 403));
    await res.drain<void>();
    http.close();
    expect(editor.graph.nodes, isEmpty);
  });

  test('another Host name is refused even with the token', () async {
    final http = HttpClient();
    final req = await http.postUrl(url());
    req.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..set(HttpHeaders.acceptHeader, 'application/json, text/event-stream')
      ..host = 'evil.example';
    req.write(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'}));
    final res = await req.close();
    expect(res.statusCode, greaterThanOrEqualTo(400));
    await res.drain<void>();
    http.close();
  });

  test('it listens on this PC only', () async {
    final other = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final outside = [
      for (final i in other)
        for (final a in i.addresses)
          if (!a.isLoopback) a,
    ];
    for (final a in outside) {
      await expectLater(
        Socket.connect(a, server.port!, timeout: const Duration(seconds: 2)),
        throwsA(isA<SocketException>()),
      );
    }
  });

  test('a new token locks out the old one', () async {
    final old = token;
    token = newMcpToken();
    await expectLater(connect(bearer: old), throwsA(anything));
    final c = await connect();
    expect((await call(c, 'get_graph'))['ok'], isTrue);
  });

  test('read-only access hides and refuses edits', () async {
    limits = const McpLimits(enabled: true, readOnly: true);
    final c = await connect();
    final tools = (await c.listTools()).tools.map((t) => t.name).toSet();
    expect(tools, isNot(contains('add_node')));
    expect(tools, contains('get_graph'));
  });

  test('the per-minute cap applies over MCP', () async {
    limits = const McpLimits(enabled: true, requestsPerMinute: 2);
    final c = await connect();
    expect((await call(c, 'get_graph'))['ok'], isTrue);
    expect((await call(c, 'get_graph'))['ok'], isTrue);
    expect((await call(c, 'get_graph'))['error'], 'too_many_calls');
  });

  test('the starter graph can be built over MCP and checked', () async {
    final c = await connect();
    final want = starterEditor(_types()).graph;
    final r = await call(c, 'edit_graph', {
      'commands': [
        for (final n in want.nodesInOrder)
          {
            'op': 'add_node',
            'type': n.typeId,
            'x': n.position.x,
            'y': n.position.y,
            'settings': n.settings,
          },
        for (final l in want.linksInOrder)
          {
            'op': 'add_link',
            'from_node': l.from.node,
            'from_socket': l.from.socket,
            'to_node': l.to.node,
            'to_socket': l.to.socket,
          },
      ],
    });
    expect(r['ok'], isTrue, reason: '$r');
    expect(
      jsonEncode(editor.graph.nodesInOrder.map((n) => n.toJson()).toList()),
      // The same nodes, and the text says that the agent wrote it.
      jsonEncode([
        for (final n in want.nodesInOrder)
          (n.typeId == promptNodeTypeId
                  ? n.copyWith(
                      writers: const {'text': Author.mcp('test-agent')},
                    )
                  : n)
              .toJson(),
      ]),
    );
    final check = await call(c, 'check_graph');
    // The starter's Connection node picks nothing yet.
    expect(check['can_run'], isFalse);
  });

  test('stop closes the port', () async {
    final port = server.port!;
    await server.stop();
    expect(server.running, isFalse);
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
  });

  // Audit BUG-3: the "Connected" list kept every agent that ever called,
  // even after it left.
  test('an agent that ends its session drops off the list', () async {
    final c = McpClient(
      const Implementation(name: 'leaving-agent', version: '1.0.0'),
      // The older protocol keeps a session, which the agent then ends.
      options: const McpClientOptions(protocol: McpProtocol.legacy),
    );
    final t = StreamableHttpClientTransport(
      url(),
      opts: StreamableHttpClientTransportOptions(
        requestInit: {
          'headers': {'Authorization': 'Bearer $token'},
        },
      ),
    );
    await c.connect(t);
    await call(c, 'get_graph');
    expect(server.clients, ['leaving-agent']);
    await t.terminateSession();
    await c.close();
    for (var i = 0; i < 50 && server.clients.isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(server.clients, isEmpty);
  });

  test('an agent without a session drops off after it stops calling', () async {
    var now = DateTime(2026, 12, 15, 12);
    final changes = <List<String>>[];
    late StudioMcpServer timed;
    timed = StudioMcpServer(
      tools: CanvasTools(editor: () => editor, connections: () => []),
      limits: () => limits,
      token: () => token,
      clock: () => now,
      onChange: () => changes.add(timed.clients),
    );
    await server.stop();
    server = timed;
    await server.start(0);
    final c = await connect(name: 'quiet-agent');
    await call(c, 'get_graph');
    expect(server.clients, ['quiet-agent']);
    now = now.add(StudioMcpServer.seenWindow - const Duration(seconds: 1));
    expect(server.clients, ['quiet-agent']);
    now = now.add(const Duration(seconds: 2));
    expect(server.clients, isEmpty);
    await call(c, 'get_graph');
    expect(server.clients, ['quiet-agent']);
    expect(changes.last, ['quiet-agent']);
  });

  test('the Claude Code command names the port and token', () {
    expect(
      claudeCodeCommand(47821, 'abc'),
      'claude mcp add --transport http dihuang '
      'http://127.0.0.1:47821/mcp --header "Authorization: Bearer abc"',
    );
    expect(sameToken('abc', 'abc'), isTrue);
    expect(sameToken('abd', 'abc'), isFalse);
    expect(sameToken('ab', 'abc'), isFalse);
    expect(sameToken('', ''), isFalse);
    expect(newMcpToken(), hasLength(43));
    expect(newMcpToken(), isNot(newMcpToken()));
  });
}
