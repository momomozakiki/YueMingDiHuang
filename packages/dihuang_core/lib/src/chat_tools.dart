import 'agent_tools.dart';
import 'author.dart';
import 'saved_chat.dart';

/// What an agent may do with the person's chats: see their titles and rename
/// them. It never gets a message. A new name follows the rules of the
/// person's own ([chatNameProblem]), and the chat remembers who gave it and
/// the name before, so the person can undo it.
class ChatTools extends AgentTools {
  ChatTools({
    required this.chats,
    required this.rename,
    required this.allowed,
    super.clock,
  });

  /// Every chat, the one used last first.
  final List<SavedChat> Function() chats;

  /// Names a chat; gives back why it couldn't, or null.
  final String? Function(String id, String title, Author by) rename;

  /// Whether the owner lets agents at the chats now (`chat.agent_access`).
  final bool Function() allowed;

  @override
  List<ToolSpec> specs({bool readOnly = false}) => [
    for (final s in _specs)
      if (!readOnly || s.readOnly) s,
  ];

  @override
  Future<ToolResult> perform(
    String name,
    Map<String, Object?> args,
    Author author,
  ) async {
    // The tools are listed even so, so that an agent can say what to turn on.
    if (!allowed()) {
      return const ToolResult.error(
        'chats_off',
        'The owner keeps chats closed to agents. They can turn on "Agent '
            'access" under Chat in Settings.',
      );
    }
    switch (name) {
      case 'list_chats':
        final most = args['limit'] ?? 100;
        if (most is! num || !most.isFinite || most % 1 != 0 || most < 1) {
          throw const BadArguments('"limit" must be a whole number from 1');
        }
        final all = chats();
        return ToolResult.ok({
          'chats': [for (final c in all.take(most.toInt())) _line(c)],
          'total': all.length,
        });
      case 'rename_chat':
        final id = args['id'], title = args['title'];
        if (id is! String || id.isEmpty) {
          throw const BadArguments('needs "id" (text)');
        }
        if (title is! String) {
          throw const BadArguments('needs "title" (text)');
        }
        SavedChat? find() => chats().where((c) => c.id == id).firstOrNull;
        final before = find();
        if (before == null) {
          return ToolResult.error(
            'no_chat',
            'There is no chat "$id". list_chats gives the ids.',
          );
        }
        final problem = rename(id, title, author);
        if (problem != null) return ToolResult.error('bad_title', problem);
        return ToolResult.ok({
          'id': id,
          'title': find()?.name ?? before.name,
          'title_before': before.name,
        });
    }
    return ToolResult.error('no_tool', 'There is no tool "$name".');
  }
}

Map<String, Object?> _line(SavedChat c) => {
  'id': c.id,
  'title': c.name,
  'last_used': c.updated.toUtc().toIso8601String(),
};

const _specs = [
  ToolSpec(
    name: 'list_chats',
    title: 'List chats',
    description:
        'The owner\'s chats, the one used last first: each one\'s id, title '
        'and when it was last used. The messages are never given.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'description': 'How many chats to return (default 100).',
        },
      },
    },
    readOnly: true,
  ),
  ToolSpec(
    name: 'rename_chat',
    title: 'Rename a chat',
    description:
        'Gives a chat a new title: one line of at most $chatNameMaxLength '
        'characters. An empty title goes back to the first words of the chat. '
        'The owner sees which agent renamed it and can undo it.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'id': {'type': 'string'},
        'title': {'type': 'string'},
      },
      'required': ['id', 'title'],
    },
  ),
];
