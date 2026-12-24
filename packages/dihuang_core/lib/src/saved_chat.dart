import 'dart:convert';
import 'dart:math' as math;

import 'author.dart';
import 'chat.dart';
import 'connection.dart';
import 'settings.dart';

/// The chat screen.
const chatSettings = [
  SettingDef.number(
    'chat.send_tokens',
    group: SettingGroup.safety,
    defaultValue: 12000,
    min: 500,
    max: 1000000,
    description:
        'About how many tokens of a chat go to the model with each message. '
        'A longer chat leaves out its oldest messages, and a line in the '
        'chat says so. A bigger number can cost more on a paid service.',
  ),
  SettingDef.choice(
    'chat.cost_ask',
    group: SettingGroup.safety,
    defaultValue: 'every_message',
    choices: ['every_message', 'first_message'],
    description:
        'When a chat asks before it uses a service that may cost money: every '
        'message, or the first one of each chat while the app is open. The '
        'spending limit holds either way.',
  ),
  SettingDef.toggle(
    'chat.open_first',
    group: SettingGroup.ordinary,
    defaultValue: false,
    description: 'Start the app on Chat instead of the canvas.',
  ),
  SettingDef.toggle(
    'chat.side',
    group: SettingGroup.ordinary,
    defaultValue: true,
    description:
        'Show the model, tokens and settings to the right of the open chat.',
  ),
  SettingDef.toggle(
    'chat.agent_access',
    group: SettingGroup.safety,
    defaultValue: false,
    description:
        'Lets agents see the titles of your chats and rename them. They never '
        'see the messages, but a chat you haven\'t named has the first words '
        'of its first message as its title. Agents outside the studio, such as '
        'Claude Code, also need "Enabled" on under Agent access (MCP).',
  ),
];

/// The file of one chat.
const chatFormatName = 'yueming_dihuang.chat';
const chatFormatVersion = 1;

/// The name of a chat before its first message gives it one.
const newChatName = 'New chat';

/// The longest name a chat may have, in characters.
const chatNameMaxLength = 80;

/// [typed] as the name of a chat: on one line, without the ends.
String cleanChatName(String typed) =>
    typed.replaceAll(RegExp(r'[\s\p{Cc}]+', unicode: true), ' ').trim();

/// Why [typed] can't be the name of a chat, or null when it can. The same
/// rules hold for the person and for an agent.
String? chatNameProblem(String typed) {
  final t = cleanChatName(typed);
  if (holdsKey(t)) return 'This looks like a key.';
  if (t.length > chatNameMaxLength) {
    return 'Use at most $chatNameMaxLength characters.';
  }
  return null;
}

/// That an agent gave a chat the name it has now, and what it was before.
class AgentRename {
  const AgentRename({
    required this.by,
    required this.name,
    required this.named,
  });

  final Author by;

  /// The name before, and whether the person had given it.
  final String name;
  final bool named;

  Map<String, Object?> toJson() => {
    'by': by.toJson(),
    'from': name,
    'named': named,
  };

  static AgentRename _read(Object? json) {
    final m = _map(json, 'its new name');
    final Author by;
    try {
      by = Author.fromJson(_map(m['by'], 'its new name'));
    } on Object {
      throw const ChatFormatException(
        'bad_format',
        'It is damaged at its new name.',
      );
    }
    return AgentRename(
      by: by,
      name: _string(m, 'from'),
      named: m['named'] == true,
    );
  }
}

/// One message of a saved chat: what the person typed (`user`) or the
/// model's reply (`assistant`).
class SavedMessage {
  const SavedMessage.user(this.text, {required this.at})
    : role = 'user',
      thinking = '',
      connection = '',
      model = '',
      finishReason = '',
      counts = ReplyCounts.none,
      problemCode = null,
      problem = null,
      leftOut = 0;

  const SavedMessage.reply(
    this.text, {
    required this.at,
    this.thinking = '',
    this.connection = '',
    this.model = '',
    this.finishReason = '',
    this.counts = ReplyCounts.none,
    this.problemCode,
    this.problem,
    this.leftOut = 0,
  }) : role = 'assistant';

  final String role;
  final String text;
  final DateTime at;

  /// The model's thinking, when the server sent it apart.
  final String thinking;

