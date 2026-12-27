import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/chat_desk.dart';
import 'package:dihuang_studio/chat_library.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'run_test.dart' show FakeChat, fakeKey, localEngine, paidService;

/// Tools in chats, without a screen: a pretend model and a pretend server.
final _look = KnownTool(name: 'look', readOnly: true, digest: 'a' * 64);
final _save = KnownTool(name: 'save', readOnly: false, digest: 'b' * 64);

class _Session implements ToolSession {
  _Session(this.world);
  final _World world;

  @override
  List<OfferedTool> get offered => [
    for (final t in [_look, _save])
      OfferedTool(t, 'About ${t.name}', const {'type': 'object'}),
  ];

  @override
  Future<ToolAnswer> call(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) async {
    world.used.add(name);
    world.onDisk.add(world.disk.chats.values.lastOrNull ?? '');
    return world.answer(name);
  }

  @override
  Future<void> close() async => world.closed++;
}

final _openPage = KnownTool(
  name: 'open_page',
  readOnly: true,
  digest: 'c' * 64,
);
final _readPage = KnownTool(
  name: 'read_page',
  readOnly: true,
  digest: 'd' * 64,
);

/// A pretend browser, on whatever page it is told to open.
class _Browser implements ToolSession, SiteSession {
  String page = '';
  final done = <String>[];
  Map<String, Object?> _args = const {};

  @override
  List<OfferedTool> get offered => [
    for (final t in [_openPage, _readPage])
      OfferedTool(t, t.name, const {'type': 'object'}),
  ];

  @override
  Future<SiteTarget> describe(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) async {
    _args = args;
    return SiteTarget(token: name, page: page, frame: page);
  }

  @override
  Future<SiteAnswer> act(
    String token, {
    required Duration time,
    StopSignal? stop,
  }) async {
    done.add(token);
    page = _args['address'] as String? ?? page;
    return SiteAnswer('Words of $page', page: page);
  }

  @override
  Future<ToolAnswer> call(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) => throw StateError('the rules were passed by');

  @override
  Future<void> close() async {}
}

class _World {
  _World({
    DataLabel label = DataLabel.private,
    bool online = false,
    List<Connection>? models,
  }) {
    for (final c in models ?? [localEngine]) {
      connections.add(c, localAnyHost: false);
    }
    servers.add(
      ToolServer(
        id: 'store',
        name: 'Store',
        kind: 'other',
        address: online ? 'https://example.com/mcp' : 'http://127.0.0.1:9/mcp',
        readOnly: false,
        label: label,
        tools: [_look, _save],
      ),
      localAnyHost: false,
    );
  }

  final disk = MemoryStorage();
  final connections = ConnectionLibrary();
  final servers = ServerLibrary();
  final settings = SettingsStore(coreSettings);
  final chat = FakeChat();
  final asked = <List<ApprovalAsk>>[];
  final used = <String>[];

  /// The chat's file at the moment each tool was used.
  final onDisk = <String>[];
  var closed = 0;
  int? context;

  /// What the disk makes of the server now.
  String? diskProblem;

  /// What happens while the owner is asked.
  void Function()? onAsk;
  Future<ToolAnswer> Function(String name) answer = (n) async =>
      ToolAnswer('$n: three rows');

  late final desk = ChatDesk(
    library: ChatLibrary(disk, clock: () => DateTime(2026, 12, 25, 9)),
    connections: connections,
    settings: settings,
    approvals: RunApprovals(),
    approve: (asks) async {
      asked.add(asks);
      onAsk?.call();
      return true;
    },
    chat: chat.call,
    readEnvironment: (name) => name == 'PAID_API_KEY' ? fakeKey : null,
    contextOf: (_) => context,
    wait: (_) async {},
    servers: ServerAccess(
      library: servers,
      open: (s) async => s.id == 'browser' ? _Browser() : _Session(this),
      ask: (_, _) => throw StateError('a chat asks in the chat'),
      problem: (_) => diskProblem,
    ),
  );

  String get id => desk.current.id;
  SavedMessage get last => desk.current.messages.last;
  LiveReply get live => desk.liveOf(id)!;

  void tick(KnownTool t, {bool on = true}) =>
      desk.setTool(id, 'store', t, on: on);

  /// The model asks for [tool].
  Future<void> uses(
    String tool, {
    String says = '',
    int tokens = 10,
    String args = '{"q":"x"}',
  }) async {
    chat.finish(
      ChatResult.ok(
        content: says,
        inputTokens: tokens,
        outputTokens: 1,
        toolCalls: [ChatToolCall('same', tool, args)],
      ),
    );
    await settle();
  }

