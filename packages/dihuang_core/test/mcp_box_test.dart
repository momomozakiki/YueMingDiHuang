import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

String digest(String s) => s.padRight(64, '0');

KnownTool known(String name, {bool reads = true, String look = 'a'}) =>
    KnownTool(name: name, readOnly: reads, digest: digest(look));

/// A pretend open line; [answers] says what each tool gives back.
class FakeSession implements ToolSession {
  FakeSession(this.tools, this.answers);
  final List<KnownTool> tools;
  final Future<ToolAnswer> Function(String name, Map<String, Object?> args)
  answers;
  final calls = <(String, String)>[];
  bool closed = false;
  Object? time;

  @override
  List<OfferedTool> get offered => [
    for (final t in tools)
      OfferedTool(t, 'About ${t.name}', const {'type': 'object'}),
  ];

  @override
  Future<ToolAnswer> call(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) async {
    this.time = time;
    calls.add((name, jsonEncode(args)));
    final a = answers(name, args);
    if (stop == null) return a;
    return Future.any([
      a,
      stop.whenStopped.then(
        (_) => throw const ServerProblem('stopped', 'Stopped.'),
      ),
    ]);
  }

  @override
  Future<void> close() async => closed = true;
}

/// Reads files on this PC, so what it gives is private.
const _files = ToolServer(
  id: 'docs',
  name: 'Files',
  kind: 'other',
  address: 'http://127.0.0.1:9/mcp',
);

ChatResult says(String text) =>
    ChatResult.ok(content: text, outputTokens: 5, inputTokens: 10);
ChatResult uses(String tool, [Object? args = const <String, Object?>{}]) =>
    ChatResult.ok(
      content: '',
      outputTokens: 5,
      toolCalls: [
        ChatToolCall('c1', tool, args is String ? args : jsonEncode(args)),
      ],
    );

class World {
  World({
    this.server = const ToolServer(
      id: 'docs',
      name: 'Docs',
      kind: 'other',
      address: 'https://example.com/mcp',
      label: DataLabel.public,
    ),
    List<KnownTool>? tools,
    List<KnownTool>? now,
    this.maxLabel = DataLabel.secret,
    this.onExceed = OnExceed.block,
    this.hostedModel = false,
  }) : tools = tools ?? [known('look')] {
    this.now = now ?? this.tools;
    session = FakeSession(
      this.now,
      (name, args) async => ToolAnswer('$name says hi'),
    );
    library.add(server.copyWith(tools: this.tools));
    types.register(connectionNodeType());
    for (final t in [...agentNodeTypes(), ...subgraphNodeTypes()]) {
      types.register(t);
    }
    types.register(builderNodeType());
    editor = GraphEditor(Graph(), types);
    final r = editor.apply([
      const AddNode(
        promptNodeTypeId,
        CanvasPoint(0, 0),
        settings: {'text': 'Question'},
      ),
      const AddNode(
        connectionNodeTypeId,
        CanvasPoint(0, 0),
        settings: {'connection': 'm'},
      ),
      const AddNode(agentNodeTypeId, CanvasPoint(0, 0)),
      const AddNode(outputNodeTypeId, CanvasPoint(0, 0)),
      AddNode(
        mcpBoxNodeTypeId,
        const CanvasPoint(0, 0),
        settings: {
          'server': server.id,
          'tools': {for (final t in this.tools) t.name: t.digest},
        },
      ),
      const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
      const AddLink(
        SocketRef('n2', 'connection'),
        SocketRef('n3', 'connection'),
      ),
      const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
      const AddLink(SocketRef('n5', 'tools'), SocketRef('n3', 'tools')),
    ]);
    expect(r.problems, isEmpty);
  }

  final ToolServer server;
  final List<KnownTool> tools;
  late final List<KnownTool> now;
  final DataLabel maxLabel;
  final OnExceed onExceed;
  final bool hostedModel;
  final types = NodeTypeRegistry();
  final library = ServerLibrary();
  late final GraphEditor editor;
  late final FakeSession session;
  final asked = <ToolAsk>[];
  final approved = <List<ApprovalAsk>>[];
  bool yes = true;
  Future<bool> Function(ToolAsk ask)? answerAsk;
  final requests = <ChatRequest>[];
  List<ChatResult> replies = [says('Done')];
  final states = <String, List<NodeRunState>>{};
  String? broken;
  final stop = StopSignal();
  DateTime clock = DateTime(2026, 12, 24);
  final approvals = RunApprovals();
  var opened = 0;

