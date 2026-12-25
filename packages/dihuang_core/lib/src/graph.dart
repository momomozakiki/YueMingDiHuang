import 'dart:math';

import 'author.dart';
import 'viewport.dart';

/// A point in canvas space (not screen pixels).
class CanvasPoint {
  const CanvasPoint(this.x, this.y);
  final double x, y;

  CanvasPoint operator +(CanvasPoint o) => CanvasPoint(x + o.x, y + o.y);

  List<double> toJson() => [x, y];

  static CanvasPoint fromJson(Object? json) {
    if (json is List && json.length == 2 && json[0] is num && json[1] is num) {
      return CanvasPoint(
        (json[0] as num).toDouble(),
        (json[1] as num).toDouble(),
      );
    }
    throw FormatException('a point must be [x, y], got $json');
  }

  @override
  bool operator ==(Object other) =>
      other is CanvasPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => '($x, $y)';
}

/// One end of a link: a node and one of its socket keys.
class SocketRef {
  const SocketRef(this.node, this.socket);
  final String node, socket;

  List<String> toJson() => [node, socket];

  static SocketRef fromJson(Object? json) {
    if (json is List &&
        json.length == 2 &&
        json[0] is String &&
        json[1] is String) {
      return SocketRef(json[0] as String, json[1] as String);
    }
    throw FormatException('a socket must be [node, socket], got $json');
  }

  @override
  bool operator ==(Object other) =>
      other is SocketRef && other.node == node && other.socket == socket;

  @override
  int get hashCode => Object.hash(node, socket);

  @override
  String toString() => '$node.$socket';
}

/// A node placed on the canvas. Values are fixed; a change makes a copy.
class Node {
  const Node({
    required this.id,
    required this.typeId,
    this.typeVersion = 1,
    required this.position,
    this.title,
    this.collapsed = false,
    this.settings = const {},
    this.subgraph,
    this.writers = const {},
  });

  final String id;
  final String typeId;
  final int typeVersion;
  final CanvasPoint position;

  /// Null shows the node type's title.
  final String? title;
  final bool collapsed;

  /// Only settings that differ from the type's default need to be here.
  final Map<String, Object?> settings;

  /// A Subgraph node's inside: a whole graph in the graph file's form.
  /// Null for every other node, and for an empty Subgraph.
  final Map<String, Object?>? subgraph;

  /// The agent that last wrote a setting, for those that one did.
  final Map<String, Author> writers;

  Node copyWith({
    CanvasPoint? position,
    String? title,
    bool clearTitle = false,
    bool? collapsed,
    Map<String, Object?>? settings,
    Map<String, Object?>? subgraph,
    bool clearSubgraph = false,
    Map<String, Author>? writers,
  }) => Node(
    id: id,
    typeId: typeId,
    typeVersion: typeVersion,
    position: position ?? this.position,
    title: clearTitle ? null : (title ?? this.title),
    collapsed: collapsed ?? this.collapsed,
    settings: settings ?? this.settings,
    subgraph: clearSubgraph ? null : (subgraph ?? this.subgraph),
    writers: writers ?? this.writers,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': typeId,
    'typeVersion': typeVersion,
    'pos': position.toJson(),
    if (title != null) 'title': title,
    if (collapsed) 'collapsed': true,
    if (settings.isNotEmpty) 'settings': settings,
    if (subgraph != null) 'subgraph': subgraph,
    if (writers.isNotEmpty) 'writtenBy': writersToJson(writers),
  };

  static Node fromJson(Map<String, Object?> json) => Node(
    id: _string(json, 'id'),
    typeId: _string(json, 'type'),
    typeVersion: (json['typeVersion'] as int?) ?? 1,
    position: CanvasPoint.fromJson(json['pos']),
    title: json['title'] as String?,
    collapsed: (json['collapsed'] as bool?) ?? false,
    settings: Map<String, Object?>.from((json['settings'] as Map?) ?? const {}),
    subgraph: (json['subgraph'] as Map?)?.cast<String, Object?>(),
    writers: writersFromJson(
      json['writtenBy'],
      (json['settings'] as Map?) ?? const {},
    ),
  );
}

/// A link from an output socket to an input socket. [via] holds reroute
/// points the link passes through, in order from output to input.
class Link {
  const Link({
    required this.id,
    required this.from,
    required this.to,
    this.via = const [],
  });

  final String id;
  final SocketRef from, to;
  final List<CanvasPoint> via;

  Link copyWith({SocketRef? from, SocketRef? to, List<CanvasPoint>? via}) =>
      Link(
        id: id,
        from: from ?? this.from,
        to: to ?? this.to,
        via: via ?? this.via,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from.toJson(),
    'to': to.toJson(),
    if (via.isNotEmpty) 'via': [for (final p in via) p.toJson()],
  };

  static Link fromJson(Map<String, Object?> json) => Link(
    id: _string(json, 'id'),
    from: SocketRef.fromJson(json['from']),
    to: SocketRef.fromJson(json['to']),
    via: List.unmodifiable([
      for (final p in (json['via'] as List? ?? const []))
        CanvasPoint.fromJson(p),
    ]),
  );
}

/// A titled box drawn behind nodes to group them. Dragging its title bar
/// moves the nodes whose middle is inside it.
class Group {
  const Group({required this.id, required this.title, required this.box});

  final String id;
  final String title;
  final CanvasRect box;

