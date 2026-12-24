import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/chat_desk.dart';
import 'package:dihuang_studio/chat_library.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'run_test.dart' show FakeChat, fakeKey, localEngine, paidService;

/// Sending, stopping and trying again, without a screen: most with a pretend
/// chat call, the last ones over real sockets on this machine.
void main() {
  late MemoryStorage disk;
  late DateTime now;
  late ConnectionLibrary connections;
  late SettingsStore settings;
  late FakeChat chat;
  late List<List<ApprovalAsk>> asked;
  late bool yes;
  late ChatDesk desk;
  Map<String, int> context = {};

  ChatDesk make({
    ChatCall? call,
    Duration keepEvery = const Duration(seconds: 5),
  }) {
    final library = ChatLibrary(disk, clock: () => now);
    return ChatDesk(
      library: library,
      connections: connections,
      settings: settings,
      approvals: RunApprovals(),
      approve: (asks) async {
        asked.add(asks);
        return yes;
      },
      chat: call ?? chat.call,
      readEnvironment: (name) => name == 'PAID_API_KEY' ? fakeKey : null,
      contextOf: (c) => context[c.model],
      wait: (_) async {},
      keepEvery: keepEvery,
    );
  }

  setUp(() {
    disk = MemoryStorage();
    now = DateTime(2026, 12, 24, 9);
    connections = ConnectionLibrary()..add(localEngine, localAnyHost: false);
    settings = SettingsStore(coreSettings);
    chat = FakeChat();
    asked = [];
    yes = true;
    context = {};
    desk = make();
    addTearDown(() => desk.dispose());
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);
  List<String> sent([int call = -1]) => [
    for (final m
        in chat.calls[call < 0 ? chat.calls.length - 1 : call].$2.messages)
      '${m.role}: ${m.content}',
  ];

  test('a follow-up sends the chat so far, and names it', () async {
    final id = desk.current.id;
    expect(await desk.send(id, ' Name one planet. '), isTrue);
    expect(desk.current.name, 'Name one planet.');
    expect(desk.liveOf(id), isNotNull);
    chat.piece('Ma');
    expect(desk.liveOf(id)!.text, 'Ma');
    chat.answer('Mars.', thinking: 'Pick one.');
    await settle();
    expect(desk.liveOf(id), isNull);
    final r = desk.current.messages.last;
    expect((r.text, r.thinking), ('Mars.', 'Pick one.'));
    expect((r.connection, r.model), ('Engine on this PC', 'small-model'));
    await desk.send(id, 'How big is it?');
    expect(sent(), [
      'user: Name one planet.',
      'assistant: Mars.',
      'user: How big is it?',
    ]);
    chat.answer('Half of Earth.');
    await settle();
    expect(
      SavedChat.fromText(id, disk.chats[id]!).toJson(),
      desk.current.toJson(),
    );
  });

  test('two chats at once: each reply goes to its own', () async {
    final answers = <String, Completer<ChatResult>>{};
    desk.dispose();
    desk = make(
      call:
          (
            c,
            request, {
            limits = const ChatLimits(),
            readEnvironment,
            onPiece,
            stop,
          }) {
            final q = request.messages.last.content;
            stop!.whenStopped.then(
              (_) => answers[q]!.complete(
                const ChatResult.failed('stopped', 'Stopped.', content: 'Par'),
              ),
            );
            return (answers[q] = Completer()).future;
          },
    );
    final a = desk.current.id;
    await desk.send(a, 'A');
    desk.create();
    final b = desk.current.id;
    expect(b, isNot(a));
    now = now.add(const Duration(seconds: 1));
    await desk.send(b, 'B');
    expect(desk.liveOf(a), isNotNull);
    expect(desk.liveOf(b), isNotNull);
    answers['A']!.complete(const ChatResult.ok(content: 'for a'));
    await settle();
    expect(desk.library.byId(a)!.messages.last.text, 'for a');
    expect(desk.liveOf(b), isNotNull);
    desk.stop(b);
    await settle();
    final last = desk.library.byId(b)!.messages.last;
    expect((last.text, last.problemCode), ('Par', 'stopped'));
  });

  test('a second send while a reply comes in does nothing', () async {
    final id = desk.current.id;
    await Future.wait([desk.send(id, 'One'), desk.send(id, 'One')]);
    expect(await desk.send(id, 'Two'), isFalse);
    expect(chat.calls, hasLength(1));
    expect(desk.current.messages, hasLength(1));
    chat.answer('ok');
    await settle();
  });

  test('a failed reply is kept with its reason, and tried again', () async {
    final id = desk.current.id;
    await desk.send(id, 'Hi');
    chat.finish(const ChatResult.failed('not_running', 'Nothing answered.'));
    await settle();
    expect(desk.current.messages.last.problem, 'Nothing answered.');
    expect(desk.canTryAgain(desk.current), isTrue);
    expect(await desk.tryAgain(id), isTrue);
    expect(desk.current.messages, hasLength(1));
    expect(desk.canTryAgain(desk.current), isFalse);
    chat.answer('Hello.');
    await settle();
    expect([for (final m in desk.current.messages) m.text], ['Hi', 'Hello.']);
    expect(desk.canTryAgain(desk.current), isFalse);
  });

  test('a paid message asks first; No sends nothing and keeps it', () async {
    connections.add(paidService, localAnyHost: false);
    final id = desk.current.id;
    desk.pick(id, 'paid', '');
    yes = false;
    expect(await desk.send(id, 'Hi'), isFalse);
    expect(asked.single.single.reasons, {
      AskReason.costsMoney,
      AskReason.leavesPc,
    });
    expect(chat.calls, isEmpty);
    expect(desk.current.messages, isEmpty);
    expect(desk.noticeOf(id), 'Cancelled. Nothing was sent.');
    yes = true;
    expect(await desk.send(id, 'Hi'), isTrue);
    expect(desk.noticeOf(id), isNull);
    chat.answer('Hello');
    await settle();
    // Every paid message asks, as Settings says, and so does Try again.
    await desk.send(id, 'More');
    expect(asked, hasLength(3));
    expect(asked.last.single.reasons, {AskReason.costsMoney});
    chat.finish(const ChatResult.failed('busy', 'Busy.'));
    await settle();
    await desk.tryAgain(id);
    expect(asked, hasLength(4));
    chat.answer('ok');
    await settle();
    settings.change('runs.cost_ask', 'once_per_session', author: Author.owner);
    await desk.send(id, 'And');
    expect(asked, hasLength(4));
    chat.answer('ok');
    await settle();
  });

  test('what can\'t be sent says why, and nothing leaves', () async {
    final id = desk.current.id;
    Future<String?> why(String text) async {
      expect(await desk.send(id, text), isFalse);
      expect(chat.calls, isEmpty);
      expect(desk.current.messages, isEmpty);
      return desk.noticeOf(id);
    }

    expect(await desk.send(id, '  \n '), isFalse);
    expect(desk.noticeOf(id), isNull);
    expect(await why('My key is $fakeKey'), contains('looks like a key'));
    connections.change(
      localEngine.copyWith(enabled: false),
      localAnyHost: false,
    );
    expect(await why('Hi'), contains('is switched off'));
    connections.change(localEngine.copyWith(model: ''), localAnyHost: false);
    expect(await why('Hi'), contains('no model picked'));
    connections.change(localEngine, localAnyHost: false);
    context = {'small-model': 100};
    expect(await why('word ' * 200), contains('longer than small-model'));
    connections.remove('local');
    expect(await why('Hi'), contains('is gone. Pick another model'));
    desk.pick(id, '', '');
    expect(await why('Hi'), 'Pick a model first.');
    expect(disk.chats[id] ?? '', isNot(contains(fakeKey)));
  });

  test('a key in a reply, a name or a stopped reply is never kept', () async {
    final id = desk.current.id;
    await desk.send(id, 'Make up a key');
    chat.answer('Like $fakeKey', thinking: fakeKey);
    await settle();
    expect(desk.current.messages.last.text, 'Like •••');
    expect(desk.rename(id, 'About $fakeKey'), 'This looks like a key.');
    expect(disk.chats[id], isNot(contains(fakeKey)));
    expect(SavedChat.fromText(id, disk.chats[id]!).name, 'Make up a key');
  });

  test('an agent lists and renames chats only when it may', () async {
    const agent = Author.mcp('claude-code');
    final id = desk.current.id;
    await desk.send(id, 'Plan the trip to Penang');
    Future<ToolResult> call(
      String name,
      Map<String, Object?> args, [
      Author by = agent,
    ]) => desk.tools.call(name, args, author: by);
    expect((await call('list_chats', {})).code, 'chats_off');
    expect(
      (await call('rename_chat', {'id': id, 'title': 'Mine'})).code,
      'chats_off',
    );
    // An agent can't open them by itself.
    expect(
      settings.change('chat.agent_access', true, author: agent).status,
      'needs_owner',
    );
    settings.change('chat.agent_access', true, author: Author.owner);
    final was = desk.current.updated;
    // While its reply comes in, which then goes to the same chat.
    final r = await call('rename_chat', {'id': id, 'title': 'Penang'});
    expect(r.data!['title_before'], 'Plan the trip to Penang');
    expect(desk.current.updated, was);
    chat.answer('Take the train.');
    await settle();
    final kept = SavedChat.fromText(id, disk.chats[id]!);
    expect(kept.name, 'Penang');
    expect(kept.agentRename!.by, agent);
    expect(kept.messages.last.text, 'Take the train.');
    // An agent inside the app uses the same tools without MCP.
    const inside = Author.builder('n3');
    await call('rename_chat', {'id': id, 'title': 'Trip'}, inside);
    expect(desk.renamedByAgents.single.agentRename!.by, inside);
    desk.undoRename(id);
    expect(desk.current.name, 'Plan the trip to Penang');
    expect(desk.renamedByAgents, isEmpty);
    await call('rename_chat', {'id': id, 'title': 'Trip'});
    desk.keepRename(id);
    expect(desk.current.name, 'Trip');
    expect(desk.renamedByAgents, isEmpty);
    // A deleted chat isn't there for an agent.
    desk.remove(id);
    expect(
      (await call('rename_chat', {'id': id, 'title': 'Back'})).code,
      'no_chat',
    );
  });

  test('a long chat leaves out its start and says how much', () async {
    settings.change('chat.send_tokens', 500, author: Author.owner);
    final id = desk.current.id;
    for (var i = 0; i < 5; i++) {
      await desk.send(id, 'q$i ${'x' * 500}');
      chat.answer('a$i');
      await settle();
    }
    expect(sent().first, startsWith('user: q3'));
    expect(desk.current.messages.last.leftOut, 6);
  });

  test('a chat has its own model and settings; the connection keeps its '
      'own', () async {
    final id = desk.current.id;
    desk.pick(id, 'local', 'big-model');
    desk.setModelSetting(id, longestReplyId, 200);
    desk.setInstructions(id, 'Be brief.');
    await desk.send(id, 'Hi');
    final (c, request) = chat.calls.single;
    expect((c.model, request.maxTokens), ('big-model', 200));
    expect(sent().first, 'system: Be brief.');
    expect(connections.byId('local')!.model, 'small-model');
    chat.answer('ok');
    await settle();
    // Another kind of server has other settings, so they don't go along.
    connections.add(
      Connection(
        id: 'else',
        name: 'Else',
        engine: 'another',
        hosted: false,
        baseUrl: 'http://127.0.0.1:9',
        models: localEngine.models,
        model: 'm',
      ),
      localAnyHost: false,
    );
    desk.pick(id, 'else', '');
    expect(desk.current.modelSettings, isEmpty);
    // A new chat starts with the model of the one that was open.
    desk.create();
    expect(desk.current.connection, 'else');
  });

  test('deleting a chat stops its reply; Undo brings back what came', () async {
    final id = desk.current.id;
    await desk.send(id, 'Hi');
    desk.remove(id);
    await settle();
    expect(desk.library.byId(id), isNull);
    expect(desk.current.isEmpty, isTrue);
    await desk.library.flush();
    expect(disk.chats, isEmpty);
    desk.undoRemove();
    expect(desk.current.id, id);
    expect(desk.current.messages.last.problemCode, 'stopped');
    await desk.library.flush();
    expect(disk.chats.keys, [id]);
  });

  test('a reply on its way is on disk before it ends', () async {
    desk.dispose();
    desk = make(keepEvery: const Duration(milliseconds: 20));
    final id = desk.current.id;
    await desk.send(id, 'Tell me');
    chat.piece('Once upon');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    // The app stops here: what a new start finds.
    final found = SavedChat.fromText(id, disk.chats[id]!);
    expect(found.messages.last.text, 'Once upon');
    expect(found.messages.last.problem, contains('The app closed'));
    expect(desk.current.messages, hasLength(1), reason: 'not on screen twice');
    // Closing the app stops the reply and keeps what came.
    await desk.finish();
    expect(desk.answering, isFalse);
    expect(
      SavedChat.fromText(id, disk.chats[id]!).messages.last.problemCode,
      'stopped',
    );
  });

  group('over a real socket', () {
    late HttpServer server;
    late List<(String?, Map<String, Object?>)> got;
    late Future<void> Function(HttpResponse r) answer;

    void line(HttpResponse r, Object json) =>
        r.write('data: ${jsonEncode(json)}\n\n');
    Object delta(String text) => {
      'choices': [
        {
          'index': 0,
          'delta': {'content': text},
        },
      ],
    };

    setUp(() async {
      got = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((q) async {
        final body = await utf8.decoder.bind(q).join();
        got.add((
          q.headers.value('authorization'),
          jsonDecode(body) as Map<String, Object?>,
        ));
        q.response
          ..headers.contentType = ContentType('text', 'event-stream')
          ..bufferOutput = false;
        try {
          await answer(q.response);
          await q.response.close();
        } on Object {
          // The app hung up, as Stop does.
        }
      });
      addTearDown(() => server.close(force: true));
      connections = ConnectionLibrary()
        ..add(
          localEngine.copyWith(baseUrl: 'http://127.0.0.1:${server.port}'),
          localAnyHost: false,
        );
      desk.dispose();
      desk = make(call: streamChat);
    });

    Future<void> done(String id) async {
      while (desk.liveOf(id) != null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('two turns stream in, with the counts the server gave', () async {
      answer = (r) async {
        line(r, delta('Mars'));
        line(r, delta('.'));
        line(r, {
          'choices': [
            {'index': 0, 'delta': <String, Object?>{}, 'finish_reason': 'stop'},
          ],
          'usage': {'prompt_tokens': 12, 'completion_tokens': 3},
        });
        r.write('data: [DONE]\n\n');
      };
      final id = desk.current.id;
      await desk.send(id, 'One planet?');
      await done(id);
      await desk.send(id, 'Again?');
      await done(id);
      final m = desk.current.messages;
      expect(
        [for (final x in m) x.text],
        ['One planet?', 'Mars.', 'Again?', 'Mars.'],
      );
      expect((m.last.counts.input, m.last.counts.output), (12, 3));
      expect(got.last.$2['messages'], [
        {'role': 'user', 'content': 'One planet?'},
        {'role': 'assistant', 'content': 'Mars.'},
        {'role': 'user', 'content': 'Again?'},
      ]);
      expect(got.last.$1, isNull, reason: 'a server on this PC gets no key');
    });

    test('Stop hangs up at once and keeps what has arrived', () async {
      answer = (r) async {
        line(r, delta('Half a '));
        await r.flush();
        await Future<void>.delayed(const Duration(seconds: 20));
      };
      final id = desk.current.id;
      await desk.send(id, 'Long story');
      while (desk.liveOf(id)!.text.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      desk.stop(id);
      await done(id).timeout(const Duration(seconds: 2));
      final last = desk.current.messages.last;
      expect((last.text, last.problemCode), ('Half a ', 'stopped'));
    });

    test(
      'a server that isn\'t running, and one that refuses the key',
      () async {
        answer = (r) async {
          r.statusCode = 401;
          r.write('{"error":{"message":"no"}}');
        };
        final id = desk.current.id;
        await desk.send(id, 'Hi');
        await done(id);
        expect(desk.current.messages.last.problemCode, 'key_refused');
        await server.close(force: true);
        await desk.tryAgain(id);
        await done(id);
        expect(desk.current.messages, hasLength(2));
        expect(desk.current.messages.last.problemCode, 'not_running');
      },
    );
  });
}
