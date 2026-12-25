import 'author.dart';
import 'graph.dart';
import 'graph_file.dart';
import 'node_json.dart';
import 'node_type.dart';
import 'problem.dart';
import 'subgraph.dart' show subgraphNodeTypeId;
import 'viewport.dart';

/// What applying a command did.
class CommandOutcome {
  CommandOutcome.ok(
    this.inverse, {
    this.created = const [],
    required this.touched,
  }) : problems = const [];
  CommandOutcome.refused(this.problems)
    : inverse = const [],
      created = const [],
      touched = const [];

  /// Empty when the command was applied.
  final List<GraphProblem> problems;

  /// The commands that undo this one, in the order to apply them.
  final List<GraphCommand> inverse;

  /// Ids this command made (a new node or link).
  final List<String> created;

  /// Every node and link id this command changed, for events.
  final List<String> touched;

  bool get applied => problems.isEmpty;
}

/// One change to a graph. Every edit (by the owner, a builder or an MCP
/// client) is one of these, so undo, events, tools and MCP share one path.
/// Each has a JSON form: `{"op": "<name>", ...arguments}`.
sealed class GraphCommand {
  const GraphCommand();

  String get op;
  Map<String, Object?> argsJson();

  Map<String, Object?> toJson() => {'op': op, ...argsJson()};

  /// Checks the rules and changes [graph], or changes nothing and returns
  /// the problems.
  CommandOutcome apply(Graph graph, NodeTypeRegistry types);

  static GraphCommand fromJson(Map<String, Object?> json) {
    List<String> strings(String key) => [
      for (final v in (json[key] as List? ?? const [])) v as String,
    ];
    return switch (json['op']) {
      'add_node' => AddNode(
        json['type'] as String,
        CanvasPoint.fromJson(json['pos']),
        settings: Map<String, Object?>.from(
          (json['settings'] as Map?) ?? const {},
        ),
        title: json['title'] as String?,
      ),
      'move_nodes' => MoveNodes({
        for (final e in (json['to'] as Map).entries)
          e.key as String: CanvasPoint.fromJson(e.value),
      }),
      'remove' => RemoveItems(
        nodes: strings('nodes'),
        links: strings('links'),
        groups: strings('groups'),
      ),
      'restore' => RestoreItems(
        nodes: [
          for (final n in (json['nodes'] as List? ?? const []))
            Node.fromJson((n as Map).cast()),
        ],
        links: [
          for (final l in (json['links'] as List? ?? const []))
            Link.fromJson((l as Map).cast()),
        ],
        groups: [
          for (final g in (json['groups'] as List? ?? const []))
            Group.fromJson((g as Map).cast()),
        ],
      ),
      'add_group' => AddGroup(
        json['title'] as String? ?? 'Group',
        _box(json['box']),
      ),
      'set_group' => SetGroup(
        json['group'] as String,
        title: json['title'] as String?,
        box: json['box'] == null ? null : _box(json['box']),
      ),
      'add_link' => AddLink(
        SocketRef.fromJson(json['from']),
        SocketRef.fromJson(json['to']),
        via: [
          for (final p in (json['via'] as List? ?? const []))
            CanvasPoint.fromJson(p),
        ],
      ),
      'set_link_via' => SetLinkVia(json['link'] as String, [
        for (final p in (json['via'] as List? ?? const []))
          CanvasPoint.fromJson(p),
      ]),
      'set_setting' => SetSetting(
        json['node'] as String,
        json['key'] as String,
        json['value'],
      ),
      'set_title' => SetTitle(json['node'] as String, json['title'] as String?),
      'set_collapsed' => SetCollapsed(
        json['node'] as String,
        json['collapsed'] as bool,
      ),
      'set_subgraph' => SetSubgraph(
        json['node'] as String,
        (json['graph'] as Map?)?.cast<String, Object?>(),
      ),
      'set_writers' => SetWriters(
        json['node'] as String,
        writersFromCommand(json['by']),
      ),
      final op => throw FormatException('unknown command "$op"'),
    };
  }
}

