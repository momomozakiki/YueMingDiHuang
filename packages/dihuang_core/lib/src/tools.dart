import 'author.dart';
import 'commands.dart';
import 'connection.dart';
import 'dashboard.dart';
import 'editor.dart';
import 'graph.dart';
import 'key.dart';
import 'model_list.dart' show ReadEnvironment;
import 'node_layout.dart';
import 'node_type.dart';
import 'problem.dart';
import 'run.dart';
import 'settings.dart';
import 'subgraph.dart';
import 'viewport.dart';

/// The MCP server and who may use it (stage 4). Read with [McpLimits.of].
const mcpSettings = [
  SettingDef.toggle(
    'mcp.enabled',
    group: SettingGroup.safety,
    defaultValue: false,
    description:
        'Lets agents outside the studio, such as Claude Code, use the '
        'canvas through MCP. Only this PC can connect, and only with the '
        'token shown in the studio.',
  ),
  SettingDef.choice(
    'mcp.access',
    group: SettingGroup.safety,
    defaultValue: 'read_edit',
    choices: ['read_only', 'read_edit'],
    description:
        'What MCP agents may do: read the graph only, or read and edit it. '
        'A run they start always asks you first.',
  ),
  SettingDef.number(
    'mcp.requests_per_minute',
    group: SettingGroup.safety,
    defaultValue: 120,
    min: 1,
    max: 10000,
    description: 'Most tool calls MCP agents may make in one minute.',
  ),
  SettingDef.number(
    'mcp.port',
    group: SettingGroup.ordinary,
    defaultValue: 47821,
    min: 1024,
    max: 65535,
    description:
        'Port on this PC the MCP server listens on. Agents connect to '
        'http://127.0.0.1:<port>/mcp.',
  ),
];

/// The MCP settings as they are now.
class McpLimits {
  const McpLimits({
    this.enabled = false,
    this.readOnly = false,
    this.requestsPerMinute = 120,
    this.port = 47821,
  });

  factory McpLimits.of(SettingsStore s) => McpLimits(
    enabled: s.value('mcp.enabled') == true,
    readOnly: s.value('mcp.access') == 'read_only',
    requestsPerMinute: (s.value('mcp.requests_per_minute') as num).toInt(),
    port: (s.value('mcp.port') as num).toInt(),
  );

  final bool enabled, readOnly;
  final int requestsPerMinute, port;
}

/// One tool: what an agent sees in a tool list.
class ToolSpec {
  const ToolSpec({
    required this.name,
    required this.title,
    required this.description,
    required this.inputSchema,
    this.readOnly = false,
  });

  final String name, title, description;

  /// A JSON schema for the arguments (an object schema).
  final Map<String, Object?> inputSchema;

  /// True when the tool changes nothing.
  final bool readOnly;
}

/// What a tool call gave back: [data] on success, or a [code] and one plain
/// sentence on failure. A failed call changed nothing.
class ToolResult {
  const ToolResult.ok(this.data) : code = null, message = null;
  const ToolResult.error(String this.code, String this.message, {this.data});

  final Map<String, Object?>? data;
  final String? code;
  final String? message;

  bool get ok => code == null;

  Map<String, Object?> toJson() => ok
      ? {'ok': true, ...?data}
      : {'ok': false, 'error': code, 'message': message, ...?data};

  static ToolResult _problems(List<GraphProblem> problems) => ToolResult.error(
    problems.first.code,
    problems.map((p) => p.message).join(' '),
    data: {
      'problems': [for (final p in problems) p.toJson()],
    },
  );
}

/// Asks the owner, in the app, whether an agent may start a run. Only a
/// yes lets it go on; the run's own cost and data questions still follow.
typedef RunRequest = Future<Map<String, Object?>> Function(Author author);