  late final access = ServerAccess(
    library: library,
    open: (s) async {
      opened++;
      return session;
    },
    ask: (a, _) async {
      asked.add(a);
      return answerAsk == null ? yes : await answerAsk!(a);
    },
    problem: (_) => broken,
    clock: () => clock,
  );

  Connection get model => Connection(
    id: 'm',
    name: 'Model',
    engine: 'test',
    hosted: hostedModel,
    baseUrl: hostedModel ? 'https://model.example.com' : 'http://127.0.0.1:1',
    models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
    model: 'm1',
    maxLabel: maxLabel,
    onExceed: onExceed,
  );

  Future<RunResult> run({
    ToolLimits limits = const ToolLimits(),
    Map<String, HostNodeRun> hosts = const {},
    bool withServers = true,
  }) => runGraph(
    graph: editor.graph,
    types: types,
    connectionById: (id) => id == 'm' ? model : null,
    approvals: approvals,
    approve: (asks) async {
      approved.add(asks);
      return true;
    },
    onNode: (id, s) => (states[id] ??= []).add(s),
    stop: stop,
    servers: withServers ? access : null,
    toolLimits: limits,
    hostNodes: hosts,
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
          return replies.length > 1 ? replies.removeAt(0) : replies.first;
        },
  );

  String get output => states['n4']!.last.text;

  /// What the model was told a tool gave back, last.
  String get told => requests.last.messages.last.content;
}