CanvasRect _box(Object? json) => Group.fromJson({'id': 'g0', 'box': json}).box;

List<double> _boxJson(CanvasRect b) => [b.left, b.top, b.right, b.bottom];

GraphProblem _noNode(String id) =>
    GraphProblem('no_node', 'There is no node $id.', ids: [id]);

/// Adds a node of a registered type. The core picks its id.
class AddNode extends GraphCommand {
  const AddNode(
    this.typeId,
    this.position, {
    this.settings = const {},
    this.title,
  });

  final String typeId;
  final CanvasPoint position;
  final Map<String, Object?> settings;
  final String? title;

  @override
  String get op => 'add_node';

  @override
  Map<String, Object?> argsJson() => {
    'type': typeId,
    'pos': position.toJson(),
    if (settings.isNotEmpty) 'settings': settings,
    if (title != null) 'title': title,
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final type = types[typeId];
    if (type == null) {
      return CommandOutcome.refused([
        GraphProblem(
          'unknown_type',
          'There is no node type "$typeId".',
          ids: [typeId],
        ),
      ]);
    }
    final problems = <GraphProblem>[];
    for (final e in settings.entries) {
      final spec = type.setting(e.key);
      if (spec == null) {
        problems.add(
          GraphProblem(
            'no_setting',
            '"$typeId" has no setting "${e.key}".',
            ids: [e.key],
          ),
        );
      } else {
        final p = spec.check(e.value, '(new)');
        if (p != null) problems.add(p);
      }
    }
    if (problems.isNotEmpty) return CommandOutcome.refused(problems);
    final id = graph.takeNodeId();
    graph.nodes[id] = Node(
      id: id,
      typeId: typeId,
      typeVersion: type.version,
      position: position,
      title: title,
      settings: Map.unmodifiable(settings),
    );
    return CommandOutcome.ok(
      [
        RemoveItems(nodes: [id]),
      ],
      created: [id],
      touched: [id],
    );
  }
}

/// Moves nodes to new positions (absolute, so undo is exact).
class MoveNodes extends GraphCommand {
  const MoveNodes(this.to);
  final Map<String, CanvasPoint> to;

  @override
  String get op => 'move_nodes';

  @override
  Map<String, Object?> argsJson() => {
    'to': {for (final e in to.entries) e.key: e.value.toJson()},
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final missing = [
      for (final id in to.keys)
        if (!graph.nodes.containsKey(id)) _noNode(id),
    ];
    if (missing.isNotEmpty) return CommandOutcome.refused(missing);
    final before = {for (final id in to.keys) id: graph.nodes[id]!.position};
    for (final e in to.entries) {
      graph.nodes[e.key] = graph.nodes[e.key]!.copyWith(position: e.value);
    }
    return CommandOutcome.ok([MoveNodes(before)], touched: to.keys.toList());
  }
}

/// Removes nodes (with every link that touches them) and links.
class RemoveItems extends GraphCommand {
  const RemoveItems({
    this.nodes = const [],
    this.links = const [],
    this.groups = const [],
  });
  final List<String> nodes, links;

  /// Groups to remove; the nodes inside them stay.
  final List<String> groups;

  @override
  String get op => 'remove';

  @override
  Map<String, Object?> argsJson() => {
    'nodes': nodes,
    'links': links,
    if (groups.isNotEmpty) 'groups': groups,
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final problems = [
      for (final id in nodes)
        if (!graph.nodes.containsKey(id)) _noNode(id),
      for (final id in links)
        if (!graph.links.containsKey(id))
          GraphProblem('no_link', 'There is no link $id.', ids: [id]),
      for (final id in groups)
        if (!graph.groups.containsKey(id))
          GraphProblem('no_group', 'There is no group $id.', ids: [id]),
    ];
    if (problems.isNotEmpty) return CommandOutcome.refused(problems);
    final linkIds = {
      ...links,
      for (final n in nodes) ...graph.linksOf(n).map((l) => l.id),
    };
    final removedLinks = [for (final id in linkIds) graph.links.remove(id)!];
    final removedNodes = [for (final id in nodes) graph.nodes.remove(id)!];
    final removedGroups = [for (final id in groups) graph.groups.remove(id)!];
    return CommandOutcome.ok(
      [
        RestoreItems(
          nodes: removedNodes,
          links: removedLinks,
          groups: removedGroups,
        ),
      ],
      touched: [...nodes, ...linkIds, ...groups],
    );
  }
}