/// The canvas's editing actions as tools, for an agent outside the app
/// (through MCP) or a builder node inside it. Every edit goes through the
/// same graph commands as the canvas, as one undo step made by [Author].
///
/// Agents never see keys: connections are listed by name and id only, and
/// settings go through [SettingsStore], so a safety setting can only be
/// made stricter or proposed looser.
class CanvasTools {
  CanvasTools({
    required this.editor,
    required this.connections,
    this.settings,
    this.run,
    this.readEnvironment,
    this.keyCheck,
    this.dashboard,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// The graph open now; the app may swap it.
  final GraphEditor Function() editor;

  /// The connection library now.
  final List<Connection> Function() connections;

  /// The app's settings; null leaves the settings tools out.
  final SettingsStore? settings;

  /// Starts a run after asking the owner; null leaves run_graph out.
  final RunRequest? run;

  /// For the check before a run (whether a key's variable is set).
  final ReadEnvironment? readEnvironment;

  /// For the same check: whether the app's key store has the key.
  final StoredKeyCheck? keyCheck;

  /// The Dashboard's summary now; null leaves get_dashboard out.
  final DashboardSummary Function()? dashboard;

  final DateTime Function() _clock;
  final _calls = <DateTime>[];

  /// The tools an agent may use: only the reading ones when [readOnly].
  List<ToolSpec> specs({bool readOnly = false}) => [
    for (final s in _specsWithPath)
      if (!readOnly || s.readOnly)
        if (s.name != 'run_graph' || run != null)
          if (s.name != 'get_dashboard' || dashboard != null)
            if (!s.name.contains('setting') ||
                s.name == 'set_setting' ||
                settings != null)
              s,
  ];

  /// Calls tool [name]. [readOnly] refuses every tool that changes
  /// something; [perMinute] caps calls in any one minute.
  Future<ToolResult> call(
    String name,
    Map<String, Object?> args, {
    required Author author,
    bool readOnly = false,
    int? perMinute,
  }) async {
    final spec = specs().where((s) => s.name == name).firstOrNull;
    if (spec == null) {
      return ToolResult.error('no_tool', 'There is no tool "$name".');
    }
    if (perMinute != null) {
      final now = _clock();
      _calls.removeWhere(
        (t) => now.difference(t) >= const Duration(minutes: 1),
      );
      if (_calls.length >= perMinute) {
        return ToolResult.error(
          'too_many_calls',
          'Too many calls: at most $perMinute a minute. Wait a moment and '
              'try again.',
        );
      }
      _calls.add(now);
    }
    if (readOnly && !spec.readOnly) {
      return ToolResult.error(
        'read_only',
        'MCP access is read only, so "$name" is not allowed. The owner can '
            'change "mcp.access" in Settings.',
      );
    }
    try {
      return await _call(name, args, author);
    } on _BadArgs catch (e) {
      return ToolResult.error('bad_arguments', e.message);
    }
  }

  Future<ToolResult> _call(
    String name,
    Map<String, Object?> args,
    Author author,
  ) async {
    final root = editor();
    // A "path" works inside a subgraph: each change is one step on the whole
    // file, as the owner's edits inside are.
    final path = _path(args);
    if (path.isNotEmpty && !_levelTools.contains(name)) {
      throw _BadArgs('"$name" works on the whole file and takes no "path"');
    }
    final inside = path.isEmpty ? null : SubgraphEditor(root, path);
    if (inside != null && !inside.open) {
      await inside.close();
      return ToolResult.error(
        'no_subgraph',
        'There is no Subgraph at "${path.join('/')}". get_graph lists the '
            'Subgraph nodes; give the ids from the top, as "n5" or "n5/n2".',
      );
    }
    try {
      return await _callOn(inside ?? root, root, name, args, author);
    } finally {
      await inside?.close();
    }
  }

  Future<ToolResult> _callOn(
    GraphEditor e,
    GraphEditor root,
    String name,
    Map<String, Object?> args,
    Author author,
  ) async {
    switch (name) {
      case 'list_node_types':
        return ToolResult.ok({
          'types': [
            for (final t in e.types.all)
              if (!t.hidden) _typeJson(t),
          ],
        });
      case 'list_connections':
        return ToolResult.ok({
          'connections': [
            for (final c in connections())
              {
                'id': c.id,
                'name': c.name,
                'hosted': c.hosted,
                'model': c.model,
              },
          ],
        });
      case 'get_graph':
        return ToolResult.ok(_graphJson(e));
      case 'get_dashboard':
        final json = dashboard!().toJson();
        final keep = args.containsKey('changes')
            ? _number(args, 'changes').toInt()
            : 20;
        if (keep < 0) throw const _BadArgs('"changes" must be 0 or more');
        final changes = json['changes']! as List;
        return ToolResult.ok({
          ...json,
          'changes': changes.take(keep).toList(),
          'changes_kept': changes.length,
        });
      case 'check_graph':
        final plan = planRun(
          root.graph,
          root.types,
          _connectionById,
          limits: settings == null
              ? const RunLimits()
              : RunLimits.of(settings!),
          readEnvironment: readEnvironment,
          keyCheck: keyCheck,
        );
        return ToolResult.ok({
          'can_run': plan.problems.isEmpty,
          'problems': [for (final p in plan.problems) p.toJson()],
          if (plan.problems.isEmpty) 'order': plan.order,
        });
      case 'add_node':
        final type = _string(args, 'type');
        final at = args.containsKey('x') || args.containsKey('y')
            ? CanvasPoint(_number(args, 'x'), _number(args, 'y'))
            : _freeSpot(e);
        return _edit(e, author, [
          AddNode(
            type,
            at,
            settings: _map(args, 'settings'),
            title: _optString(args, 'title'),
          ),
        ], 'Add ${e.types[type]?.title ?? type}');
      case 'add_link':
        return _edit(e, author, [
          AddLink(
            SocketRef(_string(args, 'from_node'), _string(args, 'from_socket')),
            SocketRef(_string(args, 'to_node'), _string(args, 'to_socket')),
          ),
        ], 'Link');
      case 'set_setting':
        final node = _string(args, 'node'), key = _string(args, 'key');
        if (!args.containsKey('value')) throw const _BadArgs('needs "value"');
        return _edit(e, author, [
          SetSetting(node, key, args['value']),
        ], 'Change $key');
      case 'set_title':
        return _edit(e, author, [
          SetTitle(_string(args, 'node'), _optString(args, 'title')),
        ], 'Rename');
      case 'move_nodes':
        final to = _map(args, 'to');
        if (to.isEmpty) throw const _BadArgs('needs "to": {node id: [x, y]}');
        return _edit(e, author, [
          MoveNodes({
            for (final m in to.entries) m.key: _point(m.value, 'to.${m.key}'),
          }),
        ], 'Move');
      case 'remove':
        final nodes = _strings(args, 'nodes'), links = _strings(args, 'links');
        if (nodes.isEmpty && links.isEmpty) {
          throw const _BadArgs('needs "nodes" or "links"');
        }
        return _edit(e, author, [
          RemoveItems(nodes: nodes, links: links),
        ], 'Delete');
      case 'edit_graph':
        return _batch(e, author, args);
      case 'make_subgraph':
        final nodes = _strings(args, 'nodes');
        if (nodes.isEmpty) throw const _BadArgs('needs "nodes"');
        final missing = nodes.where((n) => !e.graph.nodes.containsKey(n));
        if (missing.isNotEmpty) {
          throw _BadArgs('there is no node ${missing.first} here');
        }
        return _edit(
          e,
          author,
          collapseToSubgraph(
            e.graph,
            e.types,
            nodes,
            title: _optString(args, 'title'),
          )!,
          'Make subgraph',
          idFirst: true,
        );
      case 'unpack_subgraph':
        final node = _string(args, 'node');
        final commands = unpackSubgraph(e.graph, e.types, node);
        if (commands == null) {
          throw _BadArgs('$node is not a Subgraph node here');
        }
        return _edit(e, author, commands, 'Unpack subgraph');
      case 'run_graph':
        return ToolResult.ok(await run!(author));
      case 'get_settings':
        final s = settings!;
        return ToolResult.ok({
          'settings': [
            for (final d in s.defs)
              {
                'key': d.key,
                'value': s.value(d.key),
                'default': d.defaultValue,
                'group': d.group.name,
                'kind': d.kind.name,
                'min': ?d.min,
                'max': ?d.max,
                if (d.choices.isNotEmpty) 'choices': d.choices,
                'description': d.description,
              },
          ],
          'proposals': [
            for (final p in s.proposals)
              {'id': p.id, 'key': p.key, 'value': p.value},
          ],
        });
      case 'change_setting':
        final s = settings!;
        final key = _string(args, 'key');
        final value = args['value'];
        if (value == null) throw const _BadArgs('needs "value"');
        final r = s.change(key, value, author: author);
        if (r.done) return ToolResult.ok({'changed': key, 'value': value});
        if (r.status == 'needs_owner') {
          final p = s.propose(
            key,
            value,
            author: author,
            reason: _optString(args, 'reason') ?? '',
          );
          if (p.proposal != null) {
            return ToolResult.ok({
              'proposed': p.proposal,
              'message':
                  '$key is a safety setting and this value is looser, so '
                  'it waits for the owner to approve it on the Settings '
                  'page.',
            });
          }
          return ToolResult.error(p.status, p.message);
        }
        return ToolResult.error(r.status, r.message);
    }
    return ToolResult.error('no_tool', 'There is no tool "$name".');
  }

  Connection? _connectionById(String id) =>
      connections().where((c) => c.id == id).firstOrNull;

  ToolResult _edit(
    GraphEditor e,
    Author author,
    List<GraphCommand> commands,
    String label, {
    bool idFirst = false,
  }) {
    final r = e.apply(commands, author: author, label: label);
    if (!r.applied) return ToolResult._problems(r.problems);
    return ToolResult.ok({
      if (idFirst && r.created.isNotEmpty) 'id': r.created.first,
      if (!idFirst && r.created.length == 1) 'id': r.created.single,
      if (r.created.length > 1) 'created': r.created,
      'sequence': e.sequence,
    });
  }

  /// Several edits as one undo step. A node made by the k-th add_node can
  /// be named "@k" in later commands of the same batch.
  ToolResult _batch(GraphEditor e, Author author, Map<String, Object?> args) {
    final raw = args['commands'];
    if (raw is! List || raw.isEmpty) {
      throw const _BadArgs('needs "commands": a list of edits');
    }
    if (raw.length > 200) {
      throw const _BadArgs('at most 200 commands in one batch');
    }
    final made = <String>[];
    var next = e.graph.nextNodeNumber;
    String ref(Object? v, String where) {
      if (v is! String) throw _BadArgs('$where needs a node id');
      final m = RegExp(r'^@(\d+)$').firstMatch(v);
      if (m == null) return v;
      final k = int.parse(m.group(1)!);
      if (k < 1 || k > made.length) {
        throw _BadArgs('$where: "$v" names no node made earlier in this batch');
      }
      return made[k - 1];
    }

    final commands = <GraphCommand>[];
    for (final (i, c) in raw.indexed) {
      if (c is! Map) throw _BadArgs('commands[$i] is not an object');
      final m = c.cast<String, Object?>();
      final at = 'commands[$i]';
      switch (m['op']) {
        case 'add_node':
          final type = m['type'];
          if (type is! String) throw _BadArgs('$at needs "type"');
          commands.add(
            AddNode(
              type,
              m.containsKey('x') || m.containsKey('y')
                  ? CanvasPoint(_number(m, 'x'), _number(m, 'y'))
                  : CanvasPoint(80 + 320.0 * made.length, 80),
              settings: _map(m, 'settings'),
              title: _optString(m, 'title'),
            ),
          );
          made.add('n${next++}');
        case 'add_link':
          commands.add(
            AddLink(
              SocketRef(ref(m['from_node'], at), _string(m, 'from_socket')),
              SocketRef(ref(m['to_node'], at), _string(m, 'to_socket')),
            ),
          );
        case 'set_setting':
          if (!m.containsKey('value')) throw _BadArgs('$at needs "value"');
          commands.add(
            SetSetting(ref(m['node'], at), _string(m, 'key'), m['value']),
          );
        case 'set_title':
          commands.add(SetTitle(ref(m['node'], at), _optString(m, 'title')));
        case 'move_nodes':
          commands.add(
            MoveNodes({
              for (final t in _map(m, 'to').entries)
                ref(t.key, at): _point(t.value, '$at.to.${t.key}'),
            }),
          );
        case 'remove':
          commands.add(
            RemoveItems(
              nodes: [for (final n in _strings(m, 'nodes')) ref(n, at)],
              links: _strings(m, 'links'),
            ),
          );
        default:
          throw _BadArgs(
            '$at: "op" must be add_node, add_link, set_setting, set_title, '
            'move_nodes or remove',
          );
      }
    }
    final label =
        args['label'] is String && (args['label'] as String).isNotEmpty
        ? args['label'] as String
        : 'Edit by ${author.name.isEmpty ? 'an agent' : author.name}';
    final r = e.apply(commands, author: author, label: label);
    if (!r.applied) return ToolResult._problems(r.problems);
    return ToolResult.ok({
      'created': r.created,
      'nodes': made,
      'sequence': e.sequence,
    });
  }

  /// Right of everything on the canvas, level with the top node.
  CanvasPoint _freeSpot(GraphEditor e) {
    CanvasRect? box;
    for (final n in e.graph.nodes.values) {
      final b = NodeLayout.of(n, e.types.typeOf(n)).bounds;
      box = box == null
          ? b
          : CanvasRect(
              box.left < b.left ? box.left : b.left,
              box.top < b.top ? box.top : b.top,
              box.right > b.right ? box.right : b.right,
              box.bottom > b.bottom ? box.bottom : b.bottom,
            );
    }
    return box == null
        ? const CanvasPoint(80, 80)
        : CanvasPoint(box.right + 80, box.top);
  }
}

Map<String, Object?> _typeJson(NodeType t) => {
  'type': t.typeId,
  'title': t.title,
  'category': t.category,
  'description': t.description,
  'inputs': [
    for (final s in t.inputs)
      {'key': s.key, 'type': s.type, 'required': s.required},
  ],
  'outputs': [
    for (final s in t.outputs) {'key': s.key, 'type': s.type},
  ],
  'settings': [
    for (final s in t.settings)
      {
        'key': s.key,
        'kind': s.kind.name,
        'default': s.defaultValue,
        'min': ?s.min,
        'max': ?s.max,
        if (s.choices.isNotEmpty) 'choices': s.choices,
        if (s.kind == SettingKind.connection)
          'note': 'a connection id from list_connections',
      },
  ],
};

Map<String, Object?> _graphJson(GraphEditor e) {
  final g = e.graph;
  return {
    'sequence': e.sequence,
    'nodes': [
      for (final n in g.nodesInOrder)
        {
          'id': n.id,
          'type': n.typeId,
          'title': ?n.title,
          'x': n.position.x,
          'y': n.position.y,
          'settings': {
            for (final s
                in e.types.typeOf(n)?.settings ?? const <SettingSpec>[])
              s.key: n.settings[s.key] ?? s.defaultValue,
          },
          if (n.collapsed) 'collapsed': true,
          if (n.typeId == subgraphNodeTypeId) ..._subgraphJson(n, e.types),
        },
    ],
    'links': [
      for (final l in g.linksInOrder)
        {'id': l.id, 'from': l.from.toJson(), 'to': l.to.toJson()},
    ],
    'groups': [
      for (final gr in g.groupsInOrder)
        {
          'id': gr.id,
          'title': gr.title,
          'box': [gr.box.left, gr.box.top, gr.box.right, gr.box.bottom],
        },
    ],
  };
}

/// What get_graph says of a Subgraph node: its sockets and what is inside.
Map<String, Object?> _subgraphJson(Node n, NodeTypeRegistry types) {
  final t = types.typeOf(n)!;
  final inner = innerGraph(n, types);
  Map<String, Object?> socket(SocketSpec s) => {
    'key': s.key,
    'name': s.label,
    'type': s.type,
  };
  return {
    'inputs': [for (final s in t.inputs) socket(s)],
    'outputs': [for (final s in t.outputs) socket(s)],
    'inside': {
      'nodes': inner.nodes.length,
      'subgraphs': subgraphDepth(inner, types),
    },
  };
}

/// The tools that work on one level, and so take "path".
const _levelTools = {
  'get_graph',
  'add_node',
  'add_link',
  'set_setting',
  'set_title',
  'move_nodes',
  'remove',
  'edit_graph',
  'make_subgraph',
  'unpack_subgraph',
};

List<String> _path(Map<String, Object?> args) {
  final v = args['path'];
  if (v == null || v == '') return const [];
  if (v is String) return v.split('/');
  if (v is List && v.every((p) => p is String)) return v.cast<String>();
  throw const _BadArgs('"path" must be Subgraph ids, as "n5" or "n5/n2"');
}

class _BadArgs implements Exception {
  const _BadArgs(this.message);
  final String message;
}

String _string(Map<String, Object?> args, String key) {
  final v = args[key];
  if (v is! String || v.isEmpty) throw _BadArgs('needs "$key" (text)');
  return v;
}

String? _optString(Map<String, Object?> args, String key) {
  final v = args[key];
  if (v != null && v is! String) throw _BadArgs('"$key" must be text');
  return v as String?;
}

double _number(Map<String, Object?> args, String key) {
  final v = args[key];
  if (v is! num || !v.isFinite) throw _BadArgs('needs "$key" (a number)');
  return v.toDouble();
}

Map<String, Object?> _map(Map<String, Object?> args, String key) {
  final v = args[key];
  if (v == null) return const {};
  if (v is! Map) throw _BadArgs('"$key" must be an object');
  return v.cast<String, Object?>();
}

List<String> _strings(Map<String, Object?> args, String key) {
  final v = args[key];
  if (v == null) return const [];
  if (v is! List || v.any((s) => s is! String)) {
    throw _BadArgs('"$key" must be a list of ids');
  }
  return v.cast<String>();
}

CanvasPoint _point(Object? v, String where) {
  if (v is List && v.length == 2 && v.every((n) => n is num && n.isFinite)) {
    return CanvasPoint((v[0] as num).toDouble(), (v[1] as num).toDouble());
  }
  throw _BadArgs('$where must be [x, y]');
}

const _id = {'type': 'string'};
Map<String, Object?> _object(
  Map<String, Object?> properties, {
  List<String> required = const [],
}) => {
  'type': 'object',
  'properties': properties,
  if (required.isNotEmpty) 'required': required,
};

const _point2 = {
  'type': 'array',
  'items': {'type': 'number'},
  'minItems': 2,
  'maxItems': 2,
};

final _specs = <ToolSpec>[
  ToolSpec(
    name: 'list_node_types',
    title: 'List node types',
    description:
        'Every node type you can add: its inputs and outputs with their '
        'socket types, and its settings with defaults and limits. Links join '
        'an output to an input of the same socket type.',
    inputSchema: _object({}),
    readOnly: true,
  ),
  ToolSpec(
    name: 'list_connections',
    title: 'List connections',
    description:
        'The model servers the owner set up, by id and name. Put an id in a '
        'Connection node\'s "connection" setting. Keys are never shown.',
    inputSchema: _object({}),
    readOnly: true,
  ),
  ToolSpec(
    name: 'get_graph',
    title: 'Read the graph',
    description:
        'The open graph: nodes with their settings and positions, links '
        '(from [node, output] to [node, input]) and groups.',
    inputSchema: _object({}),
    readOnly: true,
  ),
  ToolSpec(
    name: 'get_dashboard',
    title: 'Read the dashboard',
    description:
        'A short summary of the whole file, inside subgraphs too: how many '
        'Agent and Builder nodes there are and at which level, how far the '
        'current or last run or build got (nodes waiting, running, done, '
        'failed, skipped, stopped; output tokens), each agent\'s state, '
        'tokens and seconds, and recent changes with who made each, newest '
        'first. Use it to check progress without reading the whole graph.',
    inputSchema: _object({
      'changes': {
        'type': 'integer',
        'minimum': 0,
        'description': 'How many recent changes to return (default 20).',
      },
    }),
    readOnly: true,
  ),
  ToolSpec(
    name: 'check_graph',
    title: 'Check the graph',
    description:
        'Checks the graph as Run would, without sending anything: lists '
        'every problem with the node it is about, or the run order.',
    inputSchema: _object({}),
    readOnly: true,
  ),
  ToolSpec(
    name: 'add_node',
    title: 'Add a node',
    description:
        'Adds a node of a type from list_node_types and returns its id. '
        'Without x and y it goes right of the graph.',
    inputSchema: _object(
      {
        'type': _id,
        'x': {'type': 'number'},
        'y': {'type': 'number'},
        'settings': {'type': 'object'},
        'title': {'type': 'string'},
      },
      required: ['type'],
    ),
  ),
  ToolSpec(
    name: 'add_link',
    title: 'Link two nodes',
    description:
        'Links an output of one node to an input of another. An input takes '
        'one link: a new link replaces the old one.',
    inputSchema: _object(
      {'from_node': _id, 'from_socket': _id, 'to_node': _id, 'to_socket': _id},
      required: ['from_node', 'from_socket', 'to_node', 'to_socket'],
    ),
  ),
  ToolSpec(
    name: 'set_setting',
    title: 'Change a node setting',
    description: 'Sets one setting of one node; null goes back to its default.',
    inputSchema: _object(
      {'node': _id, 'key': _id, 'value': <String, Object?>{}},
      required: ['node', 'key', 'value'],
    ),
  ),
  ToolSpec(
    name: 'set_title',
    title: 'Rename a node',
    description: 'Gives a node its own title; null goes back to the type\'s.',
    inputSchema: _object(
      {
        'node': _id,
        'title': {
          'type': ['string', 'null'],
        },
      },
      required: ['node'],
    ),
  ),
  ToolSpec(
    name: 'move_nodes',
    title: 'Move nodes',
    description: 'Moves nodes to new positions: {"to": {"n1": [x, y]}}.',
    inputSchema: _object(
      {
        'to': {'type': 'object', 'additionalProperties': _point2},
      },
      required: ['to'],
    ),
  ),
  ToolSpec(
    name: 'remove',
    title: 'Delete nodes or links',
    description:
        'Deletes nodes (with their links) and links. The owner can undo it.',
    inputSchema: _object({
      'nodes': {'type': 'array', 'items': _id},
      'links': {'type': 'array', 'items': _id},
    }),
  ),
  ToolSpec(
    name: 'make_subgraph',
    title: 'Make a subgraph',
    description:
        'Puts nodes into one Subgraph node in their place and returns its '
        'id. Links that cross the edge become its inputs and outputs (Graph '
        'input and Graph output nodes inside it). Work inside it with '
        '"path".',
    inputSchema: _object(
      {
        'nodes': {'type': 'array', 'items': _id},
        'title': {'type': 'string'},
      },
      required: ['nodes'],
    ),
  ),
  ToolSpec(
    name: 'unpack_subgraph',
    title: 'Unpack a subgraph',
    description:
        'Puts the nodes inside a Subgraph node back in its place, linked as '
        'the Subgraph was, and removes it.',
    inputSchema: _object({'node': _id}, required: ['node']),
  ),
  ToolSpec(
    name: 'edit_graph',
    title: 'Several edits at once',
    description:
        'Applies several edits as one undo step, all or nothing. Each command '
        'has an "op": add_node {type, x, y, settings, title}, add_link '
        '{from_node, from_socket, to_node, to_socket}, set_setting {node, '
        'key, value}, set_title {node, title}, move_nodes {to}, remove '
        '{nodes, links}. A node made by the k-th add_node in the batch can be '
        'named "@k" (from 1) in later commands.',
    inputSchema: _object(
      {
        'commands': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {'op': _id},
            'required': ['op'],
          },
        },
        'label': {'type': 'string'},
      },
      required: ['commands'],
    ),
  ),
  ToolSpec(
    name: 'run_graph',
    title: 'Run the graph',
    description:
        'Asks the owner in the studio to run the graph. Nothing runs '
        'without their yes. Returns how the run ended and what each Output '
        'node shows.',
    inputSchema: _object({}),
  ),
  ToolSpec(
    name: 'get_settings',
    title: 'Read the settings',
    description:
        'Every app setting with its value, default, limits and group. Safety '
        'settings can be made stricter; a looser value becomes a proposal.',
    inputSchema: _object({}),
    readOnly: true,
  ),
  ToolSpec(
    name: 'change_setting',
    title: 'Change an app setting',
    description:
        'Changes an app setting. A looser value for a safety setting is not '
        'applied: it is proposed and waits for the owner.',
    inputSchema: _object(
      {
        'key': _id,
        'value': <String, Object?>{},
        'reason': {'type': 'string'},
      },
      required: ['key', 'value'],
    ),
  ),
];

/// [_specs], with "path" on every tool that works on one level.
final _specsWithPath = [
  for (final s in _specs)
    if (!_levelTools.contains(s.name))
      s
    else
      ToolSpec(
        name: s.name,
        title: s.title,
        description: s.description,
        readOnly: s.readOnly,
        inputSchema: {
          ...s.inputSchema,
          'properties': {
            ...(s.inputSchema['properties']! as Map<String, Object?>),
            'path': {
              'type': 'string',
              'description':
                  'Work inside a Subgraph: its node id, or ids from the top '
                  'joined by "/" (as "n5/n2"). Leave out for the main graph.',
            },
          },
        },
      ),
];
