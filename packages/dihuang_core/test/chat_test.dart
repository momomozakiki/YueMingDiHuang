import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// A made-up key, built at run time so the repository's secret scan never
/// sees one in a file.
final fakeKey = ['sk', 'fakeCHAT0123456789abcdefXYZ'].join('-');

const _list = ModelListSpec(path: '/v1/models', list: 'data', id: 'id');

Connection conn(
  String baseUrl, {
  String model = 'm1',
  String? credentialRef,
  String chatPath = '/v1/chat/completions',
  bool hosted = false,
}) => Connection(
  id: 'c1',
  name: 'Test engine',
  engine: 'test',
  hosted: hosted,
  baseUrl: baseUrl,
  models: _list,
  chatPath: chatPath,
  model: model,
  credentialRef: credentialRef,
);

/// One request as the fake server saw it.
class Seen {
  Seen(this.method, this.path, this.auth, this.body);
  final String method, path;
  final String? auth;
  final Map<String, Object?> body;
}

/// A fake chat server on this machine.
class ChatServer {
  ChatServer._(this._server);
  final HttpServer _server;
  final seen = <Seen>[];

  static Future<ChatServer> start(
    FutureOr<void> Function(HttpRequest r, int n) handle,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = ChatServer._(server);
    server.listen((r) async {
      final text = await utf8.decoder.bind(r).join();
      fake.seen.add(
        Seen(
          r.method,
          r.uri.path,
          r.headers.value(HttpHeaders.authorizationHeader),
          text.isEmpty ? {} : (jsonDecode(text) as Map).cast(),
        ),
      );
      try {
        await handle(r, fake.seen.length);
      } catch (_) {
        // The client may close the connection on purpose (stop, time limit).
      }
    });
    return fake;
  }

  String get url => 'http://127.0.0.1:${_server.port}';
  Future<void> stop() => _server.close(force: true);
}

/// Sends [lines] as a server-sent event stream, one write per line.
Future<void> sse(
  HttpRequest r,
  List<String> lines, {
  Future<void> Function(int i)? before,
}) async {
  r.response.headers.contentType = ContentType('text', 'event-stream');
  r.response.bufferOutput = false;
  for (var i = 0; i < lines.length; i++) {
    if (before != null) await before(i);
    r.response.write('${lines[i]}\n\n');
    await r.response.flush();
  }
  await r.response.close();
}

Future<void> jsonAnswer(HttpRequest r, int status, Object body) async {
  r.response.statusCode = status;
  r.response.headers.contentType = ContentType.json;
  r.response.write(body is String ? body : jsonEncode(body));
  await r.response.close();
}

String chunk({
  String? content,
  String? reasoningContent,
  String? reasoning,
  String? finish,
  Map<String, Object?>? usage,
  bool noChoices = false,
}) =>
    'data: ${jsonEncode({
      'id': 'x',
      'object': 'chat.completion.chunk',
      'model': 'm1',
      'choices': noChoices ? [] : [
              {
                'index': 0,
                'delta': {'content': ?content, 'reasoning_content': ?reasoningContent, 'reasoning': ?reasoning},
                'finish_reason': finish,
              },
            ],
      'usage': ?usage,
    })}';

const done = 'data: [DONE]';

const request = ChatRequest(
  messages: [ChatMessage('system', 'Be brief.'), ChatMessage('user', 'Hi')],
  maxTokens: 123,
);