/// Puts back nodes and links with their own ids (undo of a remove, and
/// later paste).
class RestoreItems extends GraphCommand {
  const RestoreItems({
    this.nodes = const [],
    this.links = const [],
    this.groups = const [],
  });
  final List<Node> nodes;
  final List<Link> links;
  final List<Group> groups;

  @override
  String get op => 'restore';

  @override
  Map<String, Object?> argsJson() => {
    'nodes': [for (final n in nodes) n.toJson()],
    'links': [for (final l in links) l.toJson()],
    if (groups.isNotEmpty) 'groups': [for (final g in groups) g.toJson()],
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final problems = [
      for (final n in nodes)
        if (graph.nodes.containsKey(n.id))
          GraphProblem('id_taken', 'Node id ${n.id} is in use.', ids: [n.id]),
      for (final l in links)
        if (graph.links.containsKey(l.id))
          GraphProblem('id_taken', 'Link id ${l.id} is in use.', ids: [l.id]),
      for (final g in groups)
        if (graph.groups.containsKey(g.id))
          GraphProblem('id_taken', 'Group id ${g.id} is in use.', ids: [g.id]),
    ];
    if (problems.isNotEmpty) return CommandOutcome.refused(problems);
    for (final n in nodes) {
      graph.nodes[n.id] = n;
      graph.reserveId(n.id);
    }
    // Restore puts back what was there (undo of a remove), so it checks only
    // that each link still has both nodes and a free input. Type rules are
    // not re-checked: a file may hold links whose node type is missing.
    final linkProblems = <GraphProblem>[];
    final inputs = <SocketRef>{};
    // Inputs the graph's own links take, read once rather than per link.
    final taken = {for (final l in graph.links.values) l.to};
    for (final l in links) {
      for (final end in [l.from.node, l.to.node]) {
        if (!graph.nodes.containsKey(end)) linkProblems.add(_noNode(end));
      }
      if (taken.contains(l.to) || !inputs.add(l.to)) {
        linkProblems.add(
          GraphProblem(
            'input_taken',
            'Input ${l.to} already has a link.',
            ids: [l.id],
          ),
        );
      }
    }
    if (linkProblems.isNotEmpty) {
      for (final n in nodes) {
        graph.nodes.remove(n.id);
      }
      return CommandOutcome.refused(linkProblems);
    }
    for (final l in links) {
      graph.links[l.id] = l;
      graph.reserveId(l.id);
    }
    for (final g in groups) {
      graph.groups[g.id] = g;
      graph.reserveId(g.id);
    }
    final ids = [
      ...nodes.map((n) => n.id),
      ...links.map((l) => l.id),
      ...groups.map((g) => g.id),
    ];
    return CommandOutcome.ok(
      [
        RemoveItems(
          nodes: [for (final n in nodes) n.id],
          links: [for (final l in links) l.id],
          groups: [for (final g in groups) g.id],
        ),
      ],
      created: ids,
      touched: ids,
    );
  }
}

