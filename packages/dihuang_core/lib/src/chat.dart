import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'connection.dart';
import 'engine_profile.dart';
import 'key.dart';
import 'model_list.dart' show ReadEnvironment, offMessage, keyRefused;
import 'shallow_json.dart';

String? _platformEnvironment(String name) => Platform.environment[name];

/// One message of a chat: `system`, `user`, `assistant` or `tool`.
class ChatMessage {
  const ChatMessage(this.role, this.content)
    : toolCalls = const [],
      toolCallId = null,
      thinking = '';

  /// A reply of the model, with the tools it called and its thinking.
  const ChatMessage.assistant(
    this.content, {
    this.toolCalls = const [],
    this.thinking = '',
  }) : role = 'assistant',
       toolCallId = null;

  /// The answer to one tool call.
  const ChatMessage.tool(String this.toolCallId, this.content)
    : role = 'tool',
      toolCalls = const [],
      thinking = '';

  final String role;
  final String content;
  final List<ChatToolCall> toolCalls;
  final String? toolCallId;

  /// The model's thinking on an assistant message; sent back only to a
  /// server that asks for it ([Connection.sendThinkingBack]).
  final String thinking;

  Map<String, Object?> toJson({bool sendThinking = false}) => {
    'role': role,
    'content': content,
    if (toolCalls.isNotEmpty)
      'tool_calls': [for (final c in toolCalls) c.toJson()],
    'tool_call_id': ?toolCallId,
    if (sendThinking && role == 'assistant') 'reasoning_content': thinking,
  };
}

/// A tool the model may call: a name, what it does and a JSON schema for
/// its arguments (`tools` in the OpenAI style).
class ChatTool {
  const ChatTool(this.name, this.description, this.parameters);
  final String name, description;
  final Map<String, Object?> parameters;

  Map<String, Object?> toJson() => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': parameters,
    },
  };
}

/// One tool call in a reply. [arguments] is the JSON text as the model
/// wrote it, which may not be valid JSON.
class ChatToolCall {
  const ChatToolCall(this.id, this.name, this.arguments);
  final String id, name, arguments;

  Map<String, Object?> toJson() => {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': arguments},
  };

  @override
  String toString() => '$name($arguments)';
}

/// What to ask the model.
class ChatRequest {
  const ChatRequest({
    required this.messages,
    required this.maxTokens,
    this.tools = const [],
  });
  final List<ChatMessage> messages;

  /// The most tokens the model may write (`max_tokens`).
  final int maxTokens;

  /// Tools the model may call; none sends no `tools` field.
  final List<ChatTool> tools;
}

/// Text that arrived while the reply streams in: the new [content] and
/// [thinking] since the last piece (thinking is the reasoning some models
/// send apart from the answer).
class ChatPiece {
  const ChatPiece({this.content = '', this.thinking = ''});
  final String content;
  final String thinking;
  bool get isEmpty => content.isEmpty && thinking.isEmpty;
}

/// Stops a call or a run that is under way. One stop is enough; later
/// calls do nothing.
class StopSignal {
  final _done = Completer<void>();
  bool get stopped => _done.isCompleted;
  Future<void> get whenStopped => _done.future;
  void stop() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// What a server said of one reply, and how long it took. A figure nobody
/// gave is null, never 0.
class ReplyCounts {
  const ReplyCounts({
    this.input,
    this.cached,
    this.output,
    this.thinking,
    this.firstWord,
    this.took,
    this.speed,
  });

  /// Tokens sent, and how many of them the server had kept from before.
  final int? input, cached;

  /// Tokens written, and how many of them were thinking.
  final int? output, thinking;

  /// From sending to the first text, and to the end.
  final Duration? firstWord, took;

  /// Tokens written in a second, once the first text was there.
  final double? speed;

  static const none = ReplyCounts();
}

/// How a chat call ended: the whole reply, or one plain problem.
class ChatResult {
  const ChatResult.ok({
    required this.content,
    this.thinking = '',
    this.finishReason = '',
    int? inputTokens,
    int? outputTokens,
    this._counts,
    this.toolCalls = const [],
  }) : _input = inputTokens,
       _output = outputTokens,
       code = null,
       message = null,
       retryable = false,
       notCharged = false;

