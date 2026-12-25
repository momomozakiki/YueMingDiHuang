import 'dart:convert';
import 'dart:math' as math;

import 'author.dart';
import 'chat.dart';
import 'connection.dart';
import 'host_node.dart' show higherLabel;
import 'key_shape.dart';
import 'settings.dart';
import 'tool_step.dart';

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
    'chat.keep_tool_text',
    group: SettingGroup.safety,
    defaultValue: true,
    description:
        'Keeps what a chat\'s tools were sent and gave back in the chat\'s file '
        'on this PC, so you can look at it later and the model can use it for '
        'your next message. Off keeps only which tools ran, when and how it '
        'went.',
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
const chatFormatVersion = 2;

/// The version of a chat that never had tools. Apps from before chats had
/// them still open it; they don't open the others, because they would lose
/// how private a message is.
const _plainVersion = 1;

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
      leftOut = 0,
      steps = const [],
      label = DataLabel.public,
      earlier = ReplyCounts.none;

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
    this.steps = const [],
    this.label = DataLabel.public,
    this.earlier = ReplyCounts.none,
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

  /// The tools that were used for this reply, in order.
  final List<ToolStep> steps;

  /// How private this message is: a reply is as private as the most private
  /// text the model was sent for it.
  final DataLabel label;

  /// With tools, one reply takes several calls to the model. [counts] is of
  /// the last one, and this is the tokens of those before it.
  final ReplyCounts earlier;

  /// True when a tool may have changed something for this reply, so asking
  /// for it again could do so twice.
  bool get mayHaveChanged => steps.any((s) => s.mayHaveChanged);

  bool get _plain =>
      steps.isEmpty &&
      label == DataLabel.public &&
      earlier.input == null &&
      earlier.output == null;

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
    if (steps.isNotEmpty) 'steps': [for (final s in steps) s.toJson()],
    if (label != DataLabel.public) 'label': label.name,
    if (earlier.input != null || earlier.output != null)
      'earlier_rounds': {
        'input_tokens': ?earlier.input,
        'cached_tokens': ?earlier.cached,
        'output_tokens': ?earlier.output,
        'thinking_tokens': ?earlier.thinking,
      },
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
        final e = m['earlier_rounds'] == null
            ? const <String, Object?>{}
            : _map(m['earlier_rounds'], 'its token counts');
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
          steps: _steps(m['steps']),
          label: _label(m['label']),
          earlier: ReplyCounts(
            input: _count(e, 'input_tokens'),
            cached: _count(e, 'cached_tokens'),
            output: _count(e, 'output_tokens'),
            thinking: _count(e, 'thinking_tokens'),
          ),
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
    this.tools = const {},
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

  /// The tools the owner ticked for this chat: by the id of their server, each
  /// tool's name with the digest it had then, as on an MCP box.
  final Map<String, Map<String, String>> tools;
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
    Map<String, Map<String, String>>? tools,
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
    tools: tools ?? this.tools,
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
    tools: tools,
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
    'version': tools.isEmpty && messages.every((m) => m._plain)
        ? _plainVersion
        : chatFormatVersion,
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
    // A list, because a tool's name as a field, such as "get_key", would look
    // like a key that someone put in the file.
    if (tools.isNotEmpty)
      'tools': [
        for (final MapEntry(key: server, value: picks) in tools.entries)
          for (final MapEntry(key: name, value: digest) in picks.entries)
            {'server': server, 'name': name, 'digest': digest},
      ],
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
      tools: _tools(json['tools']),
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

List<ToolStep> _steps(Object? json) {
  if (json == null) return const [];
  try {
    return [for (final s in json as List<Object?>) ToolStep.fromJson(s)];
  } on Object {
    throw const ChatFormatException(
      'bad_format',
      'It is damaged at the tools of a reply.',
    );
  }
}

/// A label that can't be read must not make a private message a public one.
DataLabel _label(Object? json) => json == null
    ? DataLabel.public
    : DataLabel.values.where((l) => l.name == json).firstOrNull ??
          (throw const ChatFormatException(
            'bad_format',
            'It is damaged at how private a message is.',
          ));

