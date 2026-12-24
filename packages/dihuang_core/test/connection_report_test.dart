// Testing a connection against pretend servers, the kept key and its
// address, and the on and off switch.
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'connection_test.dart' show FakeServer, answer, fakeKey, hostedList;

const profile = EngineProfile(
  engine: 'test',
  balance: BalanceSpec(
    path: '/user/balance',
    list: 'balance_infos',
    currency: 'currency',
    amount: 'total_balance',
    available: 'is_available',
  ),
  about: AboutModelSpec(
    path: '/api/show',
    model: 'model',
    abilities: 'capabilities',
  ),
);

Connection conn(
  String url, {
  String model = 'flash',
  bool enabled = true,
  bool keyStored = true,
  String? credentialRef,
}) => Connection(
  id: 'svc',
  name: 'Service',
  engine: 'test',
  hosted: false,
  baseUrl: url,
  models: hostedList,
  model: model,
  enabled: enabled,
  keyStored: keyStored,
  credentialRef: credentialRef,
);

/// A pretend paid service: it takes [fakeKey], lists two models with their
/// sizes and tells the balance.
Future<FakeServer> service({
  Object? balance = const {
    'is_available': true,
    'balance_infos': [
      {'currency': 'USD', 'total_balance': '8.40', 'granted_balance': '0.00'},
    ],
  },
  int balanceStatus = 200,
  int listStatus = 200,
}) async {
  final server = await FakeServer.start((r) async {
    if (r.headers.value(HttpHeaders.authorizationHeader) != 'Bearer $fakeKey') {
      return answer(r, 401, {
        'error': {'message': 'bad key'},
      });
    }
    switch (r.uri.path) {
      case '/models':
        return answer(r, listStatus, {
          'object': 'list',
          'data': [
            {
              'id': 'flash',
              'context_window': 1048576,
              'max_output_tokens': 393216,
              'effort': {
                'supported_levels': ['low', 'high', 'max'],
              },
            },
            {'id': 'pro'},
          ],
        });
      case '/user/balance':
        return answer(r, balanceStatus, balance);
      case '/api/show':
        final asked = jsonDecode(await utf8.decodeStream(r)) as Map;
        return answer(r, 200, {
          'capabilities': ['completion', 'tools', 'thinking'],
          'asked': asked,
        });
      default:
        return answer(r, 404);
    }
  });
  addTearDown(server.stop);
  return server;
}

Future<ConnectionReport> check(
  Connection c, {
  String? key,
  EngineProfile? p = profile,
  int seconds = 5,
}) => testConnection(
  c,
  limits: ConnectionLimits(seconds: seconds),
  storedKey: (_) async => key,
  readEnvironment: (_) => null,
  profile: p,
);