  /// The connection's name and the model that wrote this reply. Names, not
  /// ids, so an old reply still says who wrote it.
  final String connection, model;

  /// `stop`, `length`, or what the server said; empty when it said nothing.
  final String finishReason;

  /// What the server counted and how long it took.
  final ReplyCounts counts;

  /// How the reply went wrong, as in [ChatResult]; null when it didn't.
  /// [text] then holds what arrived before that.
  final String? problemCode, problem;

  /// How many of the chat's oldest messages weren't sent for this reply,
  /// because the chat had grown too long.
  final int leftOut;

  bool get isReply => role == 'assistant';
  bool get failed => problemCode != null;

  Map<String, Object?> toJson() => {
    'role': role,
    'text': text,
    if (thinking.isNotEmpty) 'thinking': thinking,
    'at': at.toUtc().toIso8601String(),
    if (connection.isNotEmpty) 'connection': connection,
    if (model.isNotEmpty) 'model': model,
    if (finishReason.isNotEmpty) 'finish': finishReason,
    'input_tokens': ?counts.input,
    'cached_tokens': ?counts.cached,
    'output_tokens': ?counts.output,
    'thinking_tokens': ?counts.thinking,
    'first_word_ms': ?counts.firstWord?.inMilliseconds,
    'took_ms': ?counts.took?.inMilliseconds,
    if (counts.speed case final s?)
      'tokens_a_second': double.parse(s.toStringAsFixed(2)),
    if (problemCode != null) 'problem': {'code': problemCode, 'text': problem},
    if (leftOut > 0) 'left_out': leftOut,
  };

  static SavedMessage _read(Object? json) {
    final m = _map(json, 'a message');
    final at = _time(m['at'], 'a message');
    final text = _string(m, 'text');
    switch (m['role']) {
      case 'user':
        return SavedMessage.user(text, at: at);
      case 'assistant':
        final p = m['problem'] == null ? null : _map(m['problem'], 'a problem');
        return SavedMessage.reply(
          text,
          at: at,
          thinking: _string(m, 'thinking', or: ''),
          connection: _string(m, 'connection', or: ''),
          model: _string(m, 'model', or: ''),
          finishReason: _string(m, 'finish', or: ''),
          counts: ReplyCounts(
            input: _count(m, 'input_tokens'),
            cached: _count(m, 'cached_tokens'),
            output: _count(m, 'output_tokens'),
            thinking: _count(m, 'thinking_tokens'),
            firstWord: _span(m, 'first_word_ms'),
            took: _span(m, 'took_ms'),
            speed: switch (m['tokens_a_second']) {
              final num n when n > 0 => n.toDouble(),
              _ => null,
            },
          ),
          problemCode: p == null ? null : _string(p, 'code'),
          problem: p == null ? null : _string(p, 'text'),
          leftOut: _count(m, 'left_out') ?? 0,
        );
      default:
        throw const ChatFormatException(
          'bad_format',
          'A message in it is from neither you nor a model.',
        );
    }
  }
}

/// One chat as it is kept: its name, the connection and model it uses, its
/// instructions, its own model settings, its switches and its messages. It
/// never holds a key: only the connection's id. A change makes a new one, so
/// what is being saved never changes under way.
class SavedChat {
  SavedChat({
    required this.id,
    required this.created,
    DateTime? updated,
    this.name = newChatName,
    this.named = false,
    this.agentRename,
    this.connection = '',
    this.model = '',
    this.instructions = '',
    this.modelSettings = const {},
    this.switches = const {},
    this.messages = const [],
  }) : updated = updated ?? created;

  /// The chat's file name without `.json`. Not repeated inside the file, so a
  /// copy of a file is a chat of its own.
  final String id;
  final DateTime created, updated;
  final String name;

  /// True once the chat was given a name; until then its first message does.
  final bool named;

  /// Set while the name is one that an agent gave and the person has neither
  /// kept nor undone.
  final AgentRename? agentRename;

  /// The [Connection.id] it uses, and the model when it isn't the one picked
  /// for the connection.
  final String connection, model;

  /// How the model should answer in this chat (its system message).
  final String instructions;

  /// What this chat sets in place of the connection's model settings.
  final Map<String, Object> modelSettings;

  /// What is switched on or off for this chat, by name.
  final Map<String, bool> switches;
  final List<SavedMessage> messages;

