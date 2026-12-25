import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// A made-up key, built at run time so the secret scan never sees one.
final fakeKey = ['sk', 'fakeCHAT0123456789abcdef'].join('-');

final _at = DateTime(2026, 12, 24, 9, 30);

SavedMessage _me(String text) => SavedMessage.user(text, at: _at);
SavedMessage _it(String text, {String? problem}) => SavedMessage.reply(
  text,
  at: _at,
  problemCode: problem,
  problem: problem == null ? null : 'It went wrong.',
);

SavedChat _chat(List<SavedMessage> messages, {String instructions = ''}) =>
    SavedChat(
      id: 'c1',
      created: _at,
      messages: messages,
      instructions: instructions,
    );

final _full = SavedChat(
  id: 'c1',
  created: _at,
  updated: _at.add(const Duration(minutes: 5)),
  name: 'Read-only login 只读',
  named: true,
  connection: 'local',
  model: 'small-model',
  instructions: 'Answer in short points.',
  modelSettings: const {
    'temperature': 0.7,
    'longest_reply': 512,
    'thinking': 'off',
    'stop_words': ['END', ' stop '],
  },
  switches: const {'memory': false, 'plan_first': true},
  messages: [
    SavedMessage.user('How?\n\n  Line two', at: _at),
    SavedMessage.reply(
      'Like this: 你好 🙂',
      at: _at.add(const Duration(seconds: 3)),
      thinking: 'Hmm.',
      connection: 'Engine on this PC',
      model: 'small-model',
      finishReason: 'stop',
      counts: const ReplyCounts(
        input: 61,
        cached: 32,
        output: 188,
        thinking: 40,
        firstWord: Duration(milliseconds: 420),
        took: Duration(milliseconds: 9100),
        speed: 21.66,
      ),
      leftOut: 2,
    ),
    SavedMessage.user('And then?', at: _at),
    SavedMessage.reply(
      'Then',
      at: _at,
      problemCode: 'cut_off',
      problem: 'The reply stopped before it was finished.',
    ),
  ],
);

Matcher _refuses(String code) =>
    throwsA(isA<ChatFormatException>().having((e) => e.code, 'code', code));

Map<String, Object?> _json(SavedChat c) =>
    jsonDecode(c.toText()) as Map<String, Object?>;