  const ChatResult.failed(
    this.code,
    this.message, {
    this.retryable = false,
    this.content = '',
    this.thinking = '',
    this.notCharged = false,
    this._counts,
  }) : finishReason = '',
       _input = null,
       _output = null,
       toolCalls = const [];

  final String content;
  final String thinking;

  /// The tools the model called, in order.
  final List<ChatToolCall> toolCalls;

  /// `stop`, `length` (stopped at the output token limit), or what the
  /// server said; empty when it said nothing.
  final String finishReason;

  final int? _input, _output;
  final ReplyCounts? _counts;

  /// What the server counted, and how long it took.
  ReplyCounts get counts =>
      _counts ??
      (_input == null && _output == null
          ? ReplyCounts.none
          : ReplyCounts(input: _input, output: _output));

  /// Token counts when the server sent them; null when it didn't.
  int? get inputTokens => counts.input;
  int? get outputTokens => counts.output;

  /// True for a problem that surely cost nothing: the request never left, or
  /// the server refused it. A reply that broke off may have been charged.
  final bool notCharged;

  /// A short stable name, such as `not_running` or `key_refused`.
  final String? code;

  /// One plain sentence for a person. Never holds the key.
  final String? message;

  /// True when trying again may help (a busy or failing server) and no text
  /// had arrived yet, so a second try can't repeat what was shown.
  final bool retryable;

  bool get ok => code == null;

  /// True when the model stopped because it reached the output token limit.
  bool get hitLimit => finishReason == 'length';

  ChatResult _replaceKey(String key) {
    if (ok || !message!.contains(key)) return this;
    return _failedAs(message!.replaceAll(key, '•••'), notCharged);
  }

  ChatResult _failedAs(String message, bool notCharged) => ChatResult.failed(
    code!,
    message,
    retryable: retryable,
    content: content,
    thinking: thinking,
    notCharged: notCharged,
    counts: counts,
  );

