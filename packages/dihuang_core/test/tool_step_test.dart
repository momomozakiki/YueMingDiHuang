import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// A server on this PC with one tool that reads and one that writes.
class _Session implements ToolSession {
  _Session(this.answer);
  Future<ToolAnswer> Function(String name, StopSignal? stop) answer;
  final calls = <String>[];

  @override
  final offered = [
    for (final (name, reads) in [('look', true), ('save', false)])
      OfferedTool(
        KnownTool(name: name, readOnly: reads, digest: 'a'.padRight(64, '0')),
        '',
        const {'type': 'object'},
      ),
  ];

  @override
  Future<ToolAnswer> call(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) {
    calls.add(name);
    return answer(name, stop);
  }

  @override
  Future<void> close() async {}
}

ToolServer _server({
  bool online = false,
  DataLabel label = DataLabel.private,
  int perMinute = 30,
}) => ToolServer(
  id: 's',
  name: 'Store',
  kind: 'other',
  address: online ? 'https://example.com/mcp' : 'http://127.0.0.1:9/mcp',
  readOnly: false,
  label: label,
  perMinute: perMinute,
);

Future<(ToolBelt, List<ToolStep>)> _belt(
  _Session session, {
  ToolServer? server,
  Future<bool> Function()? ask,
  StopSignal? stop,
  FutureOr<void> Function(ToolStep s)? onStep,
  ToolLimits limits = const ToolLimits(),
}) async {
  final heard = <ToolStep>[];
  final s = server ?? _server();
  final belt = await ToolBelt.open(
    ServerAccess(
      library: ServerLibrary(),
      open: (_) async => session,
      ask: (_, _) async => throw StateError('the question given goes first'),
      problem: (_) => null,
      clock: () => DateTime(2026, 12, 25, 9),
    ),
    [
      McpBox('n1', s, {
        for (final t in session.offered) t.known.name: 'a'.padRight(64, '0'),
      }),
    ],
    limits: limits,
    agent: 'Chat',
    run: RunMemory(),
    tell: (_, _) {},
    stop: stop,
    ask: (_, _) => ask == null ? Future.value(true) : ask(),
    onStep: (step) async {
      heard.add(step);
      await onStep?.call(step);
    },
  );
  return (belt, heard);
}

Future<(String, DataLabel)?> _call(
  ToolBelt b,
  String name, {
  Map<String, Object?>? args = const {},
  DataLabel known = DataLabel.public,
  int round = 1,
  String note = '',
  bool cutOff = false,
}) => b.call(
  ChatToolCall('c', name, args == null ? '{"half":' : jsonEncode(args)),
  args,
  cutOff: cutOff,
  known: known,
  round: round,
  note: note,
);

