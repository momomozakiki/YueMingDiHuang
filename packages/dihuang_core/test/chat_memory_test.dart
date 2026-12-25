import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

final _at = DateTime(2026, 12, 25, 9);

ToolStep _step(
  int id, {
  int round = 1,
  String name = 'look',
  String sent = '{"key":"KC-12"}',
  String returned = 'three rows',
  String note = '',
  DataLabel label = DataLabel.private,
  bool changes = false,
  StepStatus status = StepStatus.done,
}) => ToolStep(
  id: id,
  round: round,
  name: name,
  server: 'Store',
  sent: sent,
  returned: returned,
  note: note,
  label: label,
  changes: changes,
  status: status,
  at: _at,
);

SavedMessage _me(String text) => SavedMessage.user(text, at: _at);
SavedMessage _it(
  String text, {
  List<ToolStep> steps = const [],
  DataLabel label = DataLabel.private,
}) => SavedMessage.reply(text, at: _at, steps: steps, label: label);

SavedChat _chat(
  List<SavedMessage> messages, {
  Map<String, Map<String, String>> tools = const {},
}) => SavedChat(id: 'c', created: _at, messages: messages, tools: tools);

SavedChat _again(SavedChat c) => SavedChat.fromText('c', c.toText());

Future<ToolLoopResult> _loop(
  List<ChatResult> replies,
  List<ChatRequest> requests, {
  int? room,
  String Function(int round)? answer,
}) => toolLoop(
  connection: Connection(
    id: 'm',
    name: 'Model',
    engine: 'test',
    hosted: false,
    baseUrl: 'http://127.0.0.1:1',
    models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
    model: 'm1',
  ),
  messages: const [ChatMessage('user', 'Question')],
  labels: const [DataLabel.public],
  tools: const [
    ChatTool('look', 'Looks', {'type': 'object'}),
  ],
  maxRounds: 8,
  carryOut: (
    call,
    args, {
    required round,
    required cutOff,
    required known,
    required note,
  }) async => (answer?.call(round) ?? 'ok', DataLabel.public),
  limits: const RunLimits(),
  chat:
      (
        c,
        request, {
        limits = const ChatLimits(),
        readEnvironment,
        onPiece,
        stop,
      }) async {
        requests.add(request);
        return replies.removeAt(0);
      },
  wait: (_) async {},
  tell: (_) {},
  room: room,
);