void main() {
  late ChatServer server;
  final messages = <String>[];

  tearDown(() async {
    await server.stop();
    for (final m in messages) {
      expect(m, isNot(contains(fakeKey)), reason: 'a message held the key');
    }
    messages.clear();
  });

  Future<ChatResult> call(
    Connection c, {
    ChatLimits limits = const ChatLimits(seconds: 5),
    String? key,
    void Function(ChatPiece)? onPiece,
    StopSignal? stop,
  }) async {
    final r = await streamChat(
      c,
      request,
      limits: limits,
      readEnvironment: (n) => n == 'TEST_KEY' ? key : null,
      onPiece: onPiece,
      stop: stop,
    );
    if (r.message != null) messages.add(r.message!);
    return r;
  }

  test('sends an OpenAI-style request and streams the reply in pieces '
      '(usage in its own last chunk, as SGLang sends it)', () async {
    final firstSeen = Completer<void>();
    server = await ChatServer.start(
      (r, _) => sse(
        r,
        [
          chunk(content: '', reasoningContent: 'Think'),
          chunk(content: 'Hel'),
          chunk(content: 'lo'),
          chunk(finish: 'stop'),
          chunk(
            noChoices: true,
            usage: {'prompt_tokens': 7, 'completion_tokens': 3},
          ),
          done,
        ],
        // The server holds the rest until the client has the first piece,
        // which proves pieces arrive while the reply is still coming.
        before: (i) async {
          if (i == 2) await firstSeen.future;
        },
      ),
    );
    final pieces = <String>[];
    final r = await call(
      conn(server.url),
      onPiece: (p) {
        pieces.add('${p.thinking}|${p.content}');
        if (p.content == 'Hel' && !firstSeen.isCompleted) firstSeen.complete();
      },
    );
    expect(r.ok, isTrue, reason: '$r');
    expect(r.content, 'Hello');
    expect(r.thinking, 'Think');
    expect(r.finishReason, 'stop');
    expect((r.inputTokens, r.outputTokens), (7, 3));
    expect(pieces, ['Think|', '|Hel', '|lo']);
    final s = server.seen.single;
    expect((s.method, s.path, s.auth), ('POST', '/v1/chat/completions', null));
    expect(s.body, {
      'model': 'm1',
      'messages': [
        {'role': 'system', 'content': 'Be brief.'},
        {'role': 'user', 'content': 'Hi'},
      ],
      'stream': true,
      'stream_options': {'include_usage': true},
      'max_tokens': 123,
    });
  });

  test('reads thinking named "reasoning" (Ollama) and usage on the last '
      'content chunk (DeepSeek), at the connection\'s own chat path', () async {
    server = await ChatServer.start(
      (r, _) => sse(r, [
        chunk(content: '', reasoning: 'Hm'),
        ': keep-alive comment',
        chunk(content: 'Yes'),
        chunk(
          content: '',
          finish: 'stop',
          usage: {'prompt_tokens': 2, 'completion_tokens': 1},
        ),
        done,
      ]),
    );
    final r = await call(conn(server.url, chatPath: '/chat/completions'));
    expect(r.ok, isTrue, reason: '$r');
    expect((r.content, r.thinking, r.outputTokens), ('Yes', 'Hm', 1));
    expect(server.seen.single.path, '/chat/completions');
  });

  test('a reply that reached the token limit is kept and marked', () async {
    server = await ChatServer.start(
      (r, _) => sse(r, [chunk(content: 'Half'), chunk(finish: 'length'), done]),
    );
    final r = await call(conn(server.url));
    expect((r.ok, r.content, r.hitLimit), (true, 'Half', true));
  });

  test(
    'a server that ignores "stream" and answers in one JSON is read',
    () async {
      server = await ChatServer.start(
        (r, _) => jsonAnswer(r, 200, {
          'object': 'chat.completion',
          'choices': [
            {
              'index': 0,
              'message': {
                'role': 'assistant',
                'content': '391',
                'reasoning_content': 'Count',
              },
              'finish_reason': 'stop',
            },
          ],
          'usage': {'prompt_tokens': 5, 'completion_tokens': 9},
        }),
      );
      final pieces = <ChatPiece>[];
      final r = await call(conn(server.url), onPiece: pieces.add);
      expect(
        (r.ok, r.content, r.thinking, r.outputTokens),
        (true, '391', 'Count', 9),
      );
      expect(pieces.single.content, '391');
    },
  );

  test(
    'the key is read by name at call time and sent as a Bearer header',
    () async {
      server = await ChatServer.start(
        (r, _) => sse(r, [chunk(content: 'ok', finish: 'stop'), done]),
      );
      final c = conn(server.url, credentialRef: 'TEST_KEY');
      final r = await call(c, key: fakeKey);
      expect(r.ok, isTrue);
      expect(server.seen.single.auth, 'Bearer $fakeKey');

      final missing = await call(c);
      expect(missing.code, 'key_missing');
      expect(missing.message, contains('TEST_KEY'));
      expect(server.seen, hasLength(1), reason: 'nothing sent without a key');
    },
  );

  test('a key is never sent in plain http to another computer', () async {
    server = await ChatServer.start((r, _) => jsonAnswer(r, 200, {}));
    final c = conn(
      'http://192.0.2.10:8000',
      credentialRef: 'TEST_KEY',
      hosted: true,
    );
    // Hosted plain http is refused by the connection check itself.
    final r = await call(c, key: fakeKey);
    expect(r.ok, isFalse);
    expect(server.seen, isEmpty);
  });

  test('no model picked is said plainly, and nothing is sent', () async {
    server = await ChatServer.start((r, _) => jsonAnswer(r, 200, {}));
    final r = await call(conn(server.url, model: ''));
    expect(r.code, 'no_model');
    expect(r.message, contains('Connections page'));
    expect(server.seen, isEmpty);
  });

  group('errors give plain messages', () {
    Future<ChatResult> answerWith(int status, Object body) async {
      server = await ChatServer.start((r, _) => jsonAnswer(r, status, body));
      return call(conn(server.url, credentialRef: 'TEST_KEY'), key: fakeKey);
    }

    test('401: key refused, naming the variable', () async {
      final r = await answerWith(401, {
        'error': {'message': 'bad key $fakeKey'},
      });
      expect((r.code, r.retryable), ('key_refused', false));
      expect(r.message, contains('TEST_KEY'));
    });

    test('402: no balance, with what the server said', () async {
      final r = await answerWith(402, {
        'error': {'message': 'Insufficient Balance'},
      });
      expect(r.code, 'no_balance');
      expect(r.message, contains('Insufficient Balance'));
    });

    test('404 with Ollama\'s shape: the model is named', () async {
      final r = await answerWith(404, {
        'error': {'message': 'model "m1" not found, try pulling it first'},
      });
      expect(r.code, 'not_found');
      expect(r.message, contains('not found, try pulling it first'));
    });

    test('400 with SGLang\'s shape (top-level message)', () async {
      final r = await answerWith(400, {
        'object': 'error',
        'message': 'The input is longer than the model\'s context length.',
        'code': 400,
      });
      expect((r.code, r.retryable), ('request_refused', false));
      expect(r.message, contains('context length'));
    });

    test('a server message that repeats the key is scrubbed', () async {
      final r = await answerWith(400, {
        'error': {'message': 'you sent $fakeKey'},
      });
      expect(r.message, contains('•••'));
      expect(r.message, isNot(contains(fakeKey)));
    });

    test('429 and 5xx may be tried again', () async {
      expect((await answerWith(429, {})).retryable, isTrue);
      await server.stop();
      final r = await answerWith(503, 'down');
      expect((r.code, r.retryable), ('server_error', true));
    });

    test('a redirect is not followed', () async {
      server = await ChatServer.start((r, _) async {
        r.response.statusCode = 307;
        r.response.headers.set('location', 'http://127.0.0.1:1/elsewhere');
        await r.response.close();
      });
      final r = await call(conn(server.url));
      expect(r.code, 'redirect');
      expect(server.seen, hasLength(1));
    });

    test('an error inside the stream ends the call with its message', () async {
      server = await ChatServer.start(
        (r, _) => sse(r, [
          'data: ${jsonEncode({
            'error': {'message': 'overloaded'},
          })}',
        ]),
      );
      final r = await call(conn(server.url));
      expect((r.code, r.retryable), ('server_error', true));
      expect(r.message, contains('overloaded'));
    });

    test(
      'a stream that stops before it is finished is cut off, text kept',
      () async {
        server = await ChatServer.start(
          (r, _) => sse(r, [chunk(content: 'Part')]),
        );
        final r = await call(conn(server.url));
        expect((r.code, r.content, r.retryable), ('cut_off', 'Part', false));
      },
    );

    test('an answer that isn\'t a chat stream', () async {
      server = await ChatServer.start((r, _) => sse(r, ['data: <html>']));
      expect((await call(conn(server.url))).code, 'not_a_chat');
    });

    test('nothing running at the address', () async {
      server = await ChatServer.start((r, _) => jsonAnswer(r, 200, {}));
      final port = Uri.parse(server.url).port;
      await server.stop();
      final r = await call(conn('http://127.0.0.1:$port'));
      expect(r.code, 'not_running');
      expect(r.message, contains('Is the engine running?'));
    });
  });

  test('the call time limit stops a slow reply and keeps what came', () async {
    server = await ChatServer.start(
      (r, _) => sse(
        r,
        [chunk(content: 'Slow'), chunk(content: ' end', finish: 'stop'), done],
        before: (i) async {
          if (i == 1) await Future<void>.delayed(const Duration(seconds: 5));
        },
      ),
    );
    final watch = Stopwatch()..start();
    final r = await call(
      conn(server.url),
      limits: const ChatLimits(seconds: 1),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
    expect((r.code, r.content, r.retryable), ('timed_out', 'Slow', false));
    expect(r.message, contains('Call seconds'));
  });

  // Audit SEC-2: the longest-line check ran only once a whole line had
  // arrived, so a server could send one endless line and the app kept it
  // all in memory until the call time ran out.
  test(
    'one endless line is refused as it grows, not at the time limit',
    () async {
      server = await ChatServer.start((r, _) async {
        r.response.headers.contentType = ContentType('text', 'event-stream');
        final piece = 'x' * (64 * 1024);
        // 3 MB with no line break, then the line stays open.
        for (var i = 0; i < 48; i++) {
          r.response.write(piece);
          await r.response.flush();
        }
        await Future<void>.delayed(const Duration(seconds: 20));
        await r.response.close();
      });
      final watch = Stopwatch()..start();
      final r = await call(
        conn(server.url),
        limits: const ChatLimits(seconds: 8),
      );
      expect(r.code, 'not_a_chat');
      expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
    },
  );

  test('a long line under the cap, then a break, is still read', () async {
    final big = 'y' * 200000;
    server = await ChatServer.start(
      (r, _) => sse(r, [
        chunk(content: big),
        chunk(content: '!', finish: 'stop'),
        done,
      ]),
    );
    final r = await call(conn(server.url));
    expect(r.ok, isTrue, reason: r.message);
    expect(r.content, '$big!');
  });

  test('a stop ends the call at once and keeps what came', () async {
    final stop = StopSignal();
    server = await ChatServer.start(
      (r, _) => sse(
        r,
        [chunk(content: 'Some'), chunk(content: ' more', finish: 'stop'), done],
        before: (i) async {
          if (i == 1) await Future<void>.delayed(const Duration(seconds: 5));
        },
      ),
    );
    final watch = Stopwatch()..start();
    final r = await call(
      conn(server.url),
      onPiece: (_) => stop.stop(),
      stop: stop,
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    expect((r.code, r.content), ('stopped', 'Some'));
  });

  // Streams recorded from real engines by the host app's tests can be
  // replayed here: set DIHUANG_RECORDED_STREAMS to a folder of .sse files.
  // They are not part of this repository.
  final folder = Platform.environment['DIHUANG_RECORDED_STREAMS'];
  test(
    'recorded real streams read to the same text as their chunks hold',
    () async {
      final files = Directory(folder!)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.sse'))
          .toList();
      expect(files, isNotEmpty);
      for (final file in files) {
        final body = file.readAsStringSync();
        // What the chunks hold, read directly, to compare with the client.
        final want = StringBuffer(), wantThinking = StringBuffer();
        final wantNames = <int, String>{}, wantArgs = <int, String>{};
        for (final line in const LineSplitter().convert(body)) {
          if (!line.startsWith('data: {')) continue;
          final json = jsonDecode(line.substring(6)) as Map;
          for (final c in (json['choices'] as List? ?? const [])) {
            final delta = (c as Map)['delta'] as Map? ?? const {};
            if (delta['content'] case final String s) want.write(s);
            final t = delta['reasoning_content'] ?? delta['reasoning'];
            if (t is String) wantThinking.write(t);
            for (final call in (delta['tool_calls'] as List? ?? const [])) {
              final f = (call as Map)['function'] as Map;
              final i = call['index'] as int;
              wantNames[i] = '${wantNames[i] ?? ''}${f['name'] ?? ''}';
              wantArgs[i] = '${wantArgs[i] ?? ''}${f['arguments'] ?? ''}';
            }
          }
        }
        server = await ChatServer.start((r, _) async {
          final isError = body.trimLeft().startsWith('{');
          r.response.statusCode = isError ? 400 : 200;
          r.response.headers.contentType = isError
              ? ContentType.json
              : ContentType('text', 'event-stream');
          r.response.write(body);
          await r.response.close();
        });
        final r = await call(conn(server.url));
        final name = file.uri.pathSegments.last;
        if (body.trimLeft().startsWith('{')) {
          expect(r.code, 'request_refused', reason: name);
        } else if (body.contains('"tool_calls"')) {
          expect(r.content, want.toString(), reason: name);
          expect(r.thinking, wantThinking.toString(), reason: name);
          if (r.ok) {
            // Each call's name and argument text, as the chunks hold them.
            expect(r.toolCalls, hasLength(wantNames.length), reason: name);
            for (final (i, c) in r.toolCalls.indexed) {
              expect(c.name, wantNames[i], reason: name);
              expect(c.arguments, wantArgs[i], reason: name);
              // A call cut by the length limit holds half its JSON; the
              // builder turns that into a tool error, so only finished
              // calls must decode.
              if (r.finishReason == 'tool_calls') {
                expect(jsonDecode(c.arguments), isA<Map>(), reason: name);
              } else {
                expect(r.finishReason, 'length', reason: name);
              }
            }
          }
          // ignore: avoid_print
          print('$name calls: ${r.toolCalls} (${r.finishReason})');
        } else {
          expect(r.ok, isTrue, reason: '$name: $r');
          expect(r.content, want.toString(), reason: name);
          expect(r.thinking, wantThinking.toString(), reason: name);
          expect(r.finishReason, isNotEmpty, reason: name);
        }
        // ignore: avoid_print
        print(
          '$name: ${r.ok ? 'ok' : r.code}, ${r.content.length} chars, '
          '${r.thinking.length} thinking, tokens ${r.outputTokens}',
        );
        await server.stop();
      }
      server = await ChatServer.start((r, _) => jsonAnswer(r, 200, {}));
    },
    skip: folder == null ? 'DIHUANG_RECORDED_STREAMS not set' : false,
  );
}