Map<String, Map<String, String>> _tools(Object? json) {
  final out = <String, Map<String, String>>{};
  if (json == null) return out;
  if (json is! List<Object?>) {
    throw const ChatFormatException(
      'bad_format',
      'It is damaged at its tools.',
    );
  }
  for (final t in json) {
    final m = _map(t, 'its tools');
    (out[_string(m, 'server')] ??= {})[_string(m, 'name')] = _string(
      m,
      'digest',
    );
  }
  return out;
}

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
  const ChatToSend(
    this.messages, {
    this.labels = const [],
    this.leftOut = 0,
    this.tooLong = false,
  });
  final List<ChatMessage> messages;

  /// How private each of [messages] is.
  final List<DataLabel> labels;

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
///
/// With [tools], what earlier replies' tools were sent and gave back goes
/// along, so a follow-up can build on it. When that is too much, the oldest
/// answers go without it first. In their place, and in that of contents that
/// weren't kept, stands how each step ended, when the reply isn't finished or
/// one of its tools may change things: else the model could do it again. A tool
/// call and its answer always go together.
ChatToSend chatToSend(
  SavedChat chat, {
  required int limit,
  int? context,
  int longestReply = 0,
  bool tools = false,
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
  var used = instructions.isEmpty ? 0 : guessTokens(instructions) + 4;
  var first = all.length;
  // For the replies whose steps go along, which of these go with contents.
  final steps = <SavedMessage, List<bool>>{};
  // True until something had to be left out: all that is older goes without.
  var fits = true;
  for (final s in starts) {
    final block = all.sublist(s, first);
    int size(Map<SavedMessage, List<bool>> steps) =>
        block.fold(0, (sum, m) => sum + _sizeOf(m, steps[m]));
    final whole = {
      for (final m in block)
        if (tools) m: ?_wholeSteps(m),
    };
    final least = {
      for (final m in block)
        if (tools && _mustTell(m)) m: List.filled(m.steps.length, false),
    };
    var plan = least;
    if (fits && used + size(whole) <= most) {
      plan = whole;
    } else if (fits) {
      fits = false;
      for (final m in whole.keys.toList().reversed) {
        plan = _newestSteps(m, plan, (p) => used + size(p) <= most);
      }
    }
    if (first != all.length && used + size(plan) > most) break;
    used += size(plan);
    steps.addAll(plan);
    first = s;
  }
  final messages = <ChatMessage>[], labels = <DataLabel>[];
  void add(ChatMessage m, DataLabel label) {
    messages.add(m);
    labels.add(label);
  }

  if (instructions.isNotEmpty) {
    add(ChatMessage('system', instructions), DataLabel.public);
  }
  for (final (i, m) in all.indexed.skip(first)) {
    if (steps[m] case final contents?) _addSteps(m, i, contents, add);
    // A reply that brought no text has nothing to send back.
    if (m.text.trim().isEmpty) continue;
    if (!m.isReply && messages.isNotEmpty && messages.last.role == 'user') {
      // Two questions in a row, as after a failed reply: some models only
      // take turns, so they go as one.
      final before = messages.removeLast();
      add(
        ChatMessage('user', '${before.content}\n\n${m.text}'),
        higherLabel(labels.removeLast(), m.label),
      );
    } else {
      add(
        m.isReply ? ChatMessage.assistant(m.text) : ChatMessage('user', m.text),
        m.label,
      );
    }
  }
  // Too long for sure: at 5 plain characters to a token it still won't fit.
  final last = starts.isEmpty ? '' : all[starts.first].text;
  final surely = guessTokens('$instructions$last') * 3 ~/ 5;
  return ChatToSend(
    messages,
    labels: labels,
    leftOut: first,
    tooLong: room != null && surely > room,
  );
}

/// About how many tokens [m] is, with its steps as [contents] says.
int _sizeOf(SavedMessage m, List<bool>? contents) => [
  if (m.text.isNotEmpty) guessTokens(m.text) + 4,
  if (contents != null) ...[
    if (_thinksAlong(contents)) guessTokens(m.thinking),
    for (final (i, s) in m.steps.indexed)
      guessTokens(
            contents[i]
                ? '${s.note}${s.name}${s.sent}${s.returned}'
                : '${s.name}${_howItEnded(s)}',
          ) +
          12,
  ],
].fold(0, (a, b) => a + b);

/// The thinking is about all steps together.
bool _thinksAlong(List<bool> contents) => contents.every((c) => c);

/// The steps of [m] with all the contents that were kept, or null when it has
/// nothing to say about them.
List<bool>? _wholeSteps(SavedMessage m) =>
    m.steps.any((s) => s.contentsKept) || _mustTell(m)
    ? [for (final s in m.steps) s.contentsKept]
    : null;

/// True when a model that isn't told what the tools of [m] did could do it a
/// second time.
bool _mustTell(SavedMessage m) =>
    m.steps.isNotEmpty && (m.failed || m.steps.any((s) => s.changes));

/// [plan] with the contents of as many of the newest steps of [m] as [fits].
Map<SavedMessage, List<bool>> _newestSteps(
  SavedMessage m,
  Map<SavedMessage, List<bool>> plan,
  bool Function(Map<SavedMessage, List<bool>> plan) fits,
) {
  var best = plan;
  final contents = List.filled(m.steps.length, false);
  for (var i = m.steps.length - 1; i >= 0; i--) {
    if (!m.steps[i].contentsKept) continue;
    contents[i] = true;
    final more = {...plan, m: List.of(contents)};
    if (!fits(more)) break;
    best = more;
  }
  return best;
}

/// What a model is told of [s] in place of its contents: in the app's own
/// words, so nothing private is in it. Not longer than [answerLeftOut], or a
/// long run would put that in its place.
String _howItEnded(ToolStep s) {
  final why = s.code == null ? '' : ' (${s.code})';
  return switch (s.status) {
    StepStatus.done => '[This was done. Its answer is left out.]',
    StepStatus.failed => '[This failed$why.]',
    StepStatus.unknown ||
    StepStatus.running => '[This may or may not have been done$why.]',
    StepStatus.notRun || StepStatus.asking when s.answer == StepAnswer.no =>
      '[This wasn\'t run. The owner said no.]',
    StepStatus.notRun || StepStatus.asking => '[This wasn\'t run$why.]',
  };
}

/// The tool calls of reply [m], message number [i], as a model gets them: for
/// each round what it said with its calls, then each answer. A step without
/// its [contents] says how it ended.
void _addSteps(
  SavedMessage m,
  int i,
  List<bool> contents,
  void Function(ChatMessage m, DataLabel label) add,
) {
  // An id is unique in the whole chat, whatever the server once gave.
  String id(ToolStep s) => 'call_${i}_${s.id}';
  String arguments(ToolStep s) {
    try {
      if (readArguments(s.sent) case final Map<String, Object?> args) {
        return jsonEncode(args);
      }
    } on FormatException {
      // Cut short, or never JSON: a server may refuse to take it.
    }
    return '{}';
  }

  final whole = {
    for (final (n, s) in m.steps.indexed)
      if (contents[n]) s,
  };
  for (final round in {for (final s in m.steps) s.round}) {
    final steps = m.steps.where((s) => s.round == round).toList();
    final thinking = round == m.steps.first.round && _thinksAlong(contents)
        ? m.thinking
        : '';
    add(
      ChatMessage.assistant(
        whole.contains(steps.first) ? steps.first.note : '',
        thinking: thinking,
        toolCalls: [
          for (final s in steps)
            ChatToolCall(
              id(s),
              // Without a server the model made the name up, perhaps from what
              // it had read.
              whole.contains(s) || s.server.isNotEmpty
                  ? s.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')
                  : 'unknown_tool',
              whole.contains(s) ? arguments(s) : '{}',
            ),
        ],
      ),
      [
        ...steps.map((s) => s.label),
        // The thinking is that of all rounds.
        if (thinking.isNotEmpty) m.label,
      ].reduce(higherLabel),
    );
    for (final s in steps) {
      add(
        ChatMessage.tool(
          id(s),
          !whole.contains(s)
              ? _howItEnded(s)
              : s.returned.isEmpty
              ? 'Nothing.'
              : s.returned,
        ),
        s.label,
      );
    }
  }
}

/// The most tokens the model of [c] holds, when the app knows: what the
/// connection sets, else what the server [says] of it.
int? contextSizeOf(Connection c, {int? says}) =>
    switch (c.modelSettings[contextSizeId]) {
      final int n when n > 0 => n,
      _ => says,
    };
