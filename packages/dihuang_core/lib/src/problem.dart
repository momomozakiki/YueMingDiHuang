/// A rule a change or a file broke, as data, so a person or an agent can read
/// what went wrong and fix it (plan: "validation returns structured problems").
class GraphProblem {
  const GraphProblem(this.code, this.message, {this.ids = const []});

  /// A short stable name, such as `input_taken` or `type_mismatch`.
  final String code;

  /// One plain sentence for a person.
  final String message;

  /// The node, link, socket or setting ids the problem is about.
  final List<String> ids;

  Map<String, Object?> toJson() => {
    'code': code,
    'message': message,
    'ids': ids,
  };

  @override
  String toString() => '$code: $message${ids.isEmpty ? '' : ' ($ids)'}';
}

/// Thrown when a graph file can't be read at all (wrong format, newer version,
/// not JSON). Problems inside a readable file are reported, not thrown.
class GraphFormatException implements Exception {
  const GraphFormatException(this.message);
  final String message;

  @override
  String toString() => 'GraphFormatException: $message';
}
