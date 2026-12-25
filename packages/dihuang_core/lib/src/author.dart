import 'unseen.dart';

/// Who made a change: the owner, a builder node, an MCP client or the app
/// itself. Every batch and every settings change carries one.
enum AuthorKind { owner, builder, mcp, system }

class Author {
  const Author(this.kind, [this.name = '']);

  static const owner = Author(AuthorKind.owner);
  static const system = Author(AuthorKind.system);

  /// A builder node, named by its node id.
  const Author.builder(String nodeId) : this(AuthorKind.builder, nodeId);

  /// An MCP client, named as it introduced itself.
  const Author.mcp(String clientName) : this(AuthorKind.mcp, clientName);

  final AuthorKind kind;
  final String name;

  /// As it is kept with what it wrote. An outside agent gives its own name, so
  /// it is made short and safe to show.
  Author get signed => Author(kind, shownName(name));

  bool get isAgent => kind == AuthorKind.builder || kind == AuthorKind.mcp;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (name.isNotEmpty) 'name': name,
  };

  static Author fromJson(Map<String, Object?> json) {
    final kind = AuthorKind.values.firstWhere(
      (k) => k.name == json['kind'],
      orElse: () =>
          throw FormatException('unknown author kind ${json['kind']}'),
    );
    return Author(kind, (json['name'] as String?) ?? '');
  }

  @override
  bool operator ==(Object other) =>
      other is Author && other.kind == kind && other.name == name;

  @override
  int get hashCode => Object.hash(kind, name);

  @override
  String toString() => name.isEmpty ? kind.name : '${kind.name}:$name';
}

/// Reads the marks in a file: the agent that wrote each setting. An entry
/// that can't be read still says that some agent wrote it. One for a setting
/// without text says nothing, and is left out.
Map<String, Author> writersFromJson(
  Object? json,
  Map<Object?, Object?> settings,
) => {
  if (json is Map)
    for (final MapEntry(:key, :value) in json.entries)
      if (key is String)
        if (settings[key] case final String text when text.isNotEmpty)
          key: _writer(value),
};

/// Reads the marks as [writersToJson] wrote them.
Map<String, Author> writersFromCommand(Object? json) => {
  if (json is Map)
    for (final MapEntry(:key, :value) in json.entries)
      if (key is String) key: _writer(value),
};

Author _writer(Object? json) {
  final kind = json is Map ? json['kind'] : null;
  final name = json is Map ? json['name'] : null;
  for (final k in const [AuthorKind.builder, AuthorKind.mcp]) {
    if (k.name == kind) return Author(k, name is String ? name : '').signed;
  }
  return const Author.mcp('');
}

Map<String, Object?> writersToJson(Map<String, Author> writers) => {
  for (final e in writers.entries) e.key: e.value.toJson(),
};