void main() {
  group('Test', () {
    test('a server that works: models, sizes, balance and abilities', () async {
      final server = await service();
      final r = await check(conn(server.url), key: fakeKey);
      expect(r.ok, isTrue, reason: '${r.message}');
      expect(r.usedKey, isTrue);
      expect(r.models.models, ['flash', 'pro']);
      final f = r.models.facts['flash']!;
      expect([f.context, f.longestReply], [1048576, 393216]);
      expect(f.thinking, ['low', 'high', 'max']);
      expect(r.models.facts['pro'], isNull, reason: 'it says nothing of it');
      expect(r.balance!.amounts, {'USD': '8.40'});
      expect(r.balance!.enough, isTrue);
      expect(r.abilities, ['completion', 'tools', 'thinking']);
      expect(server.seen.map((s) => s.$1), [
        '/models',
        '/user/balance',
        '/api/show',
      ], reason: 'nothing that costs money, and no chat');
    });

    test('without a profile it lists the models and asks no more', () async {
      final server = await service();
      final r = await check(conn(server.url), key: fakeKey, p: null);
      expect(r.ok, isTrue);
      expect([r.balance, r.balanceProblem, r.abilities], [null, null, null]);
      expect(server.seen.map((s) => s.$1), ['/models']);
    });

    test('an account with no money left', () async {
      final server = await service(
        balance: {
          'is_available': false,
          'balance_infos': [
            {'currency': 'USD', 'total_balance': '0.00'},
          ],
        },
      );
      final r = await check(conn(server.url), key: fakeKey);
      expect(r.ok, isTrue);
      expect(r.balance!.enough, isFalse);
      final refused = await service(listStatus: 402);
      expect((await check(conn(refused.url), key: fakeKey)).code, 'no_balance');
    });

    test('a balance it can\'t read does not fail the test', () async {
      for (final server in [
        await service(balance: 'nonsense'),
        await service(balance: {'balance_infos': <Object>[]}),
        await service(
          balance: {
            'balance_infos': [
              {'currency': 'USD', 'total_balance': 'lots <b>'},
            ],
          },
        ),
        await service(balanceStatus: 500),
      ]) {
        final r = await check(conn(server.url), key: fakeKey);
        expect(r.ok, isTrue);
        expect(r.balance, isNull);
        expect(r.balanceProblem, isNotEmpty);
      }
    });

    test('a refused key, and no message holds it', () async {
      final server = await service();
      const wrong = 'wrong-key-0123456789';
      final r = await check(conn(server.url), key: wrong);
      expect(r.code, 'key_refused');
      expect(r.message, isNot(contains(wrong)));
      expect(server.seen, hasLength(1), reason: 'it stops at the first no');
    });

    test('a server that is stopped, and one that never answers', () async {
      final server = await service();
      final gone = server.url;
      await server.stop();
      expect((await check(conn(gone), key: fakeKey)).code, 'not_running');
      final slow = await FakeServer.start((r) {});
      addTearDown(slow.stop);
      expect(
        (await check(conn(slow.url), key: fakeKey, seconds: 1)).code,
        'timed_out',
      );
    });

    test('switched off, or with no key: nothing is sent', () async {
      final server = await service();
      final off = await check(conn(server.url, enabled: false), key: fakeKey);
      expect(off.code, 'off');
      final none = await check(conn(server.url));
      expect(none.code, 'key_missing');
      expect(none.message, contains('Connections page'));
      final bad = await check(conn(server.url), key: 'two words\nhere');
      expect(bad.code, 'bad_key');
      expect(bad.message, isNot(contains('two words')));
      expect(server.seen, isEmpty);
    });
  });

  group('the kept key', () {
    test(
      'goes with a chat, and an environment variable goes before it',
      () async {
        final server = await FakeServer.start(
          (r) => answer(r, 401, {'error': 'no'}),
        );
        addTearDown(server.stop);
        Future<ChatResult> ask(Connection c) => streamChat(
          c,
          const ChatRequest(
            messages: [ChatMessage('user', 'Hi')],
            maxTokens: 5,
          ),
          storedKey: (_) async => fakeKey,
          readEnvironment: (_) => 'from-the-environment',
        );
        await ask(conn(server.url));
        await ask(conn(server.url, credentialRef: 'MY_KEY'));
        await ask(conn(server.url, keyStored: false));
        expect(server.seen.map((s) => s.$2), [
          'Bearer $fakeKey',
          'Bearer from-the-environment',
          null,
        ]);
        expect((await ask(conn(server.url, enabled: false))).code, 'off');
        expect(server.seen, hasLength(3));
      },
    );

    test('a run checks for it before anything is sent', () {
      final c = conn('http://127.0.0.1:9');
      (Connection?, List<GraphProblem>) at(
        Connection c, {
        StoredKeyCheck? keyCheck,
      }) => checkConnectionNode('n1', 'svc', (_) => c, keyCheck: keyCheck);
      expect(at(c).$2.map((p) => p.code), ['key_missing']);
      expect(at(c, keyCheck: (_) => null).$2, isEmpty);
      expect(
        at(c, keyCheck: (_) => 'The address changed.').$2.single.message,
        'The address changed.',
      );
      expect(
        at(conn('http://127.0.0.1:9', enabled: false)).$2.map((p) => p.code),
        ['off'],
      );
    });

    test('origin is the scheme, host and port', () {
      String o(String url) => conn(url).origin;
      expect(o('https://API.example.com'), 'https://api.example.com:443');
      expect(o('https://api.example.com:443/'), o('https://api.example.com'));
      expect(o('http://api.example.com'), isNot(o('https://api.example.com')));
      expect(o('https://api.example.com:8443'), 'https://api.example.com:8443');
      expect(o('https://api.example.co'), isNot(o('https://api.example.com')));
      expect(o('nonsense'), '');
    });

    test('what can be a key, and what looks like one', () {
      expect(keyTextProblem('a' * 8), isNull);
      expect(keyTextProblem('  ${'a' * 512}  '), isNull);
      for (final bad in ['', 'a' * 7, 'a' * 513, 'two words', 'kéy-123456']) {
        final why = keyTextProblem(bad);
        expect(why, isNotNull, reason: bad);
        if (bad.isNotEmpty) expect(why, isNot(contains(bad)));
      }
      expect(looksLikeKey(fakeKey), isTrue);
      expect(looksLikeKey('sk-short'), isTrue);
      expect(looksLikeKey('a1' * 12), isTrue);
      for (final name in [
        'DeepSeek',
        'My second DeepSeek account 2026',
        'Ollama on this PC 2',
        'qwen3.5:4b',
      ]) {
        expect(looksLikeKey(name), isFalse, reason: name);
      }
    });
  });

  test('a connections file from before opens and is written unchanged', () {
    final old = {
      'format': 'yueming_dihuang.connections',
      'version': 1,
      'connections': [
        {
          'id': 'deepseek',
          'name': 'DeepSeek',
          'engine': 'deepseek',
          'hosted': true,
          'base_url': 'https://api.deepseek.com',
          'model': 'deepseek-flash',
          'credential_ref': 'DEEPSEEK_API_KEY',
          'max_label': 'public',
          'on_exceed': 'block',
          'models': {'path': '/models', 'list': 'data', 'id': 'id'},
          'chat_path': '/chat/completions',
          'send_thinking_back': true,
        },
        {
          'id': 'ollama',
          'name': 'Ollama on this PC',
          'engine': 'ollama',
          'hosted': false,
          'base_url': 'http://127.0.0.1:11434',
          'model': 'qwen3.5:4b',
          'max_label': 'secret',
          'on_exceed': 'block',
          'models': {'path': '/api/tags', 'list': 'models', 'id': 'name'},
          'chat_path': '/v1/chat/completions',
        },
      ],
    };
    final library = ConnectionLibrary();
    expect(library.loadJson(jsonDecode(jsonEncode(old))), isEmpty);
    expect(jsonEncode(library.toJson()), jsonEncode(old));
    expect(library.all.every((c) => c.enabled && !c.keyStored), isTrue);
  });

  test('off and the kept key are saved, and hold no key', () {
    final c = conn('http://127.0.0.1:9', enabled: false);
    final json = c.toJson();
    expect([json['enabled'], json['credential_stored']], [false, true]);
    final (again, problems) = Connection.fromJson(jsonDecode(jsonEncode(json)));
    expect(problems, isEmpty);
    expect(again, c);
    for (final bad in [
      {...json, 'enabled': 'no'},
      {...json, 'credential_stored': fakeKey},
    ]) {
      expect(Connection.fromJson(bad).$1, isNull);
    }
  });

  test('a profile with a wrong part is refused', () {
    Object? part(Object? balance) => {'engine': 'x', 'balance': balance};
    const good = {
      'path': '/b',
      'list': 'l',
      'currency': 'c',
      'amount': 'a',
      'available': 'v',
    };
    expect(EngineProfile.fromJson(part(good)).$1, isNotNull);
    expect(EngineProfile.fromJson({'engine': 'x'}).$1, isNotNull);
    for (final bad in [
      null,
      <String, Object?>{},
      part({...good, 'path': 'https://elsewhere.example.com'}),
      part({...good, 'path': '/../x'}),
      part({...good}..remove('amount')),
    ]) {
      expect(EngineProfile.fromJson(bad).$1, isNull);
    }
  });
}