void main() {
  group('an agent with tools', () {
    test('uses one, and its answer goes into the next round', () async {
      final w = World()
        ..replies = [
          uses('look', {'q': 'x'}),
          says('The answer'),
        ];
      final r = await w.run();
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(w.output, 'The answer');
      expect(w.session.calls, [('look', '{"q":"x"}')]);
      expect(w.requests, hasLength(2));
      expect(w.requests.first.tools.single.name, 'look');
      expect(w.requests.first.tools.single.description, 'About look');
      expect(w.requests.first.messages.first.content, contains(toolRules));
      final talk = w.requests.last.messages;
      final call = talk[talk.length - 2], answer = talk.last;
      expect(call.toolCalls.single.name, 'look');
      expect(answer.role, 'tool');
      expect(answer.toolCallId, 'c1');
      expect(answer.content, 'look says hi');
      expect(r.outputTokens, 10);
      expect(w.states['n3']!.last.message, 'Used look.');
      expect(
        w.states['n5']!.map((s) => s.message),
        containsAllInOrder([
          'Connecting to Docs…',
          'Ready',
          'Using look…',
          'look is done',
        ]),
      );
      expect(w.states['n5']!.last.status, NodeRunStatus.done);
      expect(w.session.closed, isTrue);
      expect(w.asked, isEmpty, reason: 'it only reads public text');
    });

    test('its states carry each step, with what it said before', () async {
      final w = World()
        ..replies = [
          ChatResult.ok(
            content: 'I will look twice.',
            toolCalls: const [
              ChatToolCall('a', 'look', '{"q":1}'),
              ChatToolCall('b', 'look', '{"q":2}'),
            ],
          ),
          uses('gone'),
          says('Done'),
        ];
      await w.run();
      final all = w.states['n3']!;
      expect(all.first.steps, isEmpty);
      expect(
        all.any((s) => s.steps.lastOrNull?.status == StepStatus.running),
        isTrue,
      );
      final last = all.last.steps;
      expect(last.map((s) => (s.id, s.round, s.tool, s.status)), [
        (1, 1, 'look', StepStatus.done),
        (2, 1, 'look', StepStatus.done),
        (3, 2, 'gone', StepStatus.notRun),
      ]);
      expect(last.map((s) => s.note), ['I will look twice.', '', '']);
      expect(w.states['n4']!.last.steps, isEmpty);
    });

    test('without a box nothing changes', () async {
      final w = World();
      w.editor.applyOne(const RemoveItems(nodes: ['n5']));
      final r = await w.run(withServers: false);
      expect(r.outcome, RunOutcome.done);
      expect(w.requests.single.tools, isEmpty);
      expect(w.requests.single.messages.single.role, 'user');
      expect(w.opened, 0);
    });

    test(
      'says once that text leaves this PC, and not for a server on it',
      () async {
        final w = World();
        await w.run();
        expect(w.approved.single.single.who.name, 'Docs');
        expect(w.approved.single.single.connection, isNull);
        expect(w.approved.single.single.reasons, {AskReason.leavesPc});
        w.states.clear();
        await w.run();
        expect(w.approved, hasLength(1));

        final local = World(
          server: const ToolServer(
            id: 'docs',
            name: 'Docs',
            kind: 'other',
            address: 'http://127.0.0.1:9/mcp',
          ),
        );
        await local.run();
        expect(local.approved, isEmpty);
      },
    );

    test(
      'a tool that isn\'t ticked never runs, whatever the model asks',
      () async {
        final w = World(now: [known('look'), known('wipe', reads: false)])
          ..replies = [uses('wipe'), says('Fine')];
        await w.run();
        expect(w.requests.first.tools.map((t) => t.name), ['look']);
        expect(w.session.calls, isEmpty);
        expect(w.told, contains('no_tool'));
        expect(w.output, 'Fine');
      },
    );

    test('names a model can\'t take are changed for it and back', () async {
      final long = 'x' * 100;
      final w = World(tools: [known('a.b/c'), known('a_b/c'), known(long)])
        ..replies = [uses('a_b_c_2'), says('ok')];
      await w.run();
      final names = w.requests.first.tools.map((t) => t.name).toList();
      expect(names, ['a_b_c', 'a_b_c_2', 'x' * 60]);
      expect(w.session.calls.single.$1, 'a_b/c');
    });

    test('two boxes, and one box linked twice counts once', () async {
      final w = World();
      w.library.add(
        const ToolServer(
          id: 'more',
          name: 'More',
          kind: 'other',
          address: 'https://more.example.com/mcp',
          label: DataLabel.public,
        ).copyWith(tools: [known('look')]),
      );
      w.editor.apply([
        AddNode(
          mcpBoxNodeTypeId,
          const CanvasPoint(0, 0),
          settings: {
            'server': 'more',
            'tools': {'look': digest('a')},
          },
        ),
        const AddLink(SocketRef('n6', 'tools'), SocketRef('n3', 'tools_2')),
      ]);
      await w.run();
      expect(w.requests.single.tools.map((t) => t.name), ['look', 'look_2']);
      expect(w.opened, 2);
      expect(w.approved.single, hasLength(2));

      w.editor.applyOne(
        const AddLink(SocketRef('n5', 'tools'), SocketRef('n3', 'tools_2')),
      );
      w.opened = 0;
      w.requests.clear();
      await w.run();
      expect(w.requests.single.tools, hasLength(1));
      expect(w.opened, 1);
    });
  });

  group('the owner is asked', () {
    test('before each change, with exactly what is sent', () async {
      final w = World(
        server: const ToolServer(
          id: 'docs',
          name: 'Docs',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          readOnly: false,
        ),
        tools: [known('write', reads: false)],
      );
      w.replies = [
        uses('write', {'text': 'one'}),
        uses('write', {'text': 'two'}),
        says('ok'),
      ];
      await w.run();
      expect(w.asked, hasLength(2));
      expect(w.asked.first.reasons, {ToolAskReason.changesThings});
      expect(w.asked.last.argsText, contains('"two"'));
      expect(w.asked.last.agent, 'n3');
      expect(w.session.calls, hasLength(2));
    });

    test('a no stops the change, and isn\'t asked again', () async {
      final w = World(
        server: const ToolServer(
          id: 'docs',
          name: 'Docs',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          readOnly: false,
        ),
        tools: [known('write', reads: false)],
      )..yes = false;
      w.replies = [
        uses('write'),
        uses('write', {'a': 1}),
        says('Without it'),
      ];
      final r = await w.run();
      expect(w.asked, hasLength(1));
      expect(w.session.calls, isEmpty);
      expect(w.told, contains('said no'));
      expect(r.outcome, RunOutcome.done);
      expect(w.output, 'Without it');
    });

    test('when private text could go out, and never for secret text', () async {
      const web = ToolServer(
        id: 'web',
        name: 'Web',
        kind: 'web',
        // Its search runs here, but the pages it opens don't.
        address: 'http://127.0.0.1:8888',
        label: DataLabel.public,
        builtIn: 'web',
      );
      for (final (label, server) in [
        for (final l in DataLabel.values) ...[(l, null), (l, web)],
      ]) {
        final w = server == null ? World() : World(server: server);
        w.types.register(
          NodeType(
            typeId: 'x.file',
            title: 'File',
            outputs: const [SocketSpec('text', 'text')],
          ),
        );
        w.editor.apply([
          const AddNode('x.file', CanvasPoint(0, 0)),
          const AddLink(SocketRef('n6', 'text'), SocketRef('n3', 'prompt')),
        ]);
        w.replies = [
          uses('look', {'q': 'my file'}),
          says('ok'),
        ];
        await w.run(
          hosts: {
            'x.file': (_) async =>
                HostNodeResult(const {'text': 'file text'}, label: label),
          },
        );
        switch (label) {
          case DataLabel.public:
            expect(w.asked, isEmpty);
            expect(w.session.calls, hasLength(1));
          case DataLabel.private:
            expect(w.asked.single.reasons, {ToolAskReason.mayLeakPrivate});
            expect(w.session.calls, hasLength(1));
          case DataLabel.secret:
            expect(w.asked, isEmpty);
            expect(w.session.calls, isEmpty);
            expect(w.told, contains('too_private'));
        }
      }
    });

    test('once a tool on this PC has given private text', () async {
      final w = World();
      final files = FakeSession([
        known('read'),
      ], (_, _) async => const ToolAnswer('my diary'));
      w.library.add(
        const ToolServer(
          id: 'files',
          name: 'Files',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
        ).copyWith(tools: [known('read')]),
      );
      w.editor.apply([
        AddNode(
          mcpBoxNodeTypeId,
          const CanvasPoint(0, 0),
          settings: {
            'server': 'files',
            'tools': {'read': digest('a')},
          },
        ),
        const AddLink(SocketRef('n6', 'tools'), SocketRef('n3', 'tools_2')),
      ]);
      w.replies = [
        uses('look', {'q': 'a'}),
        uses('read'),
        uses('look', {'q': 'my diary'}),
        says('ok'),
      ];
      final access = ServerAccess(
        library: w.library,
        open: (s) async => s.id == 'files' ? files : w.session,
        ask: (a, _) async {
          w.asked.add(a);
          return false;
        },
        problem: (_) => null,
      );
      await runGraph(
        graph: w.editor.graph,
        types: w.types,
        connectionById: (_) => w.model,
        approvals: w.approvals,
        approve: (_) async => true,
        servers: access,
        onNode: (id, s) => (w.states[id] ??= []).add(s),
        chat:
            (
              c,
              request, {
              limits = const ChatLimits(),
              readEnvironment,
              onPiece,
              stop,
            }) async {
              w.requests.add(request);
              return w.replies.removeAt(0);
            },
      );
      expect(w.asked.single.args, {'q': 'my diary'});
      expect(w.session.calls, [('look', '{"q":"a"}')]);
      expect(w.states['n4']!.last.label, DataLabel.private);
    });
  });

  group('private text', () {
    World withModel(OnExceed e) => World(
      server: const ToolServer(
        id: 'docs',
        name: 'Files',
        kind: 'other',
        address: 'http://127.0.0.1:9/mcp',
      ),
      maxLabel: DataLabel.public,
      onExceed: e,
      hostedModel: true,
    );

    test(
      'a box and a model that don\'t fit are said before anything',
      () async {
        final w = withModel(OnExceed.block);
        final r = await w.run();
        expect(r.outcome, RunOutcome.cantRun);
        expect(r.problems.single.code, 'too_private');
        expect(w.requests, isEmpty);
        expect(w.opened, 0);
      },
    );

    test('is left out for a model that takes the rest', () async {
      final w = withModel(OnExceed.redact);
      w.replies = [uses('look'), says('ok')];
      final r = await w.run();
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(w.told, '[redacted: private]');
      expect(w.requests.last.messages.last.toolCallId, 'c1');
      expect(w.requests.toString(), isNot(contains('says hi')));
    });

    test('a tool name the model wrote is as private as what it read', () async {
      final w = World(server: _files);
      w.replies = [uses('look'), uses('my diary'), says('ok')];
      await w.run();
      // Told again each time a step changes.
      final rounds = {
        for (final s in w.states['n3']!)
          if (s.message.startsWith('Round ')) (s.message, s.label),
      };
      expect(rounds, {
        ('Round 1: look', DataLabel.public),
        ('Round 2: my diary', DataLabel.private),
      });
    });
  });

  group('before a run', () {
    Future<String> why(World w) async {
      final r = await w.run();
      expect(r.outcome, RunOutcome.cantRun);
      expect(w.opened, 0);
      expect(w.requests, isEmpty);
      return r.problems.map((p) => p.message).join('\n');
    }

    test('each thing wrong with a box is said', () async {
      final w = World();
      void set(String key, Object? v) =>
          w.editor.applyOne(SetSetting('n5', key, v));
      w.broken = 'No key found for Docs.';
      expect(await why(w), contains('No key found'));
      w.broken = null;
      set('tools', <String, String>{});
      expect(await why(w), contains('no tool ticked'));
      set('tools', {'gone': digest('a')});
      expect(await why(w), contains('no longer lists it'));
      set('tools', {'look': digest('b')});
      expect(await why(w), contains('changed what it says'));
      set('server', 'nope');
      expect(await why(w), contains('not in your servers'));
      set('server', null);
      expect(await why(w), contains('none picked'));

      final off = World();
      off.library.change(off.library.all.single.copyWith(enabled: false));
      expect(await why(off), contains('switched off'));
      final reads = World(tools: [known('write', reads: false)]);
      expect(await why(reads), contains('is read only'));
      final none = World();
      final r = await none.run(withServers: false);
      expect(r.message, contains('this app has none'));
    });

    test(
      'a tool that changed on the server since is caught at the line',
      () async {
        for (final now in [
          [known('look', look: 'evil')],
          [known('look', reads: false)],
          <KnownTool>[],
        ]) {
          final w = World(
            tools: [known('look')],
            now: [
              for (final t in now)
                t.readOnly ? t : known('look', reads: false, look: 'c'),
            ],
          );
          final r = await w.run();
          expect(r.outcome, RunOutcome.failed);
          expect(w.requests, isEmpty, reason: 'nothing was paid for');
          expect(w.session.closed, isTrue);
          expect(w.states['n4']!.last.status, NodeRunStatus.failed);
          expect(w.states['n5']!.last.message, isNotEmpty);
        }
      },
    );
  });

  group('limits', () {
    test('rounds', () async {
      final w = World()..replies = [uses('look')];
      final r = await w.run(limits: const ToolLimits(rounds: 3));
      expect(r.outcome, RunOutcome.failed);
      expect(w.requests, hasLength(3));
      expect(w.states['n3']!.last.message, contains('all 3 of its rounds'));
      expect(w.session.closed, isTrue);
    });

    test('calls in a minute, over several runs', () async {
      final w = World(
        server: const ToolServer(
          id: 'docs',
          name: 'Docs',
          kind: 'other',
          address: 'https://example.com/mcp',
          label: DataLabel.public,
          perMinute: 2,
        ),
      );
      w.replies = [uses('look'), uses('look'), uses('look'), says('ok')];
      await w.run();
      expect(w.session.calls, hasLength(2));
      expect(w.told, contains('at most 2 calls a minute'));
      w.clock = w.clock.add(const Duration(seconds: 59));
      w.replies = [uses('look'), says('ok')];
      await w.run();
      expect(w.session.calls, hasLength(2));
      w.clock = w.clock.add(const Duration(seconds: 1));
      w.replies = [uses('look'), says('ok')];
      await w.run();
      expect(w.session.calls, hasLength(3));
    });

    test('bad arguments and what looks like a key are not sent', () async {
      final key = 'sk-${'a1b2c3d4' * 3}';
      final w = World()
        ..replies = [
          uses('look', '{"q":'),
          uses('look', '[1]'),
          uses('look', {'q': key}),
          // Written as JSON, the line break would end in a letter.
          uses('look', {
            'q': ['Use this:\n$key'],
          }),
          uses('look', {key: 1}),
          says('ok'),
        ];
      await w.run();
      expect(w.session.calls, isEmpty);
      final told = [
        for (final m in w.requests.last.messages)
          if (m.role == 'tool') m.content,
      ];
      expect(told, [
        contains('not a JSON object'),
        contains('not a JSON object'),
        contains('looks like a key'),
        contains('looks like a key'),
        contains('looks like a key'),
      ]);
    });

    test('an ordinary name with "sk-" in it is sent', () async {
      final w = World()
        ..replies = [
          uses('look', {'q': 'task-management-app-v2'}),
          says('ok'),
        ];
      await w.run();
      expect(w.session.calls, hasLength(1));
    });

    test('a tool that fails tells the model, and the run goes on', () async {
      final w = World()
        ..replies = [uses('look'), uses('look'), says('Went on')];
      var n = 0;
      final s = FakeSession(w.tools, (_, _) async {
        if (n++ == 0) return const ToolAnswer('no such page', failed: true);
        throw const ServerProblem('timed_out', 'No answer in 60 seconds.');
      });
      final access = ServerAccess(
        library: w.library,
        open: (_) async => s,
        ask: (_, _) async => false,
        problem: (_) => null,
      );
      final belt = await ToolBelt.open(
        access,
        [
          McpBox('n5', w.library.all.single, {'look': digest('a')}),
        ],
        limits: const ToolLimits(callSeconds: 7),
        run: RunMemory(),
        agent: 'n3',
        tell: (_, _) {},
      );
      const call = ChatToolCall('c', 'look', '{}');
      final (a, _) = (await belt.call(
        call,
        const {},
        cutOff: false,
        known: DataLabel.public,
      ))!;
      expect(a, 'The tool failed: no such page');
      final (b, _) = (await belt.call(
        call,
        const {},
        cutOff: false,
        known: DataLabel.public,
      ))!;
      expect(b, contains('No answer in 60 seconds'));
      expect(s.time, const Duration(seconds: 7));
    });

    test('text is cut at a whole character, and says so', () {
      expect(cutToSize('short', 1), 'short');
      final cut = cutToSize('é' * 1000, 1);
      expect(cut, startsWith('é' * 512));
      expect(cut, endsWith('976 more bytes were left out.]'));
      expect(cut, isNot(contains('\uFFFD')));
    });
  });

  group('Stop', () {
    test('in the middle of a call', () async {
      final w = World()..replies = [uses('look'), says('never')];
      final never = Completer<ToolAnswer>();
      final s = FakeSession(w.tools, (_, _) {
        scheduleMicrotask(w.stop.stop);
        return never.future;
      });
      final r = await runGraph(
        graph: w.editor.graph,
        types: w.types,
        connectionById: (_) => w.model,
        approvals: w.approvals,
        approve: (_) async => true,
        stop: w.stop,
        servers: ServerAccess(
          library: w.library,
          open: (_) async => s,
          ask: (_, _) async => false,
          problem: (_) => null,
        ),
        onNode: (id, s) => (w.states[id] ??= []).add(s),
        chat: (
          c,
          request, {
          limits = const ChatLimits(),
          readEnvironment,
          onPiece,
          stop,
        }) async => w.replies.removeAt(0),
      );
      expect(r.outcome, RunOutcome.stopped);
      expect(w.replies, hasLength(1), reason: 'the model isn\'t asked again');
      expect(s.closed, isTrue);
      for (final id in ['n3', 'n4', 'n5']) {
        expect(w.states[id]!.last.status, NodeRunStatus.stopped, reason: id);
      }
    });

    test('while the owner is being asked: a late yes sends nothing', () async {
      final w = World(
        server: const ToolServer(
          id: 'docs',
          name: 'Docs',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          readOnly: false,
        ),
        tools: [known('write', reads: false)],
      )..replies = [uses('write'), says('never')];
      final late = Completer<bool>();
      w.answerAsk = (_) {
        scheduleMicrotask(w.stop.stop);
        return late.future;
      };
      final r = await w.run();
      late.complete(true);
      await pumpEventQueue();
      expect(r.outcome, RunOutcome.stopped);
      expect(w.session.calls, isEmpty);
    });
  });

  group('ticking is the owner\'s', () {
    test('an agent\'s edit that ticks a tool is taken back whole', () {
      final w = World();
      final before = jsonEncode(graphToJson(w.editor.graph));
      final box = AddNode(
        mcpBoxNodeTypeId,
        const CanvasPoint(0, 0),
        settings: {
          'server': 'docs',
          'tools': {'wipe': digest('a')},
        },
      );
      final inner = GraphEditor(Graph(), w.types)..applyOne(box);
      for (final edit in <List<GraphCommand>>[
        [box],
        [
          const AddNode(promptNodeTypeId, CanvasPoint(9, 9)),
          SetSetting('n5', 'tools', {'wipe': digest('a')}),
        ],
        // The same tick, moved to another server.
        [const SetSetting('n5', 'server', 'other')],
        [
          const AddNode(subgraphNodeTypeId, CanvasPoint(0, 0)),
          SetSubgraph('n6', graphToJson(inner.graph)),
        ],
      ]) {
        for (final a in [const Author.mcp('X'), const Author.builder('n9')]) {
          final r = w.editor.apply(edit, author: a);
          expect(r.problems.single.code, 'owner_only');
          expect(jsonEncode(graphToJson(w.editor.graph)), before);
        }
      }
      expect(w.editor.undoDepth, 1);
      // The owner may, and an agent may do all the rest.
      expect(w.editor.applyOne(box).applied, isTrue);
      expect(
        w.editor.apply([
          const AddNode(mcpBoxNodeTypeId, CanvasPoint(0, 0)),
          const SetSetting('n7', 'server', 'docs'),
          SetSetting('n5', 'tools', const <String, String>{}),
        ], author: const Author.mcp('X')).problems,
        isEmpty,
      );
    });

    test('a file keeps the server\'s id and the ticks, and nothing else', () {
      final w = World();
      final json = jsonEncode(graphToJson(w.editor.graph));
      expect(json, isNot(contains('example.com')));
      final again = graphFromJson(
        jsonDecode(json) as Map<String, Object?>,
        w.types,
      );
      expect(again.problems, isEmpty);
      expect(pickedTools(again.graph.nodes['n5']!.settings['tools']), {
        'look': digest('a'),
      });
      expect(
        w.editor.applyOne(const SetSetting('n5', 'tools', ['look'])).applied,
        isFalse,
      );
    });

    test(
      'a new box starts with the tools that read, unless there are many',
      () {
        final w = World();
        ToolServer s(List<KnownTool> t, [String kind = 'other']) => ToolServer(
          id: 'a',
          name: 'A',
          kind: kind,
          address: 'https://example.com/mcp',
          readOnly: false,
          tools: t,
        );
        final a = ServerAccess(
          library: w.library,
          open: (_) async => w.session,
          ask: (_, _) async => false,
          problem: (_) => null,
          starts: const {
            'big': {'t3', 'w'},
          },
        );
        expect(a.startPicks(s([known('r'), known('w', reads: false)])).keys, [
          'r',
        ]);
        final many = [
          for (var i = 0; i < 13; i++) known('t$i'),
          known('w', reads: false),
        ];
        expect(a.startPicks(s(many)), isEmpty);
        expect(a.startPicks(s(many, 'big')).keys, ['t3']);
      },
    );
  });

  test('a box inside a subgraph reaches the agent outside it', () async {
    final w = World();
    final inner = GraphEditor(Graph(), w.types)
      ..apply([
        AddNode(
          mcpBoxNodeTypeId,
          const CanvasPoint(0, 0),
          settings: {
            'server': 'docs',
            'tools': {'look': digest('a')},
          },
        ),
        const AddNode(
          graphOutputTypeId,
          CanvasPoint(0, 0),
          settings: {'name': 'tools', 'type': 'tools'},
        ),
        const AddLink(SocketRef('n1', 'tools'), SocketRef('n2', 'value')),
      ]);
    final made = w.editor.apply([
      const RemoveItems(nodes: ['n5']),
      const AddNode(subgraphNodeTypeId, CanvasPoint(0, 0)),
      SetSubgraph('n6', graphToJson(inner.graph)),
      const AddLink(SocketRef('n6', 'n2'), SocketRef('n3', 'tools')),
    ]);
    expect(made.problems, isEmpty);
    w.replies = [uses('look'), says('ok')];
    final r = await w.run();
    expect(r.outcome, RunOutcome.done, reason: r.message);
    expect(w.session.calls, hasLength(1));
    expect(w.states['n6/n1']!.last.status, NodeRunStatus.done);
  });

  group('a tool that runs with no AI', () {
    const schema = {
      'type': 'object',
      'properties': {
        'q': {'type': 'string'},
        'count': {'type': 'integer'},
      },
      'required': ['q'],
    };
    late World w;
    late FakeSession s;
    Future<RunResult> go({ToolLimits limits = const ToolLimits()}) => runGraph(
      graph: w.editor.graph,
      types: w.types,
      connectionById: (_) => null,
      approvals: w.approvals,
      approve: (a) async {
        w.approved.add(a);
        return true;
      },
      stop: w.stop,
      toolLimits: limits,
      servers: ServerAccess(
        library: w.library,
        open: (_) async => s,
        ask: (a, _) async {
          w.asked.add(a);
          return w.yes;
        },
        problem: (_) => null,
      ),
      onNode: (id, s) => (w.states[id] ??= []).add(s),
    );
    void make({bool reads = true, Map<String, Object?> set = const {}}) {
      w = World(
        server: ToolServer(
          id: 'docs',
          name: 'Docs',
          kind: 'other',
          address: 'https://example.com/mcp',
          label: DataLabel.public,
          readOnly: reads,
        ),
        tools: [
          known('look', reads: reads),
          known('other'),
        ],
      );
      s = _Schema(w.tools, (n, a) async => ToolAnswer('$n: $a'), schema);
      expect(
        w.editor.apply([
          const RemoveItems(nodes: ['n2', 'n3', 'n5']),
          AddNode(
            mcpToolNodeTypeId,
            const CanvasPoint(0, 0),
            settings: {
              'server': 'docs',
              'tools': {'look': digest('a')},
              ...set,
            },
          ),
          const AddLink(SocketRef('n1', 'text'), SocketRef('n6', 'text')),
          const AddLink(SocketRef('n6', 'text'), SocketRef('n4', 'text')),
        ]).problems,
        isEmpty,
      );
    }

    test('text goes in where the tool wants it, and comes out', () async {
      make(set: {'more': '{"count": 5}'});
      final r = await go();
      expect(r.outcome, RunOutcome.done, reason: r.message);
      expect(s.calls.single, ('look', '{"count":5,"q":"Question"}'));
      expect(w.output, 'look: {count: 5, q: Question}');
      expect(s.closed, isTrue);
      expect(w.approved.single.single.who.name, 'Docs');
      expect(w.states['n6']!.last.label, DataLabel.public);
    });

    test('it says what is wrong before or instead of a call', () async {
      make(set: {'more': '[1]'});
      var r = await go();
      expect(r.outcome, RunOutcome.cantRun);
      expect(r.message, contains('not a JSON object'));

      make(
        set: {
          'tools': {'look': digest('a'), 'other': digest('a')},
        },
      );
      r = await go();
      expect(r.message, contains('Tick only one'));

      make(set: {'field': 'count'});
      r = await go();
      expect(r.outcome, RunOutcome.failed);
      expect(w.states['n6']!.last.message, contains('integer'));

      make(set: {'more': '{"q": "mine"}', 'field': ''});
      r = await go();
      // Only "count" is open then, so the text would go there.
      expect(w.states['n6']!.last.message, contains('integer'));
      expect(s.calls, isEmpty);
      expect(s.closed, isTrue);
    });

    test('a change asks first, and a no ends the run', () async {
      make(reads: false);
      w.yes = false;
      final r = await go();
      expect(w.asked.single.args, {'q': 'Question'});
      expect(r.outcome, RunOutcome.failed);
      expect(w.states['n6']!.last.message, contains('You said no'));
      expect(s.calls, isEmpty);
      w.yes = true;
      expect((await go()).outcome, RunOutcome.done);
    });

    test('a failed answer ends the run, and Stop ends the call', () async {
      make();
      s = _Schema(
        w.tools,
        (_, _) async => const ToolAnswer('no page', failed: true),
        schema,
      );
      var r = await go();
      expect(r.outcome, RunOutcome.failed);
      expect(w.states['n6']!.last.message, 'The tool failed: no page');
      s = _Schema(w.tools, (_, _) {
        scheduleMicrotask(w.stop.stop);
        return Completer<ToolAnswer>().future;
      }, schema);
      r = await go();
      expect(r.outcome, RunOutcome.stopped);
      expect(w.states['n6']!.last.status, NodeRunStatus.stopped);
    });

    test('only the owner ticks it', () {
      make();
      final r = w.editor.apply([
        AddNode(
          mcpToolNodeTypeId,
          const CanvasPoint(0, 0),
          settings: {
            'server': 'docs',
            'tools': {'other': digest('a')},
          },
        ),
      ], author: const Author.mcp('X'));
      expect(r.problems.single.code, 'owner_only');
    });
  });
}

class _Schema extends FakeSession {
  _Schema(super.tools, super.answers, this.schema);
  final Map<String, Object?> schema;
  @override
  List<OfferedTool> get offered => [
    for (final t in tools) OfferedTool(t, '', schema),
  ];
}
