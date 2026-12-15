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