  Group copyWith({String? title, CanvasRect? box}) =>
      Group(id: id, title: title ?? this.title, box: box ?? this.box);

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'box': [box.left, box.top, box.right, box.bottom],
  };

  static Group fromJson(Map<String, Object?> json) {
    final b = json['box'];
    if (b is! List || b.length != 4 || b.any((v) => v is! num)) {
      throw FormatException(
        'a group box must be [left, top, right, bottom], got $b',
      );
    }
    final v = [for (final x in b) (x as num).toDouble()];
    return Group(
      id: _string(json, 'id'),
      title: (json['title'] as String?) ?? 'Group',
      box: CanvasRect(v[0], v[1], v[2], v[3]),
    );
  }
}

/// Where the canvas was looking when the graph was saved.
class GraphView {
  const GraphView({this.pan = const CanvasPoint(0, 0), this.zoom = 1.0});
  final CanvasPoint pan;
  final double zoom;

  Map<String, Object?> toJson() => {'pan': pan.toJson(), 'zoom': zoom};

  static GraphView fromJson(Map<String, Object?> json) => GraphView(
    pan: CanvasPoint.fromJson(json['pan'] ?? const [0, 0]),
    zoom: ((json['zoom'] as num?) ?? 1.0).toDouble(),
  );
}

/// The graph: nodes, links and the counters that make new ids. Ids are made
/// here from counters saved with the graph, so an id is never reused, even
/// after its node was deleted and the file reopened.
///
/// The graph is changed only through commands (`commands.dart`), which check
/// the rules and record how to undo.
class Graph {
  Graph({String? id, this.view = const GraphView()}) : id = id ?? newGraphId();

  final String id;
  GraphView view;

  final Map<String, Node> nodes = {};
  final Map<String, Link> links = {};
  final Map<String, Group> groups = {};
  int _nextNode = 1, _nextLink = 1, _nextGroup = 1;

  /// The counters, for the file.
  int get nextNodeNumber => _nextNode;
  int get nextLinkNumber => _nextLink;
  int get nextGroupNumber => _nextGroup;

  String takeGroupId() => 'g${_nextGroup++}';

  String takeNodeId() => 'n${_nextNode++}';

  /// The id the next new node gets, so one batch can add a node and link
  /// it (add the node first, then the link).
  String get nextNodeId => 'n$_nextNode';
  String takeLinkId() => 'l${_nextLink++}';

  /// Moves a counter past an id read from a file or restored by undo, so it
  /// is never handed out again.
  void reserveId(String id) {
    final m = RegExp(r'^([nlg])(\d+)$').firstMatch(id);
    if (m == null) return;
    final n = int.parse(m.group(2)!) + 1;
    switch (m.group(1)) {
      case 'n':
        _nextNode = max(_nextNode, n);
      case 'l':
        _nextLink = max(_nextLink, n);
      default:
        _nextGroup = max(_nextGroup, n);
    }
  }

  /// Puts both counters back to exactly these numbers. Only for rolling back
  /// a refused batch, whose ids were never seen by anyone.
  /// Makes this graph hold what [other] holds (nodes, links, groups, view
  /// and counters), keeping its own id. Used to show a fresh copy of a
  /// subgraph in the same place.
  void replaceWith(Graph other) {
    nodes
      ..clear()
      ..addAll(other.nodes);
    links
      ..clear()
      ..addAll(other.links);
    groups
      ..clear()
      ..addAll(other.groups);
    view = other.view;
    _nextNode = other._nextNode;
    _nextLink = other._nextLink;
    _nextGroup = other._nextGroup;
  }

  void rewindCounters({required int node, required int link, int? group}) {
    _nextNode = node;
    _nextLink = link;
    if (group != null) _nextGroup = group;
  }

  /// Nodes in the order they were made (by id number), as saved in files.
  List<Node> get nodesInOrder => _ordered(nodes.values, (n) => n.id);

  /// Groups in the order they were made, as saved in files.
  List<Group> get groupsInOrder => _ordered(groups.values, (g) => g.id);

  /// Links in the order they were made, as saved in files.
  List<Link> get linksInOrder => _ordered(links.values, (l) => l.id);

  static List<T> _ordered<T>(Iterable<T> items, String Function(T) id) {
    // Ids inside a flattened subgraph look like "n5/n2" (and links
    // "n5/l3#0"): order by each part's number in turn, then by the text.
    List<int> numbers(String s) => [
      for (final part in s.split('/'))
        int.tryParse(part.split('#').first.substring(min(1, part.length))) ?? 0,
    ];
    int compare(T a, T b) {
      final x = numbers(id(a)), y = numbers(id(b));
      for (var i = 0; i < x.length && i < y.length; i++) {
        final c = x[i].compareTo(y[i]);
        if (c != 0) return c;
      }
      final c = x.length.compareTo(y.length);
      return c != 0 ? c : id(a).compareTo(id(b));
    }

    return items.toList()..sort(compare);
  }

  void setCounters({required int node, required int link, int group = 1}) {
    _nextNode = max(_nextNode, node);
    _nextLink = max(_nextLink, link);
    _nextGroup = max(_nextGroup, group);
  }

  /// The link into [input], if any (an input takes at most one).
  Link? linkInto(SocketRef input) {
    for (final l in links.values) {
      if (l.to == input) return l;
    }
    return null;
  }

  /// Every link that touches [nodeId].
  List<Link> linksOf(String nodeId) => [
    for (final l in links.values)
      if (l.from.node == nodeId || l.to.node == nodeId) l,
  ];

  static String newGraphId() {
    final r = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return 'g${List.generate(10, (_) => chars[r.nextInt(chars.length)]).join()}';
  }
}

String _string(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v is String && v.isNotEmpty) return v;
  throw FormatException('"$key" must be a non-empty string, got $v');
}