void main() {
  _Session ok() => _Session((n, _) async => ToolAnswer('$n: 3 rows'));

  group('a step', () {
    test('of a tool that reads is told before and after', () async {
      final session = ok();
      final (b, heard) = await _belt(session);
      await _call(
        b,
        'look',
        args: {'q': 'x'},
        round: 2,
        note: ' I will look. ',
      );
      expect(heard.map((s) => s.status), [StepStatus.running, StepStatus.done]);
      expect(heard.map((s) => s.id).toSet(), {1});
      final s = b.steps.single;
      expect((s.server, s.tool, s.name, s.round), ('Store', 'look', 'look', 2));
      expect(s.note, 'I will look.');
      expect(jsonDecode(s.sent), {'q': 'x'});
      expect(s.returned, 'look: 3 rows');
      expect(s.label, DataLabel.private, reason: 'as private as its server');
      expect(s.answer, StepAnswer.notAsked);
      expect((s.changes, s.online, s.mayHaveChanged), (false, false, false));
      expect(s.took, isNotNull);
      expect(s.at, DateTime(2026, 12, 25, 9));
    });

    test('is kept by the host before the tool is used', () async {
      final session = ok();
      final gate = Completer<void>();
      final (b, _) = await _belt(
        session,
        onStep: (s) => s.status == StepStatus.running ? gate.future : null,
      );
      final done = _call(b, 'save');
      await pumpEventQueue();
      expect(session.calls, isEmpty);
      gate.complete();
      await done;
      expect(session.calls, ['save']);
    });

    test('that the host can\'t keep doesn\'t stop the run', () async {
      final session = ok();
      final (b, _) = await _belt(session, onStep: (_) => throw StateError('x'));
      expect((await _call(b, 'look'))!.$1, 'look: 3 rows');
      expect(b.steps.single.status, StepStatus.done);
    });

    test('that changes things waits for a yes, and says so', () async {
      final (b, heard) = await _belt(ok());
      await _call(b, 'save');
      expect(heard.map((s) => s.status), [
        StepStatus.asking,
        StepStatus.running,
        StepStatus.done,
      ]);
      expect(b.steps.single.answer, StepAnswer.yes);
      expect(b.steps.single.mayHaveChanged, isTrue);
    });

    test('after a no was never sent, and the no holds', () async {
      var asked = 0;
      final session = ok();
      final (b, _) = await _belt(
        session,
        ask: () async {
          asked++;
          return false;
        },
      );
      await _call(b, 'save');
      await _call(b, 'save');
      expect(asked, 1);
      expect(session.calls, isEmpty);
      for (final s in b.steps) {
        expect(
          (s.status, s.answer, s.code, s.mayHaveChanged),
          (StepStatus.notRun, StepAnswer.no, 'refused', false),
        );
      }
    });

    test('that a rule keeps back says which', () async {
      final session = ok();
      final (b, _) = await _belt(
        session,
        server: _server(online: true, perMinute: 1),
      );
      await _call(b, 'gone');
      await _call(b, 'look', args: null, cutOff: true);
      await _call(b, 'look', args: {'t': 'ghp_${'a1' * 15}'});
      await _call(b, 'look', known: DataLabel.secret);
      await _call(b, 'look');
      await _call(b, 'look');
      expect(b.steps.map((s) => s.code), [
        'no_tool',
        'bad_arguments',
        'holds_key',
        'too_private',
        null,
        'too_many_calls',
      ]);
      expect(b.steps.map((s) => s.id), [1, 2, 3, 4, 5, 6]);
      expect(b.steps[1].sent, '{"half":');
      expect(b.steps[2].sent, isNot(contains('ghp_')));
      expect(b.steps[0].server, isEmpty);
      expect(session.calls, hasLength(1));
    });

    test('whose tool didn\'t work says what it said', () async {
      final (b, _) = await _belt(
        _Session(
          (_, _) async => const ToolAnswer('no such file', failed: true),
        ),
      );
      expect((await _call(b, 'look'))!.$1, 'The tool failed: no such file');
      final s = b.steps.single;
      expect((s.status, s.code), (StepStatus.failed, 'tool_failed'));
      expect(s.returned, 'no such file');
    });

    test(
      'with no answer is unknown when it may have changed something',
      () async {
        final (b, _) = await _belt(
          _Session(
            (_, _) async => throw const ServerProblem('late', 'Too slow.'),
          ),
        );
        await _call(b, 'look');
        await _call(b, 'save');
        expect(b.steps.map((s) => s.status), [
          StepStatus.failed,
          StepStatus.unknown,
        ]);
        expect(b.steps.last.returned, contains('may or may not'));
        expect(b.steps.last.mayHaveChanged, isTrue);
      },
    );

    test('stopped in the middle of a change is unknown', () async {
      final stop = StopSignal();
      final (b, _) = await _belt(
        _Session((_, _) async {
          stop.stop();
          throw const ServerProblem('stopped', 'Stopped.');
        }),
        stop: stop,
      );
      expect(await _call(b, 'save'), isNull);
      expect(b.steps.single.status, StepStatus.unknown);
      expect(b.steps.single.code, 'stopped');
    });

    test('stopped while it asks or is being saved was never sent', () async {
      for (final at in [StepStatus.asking, StepStatus.running]) {
        final stop = StopSignal();
        final session = ok();
        final (b, _) = await _belt(
          session,
          stop: stop,
          ask: () => at == StepStatus.asking
              ? Completer<bool>().future
              : Future.value(true),
          onStep: (s) {
            if (s.status == at) stop.stop();
          },
        );
        expect(await _call(b, 'save'), isNull);
        expect(session.calls, isEmpty, reason: '$at');
        expect(b.steps.single.status, StepStatus.notRun);
        expect(b.steps.single.mayHaveChanged, isFalse);
      }
    });

    test('holds no key from what a tool gave back, and no more than the most '
        'an answer may have', () async {
      final (b, _) = await _belt(
        _Session((_, _) async => ToolAnswer('ghp_${'a1' * 15} ${'x' * 3000}')),
        limits: const ToolLimits(answerKb: 1),
      );
      await _call(b, 'look', args: {'text': 'y' * 3000});
      final s = b.steps.single;
      expect(s.returned, startsWith('•••'));
      expect(s.returned, contains('were left out'));
      expect(s.sent, contains('were left out'));
    });
  });

  test('a key that the cut goes through isn\'t kept in part', () async {
    final key = ['ghp', 'a1' * 15].join('_');
    final begin = ['-----BEGIN RSA PRIVATE', 'KEY-----'].join(' ');
    // The cut at 1 KB falls in the middle of each.
    for (final secret in [key, '$begin\nMIIabc']) {
      final text = '${'x' * 1010} $secret';
      final (b, _) = await _belt(
        _Session((_, _) async => ToolAnswer(text)),
        limits: const ToolLimits(answerKb: 1),
      );
      await _call(b, 'look');
      expect(b.steps.single.returned, isNot(contains(secret.substring(0, 6))));
      await b.call(
        ChatToolCall('c', 'look', text),
        null,
        cutOff: true,
        known: DataLabel.public,
      );
      expect(b.steps.last.sent, isNot(contains(secret.substring(0, 6))));
      await _call(b, '${'x' * 70} $secret');
      expect(b.steps.last.name, isNot(contains(secret.substring(0, 6))));
    }
  });

  test('a very long answer is kept quickly, and with no part of a key', () {
    final key = ['ghp', 'a1' * 15].join('_');
    // Where only the start is looked at, a key may stand across its end.
    for (final at in [1000, 17 * 1024 - 10]) {
      final kept = keptText('${'x ' * (at ~/ 2)}$key ${'y ' * 2000000}', 1);
      expect(kept, isNot(contains('ghp_')));
      expect(kept, contains('more bytes were left out'));
    }
    // A key that is itself longer than what is looked at.
    final long = ['sk', '1' * 100000].join('-');
    expect(keptText(long, 1), isNot(contains('111')));
    final watch = Stopwatch()..start();
    keptText('sk-' * 1000000, 32);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('a tool without a name is still called something', () async {
    final (b, _) = await _belt(_Session((_, _) async => ToolAnswer('')));
    await _call(b, '\u200b');
    expect(b.steps.single.name, 'unknown_tool');
  });

  test(
    'a tool that is gone is said in words that fit a chat and a box',
    () async {
      final b = _Session((_, _) async => const ToolAnswer(''));
      b.offered.removeLast();
      await expectLater(
        ToolBelt.open(
          ServerAccess(
            library: ServerLibrary(),
            open: (_) async => b,
            ask: (_, _) async => true,
            problem: (_) => null,
          ),
          [
            McpBox('n1', _server(), {'save': 'a'.padRight(64, '0')}),
          ],
          limits: const ToolLimits(),
          agent: 'Chat',
          run: RunMemory(),
          tell: (_, _) {},
        ),
        throwsA(
          isA<ServerProblem>()
              .having((e) => e.code, 'code', 'tool_gone')
              .having((e) => e.message, 'message', isNot(contains('box'))),
        ),
      );
    },
  );

  group('kept as JSON', () {
    ToolStep step({
      StepStatus status = StepStatus.done,
      bool changes = false,
    }) => ToolStep(
      id: 3,
      round: 2,
      name: 'a_b',
      tool: 'a.b',
      server: 'Store',
      note: 'Looking',
      // Field names that would look like a key if they were fields here.
      sent: '{"key":"KC-12","password":"none"}',
      returned: '中文 rows',
      label: DataLabel.private,
      status: status,
      answer: StepAnswer.yes,
      code: 'x',
      at: DateTime(2026, 12, 25, 9, 30),
      took: const Duration(milliseconds: 41),
      changes: changes,
      online: true,
    );

    test('every field comes back', () {
      final json = jsonEncode(step(changes: true).toJson());
      final back = ToolStep.fromJson(jsonDecode(json));
      expect(jsonEncode(back.toJson()), json);
      expect(back.tool, 'a.b');
      expect(back.at, DateTime(2026, 12, 25, 9, 30));
      expect(back.took, const Duration(milliseconds: 41));
    });

    test('one that was open when the app ended is settled', () {
      StepStatus read(StepStatus s, {bool changes = false}) =>
          ToolStep.fromJson(
            jsonDecode(jsonEncode(step(status: s, changes: changes).toJson())),
          ).status;
      expect(read(StepStatus.asking, changes: true), StepStatus.notRun);
      expect(read(StepStatus.running, changes: true), StepStatus.unknown);
      expect(read(StepStatus.running), StepStatus.failed);
      expect(read(StepStatus.unknown, changes: true), StepStatus.unknown);
    });

    test('without its contents it still says what ran', () {
      final s = step().withoutContents();
      final json = jsonEncode(s.toJson());
      for (final gone in ['Looking', 'KC-12', '中文']) {
        expect(json, isNot(contains(gone)));
      }
      final back = ToolStep.fromJson(jsonDecode(json));
      expect((back.tool, back.contentsKept), ('a.b', false));
    });

    test('damage is a FormatException', () {
      final good = step().toJson();
      for (final (key, value) in <(String, Object?)>[
        ('id', 'one'),
        ('status', 'fine'),
        ('label', null),
        ('at', 'noon'),
        ('took_ms', 1.5),
        ('sent', 5),
      ]) {
        expect(
          () => ToolStep.fromJson({...good, key: value}),
          throwsFormatException,
          reason: key,
        );
      }
      expect(() => ToolStep.fromJson('x'), throwsFormatException);
    });
  });

  test('characters that can\'t be seen are written out', () {
    expect(
      argumentsText({'a': 'x\u200by\u{e0041}z\ufe0f\u3164中'}),
      '{\n  "a": "x\\u200by\\u{e0041}z\\ufe0f\\u3164中"\n}',
    );
  });

  test('arguments are read back as they were sent', () {
    for (final args in [
      {'a': 'x\u200by\u{e0041}z\ufe0f\u3164中 😀'},
      {'a': r'only looks like \u{e0041}', r'b\': r'\\u{e0041}'},
      {'a': '\u{10ffff}\u{10000}'},
    ]) {
      expect(readArguments(argumentsText(args)), args);
    }
    for (final odd in [r'{"a":"\u{ffffff}"}', '{"half":']) {
      expect(() => readArguments(odd), throwsFormatException);
    }
  });
}
