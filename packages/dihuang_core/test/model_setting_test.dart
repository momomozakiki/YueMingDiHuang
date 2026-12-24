// Model settings on their way: saved with the connection, checked before a
// call, and sent; and a server's own chat address with a JSON object a line.
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'connection_test.dart' show FakeServer, answer, openAiList;

final profile = EngineProfile.fromJson({
  'engine': 'test',
  'chat': {'path': '/api/chat'},
  'settings': [
    {
      'id': 'longest_reply',
      'label': 'Longest reply',
      'kind': 'whole',
      'min': 1,
      'max': 1000,
      'send': 'options.num_predict',
    },
    {
      'id': 'temperature',
      'label': 'Randomness',
      'kind': 'number',
      'min': 0,
      'max': 2,
      'send': 'options.temperature',
    },
  ],
}).$1!;

Connection conn(String url, {Map<String, Object> settings = const {}}) =>
    Connection(
      id: 'c',
      name: 'Local',
      engine: 'test',
      hosted: false,
      baseUrl: url,
      models: openAiList,
      model: 'm1',
      modelSettings: settings,
    );

const hi = ChatRequest(messages: [ChatMessage('user', 'Hi')], maxTokens: 50);

/// A server that answers with [lines], one JSON object each, and keeps the
/// requests in [bodies].
Future<(FakeServer, List<Map<String, Object?>>)> linesServer(
  List<Object> lines, {
  String type = 'application/x-ndjson',
}) async {
  final bodies = <Map<String, Object?>>[];
  final server = await FakeServer.start((r) async {
    bodies.add(jsonDecode(await utf8.decodeStream(r)) as Map<String, Object?>);
    r.response.headers.contentType = ContentType.parse(type);
    for (final l in lines) {
      r.response.write('${l is String ? l : jsonEncode(l)}\n');
      await r.response.flush();
    }
    await r.response.close();
  });
  addTearDown(server.stop);
  return (server, bodies);
}