void main() {
  test('a model gets back exactly what it sent, also what can\'t be seen', () {
    const args = {'q': 'flag \u{e0067}\u200b'};
    final sent = chatToSend(
      _chat([
        _me('Look'),
        _it('Yes', steps: [_step(1, sent: argumentsText(args))]),
        _me('Again'),
      ]),
      limit: 10000,
      tools: true,
    );
    final call = sent.messages.expand((m) => m.toolCalls).single;
    expect(jsonDecode(call.arguments), args);
  });

  group('the file', () {
    test('keeps the steps, the labels, the ticks and the tokens', () {
      final c = _chat(
        [
          _me('How many?'),
          SavedMessage.reply(
            'Three.',
            at: _at,
            steps: [
              _step(1, note: 'Looking.'),
              _step(2, round: 2),
            ],
            label: DataLabel.private,
            earlier: const ReplyCounts(input: 10, output: 5, cached: 2),
          ),
        ],
        tools: {
          // A name that looks like the field of a key.
          'store': {'get_api_key': 'a' * 64, 'look': 'b' * 64},
        },
      );
      final back = _again(c);
      expect(back.toText(), c.toText());
      expect(jsonDecode(c.toText())['version'], 2);
      final m = back.messages.last;
      expect(m.steps.map((s) => s.tool), ['look', 'look']);
      expect(m.steps.first.sent, '{"key":"KC-12"}');
      expect(m.label, DataLabel.private);
      expect((m.earlier.input, m.earlier.cached, m.earlier.output), (10, 2, 5));
      expect(back.tools, c.tools);
      expect(back.copyWith(name: 'x').renamed('y').tools, c.tools);
    });

    test('a chat that never had tools still opens in an older app', () {
      final plain = _chat([_me('Hi'), _it('Hello', label: DataLabel.public)]);
      expect(jsonDecode(plain.toText())['version'], 1);
      expect(_again(plain).messages.last.label, DataLabel.public);
      for (final c in [
        _chat([_it('x')]),
        _chat(
          [],
          tools: {
            's': {'t': 'd'},
          },
        ),
      ]) {
        expect(jsonDecode(c.toText())['version'], 2);
      }
    });

    test('damage never makes a private message a public one', () {
      final json = jsonDecode(
        _chat([
          _it('x', steps: [_step(1)]),
        ]).toText(),
      ) as Map<String, Object?>;
      final m = (json['messages']! as List).single as Map<String, Object?>;
      for (final bad in [
        {...m, 'label': 'fine'},
        {...m, 'label': 3},
        {...m, 'steps': 'none'},
        {
          ...m,
          'steps': [
            {'id': 1},
          ],
        },
      ]) {
        expect(
          () => SavedChat.fromText(
            'c',
            jsonEncode({
              ...json,
              'messages': [bad],
            }),
          ),
          throwsA(isA<ChatFormatException>()),
        );
      }
    });

    test('a reply knows when asking again could do something twice', () {
      expect(_it('', steps: [_step(1)]).mayHaveChanged, isFalse);
      expect(_it('', steps: [_step(1, changes: true)]).mayHaveChanged, isTrue);
    });
  });

  group('what is sent', () {
    final chat = _chat([
      _me('How many?'),
      _it(
        'Three.',
        steps: [
          _step(1, note: 'I will look.'),
          _step(2, sent: '{"half":', name: 'my tool'),
          _step(3, round: 2, label: DataLabel.public),
        ],
      ),
      _me('And yesterday?'),
    ]);

    test('with tools, each call goes with its answer', () {
      final s = chatToSend(chat, limit: 10000, tools: true);
      expect(s.messages.map((m) => m.role), [
        'user',
        'assistant',
        'tool',
        'tool',
        'assistant',
        'tool',
        'assistant',
        'user',
      ]);
      final calls = [for (final m in s.messages) ...m.toolCalls];
      expect(
        calls.map((c) => c.id),
        s.messages.map((m) => m.toolCallId).nonNulls,
      );
      expect(calls.map((c) => c.id).toSet(), hasLength(3));
      expect(s.messages[1].content, 'I will look.');
      expect(calls.map((c) => c.name), ['look', 'my_tool', 'look']);
      expect(calls.map((c) => c.arguments), [
        '{"key":"KC-12"}',
        '{}',
        '{"key":"KC-12"}',
      ]);
      expect(s.labels, [
        DataLabel.public,
        DataLabel.private,
        DataLabel.private,
        DataLabel.private,
        DataLabel.public,
        DataLabel.public,
        DataLabel.private,
        DataLabel.public,
      ]);
    });

    test('without tools the words alone go, still with their label', () {
      final s = chatToSend(chat, limit: 10000);
      expect(s.messages.map((m) => m.content), [
        'How many?',
        'Three.',
        'And yesterday?',
      ]);
      expect(s.labels, [DataLabel.public, DataLabel.private, DataLabel.public]);
    });

    test('contents that weren\'t kept are not made up', () {
      final c = _chat([
        _me('a'),
        _it('b', steps: [_step(1).withoutContents()]),
        _me('c'),
      ]);
      expect(
        chatToSend(c, limit: 10000, tools: true).messages,
        everyElement(
          isA<ChatMessage>().having((m) => m.role, 'role', isNot('tool')),
        ),
      );
    });

    test('too long, the oldest lose their tools first, then go', () {
      final big = 'x' * 3000; // About 1,000 tokens.
      final c = _chat([
        _me('one'),
        _it('first', steps: [_step(1, returned: big)]),
        _me('two'),
        _it('second', steps: [_step(1, returned: big)]),
        _me('three'),
      ]);
      ChatToSend at(int limit) => chatToSend(c, limit: limit, tools: true);
      int tools(ChatToSend s) =>
          s.messages.where((m) => m.role == 'tool').length;
      expect((tools(at(3000)), at(3000).leftOut), (2, 0));
      final less = at(1500);
      expect((tools(less), less.leftOut), (1, 0));
      expect(less.messages.map((m) => m.content), contains('first'));
      expect(
        less.messages.indexWhere((m) => m.role == 'tool'),
        greaterThan(less.messages.indexWhere((m) => m.content == 'first')),
      );
      final least = at(20);
      expect(tools(least), 0);
      expect(least.leftOut, greaterThan(0));
      expect(least.messages.last.content, 'three');
      for (final s in [at(3000), less, least]) {
        expect(s.labels, hasLength(s.messages.length));
        expect([
          for (final m in s.messages) ...m.toolCalls.map((t) => t.id),
        ], s.messages.map((m) => m.toolCallId).nonNulls.toList());
      }
    });

    test('a private reply doesn\'t reach a model that may not have it', () {
      final s = chatToSend(chat, limit: 10000);
      final online = Connection(
        id: 'o',
        name: 'Online',
        engine: 'test',
        hosted: true,
        baseUrl: 'https://model.example.com',
        models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
        maxLabel: DataLabel.public,
      );
      expect(gateLabels(online, s.messages, s.labels).blocked, isNotNull);
    });
  });

  group('a long run', () {
    ChatResult uses(int n) => ChatResult.ok(
      content: '',
      inputTokens: n,
      outputTokens: 1,
      toolCalls: [ChatToolCall('c$n', 'look', '{}')],
    );

    test('leaves out the oldest answers when there is no room', () async {
      final requests = <ChatRequest>[];
      final r = await _loop(
        [uses(1), uses(2), uses(3), const ChatResult.ok(content: 'Done')],
        requests,
        room: 1300,
        answer: (round) => '$round' * 3000,
      );
      expect(r.outcome, ToolLoopOutcome.answered);
      List<String> answers(ChatRequest q) => [
        for (final m in q.messages)
          if (m.role == 'tool') m.content,
      ];
      expect(answers(requests[1]), ['1' * 3000]);
      expect(answers(requests[2]), [answerLeftOut, '2' * 3000]);
      expect(answers(requests[3]), [answerLeftOut, answerLeftOut, '3' * 3000]);
      expect(requests.last.messages.first.content, 'Question');
      expect(r.counts.map((c) => c.input), [1, 2, 3, null]);
    });

    test('without a known size nothing is left out', () async {
      final requests = <ChatRequest>[];
      await _loop(
        [uses(1), uses(2), const ChatResult.ok(content: 'Done')],
        requests,
        answer: (_) => 'x' * 90000,
      );
      expect(
        jsonEncode([for (final m in requests.last.messages) m.toJson()]),
        isNot(contains('Left out')),
      );
    });
  });
  test('thinking goes along as private as the whole reply', () {
    final s = chatToSend(
      _chat([
        _me('How many?'),
        SavedMessage.reply(
          'Three.',
          at: _at,
          thinking: 'The diary says three.',
          steps: [
            _step(1, label: DataLabel.public),
            _step(2, round: 2),
          ],
          label: DataLabel.private,
        ),
        _me('And yesterday?'),
      ]),
      limit: 10000,
      tools: true,
    );
    final online = Connection(
      id: 'o',
      name: 'Online',
      engine: 'test',
      hosted: true,
      baseUrl: 'https://model.example.com',
      models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
      maxLabel: DataLabel.public,
      onExceed: OnExceed.redact,
    );
    for (final (i, m) in s.messages.indexed) {
      if (m.thinking.isNotEmpty) expect(s.labels[i], DataLabel.private);
    }
    final sent = gateLabels(online, s.messages, s.labels).messages;
    expect(sent.map((m) => m.thinking).join(), isEmpty);
  });

  group('steps that don\'t all fit, or weren\'t kept,', () {
    final big = 'x' * 3000; // About 1,000 tokens.
    SavedMessage cutOff(List<ToolStep> steps) => SavedMessage.reply(
      '',
      at: _at,
      steps: steps,
      label: DataLabel.private,
      problemCode: 'busy',
      problem: 'Busy.',
    );
    ChatToSend send(List<ToolStep> steps, int limit) => chatToSend(
      _chat([_me('Do it'), cutOff(steps), _me('Go on')]),
      limit: limit,
      tools: true,
    );
    List<String> answers(ChatToSend s) => [
      for (final m in s.messages)
        if (m.role == 'tool') m.content,
    ];

    test('lose the oldest answers first, and still say what was done', () {
      final steps = [
        _step(1, name: 'save', changes: true, returned: big, note: 'Saving.'),
        _step(2, round: 2, returned: big),
        _step(3, round: 3, returned: big),
      ];
      final s = send(steps, 2500);
      expect(answers(s), [contains('was done'), big, big]);
      expect(answers(send(steps, 1500)), [
        contains('was done'),
        contains('was done'),
        big,
      ]);
      expect(answers(send(steps, 500)), everyElement(contains('was done')));
      expect(answers(send(steps, 500)), hasLength(3));
      final calls = [for (final m in s.messages) ...m.toolCalls];
      expect(
        calls.map((c) => c.id),
        s.messages.map((m) => m.toolCallId).nonNulls,
      );
      expect(calls.first.name, 'save');
      expect(calls.first.arguments, '{}');
      expect(s.labels, hasLength(s.messages.length));
    });

    test('say how each ended, and nothing of what was in them', () {
      final steps = [
        for (final (i, (status, code, answer)) in [
          (StepStatus.done, null, StepAnswer.yes),
          (StepStatus.failed, 'tool_failed', StepAnswer.yes),
          (StepStatus.unknown, 'timed_out', StepAnswer.yes),
          (StepStatus.notRun, 'refused', StepAnswer.no),
          (StepStatus.notRun, 'too_many_calls', StepAnswer.notAsked),
        ].indexed)
          ToolStep(
            id: i + 1,
            round: 1,
            name: 'save',
            server: 'Store',
            note: 'My diary',
            sent: '{"text":"My diary"}',
            returned: 'My diary',
            label: DataLabel.private,
            status: status,
            code: code,
            answer: answer,
            changes: true,
            at: _at,
          ).withoutContents(),
      ];
      final s = send(steps, 10000);
      expect(answers(s), [
        contains('was done'),
        allOf(contains('failed'), contains('tool_failed')),
        allOf(contains('may or may not'), contains('timed_out')),
        contains('The owner said no'),
        allOf(contains('wasn\'t run'), contains('too_many_calls')),
      ]);
      for (final (i, m) in s.messages.indexed) {
        expect(m.content, isNot(contains('diary')));
        expect(m.toolCalls.map((c) => c.arguments), everyElement('{}'));
        if (m.role == 'tool' || m.toolCalls.isNotEmpty) {
          expect(s.labels[i], DataLabel.private, reason: 'as the step was');
        }
      }
      // A run that needs room may not put its own, vaguer words in place.
      expect(
        answers(s).map((a) => a.length),
        everyElement(lessThanOrEqualTo(answerLeftOut.length)),
      );
    });

    test(
      'of a tool that isn\'t there don\'t repeat what the model called it',
      () {
        final s = send([
          ToolStep(
            id: 1,
            round: 1,
            name: 'read my diary',
            at: _at,
            label: DataLabel.private,
            status: StepStatus.notRun,
            code: 'no_tool',
          ).withoutContents(),
        ], 10000);
        expect(
          jsonEncode([for (final m in s.messages) m.toJson()]),
          isNot(contains('diary')),
        );
      },
    );

    test('are told of in a finished reply too when they changed something', () {
      ChatToSend after({required bool changes}) => chatToSend(
        _chat([
          _me('Do it'),
          _it('Done.', steps: [_step(1, changes: changes).withoutContents()]),
          _me('And now?'),
        ]),
        limit: 10000,
        tools: true,
      );
      expect(answers(after(changes: true)), [contains('was done')]);
      expect(answers(after(changes: false)), isEmpty);
    });
  });

  test('arguments nested without end are no arguments', () async {
    for (final levels in [5000, 200000]) {
      final deep = '{"a":${'[' * levels}${']' * levels}}';
      expect(toolArguments(deep), isNull);
      final s = chatToSend(
        _chat([
          _me('Look'),
          _it('Yes', steps: [_step(1, sent: deep)]),
          _me('Again'),
        ]),
        limit: 1000000,
        tools: true,
      );
      expect(s.messages[1].toolCalls.single.arguments, '{}');
    }
    expect(toolArguments('{"a":{"b":[1,{"c":2}]}}'), isNotNull);
  });
}