  @override
  String toString() => ok ? 'reply: $content' : '$code: $message';
}

/// The limits a chat call works within (settings `runs.call_seconds` and
/// `connections.local_any_host`).
class ChatLimits {
  const ChatLimits({this.seconds = 300, this.localAnyHost = false});
  final int seconds;
  final bool localAnyHost;
}

/// The longest single line of a streamed answer that is read. A longer line
/// means the server isn't sending a chat stream.
const _maxLineChars = 1 << 20;

/// Sends [request] to the server behind [c] in the OpenAI chat style and
/// streams the reply: [onPiece] gets each new piece of text as it arrives.
///
/// The same rules as the model list test apply: the key is read from the
/// environment or through [storedKey] at call time and never kept, it is sent only over https or to this machine,
/// no redirect is followed, and no message holds the key. The whole call is
/// bounded by [limits]'s seconds. [stop] ends the call early.
Future<ChatResult> streamChat(
  Connection c,
  ChatRequest request, {
  ChatLimits limits = const ChatLimits(),
  ReadEnvironment? readEnvironment,
  void Function(ChatPiece piece)? onPiece,
  StopSignal? stop,
  ReadStoredKey? storedKey,
  EngineProfile? profile,
}) async {
  if (!c.enabled) {
    return ChatResult.failed('off', offMessage(c), notCharged: true);
  }
  final problems = c.check(localAnyHost: limits.localAnyHost);
  if (problems.isNotEmpty) {
    return ChatResult.failed(
      problems.first.code,
      problems.first.message,
      notCharged: true,
    );
  }
  if (c.model.trim().isEmpty) {
    return ChatResult.failed(
      'no_model',
      '${c.name} has no model picked. Pick one on the Connections page.',
      notCharged: true,
    );
  }
  final wrong = profile?.problem(c);
  if (wrong != null) {
    return ChatResult.failed(
      'bad_setting',
      '$wrong Change it on the Connections page.',
      notCharged: true,
    );
  }
  final base = c.uri!;
  final where =
      '${base.scheme}://${base.host}${base.hasPort ? ':${base.port}' : ''}';

  final found = await findKey(
    c,
    readEnvironment: readEnvironment ?? _platformEnvironment,
    storedKey: storedKey,
  );
  if (found.code != null) {
    return ChatResult.failed(found.code, found.message, notCharged: true);
  }
  final key = found.key;

  final client = HttpClient()
    ..connectionTimeout = Duration(seconds: limits.seconds)
    ..findProxy = c.hosted
        ? HttpClient.findProxyFromEnvironment
        : (_) => 'DIRECT';
  final reader = _StreamReader(onPiece);
  var why = ''; // why the client was closed early: 'stop' or 'time'
  void close(String reason) {
    if (why.isNotEmpty) return;
    why = reason;
    client.close(force: true);
  }

  final timer = Timer(Duration(seconds: limits.seconds), () => close('time'));
  if (stop != null) unawaited(stop.whenStopped.then((_) => close('stop')));

  ChatResult ended() => why == 'stop'
      ? ChatResult.failed(
          'stopped',
          'Stopped.',
          content: reader.content.toString(),
          thinking: reader.thinking.toString(),
          counts: reader.counts,
        )
      : ChatResult.failed(
          'timed_out',
          reader.started
              ? 'The reply from $where took longer than ${limits.seconds} '
                    'seconds, so it was stopped. You can raise "Call seconds" '
                    'under Runs in Settings.'
              : 'No answer from $where within ${limits.seconds} seconds.',
          retryable: !reader.started,
          content: reader.content.toString(),
          thinking: reader.thinking.toString(),
          counts: reader.counts,
        );

  ChatResult result;
  try {
    if (stop?.stopped ?? false) {
      result = const ChatResult.failed('stopped', 'Stopped.');
    } else {
      result = await _call(
        client,
        base,
        key,
        c,
        request,
        reader,
        where,
        profile,
      );
      if (why.isNotEmpty) result = ended();
    }
  } on SocketException catch (e) {
    if (why.isNotEmpty) {
      result = ended();
    } else if (e.message.contains('host lookup') ||
        (e.osError?.message.contains('host') ?? false)) {
      result = ChatResult.failed(
        'wrong_address',
        'Couldn\'t find the server $where. Check the address.',
      );
    } else if (reader.started) {
      result = reader.cutOff(where);
    } else {
      result = ChatResult.failed(
        'not_running',
        'Nothing answered at $where. Is the engine running?',
      );
    }
  } on HandshakeException {
    result = why.isNotEmpty
        ? ended()
        : ChatResult.failed(
            'tls_failed',
            'Couldn\'t make a secure connection to $where.',
          );
  } on HttpException {
    result = why.isNotEmpty
        ? ended()
        : reader.started
        ? reader.cutOff(where)
        : ChatResult.failed(
            'broke_off',
            'The connection to $where broke off before the reply started.',
            retryable: true,
          );
  } finally {
    timer.cancel();
    client.close(force: true);
  }
  if (!result.ok && !reader.sent) {
    result = result._failedAs(result.message!, true);
  }
  final k = key;
  return k == null || k.isEmpty ? result : result._replaceKey(k);
}

/// The request for [r] to the server behind [c], as it goes over the wire:
/// the messages, and with a [profile] the model settings of [c]. Without one
/// only the longest reply is sent, in the OpenAI style.
Map<String, Object?> chatBody(
  Connection c,
  ChatRequest r, [
  EngineProfile? profile,
]) {
  final lines = profile?.chat != null;
  final body = <String, Object?>{
    'model': c.model,
    'messages': lines
        ? _plainMessages(r)
        : [
            for (final m in r.messages)
              m.toJson(sendThinking: c.sendThinkingBack && r.tools.isNotEmpty),
          ],
    if (r.tools.isNotEmpty) 'tools': [for (final t in r.tools) t.toJson()],
    'stream': true,
    if (!lines) 'stream_options': {'include_usage': true},
  };
  (profile ?? _noProfile).addTo(body, c, r.maxTokens);
  return body;
}

const _noProfile = EngineProfile(engine: '');

/// The messages for a [JsonLinesChat]: a tool call's arguments are an
/// object, a tool's answer carries the tool's name, and the thinking goes
/// back while tools are in use.
List<Map<String, Object?>> _plainMessages(ChatRequest r) {
  final names = {
    for (final m in r.messages)
      for (final t in m.toolCalls) t.id: t.name,
  };
  Object arguments(String text) {
    try {
      final v = decodeShallow(text);
      if (v is Map<String, Object?>) return v;
    } on FormatException {
      // The model wrote something else; the tool's answer says so.
    }
    return const <String, Object?>{};
  }

  return [
    for (final m in r.messages)
      {
        'role': m.role,
        'content': m.content,
        if (m.thinking.isNotEmpty && r.tools.isNotEmpty) 'thinking': m.thinking,
        if (m.toolCalls.isNotEmpty)
          'tool_calls': [
            for (final t in m.toolCalls)
              {
                'function': {
                  'name': t.name,
                  'arguments': arguments(t.arguments),
                },
              },
          ],
        'tool_name': ?names[m.toolCallId],
      },
  ];
}

Future<ChatResult> _call(
  HttpClient client,
  Uri base,
  String? key,
  Connection c,
  ChatRequest r,
  _StreamReader reader,
  String where,
  EngineProfile? profile,
) async {
  final own = profile?.chat;
  final path = own?.path ?? c.chatPath;
  final request = await client.postUrl(base.replace(path: path));
  request.followRedirects = false;
  request.headers
    ..contentType = ContentType.json
    ..set(
      HttpHeaders.acceptHeader,
      own == null
          ? 'text/event-stream, application/json'
          : 'application/x-ndjson, application/json',
    );
  if (key != null) {
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
  }
  request.add(utf8.encode(jsonEncode(chatBody(c, r, profile))));
  reader.sending();
  final response = await request.close();
  final status = response.statusCode;
  if (status != 200) {
    final said = await _errorText(response);
    final problem = _statusProblem(status, said, c, where, path);
    // A request the server refused isn't charged; one it failed on may be.
    return status < 500 ? problem._failedAs(problem.message!, true) : problem;
  }
  final type = response.headers.contentType?.mimeType ?? '';
  if (type == 'application/json') {
    // The server ignored `stream` and sent the whole reply at once.
    final body = await _readAll(response);
    if (body == null) return _notAChat(where);
    if (own == null) return _wholeReply(body, reader, where);
    return reader.jsonLine(body, where) ?? reader.result(where);
  }
  final lines = response
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const _LineCap(_maxLineChars))
      .transform(const LineSplitter());
  try {
    await for (final line in lines) {
      if (line.length > _maxLineChars) return _notAChat(where);
      final problem = own == null
          ? reader.line(line, where)
          : reader.jsonLineText(line, where);
      if (problem != null) return problem;
      if (reader.finished) break;
    }
  } on _LineTooLong {
    return _notAChat(where);
  }
  return reader.result(where);
}

