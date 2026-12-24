import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

const _list = ModelListSpec(path: '/v1/models', list: 'data', id: 'id');

final _keyName = ['PAID', 'API', 'KEY'].join('_');

final _connections = [
  Connection(
    id: 'eng',
    name: 'Engine',
    engine: 'test',
    hosted: false,
    baseUrl: 'http://127.0.0.1:1',
    models: _list,
    model: 'm1',
  ),
  Connection(
    id: 'cloud',
    name: 'Cloud',
    engine: 'test',
    hosted: true,
    baseUrl: 'https://api.example.com',
    models: _list,
    model: 'm2',
    credentialRef: _keyName,
  ),
];

NodeTypeRegistry _registry() {
  final r = NodeTypeRegistry()..register(connectionNodeType());
  for (final t in [...agentNodeTypes(), ...subgraphNodeTypes()]) {
    r.register(t);
  }
  return r;
}

const _agent = Author.mcp('claude-code');

void main() {
  late GraphEditor editor;
  late SettingsStore settings;
  late CanvasTools tools;
  late List<GraphEvent> events;

  setUp(() {
    editor = GraphEditor(Graph(), _registry());
    events = [];
    editor.events.listen(events.add);
    settings = SettingsStore(coreSettings);
    tools = CanvasTools(
      editor: () => editor,
      connections: () => _connections,
      settings: settings,
      readEnvironment: (_) => null,
    );
  });

  Future<ToolResult> call(
    String name, [
    Map<String, Object?> args = const {},
    bool readOnly = false,
  ]) => tools.call(name, args, author: _agent, readOnly: readOnly);

  /// The starter graph from empty, in one call.
  Future<ToolResult> buildStarter() => call('edit_graph', {
    'commands': [
      {
        'op': 'add_node',
        'type': promptNodeTypeId,
        'x': 80,
        'y': 80,
        'settings': {'text': 'Say hello'},
      },
      {
        'op': 'add_node',
        'type': connectionNodeTypeId,
        'x': 80,
        'y': 300,
        'settings': {'connection': 'eng'},
      },
      {'op': 'add_node', 'type': agentNodeTypeId, 'x': 400, 'y': 160},
      {'op': 'add_node', 'type': outputNodeTypeId, 'x': 720, 'y': 120},
      {
        'op': 'add_link',
        'from_node': '@1',
        'from_socket': 'text',
        'to_node': '@3',
        'to_socket': 'prompt',
      },
      {
        'op': 'add_link',
        'from_node': '@2',
        'from_socket': 'connection',
        'to_node': '@3',
        'to_socket': 'connection',
      },
      {
        'op': 'add_link',
        'from_node': '@3',
        'from_socket': 'reply',
        'to_node': '@4',
        'to_socket': 'text',
      },
    ],
    'label': 'Build a chat',
  });

  group('tool list', () {
    test('every tool has a name, a description and an object schema', () {
      final specs = tools.specs();
      expect(specs.map((s) => s.name).toSet(), hasLength(specs.length));
      for (final s in specs) {
        expect(s.name, matches(RegExp(r'^[a-z_]+$')));
        expect(s.description, isNotEmpty);
        expect(s.inputSchema['type'], 'object');
        // A schema must survive JSON as is, since MCP sends it as JSON.
        expect(jsonDecode(jsonEncode(s.inputSchema)), s.inputSchema);
      }
      expect(specs.map((s) => s.name), isNot(contains('run_graph')));
    });

    test('read-only lists only tools that change nothing', () {
      final names = tools.specs(readOnly: true).map((s) => s.name).toSet();
      expect(names, {
        'list_node_types',
        'list_connections',
        'get_graph',
        'check_graph',
        'get_settings',
      });
    });

    test('without a settings store the app settings tools are left out', () {
      final t = CanvasTools(editor: () => editor, connections: () => []);
      final names = t.specs().map((s) => s.name);
      expect(names, contains('set_setting'));
      expect(names, isNot(contains('get_settings')));
      expect(names, isNot(contains('change_setting')));
    });
  });

  group('reading', () {
    test('list_node_types gives sockets and settings', () async {
      final r = await call('list_node_types');
      expect(r.ok, isTrue);
      final types = (r.data!['types'] as List).cast<Map<String, Object?>>();
      final agent = types.firstWhere((t) => t['type'] == agentNodeTypeId);
      expect(
        (agent['inputs'] as List).map((s) => (s as Map)['key']),
        containsAll(['prompt', 'connection']),
      );
      expect((agent['outputs'] as List).map((s) => (s as Map)['key']), [
        'reply',
      ]);
    });

    test('list_connections gives names and ids, never a key', () async {
      final r = await call('list_connections');
      final text = jsonEncode(r.toJson());
      expect(r.data!['connections'], [
        {'id': 'eng', 'name': 'Engine', 'hosted': false, 'model': 'm1'},
        {'id': 'cloud', 'name': 'Cloud', 'hosted': true, 'model': 'm2'},
      ]);
      expect(text, isNot(contains(_keyName)));
      expect(text, isNot(contains('credential')));
      expect(text, isNot(contains('http')));
    });

    test('get_graph gives nodes with their settings and links', () async {
      await buildStarter();
      final g = (await call('get_graph')).data!;
      final nodes = (g['nodes'] as List).cast<Map<String, Object?>>();
      expect(nodes.map((n) => n['id']), ['n1', 'n2', 'n3', 'n4']);
      expect(nodes.first['settings'], {'text': 'Say hello'});
      // Defaults show too, so an agent sees what a node will do.
      expect((nodes[2]['settings'] as Map).keys, contains('instructions'));
      expect(g['links'], hasLength(3));
      expect((g['links'] as List).first, {
        'id': 'l1',
        'from': ['n1', 'text'],
        'to': ['n3', 'prompt'],
      });
    });

    test(
      'check_graph lists problems with their nodes, sending nothing',
      () async {
        await call('add_node', {'type': outputNodeTypeId});
        final r = (await call('check_graph')).data!;
        expect(r['can_run'], isFalse);
        expect(r['problems'], isNotEmpty);
        await call('remove', {
          'nodes': ['n1'],
        });
        await buildStarter();
        final ok = (await call('check_graph')).data!;
        expect(ok['can_run'], isTrue);
        expect(ok['order'], isNotEmpty);
      },
    );

    test('check_graph names a missing key variable, not its value', () async {
      await buildStarter();
      await call('set_setting', {
        'node': 'n2',
        'key': 'connection',
        'value': 'cloud',
      });
      final r = await call('check_graph');
      expect(r.data!['can_run'], isFalse);
      expect(jsonEncode(r.toJson()), contains(_keyName));
    });
  });

  group('editing', () {
    test('edit_graph builds the starter graph as one undo step', () async {
      final r = await buildStarter();
      expect(r.ok, isTrue, reason: '${r.message}');
      expect(r.data!['nodes'], ['n1', 'n2', 'n3', 'n4']);
      expect(editor.graph.nodes, hasLength(4));
      expect(editor.graph.links, hasLength(3));
      expect(editor.undoDepth, 1);
      expect(editor.undoLabel, 'Build a chat');
      expect(events.single.author, _agent);
      editor.undo();
      expect(editor.graph.nodes, isEmpty);
      expect(editor.graph.links, isEmpty);
    });

    test('"@k" counts from the next node id, not from n1', () async {
      await call('add_node', {'type': promptNodeTypeId});
      final r = await buildStarter();
      expect(r.data!['nodes'], ['n2', 'n3', 'n4', 'n5']);
      expect(
        editor.graph.links.values.first.from,
        const SocketRef('n2', 'text'),
      );
      expect(
        editor.graph.links.values.first.to,
        const SocketRef('n4', 'prompt'),
      );
    });

    test('"@k" is only a node id: it stays as text in settings', () async {
      final r = await call('edit_graph', {
        'commands': [
          {
            'op': 'add_node',
            'type': promptNodeTypeId,
            'settings': {'text': '@1'},
          },
          {'op': 'set_title', 'node': '@1', 'title': '@1'},
        ],
      });
      expect(r.ok, isTrue);
      expect(editor.graph.nodes['n1']!.settings['text'], '@1');
      expect(editor.graph.nodes['n1']!.title, '@1');
    });

    test('a bad batch changes nothing and says why', () async {
      final before = editor.sequence;
      final r = await call('edit_graph', {
        'commands': [
          {'op': 'add_node', 'type': promptNodeTypeId},
          {'op': 'add_node', 'type': outputNodeTypeId},
          {
            'op': 'add_link',
            'from_node': '@1',
            'from_socket': 'text',
            'to_node': '@2',
            'to_socket': 'nope',
          },
        ],
      });
      expect(r.ok, isFalse);
      expect(r.code, 'no_socket');
      expect(r.message, contains('"nope"'));
      expect(editor.graph.nodes, isEmpty);
      expect(editor.sequence, before);
      expect(editor.canUndo, isFalse);
      expect(events, isEmpty);
      // The next node still gets n1: a refused batch takes no ids.
      final ok = await call('add_node', {'type': promptNodeTypeId});
      expect(ok.data!['id'], 'n1');
    });

    test('a placeholder that names no earlier node is refused', () async {
      final r = await call('edit_graph', {
        'commands': [
          {'op': 'set_title', 'node': '@1', 'title': 'x'},
        ],
      });
      expect(r.code, 'bad_arguments');
      expect(r.message, contains('@1'));
      final r2 = await call('edit_graph', {
        'commands': [
          {'op': 'explode'},
        ],
      });
      expect(r2.code, 'bad_arguments');
      expect(r2.message, contains('"op" must be'));
    });

    test('add_node without a place goes right of the graph', () async {
      await call('add_node', {'type': promptNodeTypeId, 'x': 100, 'y': 50});
      final r = await call('add_node', {'type': outputNodeTypeId});
      final placed = editor.graph.nodes[r.data!['id']]!.position;
      expect(placed.y, 50);
      expect(placed.x, 100 + NodeMetrics.width + 80);
      final first = await CanvasTools(
        editor: () => GraphEditor(Graph(), _registry()),
        connections: () => [],
      ).call('add_node', {'type': outputNodeTypeId}, author: _agent);
      expect(first.ok, isTrue);
    });

    test('each single tool is one undo step by the agent', () async {
      await call('add_node', {'type': promptNodeTypeId});
      await call('add_node', {'type': outputNodeTypeId});
      await call('add_link', {
        'from_node': 'n1',
        'from_socket': 'text',
        'to_node': 'n2',
        'to_socket': 'text',
      });
      await call('set_setting', {'node': 'n1', 'key': 'text', 'value': 'Hi'});
      await call('set_title', {'node': 'n1', 'title': 'Question'});
      await call('move_nodes', {
        'to': {
          'n2': [500, 20],
        },
      });
      await call('remove', {
        'links': ['l1'],
      });
      expect(events, hasLength(7));
      expect(events.every((e) => e.author == _agent), isTrue);
      expect(editor.undoDepth, 7);
      final n1 = editor.graph.nodes['n1']!;
      expect(n1.settings['text'], 'Hi');
      expect(n1.title, 'Question');
      expect(editor.graph.nodes['n2']!.position, const CanvasPoint(500, 20));
      expect(editor.graph.links, isEmpty);
      for (var i = 0; i < 7; i++) {
        editor.undo();
      }
      expect(editor.graph.nodes, isEmpty);
    });

    test('bad arguments change nothing and say why', () async {
      for (final (name, args, code) in [
        ('add_node', <String, Object?>{}, 'bad_arguments'),
        ('add_node', {'type': 'nope'}, 'unknown_type'),
        ('add_node', {'type': promptNodeTypeId, 'x': 'left'}, 'bad_arguments'),
        ('add_node', {'type': promptNodeTypeId, 'title': 5}, 'bad_arguments'),
        ('set_setting', {'node': 'n9', 'key': 'text', 'value': 1}, 'no_node'),
        ('set_setting', {'node': 'n9', 'key': 'text'}, 'bad_arguments'),
        ('move_nodes', {'to': {}}, 'bad_arguments'),
        (
          'move_nodes',
          {
            'to': {'n1': 'here'},
          },
          'bad_arguments',
        ),
        ('remove', <String, Object?>{}, 'bad_arguments'),
        ('edit_graph', {'commands': 'all'}, 'bad_arguments'),
        ('fly', <String, Object?>{}, 'no_tool'),
      ]) {
        final r = await call(name, args);
        expect(r.ok, isFalse, reason: '$name $args');
        expect(r.code, code, reason: '$name $args: ${r.message}');
        expect(r.message, isNotEmpty);
      }
      expect(events, isEmpty);
    });

    test('read-only access refuses every edit', () async {
      final r = await call('add_node', {'type': promptNodeTypeId}, true);
      expect(r.code, 'read_only');
      expect(r.message, contains('mcp.access'));
      expect(editor.graph.nodes, isEmpty);
      expect((await call('get_graph', {}, true)).ok, isTrue);
    });
  });

  group('app settings', () {
    test('get_settings shows the MCP settings, off by default', () async {
      final r = await call('get_settings');
      final list = (r.data!['settings'] as List).cast<Map<String, Object?>>();
      final on = list.firstWhere((s) => s['key'] == 'mcp.enabled');
      expect(on['value'], false);
      expect(on['group'], 'safety');
      expect(McpLimits.of(settings).enabled, isFalse);
    });

    test('a stricter safety value is applied at once', () async {
      final r = await call('change_setting', {
        'key': 'mcp.requests_per_minute',
        'value': 30,
      });
      expect(r.ok, isTrue);
      expect(settings.value('mcp.requests_per_minute'), 30);
      expect(settings.log.last.author, _agent);
    });

    test('a looser safety value only becomes a proposal', () async {
      final r = await call('change_setting', {
        'key': 'mcp.requests_per_minute',
        'value': 5000,
        'reason': 'big build',
      });
      expect(r.ok, isTrue);
      expect(r.data!['proposed'], isA<int>());
      expect(settings.value('mcp.requests_per_minute'), 120);
      expect(settings.proposals.single.value, 5000);
      // No tool approves it: only the owner does, in the studio.
      expect(tools.specs().map((s) => s.name), isNot(contains('approve')));
    });

    test('a wrong value is refused with its limits', () async {
      final r = await call('change_setting', {
        'key': 'mcp.requests_per_minute',
        'value': 0,
      });
      expect(r.code, 'bad_value');
      expect(r.message, contains('from 1 to 10000'));
    });
  });

  group('limits and runs', () {
    test(
      'calls over the per-minute cap are refused until a minute passes',
      () async {
        var now = DateTime(2026, 12, 15, 9);
        final t = CanvasTools(
          editor: () => editor,
          connections: () => [],
          clock: () => now,
        );
        for (var i = 0; i < 3; i++) {
          expect(
            (await t.call('get_graph', {}, author: _agent, perMinute: 3)).ok,
            isTrue,
          );
        }
        final r = await t.call('get_graph', {}, author: _agent, perMinute: 3);
        expect(r.code, 'too_many_calls');
        now = now.add(const Duration(minutes: 1));
        expect(
          (await t.call('get_graph', {}, author: _agent, perMinute: 3)).ok,
          isTrue,
        );
      },
    );

    test(
      'run_graph hands the run to the app with the agent as author',
      () async {
        Author? asked;
        final t = CanvasTools(
          editor: () => editor,
          connections: () => [],
          run: (author) async {
            asked = author;
            return const ToolResult.ok({'outcome': 'declined'});
          },
        );
        expect(t.specs().map((s) => s.name), contains('run_graph'));
        final r = await t.call('run_graph', {}, author: _agent);
        expect(asked, _agent);
        expect(r.data, {'outcome': 'declined'});
        final ro = await t.call(
          'run_graph',
          {},
          author: _agent,
          readOnly: true,
        );
        expect(ro.code, 'read_only');
      },
    );
  });

  group('subgraphs', () {
    test('make_subgraph, then work inside with "path", then unpack', () async {
      await buildStarter();
      final made = await call('make_subgraph', {
        'nodes': ['n3'],
        'title': 'Answer',
      });
      expect(made.ok, isTrue, reason: made.message);
      final id = made.data!['id'];
      expect(id, 'n5');
      expect(editor.graph.nodes['n5']!.title, 'Answer');

      final graph = (await call('get_graph')).data!;
      final sub = (graph['nodes']! as List).cast<Map>().singleWhere(
        (n) => n['id'] == 'n5',
      );
      expect(sub['type'], subgraphNodeTypeId);
      expect((sub['inputs'] as List).map((i) => (i as Map)['type']), [
        'text',
        'connection',
      ]);
      expect(sub['inside'], {'nodes': 4, 'subgraphs': 0});

      final inside = (await call('get_graph', {'path': 'n5'})).data!;
      expect(
        (inside['nodes']! as List).map((n) => (n as Map)['type']).toSet(),
        {agentNodeTypeId, graphInputTypeId, graphOutputTypeId},
      );

      // An edit inside is one undo step on the whole file.
      final steps = editor.undoDepth;
      final set = await call('set_setting', {
        'path': 'n5',
        'node': 'n3',
        'key': 'instructions',
        'value': 'Be brief.',
      });
      expect(set.ok, isTrue, reason: set.message);
      expect(editor.undoDepth, steps + 1);
      expect(
        innerGraph(
          editor.graph.nodes['n5']!,
          editor.types,
        ).nodes['n3']!.settings['instructions'],
        'Be brief.',
      );
      expect(events.last.author, _agent);

      final back = await call('unpack_subgraph', {'node': 'n5'});
      expect(back.ok, isTrue, reason: back.message);
      expect(editor.graph.nodes.containsKey('n5'), isFalse);
      expect(
        editor.graph.nodes.values.where((n) => n.typeId == agentNodeTypeId),
        hasLength(1),
      );
    });

    test('a wrong path, or a path on a whole-file tool, is refused', () async {
      await buildStarter();
      final none = await call('get_graph', {'path': 'n3'});
      expect(none.code, 'no_subgraph');
      final whole = await call('check_graph', {'path': 'n3'});
      expect(whole.code, 'bad_arguments');
      final notSub = await call('unpack_subgraph', {'node': 'n3'});
      expect(notSub.code, 'bad_arguments');
      final missing = await call('make_subgraph', {
        'nodes': ['n99'],
      });
      expect(missing.code, 'bad_arguments');
    });

    test('the level tools say they take "path", and the socket node is '
        'never listed', () async {
      final specs = {for (final s in tools.specs()) s.name: s};
      for (final name in ['get_graph', 'edit_graph', 'make_subgraph']) {
        final props = specs[name]!.inputSchema['properties']! as Map;
        expect(props.containsKey('path'), isTrue, reason: name);
      }
      final check = specs['check_graph']!.inputSchema['properties']! as Map;
      expect(check.containsKey('path'), isFalse);
      final types = (await call('list_node_types')).data!['types']! as List;
      expect(
        types.map((t) => (t as Map)['id'] ?? t['type_id']),
        isNot(contains(passNodeTypeId)),
      );
      expect(jsonEncode(types), isNot(contains(passNodeTypeId)));
    });
  });
}