  bool get isEmpty => messages.isEmpty;

  SavedChat copyWith({
    DateTime? updated,
    String? name,
    bool? named,
    String? connection,
    String? model,
    String? instructions,
    Map<String, Object>? modelSettings,
    Map<String, bool>? switches,
    List<SavedMessage>? messages,
  }) => SavedChat(
    id: id,
    created: created,
    updated: updated ?? this.updated,
    name: name ?? this.name,
    named: named ?? this.named,
    agentRename: agentRename,
    connection: connection ?? this.connection,
    model: model ?? this.model,
    instructions: instructions ?? this.instructions,
    modelSettings: modelSettings ?? this.modelSettings,
    switches: switches ?? this.switches,
    messages: messages ?? this.messages,
  );

  SavedChat _called(String name, bool named, [AgentRename? by]) => SavedChat(
    id: id,
    created: created,
    updated: updated,
    name: name,
    named: named,
    agentRename: by,
    connection: connection,
    model: model,
    instructions: instructions,
    modelSettings: modelSettings,
    switches: switches,
    messages: messages,
  );

  /// The name its first message gives it.
  String get _ownName =>
      messages.isEmpty ? newChatName : nameFromMessage(messages.first.text);

  /// This chat named [typed], which has no [chatNameProblem]. An empty name
  /// takes the one from its first message again. A new name from an agent is
  /// remembered as [agentRename] with the last name that wasn't an agent's. A
  /// new name doesn't count as using the chat, so [updated] stays.
  SavedChat renamed(String typed, {Author by = Author.owner}) {
    final t = cleanChatName(typed);
    final named = t.isNotEmpty;
    final name = named ? t : _ownName;
    if (!by.isAgent) return _called(name, named);
    if (name == this.name) return this;
    final before =
        agentRename ?? AgentRename(by: by, name: this.name, named: this.named);
    if (name == before.name) return _called(name, before.named);
    // The agent chose its own name, so it is kept short and free of keys.
    final who = withoutKeys(cleanChatName(by.name));
    return _called(
      name,
      named,
      AgentRename(
        by: Author(by.kind, String.fromCharCodes(who.runes.take(40))),
        name: before.name,
        named: before.named,
      ),
    );
  }

  /// This chat with the name it had before an agent renamed it.
  SavedChat renameUndone() => switch (agentRename) {
    null => this,
    final r => _called(r.named ? r.name : _ownName, r.named),
  };

  /// This chat with the agent's name kept for good.
  SavedChat renameKept() => _called(name, named);

  /// [c] as this chat uses it: with the chat's own model and settings.
  Connection use(Connection c) => c.copyWith(
    model: model.isEmpty ? null : model,
    modelSettings: modelSettings.isEmpty
        ? null
        : {...c.modelSettings, ...modelSettings},
  );

  Map<String, Object?> toJson() => {
    'format': chatFormatName,
    'version': chatFormatVersion,
    'name': name,
    'named': named,
    'renamed': ?agentRename?.toJson(),
    'created': created.toUtc().toIso8601String(),
    'updated': updated.toUtc().toIso8601String(),
    'connection': connection,
    if (model.isNotEmpty) 'model': model,
    if (instructions.isNotEmpty) 'instructions': instructions,
    if (modelSettings.isNotEmpty) 'model_settings': modelSettings,
    if (switches.isNotEmpty) 'switches': switches,
    'messages': [for (final m in messages) m.toJson()],
  };