class _LineTooLong implements Exception {
  const _LineTooLong();
}

/// Fails as soon as the line being received grows past [max] characters,
/// so an endless line is refused while it streams in rather than kept in
/// memory until the call time runs out. Lines are passed on unchanged.
class _LineCap extends StreamTransformerBase<String, String> {
  const _LineCap(this.max);
  final int max;

  @override
  Stream<String> bind(Stream<String> stream) {
    var open = 0; // characters since the last line break
    return stream.map((chunk) {
      final lastBreak = math.max(
        chunk.lastIndexOf('\n'),
        chunk.lastIndexOf('\r'),
      );
      open = lastBreak < 0 ? open + chunk.length : chunk.length - lastBreak - 1;
      if (open > max) throw const _LineTooLong();
      return chunk;
    });
  }
}

ChatResult _notAChat(String where) => ChatResult.failed(
  'not_a_chat',
  '$where answered, but not with a chat reply. Check the chat path and the '
      'engine.',
);

ChatResult _statusProblem(
  int status,
  String said,
  Connection c,
  String w,
  String path,
) {
  final detail = said.isEmpty ? '' : ' It said: $said';
  if (status >= 300 && status < 400) {
    return ChatResult.failed(
      'redirect',
      '$w sent the request somewhere else. Check the address; this app '
          'doesn\'t follow a redirect.',
    );
  }
  if (status == 401 || status == 403) {
    return ChatResult.failed('key_refused', keyRefused(c, w));
  }
  if (status == 402) {
    return ChatResult.failed(
      'no_balance',
      '$w says the account has no balance left.$detail',
    );
  }
  if (status == 404) {
    return ChatResult.failed(
      'not_found',
      '$w has no chat at $path, or doesn\'t have the model '
          '${c.model}.$detail',
    );
  }
  if (status == 429) {
    return ChatResult.failed(
      'busy',
      '$w is busy or the rate limit was reached.$detail',
      retryable: true,
    );
  }
  if (status >= 500) {
    return ChatResult.failed(
      'server_error',
      '$w answered with error $status.$detail',
      retryable: true,
    );
  }
  return ChatResult.failed(
    'request_refused',
    '$w refused the request (error $status).$detail',
  );
}

