import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'chat_test.dart' show ChatServer, conn, done, jsonAnswer, sse;

/// One streamed chunk carrying [calls] in its delta, in the shape SGLang
/// and Ollama send (recorded from both).
String callChunk(List<Map<String, Object?>> calls, {String? finish}) =>
    'data: ${jsonEncode({
      'id': 'x',
      'object': 'chat.completion.chunk',
      'choices': [
        {
          'index': 0,
          'delta': {'role': null, 'content': null, 'tool_calls': calls},
          'finish_reason': finish,
        },
      ],
    })}';

String finishChunk(String reason) =>
    'data: ${jsonEncode({
      'choices': [
        {'index': 0, 'delta': {}, 'finish_reason': reason},
      ],
    })}';

Map<String, Object?> piece(
  int index, {
  String? id,
  String? name,
  String? args,
}) => {
  'id': id,
  'index': index,
  'type': 'function',
  'function': {'name': name, 'arguments': args},
};

const weather = ChatTool('get_weather', 'Weather in a city.', {
  'type': 'object',
  'properties': {
    'city': {'type': 'string'},
  },
  'required': ['city'],
});

void main() {
  late ChatServer server;
  tearDown(() => server.stop());

  Future<ChatResult> ask(Connection c, ChatRequest r) => streamChat(
    c,
    r,
    limits: const ChatLimits(seconds: 5),
    readEnvironment: (_) => null,
  );

  test('tools go out as "tools", and a tool loop\'s messages keep their '
      'calls and ids', () async {
    server = await ChatServer.start(
      (r, _) => sse(r, [finishChunk('stop'), done]),
    );
    await ask(
      conn(server.url),
      const ChatRequest(
        maxTokens: 50,
        tools: [weather],
        messages: [
          ChatMessage('user', 'Weather in Paris?'),
          ChatMessage.assistant(
            '',
            thinking: 'I should call the tool.',
            toolCalls: [
              ChatToolCall('call_1', 'get_weather', '{"city":"Paris"}'),
            ],
          ),
          ChatMessage.tool('call_1', '{"temp":12}'),
        ],
      ),
    );
    final body = server.seen.single.body;
    expect(body['tools'], [
      {
        'type': 'function',
        'function': {
          'name': 'get_weather',
          'description': 'Weather in a city.',
          'parameters': weather.parameters,
        },
      },
    ]);
    expect(body['messages'], [
      {'role': 'user', 'content': 'Weather in Paris?'},
      {
        'role': 'assistant',
        'content': '',
        'tool_calls': [
          {
            'id': 'call_1',
            'type': 'function',
            'function': {
              'name': 'get_weather',
              'arguments': '{"city":"Paris"}',
            },
          },
        ],
      },
      {'role': 'tool', 'content': '{"temp":12}', 'tool_call_id': 'call_1'},
    ]);
  });

  test('thinking goes back only to a server that asks for it, and only with '
      'tools', () async {
    server = await ChatServer.start(
      (r, _) => sse(r, [finishChunk('stop'), done]),
    );
    final c = conn(server.url).copyWith(sendThinkingBack: true);
    const messages = [
      ChatMessage('user', 'Hi'),
      ChatMessage.assistant('Hello', thinking: 'Say hello.'),
      ChatMessage('user', 'Again'),
    ];
    await ask(
      c,
      const ChatRequest(maxTokens: 9, tools: [weather], messages: messages),
    );
    await ask(c, const ChatRequest(maxTokens: 9, messages: messages));
    await ask(
      conn(server.url),
      const ChatRequest(maxTokens: 9, tools: [weather], messages: messages),
    );
    List<Object?> sent(int i) => server.seen[i].body['messages'] as List;
    expect((sent(0)[1] as Map)['reasoning_content'], 'Say hello.');
    expect((sent(0)[0] as Map).containsKey('reasoning_content'), isFalse);
    expect((sent(1)[1] as Map).containsKey('reasoning_content'), isFalse);
    expect(server.seen[1].body.containsKey('tools'), isFalse);
    expect((sent(2)[1] as Map).containsKey('reasoning_content'), isFalse);
  });

  test('a call that streams in pieces joins up (SGLang shape)', () async {
    server = await ChatServer.start(
      (r, _) => sse(r, [
        callChunk([piece(0, id: 'call_a', name: 'get_weather', args: '')]),
        callChunk([piece(0, args: '{')]),
        callChunk([piece(0, args: '"city": "Paris"')]),
        callChunk([piece(0, args: '}')]),
        finishChunk('tool_calls'),
        done,
      ]),
    );
    final r = await ask(
      conn(server.url),
      const ChatRequest(maxTokens: 9, tools: [weather], messages: []),
    );
    expect(r.ok, isTrue, reason: '$r');
    expect(r.finishReason, 'tool_calls');
    expect(r.toolCalls.single.id, 'call_a');
    expect(r.toolCalls.single.name, 'get_weather');
    expect(jsonDecode(r.toolCalls.single.arguments), {'city': 'Paris'});
  });

  test(
    'two calls in one reply keep their order by index, even mixed',
    () async {
      server = await ChatServer.start(
        (r, _) => sse(r, [
          callChunk([piece(1, id: 'b', name: 'second', args: '{"n"')]),
          callChunk([piece(0, id: 'a', name: 'first', args: '{}')]),
          callChunk([piece(1, args: ':2}')]),
          finishChunk('tool_calls'),
          done,
        ]),
      );
      final r = await ask(
        conn(server.url),
        const ChatRequest(maxTokens: 9, tools: [weather], messages: []),
      );
      expect(
        [for (final c in r.toolCalls) c.toString()],
        ['first({})', 'second({"n":2})'],
      );
    },
  );

  test('a whole call in one chunk is read (Ollama shape)', () async {
    server = await ChatServer.start(
      (r, _) => sse(r, [
        callChunk([
          piece(
            0,
            id: 'call_pjsbromk',
            name: 'get_weather',
            args: '{"city":"Paris"}',
          ),
        ], finish: 'tool_calls'),
        done,
      ]),
    );
    final r = await ask(
      conn(server.url),
      const ChatRequest(maxTokens: 9, tools: [weather], messages: []),
    );
    expect(r.toolCalls.single.toString(), 'get_weather({"city":"Paris"})');
  });

  test('a whole reply sent as JSON carries its calls, arguments as an '
      'object too', () async {
    server = await ChatServer.start(
      (r, _) => jsonAnswer(r, 200, {
        'choices': [
          {
            'index': 0,
            'finish_reason': 'tool_calls',
            'message': {
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'c1',
                  'type': 'function',
                  'function': {
                    'name': 'get_weather',
                    'arguments': {'city': 'Oslo'},
                  },
                },
              ],
            },
          },
        ],
      }),
    );
    final r = await ask(
      conn(server.url),
      const ChatRequest(maxTokens: 9, tools: [weather], messages: []),
    );
    expect(r.ok, isTrue, reason: '$r');
    expect(jsonDecode(r.toolCalls.single.arguments), {'city': 'Oslo'});
  });

  test('a call without an id gets one, so its answer can name it', () async {
    server = await ChatServer.start(
      (r, _) => sse(r, [
        callChunk([piece(0, name: 'get_weather', args: '{}')]),
        finishChunk('tool_calls'),
        done,
      ]),
    );
    final r = await ask(
      conn(server.url),
      const ChatRequest(maxTokens: 9, tools: [weather], messages: []),
    );
    expect(r.toolCalls.single.id, 'call_0');
  });

  test('send_thinking_back reads and writes in a connection file', () {
    final c = conn('http://127.0.0.1:1').copyWith(sendThinkingBack: true);
    final json = c.toJson();
    expect(json['send_thinking_back'], isTrue);
    expect(
      conn('http://127.0.0.1:1').toJson().containsKey('send_thinking_back'),
      isFalse,
    );
    final (back, problems) = Connection.fromJson(json);
    expect(problems, isEmpty);
    expect(back!.sendThinkingBack, isTrue);
    final (bad, why) = Connection.fromJson({
      ...json,
      'send_thinking_back': 'yes',
    });
    expect(bad, isNull);
    expect(why.single.message, contains('send_thinking_back'));
  });
}
