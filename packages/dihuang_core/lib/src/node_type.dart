import 'graph.dart';
import 'problem.dart';

/// The socket type that links to any other type.
const anySocketType = 'any';

/// True when an output of type [from] may feed an input of type [to]: the
/// same type, or either side is [anySocketType].
bool socketTypesFit(String from, String to) =>
    from == to || from == anySocketType || to == anySocketType;

/// An input or output socket on a node type.
class SocketSpec {
  const SocketSpec(this.key, this.type, {String? label, this.required = false})
    : label = label ?? key;

  final String key;
  final String type;
  final String label;

  /// Inputs only: the node can't run without a link here.
  final bool required;
}

/// The kinds of setting a node can show in its body.
enum SettingKind {
  text,
  multiline,
  number,
  toggle,
  choice,
  connection,

  /// One of the person's MCP servers, by its id.
  server,

  /// The ticked tools of the server picked above: each name with the digest
  /// it had when it was ticked. Only the owner can tick one.
  tools,
}

/// One setting a node type offers, with its default and limits.
class SettingSpec {
  const SettingSpec(
    this.key,
    this.kind, {
    String? label,
    this.defaultValue,
    this.min,
    this.max,
    this.choices = const [],
  }) : label = label ?? key;

  final String key;
  final SettingKind kind;
  final String label;
  final Object? defaultValue;

  /// Number settings only.
  final num? min, max;

  /// Choice settings only.
  final List<String> choices;

  /// Null when [value] fits this setting, else the problem.
  GraphProblem? check(Object? value, String nodeId) {
    GraphProblem bad(String why) =>
        GraphProblem('bad_setting', 'Setting "$key" $why.', ids: [nodeId, key]);
    if (value == null) return null; // null means "use the default"
    switch (kind) {
      case SettingKind.text:
      case SettingKind.multiline:
      case SettingKind.connection:
      case SettingKind.server:
        if (value is! String) return bad('needs text');
      case SettingKind.tools:
        if (value is! Map ||
            value.length > 200 ||
            value.entries.any((e) => e.key is! String || e.value is! String)) {
          return bad('needs tool names, each with its digest');
        }
      case SettingKind.toggle:
        if (value is! bool) return bad('needs true or false');
      case SettingKind.number:
        if (value is! num) return bad('needs a number');
        if (min != null && value < min!) {
          return bad('is below its minimum $min');
        }
        if (max != null && value > max!) {
          return bad('is above its maximum $max');
        }
      case SettingKind.choice:
        if (value is! String || !choices.contains(value)) {
          return bad('must be one of ${choices.join(', ')}');
        }
    }
    return null;
  }
}

/// What a kind of node looks like and offers. Defined in code and registered
/// when the app starts; a graph file stores only [typeId] and [version].
class NodeType {
  NodeType({
    required this.typeId,
    required this.title,
    this.category = 'General',
    this.description = '',
    this.version = 1,
    this.inputs = const [],
    this.outputs = const [],
    this.settings = const [],
    this.showsResult = false,
    this.perNode,
    this.hidden = false,
  }) {
    _unique([for (final s in inputs) s.key], 'input');
    _unique([for (final s in outputs) s.key], 'output');
    _unique([for (final s in settings) s.key], 'setting');
  }

  final String typeId;
  final String title;
  final String category;

  /// One short line for the node library: what the node does.
  final String description;
  final int version;
  final List<SocketSpec> inputs;
  final List<SocketSpec> outputs;
  final List<SettingSpec> settings;

  /// True for a node that shows what a run produced (such as an Output
  /// node), so it gets room in its body for the text.
  final bool showsResult;

  /// Never offered to add: used only inside the core, such as in runs.
  final bool hidden;

  /// For a type whose sockets depend on the node (a Subgraph's come from
  /// the graph inside it): gives the type for that one node. Read it
  /// through [NodeTypeRegistry.typeOf].
  final NodeType Function(Node node, NodeTypeRegistry types)? perNode;

  SocketSpec? input(String key) => _find(inputs, key);
  SocketSpec? output(String key) => _find(outputs, key);
  SettingSpec? setting(String key) {
    for (final s in settings) {
      if (s.key == key) return s;
    }
    return null;
  }

  static SocketSpec? _find(List<SocketSpec> list, String key) {
    for (final s in list) {
      if (s.key == key) return s;
    }
    return null;
  }

  void _unique(List<String> keys, String what) {
    if (keys.toSet().length != keys.length) {
      throw ArgumentError('node type $typeId has a repeated $what key');
    }
  }
}

/// The node types an app knows, by type id.
class NodeTypeRegistry {
  final _types = <String, NodeType>{};

  void register(NodeType type) {
    if (_types.containsKey(type.typeId)) {
      throw ArgumentError('node type ${type.typeId} is already registered');
    }
    _types[type.typeId] = type;
  }

  NodeType? operator [](String typeId) => _types[typeId];

  final _perNode = Expando<NodeType>('node type');

  /// The type of [node] as it is now: the registered type, or for a type
  /// with [NodeType.perNode], the one made for this node. Nodes never
  /// change (a change makes a new one), so the answer is kept per node.
  NodeType? typeOf(Node node) {
    final t = _types[node.typeId];
    final make = t?.perNode;
    if (t == null || make == null) return t;
    return _perNode[node] ??= make(node, this);
  }

  Iterable<NodeType> get all => _types.values;
}