/// The server's own error text, shortened, or empty. Read from the two
/// shapes engines use: `{"error": {"message"}}` and `{"message"}`.
Future<String> _errorText(HttpClientResponse response) async {
  final body = await _readAll(response, limit: 64 * 1024);
  if (body == null) return '';
  return _messageIn(body);
}

String _messageIn(Object? json) {
  if (json is! Map<String, Object?>) return '';
  final error = json['error'];
  final text = switch (error) {
    {'message': final String m} => m,
    final String m => m,
    _ => json['message'] is String ? json['message'] as String : '',
  };
  final one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length <= 200 ? one : '${one.substring(0, 199)}…';
}

Future<Object?> _readAll(
  HttpClientResponse response, {
  int limit = 16 * 1024 * 1024,
}) async {
  final bytes = <int>[];
  await for (final chunk in response) {
    bytes.addAll(chunk);
    if (bytes.length > limit) return null;
  }
  try {
    return jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return null;
  }
}

ChatResult _wholeReply(Object? json, _StreamReader reader, String where) {
  if (json is! Map<String, Object?>) return _notAChat(where);
  final said = _messageIn(json);
  if (said.isNotEmpty && json['choices'] == null) {
    return ChatResult.failed('server_error', '$where said: $said');
  }
  final choices = json['choices'];
  if (choices is! List<Object?> || choices.isEmpty) return _notAChat(where);
  final first = choices.first;
  if (first is! Map<String, Object?>) return _notAChat(where);
  final message = first['message'];
  if (message is! Map<String, Object?>) return _notAChat(where);
  final piece = ChatPiece(
    content: _text(message['content']),
    thinking: _text(message['reasoning_content'] ?? message['reasoning']),
  );
  reader.add(piece);
  reader.toolCalls(message['tool_calls']);
  reader.finishReason = _text(first['finish_reason']);
  reader.usage(json['usage']);
  reader.finished = true;
  return reader.result(where);
}

String _text(Object? v) => v is String ? v : '';

/// Reads a server-sent event stream in the OpenAI chat shape: lines
/// `data: {json}`, ended by `data: [DONE]`. Each chunk's
/// `choices[].delta` carries `content` and thinking as `reasoning_content`
/// (or `reasoning`); token counts come in `usage`, on the last content chunk
/// or a chunk of their own.
class _StreamReader {
  _StreamReader(this.onPiece);

  final void Function(ChatPiece)? onPiece;
  final content = StringBuffer();
  final thinking = StringBuffer();
  String finishReason = '';
  int? _input, _cached, _output, _thinking;

