import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// A made-up key, built at run time so the repository's secret scan never
/// sees one in a file.
final fakeKey = ['sk', 'fakeTEST0123456789abcdefXYZ'].join('-');

const openAiList = ModelListSpec(path: '/v1/models', list: 'data', id: 'id');
const tagsList = ModelListSpec(path: '/api/tags', list: 'models', id: 'name');
const hostedList = ModelListSpec(path: '/models', list: 'data', id: 'id');

Connection local(
  String baseUrl, {
  ModelListSpec models = openAiList,
  String? credentialRef,
  String id = 'local',
}) => Connection(
  id: id,
  name: 'Local',
  engine: 'test',
  hosted: false,
  baseUrl: baseUrl,
  models: models,
  credentialRef: credentialRef,
);

Map<String, Object?> json({Map<String, Object?> extra = const {}}) => {
  'id': 'cloud',
  'name': 'Cloud',
  'engine': 'test',
  'hosted': true,
  'base_url': 'https://api.example.com',
  'model': 'model-a',
  'credential_ref': 'TEST_API_KEY',
  'models': hostedList.toJson(),
  ...extra,
};

/// A fake model server on this machine. [handle] answers each request; every
/// request's path and Authorization header are kept in [seen].
class FakeServer {
  FakeServer._(this._server);

  final HttpServer _server;
  final seen = <(String, String?)>[];

  static Future<FakeServer> start(
    FutureOr<void> Function(HttpRequest r) handle,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeServer._(server);
    server.listen((r) async {
      fake.seen.add((
        r.uri.path,
        r.headers.value(HttpHeaders.authorizationHeader),
      ));
      await handle(r);
    });
    return fake;
  }

  String get url => 'http://127.0.0.1:${_server.port}';
  Future<void> stop() => _server.close(force: true);
}

Future<void> answer(HttpRequest r, int status, [Object? body]) async {
  r.response.statusCode = status;
  if (body != null) {
    r.response.headers.contentType = ContentType.json;
    r.response.write(body is String ? body : jsonEncode(body));
  }
  await r.response.close();
}

