import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

// Put together here, so no key shape stands in the file.
final fakeKey = 'sk-${'a1b2c3d4' * 3}';
final digest = 'ab' * 32;

ToolServer server({
  String address = 'https://example.com/mcp',
  List<KnownTool> tools = const [],
}) => ToolServer(
  id: 'docs',
  name: 'Docs',
  kind: ToolServer.otherKind,
  address: address,
  key: KeyNeed.optional,
  tools: tools,
);

void main() {
  test('everything set is saved and read again', () {
    final s = ToolServer(
      id: 'docs',
      name: 'Docs',
      kind: 'context7',
      address: 'https://example.com/mcp',
      key: KeyNeed.required,
      credentialRef: 'DOCS_KEY',
      keyStored: true,
      enabled: false,
      readOnly: false,
      label: DataLabel.secret,
      perMinute: 7,
      tools: [
        KnownTool(
          name: 'find',
          title: 'Find',
          about: 'Finds.',
          readOnly: true,
          digest: digest,
        ),
        KnownTool(name: 'write', readOnly: false, digest: digest),
      ],
    );
    final (back, problems) = ToolServer.fromJson(
      jsonDecode(jsonEncode(s.toJson())),
    );
    expect(problems, isEmpty);
    expect(back, s);
    expect(back!.tools.first.about, 'Finds.');
    expect(back.tools.last.readOnly, isFalse);
  });

  test('a new one only reads, counts as private and has a limit', () {
    final (s, _) = ToolServer.fromJson({
      'id': 'a',
      'name': 'A',
      'kind': 'other',
      'address': 'https://example.com/mcp',
    });
    expect(s!.readOnly, isTrue);
    expect(s.label, DataLabel.private);
    expect(s.perMinute, 30);
    expect(s.key, KeyNeed.none);
  });

  test('only tools marked as reading are allowed while it is read only', () {
    final s = server(
      tools: [
        KnownTool(name: 'a', readOnly: true, digest: digest),
        KnownTool(name: 'b', readOnly: false, digest: digest),
      ],
    );
    expect(s.allowed.map((t) => t.name), ['a']);
    expect(s.copyWith(readOnly: false).allowed, hasLength(2));
    // Anything but a plain true is no mark.
    for (final mark in [null, 'true', 1]) {
      final t = KnownTool.fromJson({
        'name': 'x',
        'digest': digest,
        'read_only': mark,
      });
      expect(t!.readOnly, isFalse);
    }
  });

  test('addresses', () {
    for (final ok in [
      'https://example.com/mcp',
      'https://example.com:8443/a/b',
      'http://127.0.0.1:8080/mcp',
      'http://localhost:3000',
      'http://[::1]:9/mcp',
    ]) {
      expect(ToolServer.addressProblem(ok), isNull, reason: ok);
    }
    for (final (bad, why) in [
      ('', 'must look like'),
      ('example.com/mcp', 'must look like'),
      ('file:///etc/passwd', 'must look like'),
      ('http://example.com/mcp', 'https://'),
      ('http://192.168.1.4/mcp', 'https://'),
      ('http://127.0.0.1.example.com/mcp', 'https://'),
      ('https://me:pass@example.com/mcp', 'user name'),
      ('https://example.com/mcp?apiKey=abc', '? or #'),
      ('https://example.com/mcp#x', '? or #'),
      ('https://example.com/s/0a1b2c3d4e5f60718293a4b5c6d7e8f9/mcp', 'a key'),
    ]) {
      expect(ToolServer.addressProblem(bad), contains(why), reason: bad);
    }
    expect(server().hosted, isTrue);
    expect(server(address: 'http://127.0.0.1:1/mcp').hosted, isFalse);
  });

  test('a key in the file is never loaded, and never repeated', () {
    for (final extra in <Map<String, Object?>>[
      {'token': 'x'},
      {'name': fakeKey},
      {
        'tools': [
          {'name': 'a', 'digest': digest, 'about': fakeKey},
        ],
      },
    ]) {
      final (s, problems) = ToolServer.fromJson({
        ...server().toJson(),
        ...extra,
      });
      expect(s, isNull);
      expect(problems.single.code, 'key_in_file');
      expect(problems.single.message, isNot(contains(fakeKey)));
    }
  });

  test('ordinary words in tools are kept, and a key is refused before it is '
      'saved', () {
    const about = 'Opens task-management-app-v2 or flask-sqlalchemy-extension.';
    expect(KnownTool.line(about), about);
    expect(KnownTool.line('Bearer abc'), '', reason: 'as the file check says');
    KnownTool named(String name) =>
        KnownTool(name: name, about: about, readOnly: true, digest: digest);
    final l = ServerLibrary();
    expect(l.add(server(tools: [named('task-management-app-v2')])), isEmpty);
    final again = ServerLibrary();
    expect(again.loadJson(jsonDecode(jsonEncode(l.toJson()))), isEmpty);
    expect(again.all.single, l.all.single);

    final before = l.all.single;
    final no = l.change(before.copyWith(tools: [named(fakeKey)])).single;
    expect(no.code, 'key_in_file');
    expect(no.message, allOf(contains('"tools"'), isNot(contains(fakeKey))));
    expect(l.all.single, before);
  });

  test('wrong parts are refused, a damaged tool only left out', () {
    for (final wrong in <Map<String, Object?>>[
      {'id': 'Not An Id'},
      {'name': ''},
      {'kind': 'a b'},
      {'address': 'http://example.com'},
      {'credential': 'maybe'},
      {'credential_ref': 'has space'},
      {'label': 'open'},
      {'per_minute': 0},
      {'per_minute': 1001},
      {'per_minute': '30'},
      {'enabled': 'yes'},
      {'read_only': 'no'},
      {'tools': 'none'},
      {'surprise': 1},
    ]) {
      final (s, problems) = ToolServer.fromJson({
        ...server().toJson(),
        ...wrong,
      });
      expect(s, isNull, reason: '$wrong');
      expect(problems, isNotEmpty);
    }
    final (s, _) = ToolServer.fromJson({
      ...server().toJson(),
      'tools': [
        {'name': 'good', 'digest': digest},
        {'name': 'no digest'},
        {'name': 'a b', 'digest': digest},
        7,
      ],
    });
    expect(s!.tools.map((t) => t.name), ['good']);
  });

  test('the app\'s own tools count as on the internet, and take no key', () {
    const web = ToolServer(
      id: 'web',
      name: 'Web',
      kind: 'web',
      address: '',
      builtIn: 'web',
    );
    for (final s in [web, web.copyWith(address: 'http://localhost:8888')]) {
      expect(s.check(), isEmpty);
      expect(s.hosted, isTrue);
      expect(s.place, 'the internet');
      final (back, problems) = ToolServer.fromJson(s.toJson());
      expect(problems, isEmpty);
      expect(back!.toJson(), s.toJson());
      expect(back.isBuiltIn, isTrue);
    }
    for (final change in [
      {'built_in': 'web', 'program': 'files'},
      {'built_in': 'Not a name!'},
      {'built_in': 3},
      {'built_in': 'web', 'credential_ref': 'env:A'},
      {'built_in': 'web', 'address': 'http://192.168.1.2:8888'},
      {
        'built_in': 'web',
        'folders': ['/home/me'],
      },
    ]) {
      final (s, problems) = ToolServer.fromJson({...web.toJson(), ...change});
      expect(s, isNull, reason: '$change');
      expect(problems, isNotEmpty);
    }
  });

  test('words from a server become one short plain line', () {
    expect(KnownTool.line('  One\n two\t\u2028three\u0000 '), 'One two three');
    // Marks that turn text around could make a name read as another.
    expect(KnownTool.line('safe\u202Eelif'), 'safeelif');
    expect(KnownTool.line('a\u00adb\u2060c\u206ad'), 'abcd');
    expect(KnownTool.line('\u2764\ufe0f'), '\u2764\ufe0f');
    expect(KnownTool.line('Use $fakeKey here'), '');
    expect(KnownTool.line('😀' * 300).runes, hasLength(200));
    expect(KnownTool.line(null), '');
  });

  test(
    'the library keeps servers apart and leaves out what it can\'t read',
    () {
      final l = ServerLibrary();
      expect(l.add(server()), isEmpty);
      expect(l.add(server()).single.code, 'id_taken');
      expect(l.freeId('docs'), 'docs-2');
      expect(l.freeId('!!'), 'server');
      expect(l.change(server(address: 'nonsense')), isNotEmpty);
      expect(l.byId('docs')!.address, 'https://example.com/mcp');

      final json = jsonDecode(jsonEncode(l.toJson())) as Map<String, Object?>;
      (json['servers']! as List).add({'id': 'broken'});
      final again = ServerLibrary();
      expect(again.loadJson(json), hasLength(1));
      expect(again.all.single, server());
      expect(
        again.loadJson({...json, 'version': 2}).single.code,
        'newer_format',
      );
      expect(again.all, hasLength(1));
      // A connections file is another thing.
      expect(
        again.loadJson(ConnectionLibrary().toJson()).single.code,
        'bad_format',
      );
    },
  );
}