  /// How long the server says it wrote for.
  int? _writingNanos;
  final _clock = Stopwatch();
  Duration? _first;

  /// True when the text came in more than one piece, so its speed shows.
  bool _streamed = false;

  /// True once the request has left.
  bool sent = false;
  bool started = false;
  bool finished = false;

  void sending() {
    sent = true;
    _clock.start();
  }

  void _arrived() {
    started = true;
    if (_first == null) {
      _first = _clock.elapsed;
    } else {
      _streamed = true;
    }
  }

  ReplyCounts get counts {
    final took = _clock.elapsed;
    // A count of 0 next to text that is there means it wasn't counted.
    final thought = _thinking == 0 && thinking.isNotEmpty ? null : _thinking;
    final input = _input, output = _output;
    final first = _streamed ? _first : null;
    final writing = switch (_writingNanos) {
      final int n when n > 0 => n / 1e9,
      _ when first != null => (took - first).inMicroseconds / 1e6,
      _ => 0.0,
    };
    return ReplyCounts(
      input: input,
      cached: input != null && _cached != null && _cached! > input
          ? null
          : _cached,
      output: output,
      thinking: output != null && thought != null && thought > output
          ? null
          : thought,
      firstWord: first,
      took: sent ? took : null,
      // Too short a time to say anything of the speed.
      speed: output != null && output > 1 && writing >= .02
          ? output / writing
          : null,
    );
  }

  /// Tool calls by their index; their parts arrive in pieces.
  final _calls =
      <int, ({StringBuffer id, StringBuffer name, StringBuffer args})>{};

  /// Reads `tool_calls` from a delta or a whole message: each item has an
  /// `index` (by its place when missing), and the id, name and argument
  /// text may come in pieces that join up.
  void toolCalls(Object? list) {
    if (list is! List<Object?>) return;
    for (final (place, item) in list.indexed) {
      if (item is! Map<String, Object?>) continue;
      final i = item['index'] is int ? item['index'] as int : place;
      final call = _calls.putIfAbsent(
        i,
        () => (id: StringBuffer(), name: StringBuffer(), args: StringBuffer()),
      );
      call.id.write(_text(item['id']));
      final f = item['function'];
      if (f is Map<String, Object?>) {
        call.name.write(_text(f['name']));
        final a = f['arguments'];
        // Some servers send the arguments as an object, not as text.
        call.args.write(
          a is! Map && a is! List
              ? _text(a)
              // Not JSON, so it is refused like other arguments that aren't.
              : isShallow(a)
              ? jsonEncode(a)
              : '[nested too deeply',
        );
      }
      _arrived();
    }
  }

  List<ChatToolCall> get calls => [
    for (final i in (_calls.keys.toList()..sort()))
      ChatToolCall(
        _calls[i]!.id.isEmpty ? 'call_$i' : _calls[i]!.id.toString(),
        _calls[i]!.name.toString(),
        _calls[i]!.args.toString(),
      ),
  ];

  void add(ChatPiece piece) {
    if (piece.isEmpty) return;
    _arrived();
    content.write(piece.content);
    thinking.write(piece.thinking);
    onPiece?.call(piece);
  }

  void usage(Object? u) {
    if (u is! Map<String, Object?>) return;
    int? at(Object? map, String field) => switch (map) {
      final Map<Object?, Object?> m =>
        m[field] is int && (m[field]! as int) >= 0 ? m[field]! as int : null,
      _ => null,
    };
    _input = at(u, 'prompt_tokens') ?? _input;
    _output = at(u, 'completion_tokens') ?? _output;
    // The usual place first, then where some servers put it as well.
    final sent = u['prompt_tokens_details'];
    _cached =
        at(sent, 'cached_tokens') ??
        at(sent, 'prompt_cache_hit_tokens') ??
        at(u, 'prompt_cache_hit_tokens') ??
        _cached;
    _thinking =
        at(u['completion_tokens_details'], 'reasoning_tokens') ??
        at(u, 'reasoning_tokens') ??
        _thinking;
  }

