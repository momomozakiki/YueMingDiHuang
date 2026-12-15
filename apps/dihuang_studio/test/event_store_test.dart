import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/event_store.dart';
import 'package:dihuang_studio/mcp_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';

// Audit PERF-1: the MCP server kept every message it sent for as long as
// the studio ran.

/// The library's store, counting what it holds.
class _CountingStore extends InMemoryEventStore {
  int events = 0, bytes = 0;
  @override
  Future<EventId> storeEvent(StreamId streamId, JsonRpcMessage message) {
    events++;
    bytes += utf8.encode(jsonEncode(message.toJson())).length;
    return super.storeEvent(streamId, message);
  }
}

JsonRpcMessage _note(int i) =>
    JsonRpcNotification(method: 'note', params: {'i': i});

NodeTypeRegistry _types() {
  final r = NodeTypeRegistry()..register(connectionNodeType());
  for (final t in agentNodeTypes()) {
    r.register(t);
  }
  return r;
}

void main() {
  Future<(StudioMcpServer, McpClient)> serve(EventStore store) async {
    final editor = GraphEditor(Graph(), _types());
    for (var i = 0; i < 40; i++) {
      editor.applyOne(AddNode(promptNodeTypeId, CanvasPoint(i * 300.0, 0)));
    }
    final token = newMcpToken();
    final server = StudioMcpServer(
      tools: CanvasTools(editor: () => editor, connections: () => []),
      limits: () => const McpLimits(enabled: true, requestsPerMinute: 10000),
      token: () => token,
      eventStore: store,
    );
    await server.start(0);
    final c = McpClient(
      const Implementation(name: 'busy-agent', version: '1.0.0'),
      options: const McpClientOptions(protocol: McpProtocol.legacy),
    );
    await c.connect(
      StreamableHttpClientTransport(
        Uri.parse('http://127.0.0.1:${server.port}/mcp'),
        opts: StreamableHttpClientTransportOptions(
          requestInit: {
            'headers': {'Authorization': 'Bearer $token'},
          },
        ),
      ),
    );
    return (server, c);
  }

  Future<void> calls(McpClient c, int n) async {
    for (var i = 0; i < n; i++) {
      await c.callTool(const CallToolRequest(name: 'get_graph'));
    }
  }

  test('the library store keeps every message: the measurement', () async {
    final store = _CountingStore();
    final (server, c) = await serve(store);
    await calls(c, 300);
    await c.close();
    await server.stop();
    // ignore: avoid_print
    print(
      'InMemoryEventStore after 300 get_graph calls on a 40-node graph: '
      '${store.events} messages, ${store.bytes ~/ 1024} KB, none dropped',
    );
    expect(store.events, greaterThanOrEqualTo(300));
  });

  test('the studio keeps at most its limit of messages', () async {
    final store = BoundedEventStore(limit: 50);
    final (server, c) = await serve(store);
    await calls(c, 300);
    expect(store.length, lessThanOrEqualTo(50));
    // And it still works after dropping the old ones.
    final r = await c.callTool(const CallToolRequest(name: 'get_graph'));
    expect(r.isError, isNot(true));
    await c.close();
    await server.stop();
  });

  test('the studio uses a bounded store unless told otherwise', () {
    final server = StudioMcpServer(
      tools: CanvasTools(
        editor: () => GraphEditor(Graph(), _types()),
        connections: () => [],
      ),
      limits: () => const McpLimits(enabled: true),
      token: () => 't',
    );
    expect(server.eventStore, isA<BoundedEventStore>());
  });

  group('BoundedEventStore', () {
    test('replays what came after an event, on its own stream only', () async {
      final s = BoundedEventStore(limit: 10);
      final a1 = await s.storeEvent('a', _note(1));
      await s.storeEvent('b', _note(2));
      final a3 = await s.storeEvent('a', _note(3));
      final a4 = await s.storeEvent('a', _note(4));
      final sent = <String>[];
      final stream = await s.replayEventsAfter(
        a1,
        send: (id, _) async => sent.add(id),
      );
      expect(stream, 'a');
      expect(sent, [a3, a4]);
    });

    test('drops the oldest past the limit', () async {
      final s = BoundedEventStore(limit: 3);
      final first = await s.storeEvent('a', _note(1));
      for (var i = 2; i <= 5; i++) {
        await s.storeEvent(i.isEven ? 'a' : 'b', _note(i));
      }
      expect(s.length, 3);
      expect(
        () => s.replayEventsAfter(first, send: (_, _) async {}),
        throwsStateError,
      );
    });

    test('event ids are plain visible text', () async {
      final s = BoundedEventStore();
      final id = await s.storeEvent('a', _note(1));
      expect(id, matches(RegExp(r'^[0-9]+$')));
    });
  });
}