void main() {
  group('the file', () {
    test('every field comes back as it was', () {
      final back = SavedChat.fromText('c1', _full.toText());
      expect(back.toJson(), _full.toJson());
      expect(back.id, 'c1');
      expect(back.created, _full.created);
      expect(back.updated, _full.updated);
      expect(back.name, _full.name);
      expect(back.named, isTrue);
      expect(back.connection, 'local');
      expect(back.model, 'small-model');
      expect(back.instructions, _full.instructions);
      expect(back.modelSettings, _full.modelSettings);
      expect(back.switches, _full.switches);
      final r = back.messages[1];
      expect(r.text, 'Like this: 你好 🙂');
      expect(r.thinking, 'Hmm.');
      expect(r.connection, 'Engine on this PC');
      expect(r.model, 'small-model');
      expect(r.finishReason, 'stop');
      expect((r.counts.input, r.counts.output, r.leftOut), (61, 188, 2));
      expect((r.counts.cached, r.counts.thinking), (32, 40));
      expect(r.counts.firstWord, const Duration(milliseconds: 420));
      expect(r.counts.took, const Duration(milliseconds: 9100));
      expect(r.counts.speed, 21.66);
      expect(r.failed, isFalse);
      final cut = back.messages[3];
      expect(cut.problemCode, 'cut_off');
      expect(cut.problem, contains('before it was finished'));
      expect(cut.counts.input, isNull);
    });

    test('an empty chat comes back empty', () {
      final c = SavedChat(id: 'c1', created: _at);
      final back = SavedChat.fromText('c1', c.toText());
      expect(back.toJson(), c.toJson());
      expect(back.name, newChatName);
      expect(back.isEmpty, isTrue);
    });

    test('a damaged file is refused with a plain sentence', () {
      final text = _full.toText();
      for (final bad in [
        '',
        text.substring(0, text.length ~/ 2),
        '[]',
        '{"format":"yueming_dihuang.graph","version":1}',
        jsonEncode({..._json(_full), 'version': 'one'}),
        jsonEncode({..._json(_full), 'messages': null}),
        jsonEncode({..._json(_full), 'created': 'yesterday'}),
        jsonEncode({..._json(_full), 'name': 5}),
        jsonEncode({
          ..._json(_full),
          'switches': {'memory': 'yes'},
        }),
        jsonEncode({
          ..._json(_full),
          'messages': [
            {'role': 'robot', 'text': 'x', 'at': _at.toIso8601String()},
          ],
        }),
        jsonEncode({
          ..._json(_full),
          'messages': [
            {'role': 'user', 'at': _at.toIso8601String()},
          ],
        }),
        jsonEncode({
          ..._json(_full),
          'messages': ['hello'],
        }),
      ]) {
        expect(
          () => SavedChat.fromText('c1', bad),
          _refuses('bad_format'),
          reason: bad.length > 80 ? bad.substring(0, 80) : bad,
        );
      }
    });

    test('a file from a newer version is refused, not half read', () {
      expect(
        () => SavedChat.fromText(
          'c1',
          jsonEncode({..._json(_full), 'version': chatFormatVersion + 1}),
        ),
        _refuses('newer'),
      );
    });

    test('a file that holds a key is refused, wherever the key is', () {
      final json = _json(_full);
      for (final bad in [
        {...json, 'api_key': 'x'},
        {...json, 'name': 'my $fakeKey'},
        {...json, 'instructions': 'Use $fakeKey'},
        {
          ...json,
          'model_settings': {'password': 'x'},
        },
        {
          ...json,
          'messages': [
            {'role': 'user', 'text': fakeKey, 'at': _at.toIso8601String()},
          ],
        },
      ]) {
        final text = jsonEncode(bad);
        expect(
          () => SavedChat.fromText('c1', text),
          throwsA(
            isA<ChatFormatException>()
                .having((e) => e.code, 'code', 'key_in_file')
                .having((e) => '$e', 'says', isNot(contains(fakeKey))),
          ),
        );
      }
      // The token counts are not keys.
      expect(SavedChat.fromText('c1', jsonEncode(json)), isNotNull);
    });
  });

  test('text shaped like a key is found and taken out; other text is not', () {
    for (final key in [
      fakeKey,
      ['ghp', 'a1' * 15].join('_'),
      'AKIA${'A1' * 8}',
      'Bearer ${'ab1' * 10}',
      ['-----BEGIN RSA PRIVATE', 'KEY-----'].join(' '),
      ['tvly', 'dev', 'a1B2' * 5].join('-'),
    ]) {
      expect(holdsKey('Here: $key.'), isTrue, reason: key);
      expect(withoutKeys('Here: $key'), 'Here: •••', reason: key);
    }
    // Right after a letter that JSON writes as its number.
    expect(holdsKey('a\\u003d$fakeKey'), isTrue);
    expect(withoutKeys('a\\u003d$fakeKey'), 'a\\u003d•••');
    for (final fine in [
      'The bearer of this letter may pass.',
      'Bearer authentication is described in the standard document.',
      'class="sk-chasing-dot-before"',
      'a task-list-with-many-words-in-2026',
      'task-management-app-v2',
      'flask-sqlalchemy-extension',
      r'C:\dev\task-management-app-v2',
      'https://example.com/disk-usage-report-2026-12',
      'How many tokens is a key?',
    ]) {
      expect(holdsKey(fine), isFalse, reason: fine);
      expect(withoutKeys(fine), fine);
    }
  });

  test('a chat is named after the first line of its first message', () {
    expect(nameFromMessage('  \n Fix  the\ttest \nplease'), 'Fix the test');
    expect(nameFromMessage('   '), newChatName);
    final long = nameFromMessage(
      'What GRANT gives a user read-only access to one database?',
    );
    expect(long, 'What GRANT gives a user read-only access…');
    expect(nameFromMessage('字' * 60), '${'字' * 40}…');
    expect(nameFromMessage('🙂' * 60), '${'🙂' * 40}…');
    expect(nameFromMessage('Use $fakeKey'), isNot(contains(fakeKey)));
  });

  test('a chat uses its own model and settings on top of the connection', () {
    final c = Connection(
      id: 'local',
      name: 'Engine',
      engine: 'test',
      hosted: false,
      baseUrl: 'http://127.0.0.1:1',
      models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
      model: 'big',
      modelSettings: const {'temperature': 1.0, 'longest_reply': 100},
    );
    final plain = _chat([]).use(c);
    expect(plain.toJson(), c.toJson());
    final own = _full.use(c);
    expect(own.model, 'small-model');
    expect(own.modelSettings['temperature'], 0.7);
    expect(longestReplyOf(own, 4096), 512);
    expect(c.model, 'big', reason: 'the connection itself stays as it is');
  });

  group('what is sent', () {
    List<String> said(ChatToSend s) => [
      for (final m in s.messages) '${m.role}: ${m.content}',
    ];

    test('the instructions and the whole chat, so a follow-up works', () {
      final s = chatToSend(
        _chat([
          _me('Name one planet.'),
          _it('Mars.'),
          _me('How big is it?'),
        ], instructions: ' Be brief. '),
        limit: 1000,
      );
      expect(said(s), [
        'system: Be brief.',
        'user: Name one planet.',
        'assistant: Mars.',
        'user: How big is it?',
      ]);
      expect(s.leftOut, 0);
      expect(s.tooLong, isFalse);
    });

    test('a failed reply sends what arrived; an empty one sends nothing', () {
      expect(
        said(
          chatToSend(
            _chat([
              _me('One'),
              _it('Half of', problem: 'cut_off'),
              _me('Two'),
              _it('', problem: 'not_running'),
              _me('Three'),
            ]),
            limit: 1000,
          ),
        ),
        ['user: One', 'assistant: Half of', 'user: Two\n\nThree'],
      );
    });

    test('a long chat loses its oldest questions with their answers', () {
      final messages = [
        for (var i = 0; i < 10; i++) ...[_me('q$i ${'x' * 300}'), _it('a$i')],
        _me('last'),
      ];
      // Each question with its answer counts as about 110 tokens.
      final s = chatToSend(
        _chat(messages, instructions: 'Keep me'),
        limit: 400,
      );
      expect(s.messages.first.content, 'Keep me');
      expect(s.messages[1].role, 'user');
      expect(s.messages[1].content, startsWith('q7'));
      expect(s.messages.last.content, 'last');
      expect(s.leftOut, 14);
      expect(s.messages, hasLength(1 + messages.length - s.leftOut));
    });

    test('the newest message stays, however long it is', () {
      final s = chatToSend(
        _chat([_me('old'), _it('older'), _me('y' * 9000)]),
        limit: 100,
      );
      expect(s.messages, hasLength(1));
      expect(s.leftOut, 2);
      expect(s.tooLong, isFalse, reason: 'the model may hold it');
    });

    test('a known context size leaves room for the reply', () {
      final messages = [
        for (var i = 0; i < 20; i++) ...[_me('q ${'x' * 300}'), _it('a')],
        _me('last'),
      ];
      int sent({int? context, int reply = 0}) => chatToSend(
        _chat(messages),
        limit: 100000,
        context: context,
        longestReply: reply,
      ).messages.length;
      expect(sent(), 41);
      expect(sent(context: 1000), lessThan(41));
      expect(sent(context: 1000, reply: 400), lessThan(sent(context: 1000)));
      // A longest reply as big as the whole context still leaves half.
      expect(sent(context: 1000, reply: 5000), greaterThan(5));
    });

    test('a message that surely does not fit is said to be too long', () {
      ChatToSend send(String text) => chatToSend(
        _chat([_me(text)]),
        limit: 100000,
        context: 4096,
        longestReply: 1000,
      );
      expect(send('word ' * 4000).tooLong, isTrue);
      expect(send('word ' * 1500).tooLong, isFalse);
      expect(send('字' * 9000).tooLong, isTrue);
    });
  });

  test('the context size comes from the connection, else from the server', () {
    final c = Connection(
      id: 'a',
      name: 'A',
      engine: 'test',
      hosted: false,
      baseUrl: 'http://127.0.0.1:1',
      models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
    );
    expect(contextSizeOf(c), isNull);
    expect(contextSizeOf(c, says: 9000), 9000);
    expect(
      contextSizeOf(c.copyWith(modelSettings: {contextSizeId: 512}), says: 9),
      512,
    );
  });
  test('nothing shaped like a key is left once keys are taken out', () {
    final aws = 'AKIA${'A1' * 8}';
    final hub = ['ghp', 'a1' * 15].join('_');
    final slack = ['xoxb', '1a' * 6].join('-');
    final begin = ['-----BEGIN RSA PRIVATE', 'KEY-----'].join(' ');
    final end = ['-----END RSA PRIVATE', 'KEY-----'].join(' ');
    expect(withoutKeys('$aws$hub'), isNot(contains('a1a1')));
    // Pieces in every order, with and without something between them.
    final pieces = [
      aws,
      hub,
      slack,
      begin,
      end,
      fakeKey,
      'Bearer ',
      '%3D',
      'a',
      ' ',
    ];
    for (final a in pieces) {
      for (final b in pieces) {
        for (final c in pieces) {
          final out = withoutKeys('x $a$b$c');
          expect(holdsKey(out), isFalse, reason: '$a|$b|$c');
          expect(withoutKeys(out), out);
        }
      }
    }
    final chat = SavedChat(
      id: 'c',
      created: DateTime(2026),
      messages: [
        SavedMessage.reply(withoutKeys('$aws$hub'), at: DateTime(2026)),
      ],
    );
    expect(SavedChat.fromText('c', chat.toText()).messages, hasLength(1));
  });

  test('a private key is taken out with its lines', () {
    final begin = ['-----BEGIN RSA PRIVATE', 'KEY-----'].join(' ');
    final end = ['-----END RSA PRIVATE', 'KEY-----'].join(' ');
    expect(
      withoutKeys('Here:\n$begin\nMIIabc\ndef=\n$end\nBye'),
      'Here:\n•••\nBye',
    );
    expect(withoutKeys('Here:\n$begin\nMIIabc\ndef='), 'Here:\n•••');
    expect(
      withoutKeys('$begin\nMII1\n$end and $begin\nMII2\n$end.'),
      '••• and •••.',
    );
  });

  test('taking keys out of a long text takes no long time', () {
    final begin = ['-----BEGIN RSA PRIVATE', 'KEY-----'].join(' ');
    final aws = 'AKIA${'A1' * 8}';
    for (final piece in ['$begin\n', aws, 'sk-', 'Bearer ', '-----BEGIN A ']) {
      final text = piece * (400000 ~/ piece.length);
      final watch = Stopwatch()..start();
      expect(holdsKey(withoutKeys(text)), isFalse);
      expect(
        watch.elapsed,
        lessThan(const Duration(seconds: 5)),
        reason: piece,
      );
    }
  });
}