void main() {
  test('a reply in lines streams in, with thinking and token counts', () async {
    final (server, bodies) = await linesServer([
      {
        'message': {'role': 'assistant', 'content': '', 'thinking': 'Hm'},
        'done': false,
      },
      {
        'message': {'role': 'assistant', 'content': 'Hel'},
        'done': false,
      },
      {
        'message': {'role': 'assistant', 'content': 'lo'},
        'done': false,
      },
      {
        'message': {'role': 'assistant', 'content': ''},
        'done': true,
        'done_reason': 'stop',
        'prompt_eval_count': 11,
        'eval_count': 5,
      },
    ]);
    final pieces = <String>[];
    final r = await streamChat(
      conn(server.url, settings: {'temperature': 0.5}),
      hi,
      profile: profile,
      onPiece: (p) => pieces.add('${p.thinking}|${p.content}'),
    );
    expect(r.ok, isTrue, reason: r.message);
    expect([r.content, r.thinking], ['Hello', 'Hm']);
    expect([r.inputTokens, r.outputTokens, r.finishReason], [11, 5, 'stop']);
    expect(pieces, ['Hm|', '|Hel', '|lo']);
    expect(server.seen.single.$1, '/api/chat');
    expect(bodies.single, {
      'model': 'm1',
      'messages': [
        {'role': 'user', 'content': 'Hi'},
      ],
      'stream': true,
      'options': {'num_predict': 50, 'temperature': 0.5},
    });
  });

  test('two tool calls in two lines stay two calls', () async {
    Map<String, Object?> call(String city) => {
      'message': {
        'role': 'assistant',
        'content': '',
        'tool_calls': [
          {
            'function': {
              'index': 0,
              'name': 'weather',
              'arguments': {'city': city},
            },
          },
        ],
      },
      'done': false,
    };
    final (server, _) = await linesServer([
      call('Ipoh'),
      call('Penang'),
      {'done': true, 'done_reason': 'stop'},
    ]);
    final r = await streamChat(conn(server.url), hi, profile: profile);
    expect(r.toolCalls.map((t) => '$t'), [
      'weather({"city":"Ipoh"})',
      'weather({"city":"Penang"})',
    ]);
    expect(r.toolCalls.map((t) => t.id).toSet(), hasLength(2));
  });

  test('the whole reply in one object, and a reply at its limit', () async {
    final (server, _) = await linesServer([
      {
        'message': {'content': 'All of it'},
        'done': true,
        'done_reason': 'length',
      },
    ], type: 'application/json');
    final r = await streamChat(conn(server.url), hi, profile: profile);
    expect([r.content, r.hitLimit], ['All of it', true]);
    expect(r.outputTokens, isNull, reason: 'not reported');
  });

  test('errors in lines: said, cut off, or not a chat at all', () async {
    Future<ChatResult> ask(List<Object> lines) async => streamChat(
      conn((await linesServer(lines)).$1.url),
      hi,
      profile: profile,
    );
    final said = await ask([
      {'error': 'model "m1" does not support thinking'},
    ]);
    expect(said.code, 'server_error');
    expect(said.message, contains('does not support thinking'));
    final cut = await ask([
      {
        'message': {'content': 'Hal'},
        'done': false,
      },
    ]);
    expect([cut.code, cut.content], ['cut_off', 'Hal']);
    expect((await ask(['<html>'])).code, 'not_a_chat');
    expect((await ask(['[1]'])).code, 'not_a_chat');
    final gone = await FakeServer.start((r) => answer(r, 404));
    addTearDown(gone.stop);
    expect(
      (await streamChat(conn(gone.url), hi, profile: profile)).message,
      contains('/api/chat'),
    );
  });

  test('a value out of its range is refused before anything is sent', () async {
    final (server, bodies) = await linesServer([]);
    final r = await streamChat(
      conn(server.url, settings: {'temperature': 3}),
      hi,
      profile: profile,
    );
    expect(r.code, 'bad_setting');
    expect(
      r.message,
      'Local, Randomness: Must be 0 to 2. Change it on the Connections page.',
    );
    expect(bodies, isEmpty);
  });

  test('without a profile a call is as before', () {
    expect(chatBody(conn('http://127.0.0.1:1', settings: {'top_p': 1}), hi), {
      'model': 'm1',
      'messages': [
        {'role': 'user', 'content': 'Hi'},
      ],
      'stream': true,
      'stream_options': {'include_usage': true},
      'max_tokens': 50,
    });
  });

  test('the longest reply of a connection goes before the app\'s', () {
    final own = conn('http://127.0.0.1:1', settings: {'longest_reply': 900});
    final none = conn('http://127.0.0.1:1');
    expect([longestReplyOf(own, 50), longestReplyOf(none, 50)], [900, 50]);
    expect(longestReplyAdvice(own), contains('Connections page'));
    expect(longestReplyAdvice(none), contains('Settings'));
  });

  test('saved with the connection; a wrong shape is refused', () {
    final c = conn(
      'http://127.0.0.1:1',
      settings: {
        'temperature': 0.7,
        'thinking': 'high',
        'stop': ['END'],
      },
    );
    final json = jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>;
    expect(Connection.fromJson(json).$1, c);
    expect(
      conn('http://127.0.0.1:1').toJson(),
      isNot(contains('model_settings')),
    );
    for (final bad in <Object?>[
      'text',
      {'Bad Name': 1},
      {
        'nested': {'a': 1},
      },
      {
        'stop': [1],
      },
      {'thinking': 'x' * 65},
      {'thinking': true},
      {'api_key': 'x'},
    ]) {
      final (none, problems) = Connection.fromJson({
        ...json,
        'model_settings': bad,
      });
      expect(none, isNull, reason: '$bad');
      expect(problems, isNotEmpty);
    }
  });

  test('a profile can\'t touch the model, the messages or the tools', () {
    Object? one(Map<String, Object?> s) => EngineProfile.fromJson({
      'engine': 'x',
      'settings': [
        {'id': 'a', 'label': 'A', ...s},
      ],
    }).$1;
    const number = {'kind': 'number', 'min': 0, 'max': 1};
    expect(one({...number, 'send': 'a'}), isNotNull);
    for (final send in ['model', 'messages.x', 'tools', 'stream', '', 'A B']) {
      expect(one({...number, 'send': send}), isNull, reason: send);
    }
    Object? choice(Map<String, Object?> send) => one({
      'kind': 'choice',
      'options': [
        {'value': '', 'label': 'Own'},
        {'value': 'b', 'label': 'B', 'send': send},
      ],
    });
    expect(choice({'b': true}), isNotNull);
    expect(choice({'model': 'other'}), isNull);
    expect(choice({}), isNull, reason: 'a choice that sends nothing');
    expect(one({...number, 'send': 'a', 'start': 2}), isNull);
  });
}
