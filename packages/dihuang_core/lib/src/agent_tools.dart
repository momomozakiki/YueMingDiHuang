import 'author.dart';
import 'connection.dart' show DataLabel;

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
  const ToolResult.ok(this.data, {this.label = DataLabel.public})
    : code = null,
      message = null;
  const ToolResult.error(String this.code, String this.message, {this.data})
    : label = DataLabel.public;

  final Map<String, Object?>? data;
  final String? code;
  final String? message;

  /// How private [data] is, for a Builder inside the app: its model only gets
  /// what its connection may have. It isn't part of [toJson].
  final DataLabel label;

  bool get ok => code == null;

  Map<String, Object?> toJson() => ok
      ? {'ok': true, ...?data}
      : {'ok': false, 'error': code, 'message': message, ...?data};
}

/// Thrown by [AgentTools.perform] for arguments it can't use; the agent gets
/// [message] back.
class BadArguments implements Exception {
  const BadArguments(this.message);
  final String message;
}

/// A set of tools for agents, written once and used through two doors: MCP
/// for an agent outside the app, and [call] itself for one inside it. Both
/// pass the same checks.
abstract class AgentTools {
  AgentTools({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final _calls = <DateTime>[];

  /// The tools an agent may use: only the reading ones when [readOnly].
  List<ToolSpec> specs({bool readOnly = false});

  /// Does the work of tool [name], one of [specs]. [call] has checked the
  /// limits by then.
  Future<ToolResult> perform(
    String name,
    Map<String, Object?> args,
    Author author,
  );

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
      return await perform(name, args, author);
    } on BadArguments catch (e) {
      return ToolResult.error('bad_arguments', e.message);
    }
  }
}

/// Several sets of tools as one, so that they share one limit on calls.
class ToolGroup extends AgentTools {
  ToolGroup(this.sets, {super.clock});

  final List<AgentTools> sets;

  @override
  List<ToolSpec> specs({bool readOnly = false}) => [
    for (final s in sets) ...s.specs(readOnly: readOnly),
  ];

  @override
  Future<ToolResult> perform(
    String name,
    Map<String, Object?> args,
    Author author,
  ) => sets
      .firstWhere((s) => s.specs().any((t) => t.name == name))
      .perform(name, args, author);
}