  String toText() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Reads a chat's file. Throws a [ChatFormatException] with one plain
  /// sentence when it is damaged, newer than this app, or holds a key.
  static SavedChat fromText(String id, String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const ChatFormatException(
        'bad_format',
        'It is damaged: it isn\'t JSON.',
      );
    }
    if (json is! Map<String, Object?> || json['format'] != chatFormatName) {
      throw const ChatFormatException('bad_format', 'It isn\'t a chat.');
    }
    final version = json['version'];
    if (version is! int || version < 1) {
      throw const ChatFormatException(
        'bad_format',
        'It has no valid version number.',
      );
    }
    if (version > chatFormatVersion) {
      throw const ChatFormatException(
        'newer',
        'It was saved by a newer version of the app.',
      );
    }
    if (_holdsKey(json)) {
      throw const ChatFormatException(
        'key_in_file',
        'It holds what looks like a key. Keys belong on the Connections page.',
      );
    }
    final messages = json['messages'];
    if (messages is! List<Object?>) {
      throw const ChatFormatException(
        'bad_format',
        'It is damaged: it has no messages.',
      );
    }
    final settings = json['model_settings'] == null
        ? const <String, Object?>{}
        : _map(json['model_settings'], 'its model settings');
    final switches = json['switches'] == null
        ? const <String, Object?>{}
        : _map(json['switches'], 'its switches');
    if (switches.values.any((v) => v is! bool)) {
      throw const ChatFormatException(
        'bad_format',
        'It is damaged: a switch is neither on nor off.',
      );
    }
    return SavedChat(
      id: id,
      created: _time(json['created'], 'the chat'),
      updated: _time(json['updated'], 'the chat'),
      name: _string(json, 'name'),
      named: json['named'] == true,
      agentRename: json['renamed'] == null
          ? null
          : AgentRename._read(json['renamed']),
      connection: _string(json, 'connection', or: ''),
      model: _string(json, 'model', or: ''),
      instructions: _string(json, 'instructions', or: ''),
      modelSettings: {
        for (final e in settings.entries)
          if (e.value case final Object v)
            e.key: v is List<Object?> ? [...v.whereType<String>()] : v,
      },
      switches: switches.cast<String, bool>(),
      messages: [for (final m in messages) SavedMessage._read(m)],
    );
  }
}

/// Why a chat's file can't be read.
class ChatFormatException implements Exception {
  const ChatFormatException(this.code, this.message);

  /// `bad_format`, `newer` or `key_in_file`.
  final String code;
  final String message;

  @override
  String toString() => message;
}

Map<String, Object?> _map(Object? v, String what) => v is Map<String, Object?>
    ? v
    : throw ChatFormatException('bad_format', 'It is damaged at $what.');

String _string(Map<String, Object?> m, String key, {String? or}) =>
    switch (m[key]) {
      final String s => s,
      null when or != null => or,
      _ => throw ChatFormatException('bad_format', 'It is damaged at "$key".'),
    };

int? _count(Map<String, Object?> m, String key) => switch (m[key]) {
  null => null,
  final int n when n >= 0 => n,
  _ => throw ChatFormatException('bad_format', 'It is damaged at "$key".'),
};

Duration? _span(Map<String, Object?> m, String key) => switch (_count(m, key)) {
  null => null,
  final n => Duration(milliseconds: n),
};

DateTime _time(Object? v, String what) =>
    (v is String ? DateTime.tryParse(v)?.toLocal() : null) ??
    (throw ChatFormatException(
      'bad_format',
      'It is damaged: $what has no time.',
    ));

// ---- keys -------------------------------------------------------------------

/// Text shaped like a key: the same shapes the repository's secret scan looks
/// for, and a long word after "Bearer". A `sk-` word needs a digit, so names
/// such as `sk-chasing-dot-before` aren't taken for one.
final _keyShape = RegExp(
  r'\bsk-(?=[A-Za-z_-]*\d)[A-Za-z0-9_-]{16,}|\bgh[pousr]_[A-Za-z0-9]{20,}|'
  r'\bgithub_pat_[A-Za-z0-9_]{20,}|\bAKIA[0-9A-Z]{16}|'
  r'\bAIza[0-9A-Za-z_-]{30,}|\bxox[baprs]-[A-Za-z0-9-]{10,}|'
  r'-----BEGIN [A-Z ]*PRIVATE KEY-----|'
  r'\b[Bb]earer\s+(?=[A-Za-z._~+/=-]*\d)[A-Za-z0-9._~+/=-]{20,}',
);

/// True when [text] holds something shaped like a key.
bool holdsKey(String text) => _keyShape.hasMatch(text);

/// [text] with everything shaped like a key taken out.
String withoutKeys(String text) => text.replaceAll(_keyShape, '•••');

/// Field names that suggest someone put a key in the file.
final _keyField = RegExp(
  r'(^|_)(key|secret|password|passwd|credential|authori[sz]ation|bearer)s?$',
  caseSensitive: false,
);