/// The link rules, as problems: both nodes exist and have known types, [from]
/// is an output and [to] an input, the socket types fit and the link doesn't
/// loop a node to itself. An input already in use is not a problem here:
/// [AddLink] replaces that link.
List<GraphProblem> checkLink(
  Graph graph,
  NodeTypeRegistry types,
  SocketRef from,
  SocketRef to,
) {
  final fromNode = graph.nodes[from.node], toNode = graph.nodes[to.node];
  if (fromNode == null || toNode == null) {
    return [
      if (fromNode == null) _noNode(from.node),
      if (toNode == null) _noNode(to.node),
    ];
  }
  if (from.node == to.node) {
    return [
      GraphProblem(
        'self_link',
        'A node can\'t link to itself.',
        ids: [from.node],
      ),
    ];
  }
  final fromType = types.typeOf(fromNode), toType = types.typeOf(toNode);
  if (fromType == null || toType == null) {
    return [
      GraphProblem(
        'missing_type',
        'A linked node has a type this app doesn\'t know.',
        ids: [if (fromType == null) from.node, if (toType == null) to.node],
      ),
    ];
  }
  final out = fromType.output(from.socket), input = toType.input(to.socket);
  final problems = [
    if (out == null)
      GraphProblem(
        'no_socket',
        '${fromType.title} has no output "${from.socket}".',
        ids: [from.node, from.socket],
      ),
    if (input == null)
      GraphProblem(
        'no_socket',
        '${toType.title} has no input "${to.socket}".',
        ids: [to.node, to.socket],
      ),
  ];
  if (problems.isNotEmpty) return problems;
  if (!socketTypesFit(out!.type, input!.type)) {
    return [
      GraphProblem(
        'type_mismatch',
        'Output type "${out.type}" can\'t feed input type "${input.type}".',
        ids: [from.toString(), to.toString()],
      ),
    ];
  }
  return const [];
}

/// Links an output to an input. A link already in that input is replaced, as
/// when you drop a new link on a used input; undo puts it back.
class AddLink extends GraphCommand {
  const AddLink(this.from, this.to, {this.via = const []});
  final SocketRef from, to;

  /// Reroute points, kept when a link is moved to another socket.
  final List<CanvasPoint> via;

  @override
  String get op => 'add_link';

  @override
  Map<String, Object?> argsJson() => {
    'from': from.toJson(),
    'to': to.toJson(),
    if (via.isNotEmpty) 'via': [for (final p in via) p.toJson()],
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final problems = checkLink(graph, types, from, to);
    if (problems.isNotEmpty) return CommandOutcome.refused(problems);
    final old = graph.linkInto(to);
    if (old != null) graph.links.remove(old.id);
    final id = graph.takeLinkId();
    graph.links[id] = Link(
      id: id,
      from: from,
      to: to,
      via: List.unmodifiable(via),
    );
    return CommandOutcome.ok(
      [
        RemoveItems(links: [id]),
        if (old != null) RestoreItems(links: [old]),
      ],
      created: [id],
      touched: [id, if (old != null) old.id],
    );
  }
}

/// Adds a titled group box.
class AddGroup extends GraphCommand {
  const AddGroup(this.title, this.box);
  final String title;
  final CanvasRect box;

  @override
  String get op => 'add_group';

  @override
  Map<String, Object?> argsJson() => {'title': title, 'box': _boxJson(box)};

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    if (box.width <= 0 || box.height <= 0) {
      return CommandOutcome.refused([
        const GraphProblem('bad_box', 'A group needs a width and a height.'),
      ]);
    }
    final id = graph.takeGroupId();
    graph.groups[id] = Group(id: id, title: title, box: box);
    return CommandOutcome.ok(
      [
        RemoveItems(groups: [id]),
      ],
      created: [id],
      touched: [id],
    );
  }
}

/// Renames, moves or resizes a group (its nodes move with [MoveNodes]).
class SetGroup extends GraphCommand {
  const SetGroup(this.group, {this.title, this.box});
  final String group;
  final String? title;
  final CanvasRect? box;

  @override
  String get op => 'set_group';

  @override
  Map<String, Object?> argsJson() => {
    'group': group,
    if (title != null) 'title': title,
    if (box != null) 'box': _boxJson(box!),
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final g = graph.groups[group];
    if (g == null) {
      return CommandOutcome.refused([
        GraphProblem('no_group', 'There is no group $group.', ids: [group]),
      ]);
    }
    final b = box;
    if (b != null && (b.width <= 0 || b.height <= 0)) {
      return CommandOutcome.refused([
        GraphProblem(
          'bad_box',
          'A group needs a width and a height.',
          ids: [group],
        ),
      ]);
    }
    graph.groups[group] = g.copyWith(title: title, box: box);
    return CommandOutcome.ok(
      [
        SetGroup(
          group,
          title: title == null ? null : g.title,
          box: b == null ? null : g.box,
        ),
      ],
      touched: [group],
    );
  }
}