void main() {
  group('Connection', () {
    test('local connections default to secret, hosted ones to public', () {
      expect(local('http://127.0.0.1:1').maxLabel, DataLabel.secret);
      final (c, problems) = Connection.fromJson(json());
      expect(problems, isEmpty);
      expect(c!.maxLabel, DataLabel.public);
      expect(c.onExceed, OnExceed.block);
    });

    test('saves and loads back the same', () {
      final (c, _) = Connection.fromJson(
        json(extra: {'max_label': 'private', 'on_exceed': 'redact'}),
      );
      final again = Connection.fromJson(jsonDecode(jsonEncode(c!.toJson())));
      expect(again.$2, isEmpty);
      expect(again.$1, c);
      expect(again.$1!.maxLabel, DataLabel.private);
      expect(again.$1!.onExceed, OnExceed.redact);
    });

    test('a field that looks like a key refuses the connection', () {
      for (final extra in <Map<String, Object?>>[
        {'api_key': 'anything'},
        {'token': 'x'},
        {'Authorization': 'x'},
        {'model': fakeKey},
        {'name': 'Bearer abc'},
        {
          'models': {
            'path': '/models',
            'list': 'data',
            'id': 'id',
            'k': fakeKey,
          },
        },
      ]) {
        final (c, problems) = Connection.fromJson(json(extra: extra));
        expect(c, isNull, reason: '$extra');
        expect(problems.single.code, 'key_in_file', reason: '$extra');
        expect(problems.single.message, isNot(contains(fakeKey)));
        expect(problems.single.message, contains('environment variable'));
      }
    });

    test('a key is found wherever it stands in a value', () {
      for (final text in [
        '"$fakeKey"',
        '{"a":"$fakeKey"}',
        '{"a":"one\\n$fakeKey"}',
        'https://example.com/v1/$fakeKey/chat',
        'https://example.com/?q=$fakeKey',
        'https://example.com/?q=a%3D$fakeKey',
        'my-$fakeKey',
        'KEY_$fakeKey',
        'Bearer abc',
        ' bearer abc ',
      ]) {
        expect(fileHoldsKey({'name': text}), isTrue, reason: text);
      }
      expect(fileHoldsKey({'name': 'Bearer of good news'}), isFalse);
    });

    test('ordinary names are no keys, and are saved and read again', () {
      final lib = ConnectionLibrary();
      final c = local('http://127.0.0.1:1').copyWith(
        name: 'task-management-app-v2',
        model: 'Kwai-Keye/Keye-VL-8B-Preview',
        ownPrices: () => const PriceList(
          asOf: '2026-12-24',
          models: {
            'Kwai-Keye/Keye-VL-8B-Preview': ModelPrice(
              input: 1,
              cached: 1,
              output: 1,
            ),
          },
        ),
      );
      expect(lib.add(c, localAnyHost: false), isEmpty);
      final again = ConnectionLibrary();
      expect(again.loadJson(jsonDecode(jsonEncode(lib.toJson()))), isEmpty);
      expect(again.all.single, c);
      // What stands beside those names is still checked.
      for (final models in [
        {
          'Keye': {'input': fakeKey, 'output': '1'},
        },
        {
          'Keye': {'input': '1', 'output': '1', 'api_key': 'x'},
        },
        {
          fakeKey: {'input': '1', 'output': '1'},
        },
      ]) {
        final json = {'as_of': '2026-12-24', 'models': models};
        expect(fileHoldsKey({'own_prices': json}), isTrue, reason: '$models');
      }
    });

    test('the key name must be a name, and its problem never repeats it', () {
      final (c, problems) = Connection.fromJson(
        json(extra: {'credential_ref': 'my key here'}),
      );
      expect(c, isNull);
      expect(problems.map((p) => p.code), ['bad_key_name']);
      expect(problems.single.message, isNot(contains('my key here')));
    });

    test('unknown fields and wrong types are listed', () {
      final (c, problems) = Connection.fromJson(
        json(extra: {'colour': 'red', 'hosted': 'yes'}),
      );
      expect(c, isNull);
      expect(problems.map((p) => p.code), ['unknown_field', 'bad_connection']);
      expect(problems.first.ids, ['cloud', 'colour']);
    });

    test('bad ids are refused', () {
      for (final id in ['', 'Ollama', '1st', 'a b', 'x' * 65]) {
        final c = local('http://127.0.0.1:1', id: id);
        expect(
          c.check(localAnyHost: false).map((p) => p.code),
          contains('bad_id'),
          reason: id,
        );
      }
      expect(
        local(
          'http://127.0.0.1:1',
          id: 'my-ollama_2',
        ).check(localAnyHost: false),
        isEmpty,
      );
    });

    test('base URL rules', () {
      String? code(String url, {bool hosted = false, bool any = false}) =>
          Connection(
            id: 'c',
            name: 'C',
            engine: 'test',
            hosted: hosted,
            baseUrl: url,
            models: openAiList,
          ).baseUrlProblem(localAnyHost: any)?.$1;

      expect(code('http://127.0.0.1:11434'), isNull);
      expect(code('http://localhost:30000/'), isNull);
      expect(code('http://[::1]:30000'), isNull);
      expect(code('https://api.example.com', hosted: true), isNull);
      expect(code('not a url'), 'bad_url');
      expect(code('ftp://127.0.0.1'), 'bad_url');
      expect(code('http://user:pw@127.0.0.1:1'), 'bad_url');
      expect(code('http://127.0.0.1:1/v1'), 'bad_url');
      expect(code('http://127.0.0.1:1?a=1'), 'bad_url');
      expect(code('http://127.0.0.1:1#x'), 'bad_url');
      expect(code('http://api.example.com', hosted: true), 'not_https');
      expect(code('http://192.168.1.20:11434'), 'not_local');
      expect(code('http://192.168.1.20:11434', any: true), isNull);
      // The address may hold a password, so the sentence never repeats it.
      final c = Connection(
        id: 'c',
        name: 'C',
        engine: 'test',
        hosted: false,
        baseUrl: 'http://me:hunter2@127.0.0.1:1',
        models: openAiList,
      );
      expect(
        c.baseUrlProblem(localAnyHost: false)!.$2,
        isNot(contains('hunter2')),
      );
    });

    test('model list paths and fields must be plain', () {
      for (final spec in const [
        ModelListSpec(path: 'v1/models', list: 'data', id: 'id'),
        ModelListSpec(path: '/a/../b', list: 'data', id: 'id'),
        ModelListSpec(path: '/models?x=1', list: 'data', id: 'id'),
        ModelListSpec(path: '/models', list: 'da ta', id: 'id'),
      ]) {
        expect(spec.problem(), isNotNull, reason: spec.path);
      }
      expect(openAiList.problem(), isNull);
      expect(tagsList.problem(), isNull);
    });
  });

  group('on the internet', () {
    test('a public address counts, whatever it was added as', () {
      for (final host in [
        'api.example.com',
        'api.example.com.',
        '8.8.8.8',
        '172.32.0.1',
        '[2606:4700::1111]',
        '127.0.0.1.example.com',
        'mylan',
      ]) {
        final public = host != 'mylan';
        expect(local('https://$host').onInternet, public, reason: host);
      }
      for (final host in [
        'localhost',
        '127.0.0.1',
        '[::1]',
        '10.0.0.5',
        '172.16.0.1',
        '192.168.1.20',
        '169.254.1.1',
        '[fe80::1]',
        '[fd12::1]',
        '[::ffff:192.168.1.20]',
        'nas',
        'nas.local',
        'NAS.LAN',
        'nas.home.arpa',
        'gpu.corp.internal',
        '0.0.0.0',
        '[::]',
        '100.64.0.1',
        '[::ffff:127.0.0.1]',
        'gpu-2',
        'nas.fritz.box',
        'nas.home',
      ]) {
        final c = local('http://$host:8000');
        expect(c.onInternet, isFalse, reason: host);
        expect(c.maxLabel, DataLabel.secret, reason: host);
      }
      final (cloud, _) = Connection.fromJson(json());
      expect(cloud!.onInternet, isTrue);
    });

    test('an address that isn\'t surely local counts as on the internet', () {
      for (final host in [
        '134744072', // 8.8.8.8 as one number
        '0x08080808',
        '0x7f000001',
        '0.0.0.8',
        '192.0.2.1',
        '198.51.100.7',
        '224.0.0.1',
        '[64:ff9b::808:808]', // the same through NAT64
        '[2002:808:808::1]', // and 6to4
        '[::8.8.8.8]',
        '[::ffff:8.8.8.8]',
        '[2001:db8::1]',
        '100.128.0.1',
        '',
      ]) {
        expect(isPublicHost(host), isTrue, reason: host);
      }
      expect(isPublicHost('home'), isFalse);
      for (final host in ['fe80::1%eth0', '[fe80::1%25eth0]', '::1%1']) {
        expect(isPublicHost(host), isFalse, reason: host);
      }
      expect(isPublicHost('64:ff9b::808:808%eth0'), isTrue);
    });

    test('a local engine at a public address gets no secret text, also when '
        'it was saved so', () {
      final c = local('https://api.example.com');
      expect(c.maxLabel, DataLabel.public);
      final moved = local('http://127.0.0.1:1')
          .copyWith(baseUrl: 'https://api.example.com');
      expect(moved.maxLabel, DataLabel.public);
      final (saved, problems) = Connection.fromJson({
        ...c.toJson(),
        'max_label': 'secret',
      });
      expect(problems, isEmpty);
      expect(saved!.maxLabel, DataLabel.public);
      // The owner can still raise it, or add it as a service.
      expect(
        c.copyWith(maxLabel: DataLabel.private).maxLabel,
        DataLabel.private,
      );
      expect(
        c.copyWith(hosted: true, maxLabel: DataLabel.secret).maxLabel,
        DataLabel.secret,
      );
    });
  });

  group('ConnectionLibrary', () {
    test('what could not be read back is refused, and the old one stays', () {
      final lib = ConnectionLibrary()
        ..add(local('http://127.0.0.1:1'), localAnyHost: false);
      final now = lib.all.single;
      final held = lib
          .change(now.copyWith(model: fakeKey), localAnyHost: false)
          .single;
      expect(held.code, 'key_in_file');
      expect(held.message, startsWith('Not saved: "model"'));
      expect(held.message, isNot(contains(fakeKey)));
      final long = lib.change(
        now.copyWith(modelSettings: {'thinking': 'x' * 65}),
        localAnyHost: false,
      );
      expect(long.single.code, 'bad_connection');
      expect(lib.all.single, now);
      expect(
        lib
            .add(now.copyWith(id: 'b', name: fakeKey), localAnyHost: false)
            .single
            .code,
        'key_in_file',
      );
    });

    test('add, change, remove, with listeners told', () {
      final lib = ConnectionLibrary();
      var told = 0;
      lib.addListener(() => told++);
      expect(
        lib.add(local('http://127.0.0.1:1'), localAnyHost: false),
        isEmpty,
      );
      expect(
        lib.add(local('http://127.0.0.1:2'), localAnyHost: false).single.code,
        'id_taken',
      );
      expect(
        lib.change(local('http://127.0.0.1:3'), localAnyHost: false),
        isEmpty,
      );
      expect(lib.byId('local')!.baseUrl, 'http://127.0.0.1:3');
      expect(
        lib
            .change(local('http://192.168.0.9:3'), localAnyHost: false)
            .single
            .code,
        'not_local',
      );
      expect(lib.byId('local')!.baseUrl, 'http://127.0.0.1:3');
      expect(
        lib
            .change(
              local('http://127.0.0.1:3', id: 'other'),
              localAnyHost: false,
            )
            .single
            .code,
        'no_connection',
      );
      expect(lib.remove('local'), isTrue);
      expect(lib.remove('local'), isFalse);
      expect(lib.isEmpty, isTrue);
      expect(told, 3);
    });

    test('freeId makes unused ids', () {
      final lib = ConnectionLibrary();
      expect(lib.freeId('My Engine'), 'my-engine');
      lib.add(
        local('http://127.0.0.1:1', id: 'my-engine'),
        localAnyHost: false,
      );
      expect(lib.freeId('My Engine'), 'my-engine-2');
      expect(lib.freeId('42'), 'connection');
    });

    test('saves and loads; bad entries are left out with problems', () {
      final lib = ConnectionLibrary()
        ..add(local('http://127.0.0.1:1'), localAnyHost: false)
        ..add(local('http://127.0.0.1:2', id: 'two'), localAnyHost: false);
      final text = jsonEncode(lib.toJson());
      final back = ConnectionLibrary();
      expect(back.loadJson(jsonDecode(text)), isEmpty);
      expect(back.all.map((c) => c.id), ['local', 'two']);
      expect(back.all, lib.all);

      final data = jsonDecode(text) as Map<String, Object?>;
      (data['connections'] as List).addAll([
        json(extra: {'api_key': fakeKey}),
        json(extra: {'id': 'local'}),
        'nonsense',
      ]);
      final problems = back.loadJson(data);
      expect(problems.map((p) => p.code), [
        'key_in_file',
        'id_taken',
        'bad_connection',
      ]);
      expect(back.all.length, 2);
      expect(jsonEncode(back.toJson()), isNot(contains(fakeKey)));
      expect(problems.map((p) => p.message).join(), isNot(contains(fakeKey)));
    });

    test('a file that is not a library changes nothing', () {
      final lib = ConnectionLibrary()
        ..add(local('http://127.0.0.1:1'), localAnyHost: false);
      expect(lib.loadJson({'format': 'other'}).single.code, 'bad_format');
      expect(
        lib
            .loadJson({
              'format': ConnectionLibrary.formatName,
              'version': 2,
              'connections': [],
            })
            .single
            .code,
        'newer_format',
      );
      expect(lib.all.length, 1);
    });

    test('a connection that only breaks the host rule still loads', () {
      final lib = ConnectionLibrary();
      final problems = lib.loadJson({
        'format': ConnectionLibrary.formatName,
        'version': 1,
        'connections': [local('http://192.168.0.9:11434').toJson()],
      });
      expect(problems, isEmpty);
      expect(lib.all.length, 1);
    });
  });

  group('listModels against fake servers', () {
    late List<String> messages;
    setUp(() => messages = []);
    tearDown(() {
      // No message from any test may hold the key.
      expect(messages.join('\n'), isNot(contains(fakeKey)));
    });

    Future<ModelListResult> run(
      Connection c, {
      ConnectionLimits limits = const ConnectionLimits(seconds: 5),
      ReadEnvironment? env,
    }) async {
      final r = await listModels(c, limits: limits, readEnvironment: env);
      if (r.message != null) messages.add(r.message!);
      return r;
    }

    test('the OpenAI answer shape (local engine with /v1/models)', () async {
      final server = await FakeServer.start(
        (r) => answer(r, 200, {
          'object': 'list',
          'data': [
            {'id': 'model-one', 'object': 'model'},
            {'id': 'model-two', 'object': 'model'},
            {'id': 'model-one'},
          ],
        }),
      );
      addTearDown(server.stop);
      final r = await run(local(server.url));
      expect(r.ok, isTrue, reason: '$r');
      expect(r.models, ['model-one', 'model-two']);
      expect(server.seen, [('/v1/models', null)]);
    });

    test('the tags answer shape (/api/tags)', () async {
      final server = await FakeServer.start(
        (r) => answer(r, 200, {
          'models': [
            {'name': 'qwen-small:latest', 'model': 'qwen-small:latest'},
            {'name': 'other:7b', 'size': 1},
          ],
        }),
      );
      addTearDown(server.stop);
      final r = await run(local(server.url, models: tagsList));
      expect(r.models, ['qwen-small:latest', 'other:7b']);
      expect(server.seen.single.$1, '/api/tags');
    });

    test(
      'the hosted answer shape with a key read by name at call time',
      () async {
        final server = await FakeServer.start((r) {
          final auth = r.headers.value(HttpHeaders.authorizationHeader);
          return auth == 'Bearer $fakeKey'
              ? answer(r, 200, {
                  'object': 'list',
                  'data': [
                    {'id': 'chat-flash', 'object': 'model', 'owned_by': 'x'},
                  ],
                })
              : answer(r, 401, {'error': 'bad key $auth'});
        });
        addTearDown(server.stop);
        final c = local(
          server.url,
          models: hostedList,
          credentialRef: 'TEST_API_KEY',
        );
        final env = <String, String>{};
        var reads = 0;
        String? read(String name) {
          reads++;
          return env[name];
        }

        expect(c.toJson().toString(), isNot(contains(fakeKey)));
        final missing = await run(c, env: read);
        expect(missing.code, 'key_missing');
        expect(missing.message, contains('TEST_API_KEY'));
        expect(server.seen, isEmpty, reason: 'nothing is sent without a key');

        env['TEST_API_KEY'] = 'wrong';
        final refused = await run(c, env: read);
        expect(refused.code, 'key_refused');
        expect(refused.message, contains('TEST_API_KEY'));
        expect(refused.message, isNot(contains('wrong')));

        env['TEST_API_KEY'] = fakeKey;
        final ok = await run(c, env: read);
        expect(ok.models, ['chat-flash']);
        expect(reads, 3, reason: 'the key is read at each call, not kept');
        expect(server.seen.last, ('/models', 'Bearer $fakeKey'));
      },
    );

    test('a key is never sent in the open to another computer', () async {
      final c = Connection(
        id: 'lan',
        name: 'LAN',
        engine: 'test',
        hosted: false,
        baseUrl: 'http://192.168.0.9:30000',
        models: openAiList,
        credentialRef: 'TEST_API_KEY',
      );
      final r = await run(
        c,
        limits: const ConnectionLimits(localAnyHost: true),
        env: (_) => fakeKey,
      );
      expect(r.code, 'key_not_safe');
      final off = await run(c, env: (_) => fakeKey);
      expect(off.code, 'not_local');
    });

    test('a redirect is not followed', () async {
      final server = await FakeServer.start((r) {
        r.response
          ..statusCode = 302
          ..headers.set(HttpHeaders.locationHeader, '/elsewhere');
        return r.response.close();
      });
      addTearDown(server.stop);
      final r = await run(
        local(server.url, credentialRef: 'K'),
        env: (_) => fakeKey,
      );
      expect(r.code, 'redirect');
      expect(server.seen.map((s) => s.$1), ['/v1/models']);
    });

    test('plain messages for each failure', () async {
      final notFound = await FakeServer.start((r) => answer(r, 404));
      addTearDown(notFound.stop);
      expect((await run(local(notFound.url))).code, 'no_model_list');

      final broken = await FakeServer.start((r) => answer(r, 500, 'oops'));
      addTearDown(broken.stop);
      final b = await run(local(broken.url));
      expect(b.code, 'server_error');
      expect(b.message, contains('500'));

      final html = await FakeServer.start(
        (r) => answer(r, 200, '<html>hello</html>'),
      );
      addTearDown(html.stop);
      expect((await run(local(html.url))).code, 'not_a_model_list');

      final wrongShape = await FakeServer.start(
        (r) => answer(r, 200, {
          'data': [
            {'name': 'x'},
          ],
        }),
      );
      addTearDown(wrongShape.stop);
      expect((await run(local(wrongShape.url))).code, 'not_a_model_list');

      final empty = await FakeServer.start((r) => answer(r, 200, {'data': []}));
      addTearDown(empty.stop);
      final e = await run(local(empty.url));
      expect(e.ok, isTrue);
      expect(e.models, isEmpty);
    });

    test('nothing running', () async {
      final server = await FakeServer.start((r) => answer(r, 200));
      final url = server.url;
      await server.stop();
      final r = await run(local(url));
      expect(r.code, 'not_running');
      expect(r.message, contains(url));
    });

    test('a server that never answers times out by the setting', () async {
      final server = await FakeServer.start((r) async {
        await Future<void>.delayed(const Duration(seconds: 3));
        await answer(r, 200, {'data': []});
      });
      addTearDown(server.stop);
      final watch = Stopwatch()..start();
      final r = await run(
        local(server.url),
        limits: const ConnectionLimits(seconds: 1),
      );
      expect(r.code, 'timed_out');
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 2500)));
    });

    test('an answer over the size limit is refused', () async {
      final big = {
        'data': [
          for (var i = 0; i < 2000; i++) {'id': 'model-number-$i'},
        ],
      };
      expect(jsonEncode(big).length, greaterThan(16 * 1024));
      final server = await FakeServer.start((r) => answer(r, 200, big));
      addTearDown(server.stop);
      final small = await run(
        local(server.url),
        limits: const ConnectionLimits(answerKb: 16),
      );
      expect(small.code, 'too_big');
      final enough = await run(
        local(server.url),
        limits: const ConnectionLimits(answerKb: 1024),
      );
      expect(enough.models.length, 2000);
    });

    test('a connection with problems is not called', () async {
      final r = await run(local('http://127.0.0.1:1/v1'));
      expect(r.code, 'bad_url');
    });
  });

  test('the limits come from settings', () {
    final s = SettingsStore(coreSettings);
    final l = ConnectionLimits.of(s);
    expect([l.seconds, l.answerKb, l.localAnyHost], [10, 1024, false]);
    expect(s.def('connections.local_any_host')!.group, SettingGroup.safety);
    s.change('connections.test_seconds', 30, author: Author.owner);
    expect(ConnectionLimits.of(s).seconds, 30);
  });

  group('Connection node', () {
    test('has a connection output and a connection setting', () {
      final t = connectionNodeType();
      expect(t.outputs.single.type, 'connection');
      expect(t.setting('connection')!.kind, SettingKind.connection);
    });

    test('a graph keeps only the id, and a missing id is a problem', () {
      final types = NodeTypeRegistry()..register(connectionNodeType());
      final editor = GraphEditor(Graph(), types);
      editor.apply([
        const AddNode(connectionNodeTypeId, CanvasPoint(0, 0)),
        const AddNode(connectionNodeTypeId, CanvasPoint(0, 200)),
        const AddNode(connectionNodeTypeId, CanvasPoint(0, 400)),
        const SetSetting('n1', 'connection', 'ollama'),
        const SetSetting('n2', 'connection', 'gone'),
      ]);
      final text = graphToText(editor.graph);
      expect(text, contains('"connection": "ollama"'));
      final load = graphFromText(text, types);
      expect(load.problems, isEmpty);
      final problems = missingConnections(
        load.graph,
        types,
        (id) => id == 'ollama',
      );
      expect(problems.single.code, 'missing_connection');
      expect(problems.single.ids, ['n2', 'connection', 'gone']);
    });
  });
}