  Future<void> says(String text) async {
    chat.finish(ChatResult.ok(content: text, inputTokens: 30, outputTokens: 2));
    await settle();
  }
}

Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

_World _made(_World w) {
  addTearDown(() => w.desk.dispose());
  return w;
}

void main() {
  test('a chat without tools sends none, and stays a plain file', () async {
    final w = _made(_World());
    await w.desk.send(w.id, 'Hi');
    expect(w.chat.calls.single.$2.tools, isEmpty);
    expect(w.chat.calls.single.$2.messages.single.role, 'user');
    await w.says('Hello');
    expect(w.last.steps, isEmpty);
    expect(jsonDecode(w.disk.chats[w.id]!)['version'], 1);
  });

  test('a tool is used, shown live and kept with the reply', () async {
    final w = _made(_World())..tick(_look);
    await w.desk.send(w.id, 'How many?');
    await settle();
    expect(w.chat.calls.single.$2.tools.single.name, 'look');
    expect(w.chat.calls.single.$2.messages.first.content, contains(toolRules));
    final gate = Completer<ToolAnswer>();
    w.answer = (_) => gate.future;
    await w.uses('look', says: 'I will look.');
    expect(w.live.steps.single.status, StepStatus.running);
    expect(w.live.steps.single.note, 'I will look.');
    // It was in the chat's file before the tool was used.
    final then = SavedChat.fromText(w.id, w.onDisk.single);
    expect(then.messages.last.steps.single.tool, 'look');
    gate.complete(const ToolAnswer('three rows'));
    await settle();
    await w.says('Three.');
    expect(w.desk.liveOf(w.id), isNull);
    expect((w.last.text, w.last.failed), ('Three.', false));
    expect(w.last.steps.single.returned, 'three rows');
    expect(w.last.label, DataLabel.private);
    expect((w.last.counts.input, w.last.earlier.input), (30, 10));
    expect(w.closed, 1);
    expect(
      SavedChat.fromText(w.id, w.disk.chats[w.id]!).toText(),
      w.desk.current.toText(),
    );
    // The next message builds on it.
    await w.desk.send(w.id, 'And yesterday?');
    await settle();
    expect(w.chat.calls.last.$2.messages.map((m) => m.role), [
      'system',
      'user',
      'assistant',
      'tool',
      'assistant',
      'user',
    ]);
    await w.says('Two.');
  });

  test('a change asks in the chat; each chat has its own question', () async {
    final w = _made(_World())..tick(_save);
    final a = w.id;
    await w.desk.send(a, 'Save it');
    await settle();
    await w.uses('save');
    expect(w.used, isEmpty);
    expect(w.live.ask!.tool.name, 'save');
    var told = 0;
    w.desk.addListener(() => told++);
    w.desk.create();
    expect(w.desk.liveOf(w.id), isNull);
    w.desk.liveOf(a)!.answer(true);
    expect(told, greaterThan(1), reason: 'the list of chats shows it too');
    await settle();
    expect(w.used, ['save']);
    w.desk.open(a);
    expect(w.live.ask, isNull);
    await w.says('Saved.');
    expect(w.last.steps.single.answer, StepAnswer.yes);
  });

  test('a no goes on without the tool', () async {
    final w = _made(_World())..tick(_save);
    await w.desk.send(w.id, 'Save it');
    await settle();
    await w.uses('save');
    w.live.answer(false);
    await settle();
    expect(w.used, isEmpty);
    expect(w.chat.calls.last.$2.messages.last.content, contains('said no'));
    await w.says('Not saved.');
    expect(w.last.steps.single.status, StepStatus.notRun);
    expect(w.last.mayHaveChanged, isFalse);
  });

  test('Stop takes a question away, and nothing was sent', () async {
    final w = _made(_World())..tick(_save);
    await w.desk.send(w.id, 'Save it');
    await settle();
    await w.uses('save');
    w.desk.stop(w.id);
    await settle();
    expect(w.used, isEmpty);
    expect(w.last.problemCode, 'stopped');
    expect(w.last.steps.single.status, StepStatus.notRun);
    expect(w.desk.canTryAgain(w.desk.current), isTrue);
  });

  test(
    'after a change, trying again isn\'t offered, but going on is',
    () async {
      final w = _made(_World())..tick(_save);
      await w.desk.send(w.id, 'Save it');
      await settle();
      await w.uses('save');
      w.live.answer(true);
      await settle();
      w.chat.finish(const ChatResult.failed('busy', 'Busy.'));
      await settle();
      expect(w.last.problem, 'Busy.');
      expect(w.last.steps.single.status, StepStatus.done);
      expect(w.desk.canTryAgain(w.desk.current), isFalse);
      expect(w.desk.canGoOn(w.desk.current), isTrue);
      w.desk.drafts[w.id] = 'half typed';
      expect(await w.desk.goOn(w.id), isTrue);
      await settle();
      expect(w.desk.drafts[w.id], 'half typed');
      expect(
        w.chat.calls.last.$2.messages.any(
          (m) => m.content == 'save: three rows',
        ),
        isTrue,
      );
      await w.says('It is saved.');
      expect(w.used, ['save'], reason: 'it was done once');
    },
  );

  test('when the rounds run out it says so, and can go on', () async {
    final w = _made(_World())..tick(_look);
    w.settings.change('tools.rounds', 2, author: Author.owner);
    await w.desk.send(w.id, 'Look around');
    await settle();
    await w.uses('look');
    await w.uses('look');
    expect(w.last.problemCode, ChatDesk.roundsUsed);
    expect(w.last.problem, contains('all 2 of its rounds'));
    expect(w.last.steps, hasLength(2));
    expect(w.desk.canTryAgain(w.desk.current), isFalse);
    expect(w.desk.canGoOn(w.desk.current), isTrue);
  });

  test('a paid message says how many calls it can lead to', () async {
    // Public, as a model that takes only public text gets no private tool.
    final w = _made(
      _World(label: DataLabel.public, models: [paidService], online: true),
    )..tick(_look);
    await w.desk.send(w.id, 'Hi');
    await settle();
    expect(w.asked.single.map((a) => (a.who.name, a.calls)), [
      ('Paid service', 8),
      ('Store', 1),
    ]);
    await w.says('Hello');
  });

  test('a private reply isn\'t sent to a model that may not have it', () async {
    final strict = paidService.copyWith(maxLabel: DataLabel.public);
    final w = _made(_World(models: [localEngine, strict]))..tick(_look);
    await w.desk.send(w.id, 'How many?');
    await settle();
    await w.uses('look');
    await w.says('Three.');
    final calls = w.chat.calls.length;
    // Without its tool, so that it is the kept reply that is too private.
    w.tick(_look, on: false);
    w.desk.pick(w.id, 'paid', '');
    expect(await w.desk.send(w.id, 'Sum it up'), isFalse);
    expect(w.desk.noticeOf(w.id), contains('marked private'));
    expect(w.chat.calls, hasLength(calls));
    expect(w.asked, isEmpty, reason: 'nobody is asked for what can\'t go');
  });

  test('a tool too private for the model stops before the model is called', () async {
    final strict = paidService.copyWith(maxLabel: DataLabel.public);
    final w = _made(_World(models: [strict]))..tick(_look);
    expect(await w.desk.send(w.id, 'How many?'), isFalse);
    expect(w.chat.calls, isEmpty);
    expect(w.asked, isEmpty, reason: 'nobody is asked for what can\'t go');
    expect(
      w.desk.noticeOf(w.id),
      'What Store reads counts as private, and Paid service only takes public '
      'text. Pick another model, untick its tools, or change one of the two '
      'labels on the Connections page.',
    );
  });

  test('every reason a tool can\'t be used is known before sending', () async {
    final strict = paidService.copyWith(maxLabel: DataLabel.public);
    final w = _made(_World(models: [strict]))..tick(_look);
    expect(w.desk.toolProblems(w.desk.current).keys, ['store']);
    expect(w.desk.toolProblems(w.desk.current)['store'], hasLength(1));
    w.servers.change(
      w.servers
          .byId('store')!
          .copyWith(
            tools: [
              KnownTool(name: 'look', readOnly: true, digest: 'c' * 64),
              _save,
            ],
          ),
      localAnyHost: false,
    );
    final why = w.desk.toolProblems(w.desk.current)['store']!;
    expect(why, [contains('tick it again'), contains('counts as private')]);
    expect(await w.desk.send(w.id, 'Hi'), isFalse);
    expect(
      w.desk.noticeOf(w.id),
      '${why.first} (and 1 more, under Tools on the right)',
    );
    expect(w.chat.calls, isEmpty);
    w.tick(_look, on: false);
    expect(w.desk.toolProblems(w.desk.current), isEmpty);
  });

  test('a connection that leaves out private text isn\'t warned of', () async {
    final redacts = paidService.copyWith(
      maxLabel: DataLabel.public,
      onExceed: OnExceed.redact,
    );
    final w = _made(_World(models: [redacts]))..tick(_look);
    expect(w.desk.toolProblems(w.desk.current), isEmpty);
  });

  test('sending looks at the disk again, and so does the warning', () async {
    final w = _made(_World())..tick(_look);
    expect(w.desk.toolProblems(w.desk.current), isEmpty);
    w.diskProblem = 'The folder is gone.';
    // Kept for a while, as finding out reads the disk.
    expect(w.desk.toolProblems(w.desk.current), isEmpty);
    var told = 0;
    w.desk.addListener(() => told++);
    expect(await w.desk.send(w.id, 'Hi'), isFalse);
    expect(told, greaterThan(0));
    expect(w.desk.toolProblems(w.desk.current)['store'], [
      'The folder is gone.',
    ]);
    w.diskProblem = null;
    expect(w.desk.toolProblems(w.desk.current), isNotEmpty);
    expect(await w.desk.send(w.id, 'Hi'), isTrue);
    expect(w.desk.toolProblems(w.desk.current), isEmpty);
    await settle();
    await w.says('Hello');
  });

  group('what changes while the owner is asked', () {
    _World world() => _made(
      _World(label: DataLabel.public, models: [paidService], online: true),
    )..tick(_look);

    Future<void> refused(_World w) async {
      expect(await w.desk.send(w.id, 'Hi'), isFalse);
      expect(w.chat.calls, isEmpty);
      expect(w.used, isEmpty);
      expect(w.desk.current.messages, isEmpty);
      expect(w.desk.noticeOf(w.id), contains('nothing was sent'));
    }

    test('a server\'s label is raised', () async {
      final w = world();
      w.onAsk = () => w.servers.change(
        w.servers.byId('store')!.copyWith(label: DataLabel.private),
        localAnyHost: false,
      );
      await refused(w);
    });

    test('a connection\'s label is changed', () async {
      final w = world();
      w.onAsk = () => w.connections.change(
        w.connections.byId('paid')!.copyWith(maxLabel: DataLabel.private),
        localAnyHost: false,
      );
      await refused(w);
    });

    test('a tool is unticked', () async {
      final w = world();
      w.onAsk = () => w.tick(_look, on: false);
      await refused(w);
    });

    test('a tool that isn\'t ticked: it is sent', () async {
      final w = world();
      w.onAsk = () => w.servers.change(
        w.servers.byId('store')!.copyWith(tools: [_look]),
        localAnyHost: false,
      );
      expect(await w.desk.send(w.id, 'Hi'), isTrue);
      await settle();
      await w.says('Hello');
    });

    test('the rounds: the yes covers as many as were asked for', () async {
      final w = world();
      w.settings.change('tools.rounds', 1, author: Author.owner);
      w.onAsk = () =>
          w.settings.change('tools.rounds', 9, author: Author.owner);
      expect(await w.desk.send(w.id, 'Hi'), isTrue);
      await settle();
      expect(w.asked.single.first.calls, 1);
      await w.uses('look');
      expect(w.last.problemCode, ChatDesk.roundsUsed);
      expect(w.chat.calls, hasLength(1));
    });

    test('nothing: it is sent, and asked once', () async {
      final w = world();
      expect(await w.desk.send(w.id, 'Hi'), isTrue);
      await settle();
      await w.says('Hello');
      expect(w.asked, hasLength(1));
    });
  });

  test('text of tools isn\'t kept when the owner says so', () async {
    final w = _made(_World())..tick(_look);
    w.settings.change('chat.keep_tool_text', false, author: Author.owner);
    await w.desk.send(w.id, 'How many?');
    await settle();
    await w.uses('look');
    expect(w.live.steps.single.returned, 'look: three rows');
    await w.says('Three.');
    expect(w.last.steps.single.contentsKept, isFalse);
    for (final text in [w.disk.chats[w.id]!, ...w.onDisk]) {
      expect(text, isNot(contains('three rows')));
    }
  });

  test('a tool that changed or is gone stops the message first', () async {
    final w = _made(_World())..tick(_look);
    w.servers.change(
      w.servers
          .byId('store')!
          .copyWith(
            tools: [
              KnownTool(name: 'look', readOnly: true, digest: 'c' * 64),
              _save,
            ],
          ),
      localAnyHost: false,
    );
    expect(await w.desk.send(w.id, 'Hi'), isFalse);
    expect(w.desk.noticeOf(w.id), contains('tick it again'));
    w.servers.remove('store');
    expect(await w.desk.send(w.id, 'Hi'), isFalse);
    expect(w.desk.noticeOf(w.id), contains('Untick them'));
    expect(w.chat.calls, isEmpty);
    w.tick(_look, on: false);
    expect(w.desk.current.tools, isEmpty);
    expect(await w.desk.send(w.id, 'Hi'), isTrue);
    await w.says('Hello');
  });

  test('a server that can\'t be reached is said in the chat', () async {
    final w = _World();
    final desk = ChatDesk(
      library: ChatLibrary(w.disk),
      connections: w.connections,
      settings: w.settings,
      approvals: RunApprovals(),
      approve: (_) async => true,
      chat: w.chat.call,
      servers: ServerAccess(
        library: w.servers,
        open: (_) async =>
            throw const ServerProblem('not_running', 'Nothing answered.'),
        ask: (_, _) async => true,
        problem: (_) => null,
      ),
    );
    addTearDown(desk.dispose);
    final id = desk.current.id;
    desk.setTool(id, 'store', _look, on: true);
    await desk.send(id, 'Hi');
    await settle();
    expect(desk.current.messages.last.problem, 'Nothing answered.');
    expect(desk.canTryAgain(desk.current), isTrue);
    expect(w.chat.calls, isEmpty);
  });

  test(
    'closing the app in the middle of a change keeps it as unknown',
    () async {
      final w = _made(_World())..tick(_save);
      await w.desk.send(w.id, 'Save it');
      await settle();
      w.answer = (_) async => throw const ServerProblem('stopped', 'Stopped.');
      await w.uses('save');
      w.live.answer(true);
      await settle();
      await w.desk.finish();
      final kept = SavedChat.fromText(w.id, w.disk.chats[w.id]!).messages.last;
      expect(kept.steps.single.status, StepStatus.unknown);
      expect(kept.problemCode, 'stopped');
      expect(w.closed, 1);
    },
  );

  test('a website is asked about in the chat, and a tool of an earlier reply '
      'counts as text from elsewhere', () async {
    const own = 'http://localhost:3000';
    // Public, so that it is where the text came from that counts, and not
    // how private it is.
    final w = _made(_World(label: DataLabel.public));
    w.servers.add(
      ToolServer(
        id: 'browser',
        name: 'Browser',
        kind: 'other',
        address: 'http://127.0.0.1:9/mcp',
        label: DataLabel.public,
        tools: [_openPage, _readPage],
      ),
      localAnyHost: false,
    );
    w.desk
      ..setTool(w.id, 'browser', _openPage, on: true)
      ..setTool(w.id, 'browser', _readPage, on: true);

    /// Opens a page, reads it, and gives back why each was asked.
    Future<List<Set<SiteReason>?>> visit() async {
      await w.desk.send(w.id, 'Look at my app');
      await settle();
      final asked = <Set<SiteReason>?>[];
      for (final (tool, args) in [
        ('open_page', '{"address":"$own"}'),
        ('read_page', '{}'),
      ]) {
        await w.uses(tool, args: args);
        asked.add(w.live.ask?.site!.reasons);
        w.live.answer(true);
        await settle();
      }
      await w.says('Seen.');
      expect(w.last.steps.map((s) => s.status), [
        StepStatus.done,
        StepStatus.done,
      ]);
      return asked;
    }

    expect(await visit(), [
      {SiteReason.newApp},
      null,
    ]);
    w.desk.create();
    w.desk
      ..setTool(w.id, 'browser', _openPage, on: true)
      ..setTool(w.id, 'browser', _readPage, on: true)
      ..setTool(w.id, 'store', _look, on: true);
    await w.desk.send(w.id, 'How many?');
    await settle();
    await w.uses('look');
    await w.says('Three.');
    expect(await visit(), [
      {SiteReason.newApp, SiteReason.otherText},
      {SiteReason.otherText},
    ]);
  });
  test(
    'a yes to one call doesn\'t cover a message that can take more',
    () async {
      final w = _made(
        _World(label: DataLabel.public, models: [paidService], online: true),
      );
      w.settings.change('chat.cost_ask', 'first_message', author: Author.owner);
      Future<int?> asks() async {
        final before = w.asked.length;
        await w.desk.send(w.id, 'Hi');
        await settle();
        await w.says('Hello');
        if (w.asked.length == before) return null;
        return w.asked.last
            .where((a) => a.reasons.contains(AskReason.costsMoney))
            .firstOrNull
            ?.calls;
      }

      expect(await asks(), 1);
      expect(await asks(), isNull);
      w.tick(_look);
      expect(await asks(), 8);
      expect(await asks(), isNull);
      w.settings.change('tools.rounds', 20, author: Author.owner);
      expect(await asks(), 20);
      w.settings.change('tools.rounds', 4, author: Author.owner);
      expect(await asks(), isNull);
      w.tick(_look, on: false);
      expect(await asks(), isNull);
    },
  );

  test('what a tool said long ago still counts for a website', () async {
    final w = _made(_World(label: DataLabel.public))..tick(_look);
    w.settings.change('chat.send_tokens', 500, author: Author.owner);
    w.servers.add(
      ToolServer(
        id: 'browser',
        name: 'Browser',
        kind: 'other',
        address: 'http://127.0.0.1:9/mcp',
        label: DataLabel.public,
        tools: [_openPage, _readPage],
      ),
      localAnyHost: false,
    );
    w.desk.setTool(w.id, 'browser', _openPage, on: true);
    await w.desk.send(w.id, 'How many?');
    await settle();
    await w.uses('look');
    await w.says('Three.');
    await w.desk.send(w.id, 'long ' * 500);
    await settle();
    await w.says('Yes.');
    await w.desk.send(w.id, 'Look at my app');
    await settle();
    expect(w.live.leftOut, greaterThan(0));
    await w.uses('open_page', args: '{"address":"http://localhost:3000"}');
    expect(w.live.ask!.site!.reasons, contains(SiteReason.otherText));
    w.live.answer(false);
    await settle();
    await w.says('No.');
  });

  group('going on tells the model what was done already', () {
    /// A change, then a look, then the model's server fails.
    Future<List<ChatMessage>> goesOn(_World w) async {
      w
        ..tick(_save)
        ..tick(_look)
        ..answer = (n) async => ToolAnswer((n == 'save' ? 's' : 'k') * 20000);
      await w.desk.send(w.id, 'Save it');
      await settle();
      await w.uses('save');
      w.live.answer(true);
      await settle();
      await w.uses('look');
      w.chat.finish(const ChatResult.failed('busy', 'Busy.'));
      await settle();
      expect(await w.desk.goOn(w.id), isTrue);
      await settle();
      final sent = w.chat.calls.last.$2.messages;
      await w.says('It is saved.');
      return sent;
    }

    List<(String, String)> calls(List<ChatMessage> sent) => [
      for (final m in sent)
        for (final c in m.toolCalls)
          (c.name, sent.singleWhere((a) => a.toolCallId == c.id).content),
    ];

    test('when two long answers don\'t both fit', () async {
      final sent = await goesOn(_made(_World()));
      final [save, look] = calls(sent);
      expect(save.$1, 'save');
      expect(save.$2, contains('was done'));
      expect(look, ('look', 'k' * 20000));
      expect(sent.last.content, contains('Go on'));
    });

    test('when the text of tools isn\'t kept', () async {
      final w = _made(_World());
      w.settings.change('chat.keep_tool_text', false, author: Author.owner);
      final sent = await goesOn(w);
      final [save, look] = calls(sent);
      expect((save.$1, look.$1), ('save', 'look'));
      expect(save.$2, contains('was done'));
      expect(look.$2, contains('was done'));
      final text = jsonEncode([for (final m in sent) m.toJson()]);
      expect(text, isNot(contains('kkk')));
      expect(text, isNot(contains('sss')));
      expect(
        sent.expand((m) => m.toolCalls).map((c) => c.arguments),
        everyElement('{}'),
      );
    });
  });

  test('Stop right after the model\'s words keeps them, and once', () async {
    final w = _made(_World())..tick(_save);
    ChatResult words() => ChatResult.ok(
      content: 'I will save it.',
      toolCalls: const [ChatToolCall('c', 'save', '{}')],
    );
    await w.desk.send(w.id, 'Save it');
    await settle();
    w.chat.finish(words());
    w.desk.stop(w.id);
    await settle();
    expect(w.last.problemCode, 'stopped');
    expect(w.last.steps, isEmpty);
    expect(w.last.text, 'I will save it.');
    // Once a step has them, they aren't said again.
    await w.desk.send(w.id, 'Save it');
    await settle();
    w.chat.finish(words());
    await settle();
    w.desk.stop(w.id);
    await settle();
    expect(w.last.steps.single.note, 'I will save it.');
    expect(w.last.text, isEmpty);
  });
}