/// Replaces a link's reroute points; an empty list makes it a plain curve.
class SetLinkVia extends GraphCommand {
  const SetLinkVia(this.link, this.via);
  final String link;
  final List<CanvasPoint> via;

  @override
  String get op => 'set_link_via';

  @override
  Map<String, Object?> argsJson() => {
    'link': link,
    'via': [for (final p in via) p.toJson()],
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final l = graph.links[link];
    if (l == null) {
      return CommandOutcome.refused([
        GraphProblem('no_link', 'There is no link $link.', ids: [link]),
      ]);
    }
    graph.links[link] = l.copyWith(via: List.unmodifiable(via));
    return CommandOutcome.ok([SetLinkVia(link, l.via)], touched: [link]);
  }
}

/// Sets one setting on a node. A null value goes back to the type's default.
class SetSetting extends GraphCommand {
  const SetSetting(this.node, this.key, this.value);
  final String node, key;
  final Object? value;

  @override
  String get op => 'set_setting';

  @override
  Map<String, Object?> argsJson() => {'node': node, 'key': key, 'value': value};

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final n = graph.nodes[node];
    if (n == null) return CommandOutcome.refused([_noNode(node)]);
    final type = types.typeOf(n);
    if (type == null) {
      return CommandOutcome.refused([
        GraphProblem(
          'missing_type',
          'Node $node has a type this app doesn\'t know.',
          ids: [node],
        ),
      ]);
    }
    final spec = type.setting(key);
    if (spec == null) {
      return CommandOutcome.refused([
        GraphProblem(
          'no_setting',
          '${type.title} has no setting "$key".',
          ids: [node, key],
        ),
      ]);
    }
    final problem = spec.check(value, node);
    if (problem != null) return CommandOutcome.refused([problem]);
    final before = n.settings[key];
    final settings = Map<String, Object?>.of(n.settings);
    if (value == null) {
      settings.remove(key);
    } else {
      settings[key] = value;
    }
    // Whoever sets it now, the mark of who wrote it before no longer holds.
    // The editor marks it again when an agent does.
    final marked = n.writers.containsKey(key);
    graph.nodes[node] = n.copyWith(
      settings: Map.unmodifiable(settings),
      writers: marked ? (Map.of(n.writers)..remove(key)) : null,
    );
    return CommandOutcome.ok(
      [SetSetting(node, key, before), if (marked) SetWriters(node, n.writers)],
      touched: [node],
    );
  }
}

/// Says which settings of a node an agent wrote last. Part of undo and paste;
/// after an agent's own edit, the editor works the marks out by itself.
class SetWriters extends GraphCommand {
  const SetWriters(this.node, this.writers);
  final String node;
  final Map<String, Author> writers;

  @override
  String get op => 'set_writers';

  @override
  Map<String, Object?> argsJson() => {
    'node': node,
    'by': writersToJson(writers),
  };

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final n = graph.nodes[node];
    if (n == null) return CommandOutcome.refused([_noNode(node)]);
    graph.nodes[node] = n.copyWith(writers: Map.unmodifiable(writers));
    return CommandOutcome.ok([SetWriters(node, n.writers)], touched: [node]);
  }
}

/// Renames a node; null goes back to the type's title.
class SetTitle extends GraphCommand {
  const SetTitle(this.node, this.title);
  final String node;
  final String? title;

  @override
  String get op => 'set_title';

  @override
  Map<String, Object?> argsJson() => {'node': node, 'title': title};

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final n = graph.nodes[node];
    if (n == null) return CommandOutcome.refused([_noNode(node)]);
    graph.nodes[node] = n.copyWith(title: title, clearTitle: title == null);
    return CommandOutcome.ok([SetTitle(node, n.title)], touched: [node]);
  }
}