bool _holdsKey(Object? json) => switch (json) {
  final Map<String, Object?> m => m.entries.any(
    (e) => _keyField.hasMatch(e.key) || _holdsKey(e.value),
  ),
  final List<Object?> l => l.any(_holdsKey),
  final String s => holdsKey(s),
  _ => false,
};

// ---- names ------------------------------------------------------------------

/// A name made from a chat's first message: its first line with words,
/// shortened at a word.
String nameFromMessage(String text) {
  final line = withoutKeys(text)
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  if (line.isEmpty) return newChatName;
  const most = 40;
  final letters = line.runes.toList();
  if (letters.length <= most) return line;
  // One more letter, so a word that ends just there stays whole.
  final cut = String.fromCharCodes(letters.take(most + 1));
  final space = cut.lastIndexOf(' ');
  final short = space > most ~/ 2
      ? cut.substring(0, space)
      : String.fromCharCodes(letters.take(most));
  return '${short.trimRight()}…';
}

// ---- what is sent -------------------------------------------------------------

/// The [Connection.modelSettings] id of the context size, for a server that
/// takes one.
const contextSizeId = 'context';

/// About how many tokens [text] is. No server is asked, so it is a careful
/// guess that is rather too high: 3 plain characters to a token, and one for
/// any other character, such as a Chinese one.
int guessTokens(String text) {
  var plain = 0, other = 0;
  for (final r in text.runes) {
    r < 128 ? plain++ : other++;
  }
  return (plain / 3).ceil() + other;
}

/// The messages of a chat that go to the model for its next reply.
class ChatToSend {
  const ChatToSend(this.messages, {this.leftOut = 0, this.tooLong = false});
  final List<ChatMessage> messages;

  /// How many of the chat's oldest messages are left out.
  final int leftOut;

  /// True when even the newest message alone is surely more than the model
  /// can read.
  final bool tooLong;
}

/// What to send for the next reply of [chat], whose last message is the
/// person's: its instructions and its newest messages, up to about [limit]
/// tokens. With [context], the most tokens the model holds, room is kept for
/// a reply of [longestReply]. The oldest questions go first, each with its
/// answer; the newest one always stays.
ChatToSend chatToSend(
  SavedChat chat, {
  required int limit,
  int? context,
  int longestReply = 0,
}) {
  final room = context == null
      ? null
      : context - math.min(longestReply, context ~/ 2);
  final most = room == null ? limit : math.min(limit, room);
  final all = chat.messages;
  // Where each question starts, newest first.
  final starts = [
    for (var i = all.length - 1; i >= 0; i--)
      if (!all[i].isReply) i,
  ];
  final instructions = chat.instructions.trim();
  int size(int from, int to) => [
    for (final m in all.sublist(from, to))
      if (m.text.isNotEmpty) guessTokens(m.text) + 4,
  ].fold(0, (a, b) => a + b);
  var used = instructions.isEmpty ? 0 : guessTokens(instructions) + 4;
  var first = all.length;
  for (final s in starts) {
    final n = size(s, first);
    if (first < all.length && used + n > most) break;
    used += n;
    first = s;
  }
  final messages = <ChatMessage>[
    if (instructions.isNotEmpty) ChatMessage('system', instructions),
  ];
  for (final m in all.skip(first)) {
    // A reply that brought no text has nothing to send back.
    if (m.text.trim().isEmpty) continue;
    if (!m.isReply && messages.isNotEmpty && messages.last.role == 'user') {
      // Two questions in a row, as after a failed reply: some models only
      // take turns, so they go as one.
      final before = messages.removeLast();
      messages.add(ChatMessage('user', '${before.content}\n\n${m.text}'));
    } else {
      messages.add(
        m.isReply ? ChatMessage.assistant(m.text) : ChatMessage('user', m.text),
      );
    }
  }
  // Too long for sure: at 5 plain characters to a token it still won't fit.
  final last = starts.isEmpty ? '' : all[starts.first].text;
  final surely = guessTokens('$instructions$last') * 3 ~/ 5;
  return ChatToSend(
    messages,
    leftOut: first,
    tooLong: room != null && surely > room,
  );
}

/// The most tokens the model of [c] holds, when the app knows: what the
/// connection sets, else what the server [says] of it.
int? contextSizeOf(Connection c, {int? says}) =>
    switch (c.modelSettings[contextSizeId]) {
      final int n when n > 0 => n,
      _ => says,
    };