  /// Reads one line; a problem ends the call.
  ChatResult? line(String line, String where) {
    if (!line.startsWith('data:')) {
      // Blank lines, `: comments` and other fields carry nothing. A plain
      // JSON error line (some engines send one) is read for its message.
      final t = line.trim();
      if (t.startsWith('{')) return _jsonError(t, where);
      return null;
    }
    final payload = line.substring(5).trim();
    if (payload.isEmpty) return null;
    if (payload == '[DONE]') {
      finished = true;
      return null;
    }
    final Object? json;
    try {
      json = jsonDecode(payload);
    } on FormatException {
      return _notAChat(where);
    }
    if (json is! Map<String, Object?>) return _notAChat(where);
    if (json['error'] != null || json['object'] == 'error') {
      return _failedWith(_messageIn(json), where);
    }
    usage(json['usage']);
    final choices = json['choices'];
    if (choices is! List<Object?>) {
      return json.containsKey('usage') ? null : _notAChat(where);
    }
    for (final choice in choices) {
      if (choice is! Map<String, Object?>) return _notAChat(where);
      final delta = choice['delta'];
      if (delta is Map<String, Object?>) {
        add(
          ChatPiece(
            content: _text(delta['content']),
            thinking: _text(delta['reasoning_content'] ?? delta['reasoning']),
          ),
        );
        toolCalls(delta['tool_calls']);
      }
      final reason = choice['finish_reason'];
      if (reason is String && reason.isNotEmpty) {
        finishReason = reason.length <= 40 ? reason : reason.substring(0, 40);
      }
    }
    return null;
  }

  /// Reads one line of a [JsonLinesChat] answer; a problem ends the call.
  ChatResult? jsonLineText(String text, String where) {
    if (text.trim().isEmpty) return null;
    try {
      return jsonLine(jsonDecode(text), where);
    } on FormatException {
      return _notAChat(where);
    }
  }

  ChatResult? jsonLine(Object? json, String where) {
    if (json is! Map<String, Object?>) return _notAChat(where);
    if (json['error'] != null) return _failedWith(_messageIn(json), where);
    final m = json['message'];
    if (m is! Map<String, Object?> && json['done'] != true) {
      return _notAChat(where);
    }
    if (m is Map<String, Object?>) {
      add(
        ChatPiece(content: _text(m['content']), thinking: _text(m['thinking'])),
      );
      // Each tool call comes whole, so each is a new one.
      if (m['tool_calls'] case final List<Object?> calls) {
        for (final call in calls) {
          if (call is! Map<String, Object?>) continue;
          toolCalls([
            {...call, 'index': _calls.length},
          ]);
        }
      }
    }
    if (json['done'] == true) {
      finished = true;
      final reason = _text(json['done_reason']);
      finishReason = reason.length <= 40 ? reason : reason.substring(0, 40);
      if (json['prompt_eval_count'] case final int n) _input = n;
      if (json['prompt_eval_cached_count'] case final int n) _cached = n;
      if (json['eval_count'] case final int n) _output = n;
      if (json['eval_duration'] case final int n) _writingNanos = n;
    }
    return null;
  }

  ChatResult? _jsonError(String text, String where) {
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    final said = _messageIn(json);
    return said.isEmpty ? null : _failedWith(said, where);
  }

  ChatResult _failedWith(String said, String where) => ChatResult.failed(
    'server_error',
    said.isEmpty ? '$where sent an error.' : '$where said: $said',
    retryable: !started,
    content: content.toString(),
    thinking: thinking.toString(),
    counts: counts,
  );

  ChatResult cutOff(String where) => ChatResult.failed(
    'cut_off',
    'The reply from $where stopped before it was finished.',
    content: content.toString(),
    thinking: thinking.toString(),
    counts: counts,
  );

  ChatResult result(String where) {
    if (!finished && finishReason.isEmpty) return cutOff(where);
    return ChatResult.ok(
      content: content.toString(),
      thinking: thinking.toString(),
      finishReason: finishReason,
      counts: counts,
      toolCalls: calls,
    );
  }
}