/// Folds a node down to its title bar, or opens it again.
class SetCollapsed extends GraphCommand {
  const SetCollapsed(this.node, this.collapsed);
  final String node;
  final bool collapsed;

  @override
  String get op => 'set_collapsed';

  @override
  Map<String, Object?> argsJson() => {'node': node, 'collapsed': collapsed};

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final n = graph.nodes[node];
    if (n == null) return CommandOutcome.refused([_noNode(node)]);
    graph.nodes[node] = n.copyWith(collapsed: collapsed);
    return CommandOutcome.ok(
      [SetCollapsed(node, n.collapsed)],
      touched: [node],
    );
  }
}

/// Sets (or with null, empties) the graph inside a Subgraph node. Links to
/// sockets the new inside no longer has, or whose type no longer fits, are
/// removed in the same step, and undo puts them back.
class SetSubgraph extends GraphCommand {
  const SetSubgraph(this.node, this.graph);
  final String node;
  final Map<String, Object?>? graph;

  @override
  String get op => 'set_subgraph';

  @override
  Map<String, Object?> argsJson() => {'node': node, 'graph': graph};

  @override
  CommandOutcome apply(Graph graph, NodeTypeRegistry types) {
    final n = graph.nodes[node];
    if (n == null) {
      return CommandOutcome.refused([
        GraphProblem('no_node', 'There is no node $node.', ids: [node]),
      ]);
    }
    if (n.typeId != subgraphNodeTypeId) {
      return CommandOutcome.refused([
        GraphProblem(
          'not_subgraph',
          'Node $node is not a Subgraph.',
          ids: [node],
        ),
      ]);
    }
    final value = this.graph;
    // With the graph it goes into, or the file wouldn't open again. An editor
    // of an inner graph sets each level outwards, so the top one is checked.
    if (value != null &&
        nestsTooDeep({
          'nodes': [
            {'subgraph': value},
          ],
        })) {
      return CommandOutcome.refused([
        GraphProblem('bad_subgraph', graphTooDeepText, ids: [node]),
      ]);
    }
    if (value != null) {
      try {
        graphFromJson(value, types);
      } on GraphFormatException catch (e) {
        return CommandOutcome.refused([
          GraphProblem('bad_subgraph', e.message, ids: [node]),
        ]);
      } on Object catch (e) {
        return CommandOutcome.refused([
          GraphProblem('bad_subgraph', 'That is not a graph: $e', ids: [node]),
        ]);
      }
    }
    final old = n.subgraph;
    final changed = value == null
        ? n.copyWith(clearSubgraph: true)
        : n.copyWith(subgraph: value);
    graph.nodes[node] = changed;
    final type = types.typeOf(changed)!;
    final pruned = <Link>[];
    for (final l in graph.linksOf(node)) {
      final SocketSpec? mine;
      final Node? other;
      final SocketSpec? theirs;
      if (l.to.node == node) {
        mine = type.input(l.to.socket);
        other = graph.nodes[l.from.node];
        theirs = other == null
            ? null
            : types.typeOf(other)?.output(l.from.socket);
      } else {
        mine = type.output(l.from.socket);
        other = graph.nodes[l.to.node];
        theirs = other == null ? null : types.typeOf(other)?.input(l.to.socket);
      }
      final fits =
          mine != null &&
          (theirs == null ||
              (l.to.node == node
                  ? socketTypesFit(theirs.type, mine.type)
                  : socketTypesFit(mine.type, theirs.type)));
      if (!fits) pruned.add(l);
    }
    for (final l in pruned) {
      graph.links.remove(l.id);
    }
    return CommandOutcome.ok(
      [
        SetSubgraph(node, old),
        if (pruned.isNotEmpty) RestoreItems(links: pruned),
      ],
      touched: [node, for (final l in pruned) l.id],
    );
  }
}
