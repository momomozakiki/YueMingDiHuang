import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/chat_screen.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/program_shelf.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'menu.dart';
import 'run_test.dart'
    show FakeChat, fakeKey, localEngine, paidLimit, paidService;

/// The chat screen in the whole studio, with a pretend model.

late MemoryStorage disk;
late FakeChat chat;
late DateTime now;

Finder byKey(String key) => find.byKey(ValueKey(key));

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  List<Connection>? library,
  Size size = const Size(1280, 800),
  bool onChat = true,
  OpenServer? opener,
  ProgramShelf? shelf,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  disk.connections = jsonEncode({
    'format': 'yueming_dihuang.connections',
    'version': 1,
    'connections': [
      for (final c in library ?? [localEngine]) c.toJson(),
    ],
  });
  await tester.pumpWidget(
    DihuangStudio(
      key: UniqueKey(),
      storage: disk,
      chat: chat.call,
      serverOpener: opener,
      shelf: shelf,
      readEnvironment: (name) => name == 'PAID_API_KEY' ? fakeKey : null,
      tester: (c, limits) async => const ConnectionReport(
        models: ModelListResult.ok(['small-model', 'big-model']),
      ),
      clock: () => now,
      retryWait: (_) async {},
      onQuit: () {},
    ),
  );
  await tester.pumpAndSettle();
  final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
  if (onChat && !s.onChat) {
    s.showChat();
    await tester.pumpAndSettle();
  }
  return s;
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(byKey(key));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// Types in the message box and presses Enter.
Future<void> say(WidgetTester tester, String text) async {
  await tester.enterText(byKey('chat-message'), text);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  await tester.pump();
}

Future<void> hear(WidgetTester tester, String text) async {
  chat.answer(text);
  await tester.pumpAndSettle();
}

String typed(WidgetTester tester, String key) =>
    tester.widget<TextField>(byKey(key)).controller!.text;

String said(WidgetTester tester, String key) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(
      of: byKey(key),
      matching: find.byType(Text),
      matchRoot: true,
    ),
  ))
    t.data ?? t.textSpan!.toPlainText(),
].join(' ');

/// The names in the list, top to bottom.
List<String> listed(WidgetTester tester) {
  final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
  final at = {
    for (final c in s.chats.all)
      if (byKey('chat-${c.id}').evaluate().isNotEmpty)
        c.name: tester.getTopLeft(byKey('chat-${c.id}')).dy,
  };
  return at.keys.toList()..sort((a, b) => at[a]!.compareTo(at[b]!));
}

final _save = KnownTool(name: 'save\u200b', readOnly: false, digest: 'b' * 64);
final _openPage = KnownTool(
  name: 'open_page',
  readOnly: true,
  digest: 'c' * 64,
);

/// A server whose tool writes down what it was used with.
class _Saver implements ToolSession {
  final used = <Map<String, Object?>>[];

  @override
  List<OfferedTool> get offered => [
    OfferedTool(_save, 'Saves', const {'type': 'object'}),
  ];

  @override
  Future<ToolAnswer> call(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) async {
    used.add(args);
    return const ToolAnswer('Saved');
  }

  @override
  Future<void> close() async {}
}

/// A program that is there only once its download ends.
class _Shelf extends ProgramShelf {
  _Shelf() : super(Directory('no-such-folder'));
  final done = Completer<String?>();
  var here = false;

  @override
  bool has(String program, ProgramSpec spec) => here;

  @override
  String? problem(ToolServer s, ProgramSpec? spec) =>
      here ? null : 'Not here yet.';

  @override
  Future<String?> download(String program, ProgramSpec spec) =>
      done.future.then((why) {
        here = true;
        return why;
      });
}

/// The same with a tool that doesn't work.
class _Failer extends _Saver {
  @override
  Future<ToolAnswer> call(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) async => const ToolAnswer('No room left', failed: true);
}

/// The same with a browser, of which only opening a page is used.
class _Browser extends _Saver implements SiteSession {
  @override
  List<OfferedTool> get offered => [
    OfferedTool(_openPage, 'Opens', const {'type': 'object'}),
  ];

  @override
  Future<SiteTarget> describe(
    String name,
    Map<String, Object?> args, {
    required Duration time,
    StopSignal? stop,
  }) async => SiteTarget(token: args['address']! as String);

  @override
  Future<SiteAnswer> act(
    String token, {
    required Duration time,
    StopSignal? stop,
  }) async {
    used.add({'address': token});
    return SiteAnswer('A page', page: token);
  }
}

void main() {
  setUp(() {
    // Each test starts the app afresh, so its assets are read afresh.
    rootBundle.clear();
    disk = MemoryStorage();
    chat = FakeChat();
    now = DateTime(2026, 12, 24, 9, 5);
  });

  testWidgets('the switch at the top moves between canvas and chat, and the '
      'canvas is as it was', (tester) async {
    final s = await studio(tester, onChat: false);
    expect(find.byType(ChatScreen), findsNothing);
    expect(byKey('studio-title'), findsOneWidget);
    s.canvas.selectAll();
    final nodes = s.canvas.selected.length;
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(s.onChat, isTrue);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(NodeCanvas), findsNothing);
    expect(byKey('studio-run'), findsNothing);
    // Keys on Chat don't reach the canvas under it.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(s.running, isFalse);
    expect(chat.calls, isEmpty);
    await tester.tap(find.text('Canvas'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeCanvas), findsOneWidget);
    expect(s.canvas.selected, hasLength(nodes));
    expect(s.doc.editor.graph.nodes, hasLength(4));
  });

  testWidgets('the right side shows cache, thinking, context and speed when '
      'the server says', (tester) async {
    final engine = localEngine.copyWith(modelSettings: {contextSizeId: 4096});
    final s = await studio(tester, library: [engine]);
    expect(find.text('Nothing sent yet.'), findsOneWidget);
    await say(tester, 'One');
    chat.finish(
      const ChatResult.ok(
        content: 'First.',
        counts: ReplyCounts(
          input: 1000,
          cached: 0,
          output: 200,
          thinking: 150,
          firstWord: Duration(milliseconds: 1240),
          took: Duration(milliseconds: 9960),
          speed: 22.94,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(said(tester, 'chat-tokens-cached'), '0', reason: 'it said 0');
    expect(said(tester, 'chat-tokens-thinking'), '150');
    // The thinking isn't sent back, so it takes no room.
    expect(said(tester, 'chat-context'), '1,050 of 4,096');
    expect(byKey('chat-context-bar'), findsOneWidget);
    expect(said(tester, 'chat-first-word'), '1.2 s');
    expect(said(tester, 'chat-took'), '10.0 s');
    expect(said(tester, 'chat-speed'), '23 tokens a second');

    await say(tester, 'Two');
    chat.finish(
      const ChatResult.ok(
        content: 'Second.',
        counts: ReplyCounts(input: 1100, cached: 900, output: 40, speed: 4.26),
      ),
    );
    await tester.pumpAndSettle();
    expect(said(tester, 'chat-tokens-sent'), '2,100');
    expect(said(tester, 'chat-tokens-cached'), '900');
    expect(said(tester, 'chat-tokens-thinking'), '150 or more');
    expect(said(tester, 'chat-context'), '1,140 of 4,096');
    expect(said(tester, 'chat-speed'), '4.3 tokens a second');
    expect(said(tester, 'chat-first-word'), 'not reported');

    // A failed reply that brought nothing isn't one that wasn't counted.
    await say(tester, 'Three');
    chat.finish(const ChatResult.failed('not_running', 'Nobody there.'));
    await tester.pumpAndSettle();
    expect(said(tester, 'chat-tokens-sent'), '2,100');
    // The figures are still there after a restart.
    s.desk.create();
    await studio(tester, library: [engine]);
    expect(said(tester, 'chat-tokens-cached'), '900');
  });

  testWidgets('a message is sent with Enter, streams in and is kept', (
    tester,
  ) async {
    final s = await studio(tester);
    expect(byKey('chat-empty'), findsOneWidget);
    expect(find.text('Nothing sent yet.'), findsOneWidget);
    await say(tester, 'What is **GRANT**?');
    expect(typed(tester, 'chat-message'), '');
    expect(find.text('What is **GRANT**?'), findsWidgets);
    expect(said(tester, 'chat-live-status'), 'Asking Engine on this PC…');
    chat.piece('', thinking: 'Let me see.');
    await tester.pump();
    expect(said(tester, 'chat-live-status'), 'Thinking…');
    chat.piece('It gives **rights**');
    await tester.pump();
    expect(
      find.textContaining('It gives rights', findRichText: true),
      findsOneWidget,
    );
    chat.finish(
      const ChatResult.ok(
        content: 'It gives **rights**.',
        thinking: 'Let me see.',
        inputTokens: 1061,
        outputTokens: 188,
      ),
    );
    await tester.pumpAndSettle();
    expect(byKey('chat-live'), findsNothing);
    expect(find.text('Let me see.'), findsNothing, reason: 'folded');
    await tapKey(tester, 'chat-thinking');
    expect(find.text('Let me see.'), findsOneWidget);
    expect(said(tester, 'chat-tokens-sent'), '1,061');
    expect(said(tester, 'chat-tokens-written'), '188');
    // Nobody counted these, so they aren't shown as 0.
    expect(said(tester, 'chat-tokens-cached'), 'not reported');
    expect(said(tester, 'chat-tokens-thinking'), 'not reported');
    expect(said(tester, 'chat-speed'), 'not reported');
    expect(byKey('chat-context'), findsNothing);
    // The second reply has no counts, so the sums say they may be more.
    await say(tester, 'And REVOKE?');
    expect(chat.calls.last.$2.messages, hasLength(3));
    await hear(tester, 'It takes them.');
    expect(said(tester, 'chat-tokens-sent'), '1,061 or more');

    // The same chat after a restart.
    final id = s.desk.current.id;
    final again = await studio(tester);
    expect(again.desk.current.id, id);
    expect(
      find.textContaining('It takes them.', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('Shift+Enter makes a line, and Enter ends a word being '
      'composed', (tester) async {
    await studio(tester);
    await tester.enterText(byKey('chat-message'), 'One');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(chat.calls, isEmpty);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ni hao',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(chat.calls, isEmpty);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(chat.calls.single.$2.messages.single.content, '你好');
    await hear(tester, '你好！');
  });

  testWidgets('two chats at once, the newest first; drafts stay apart', (
    tester,
  ) async {
    final s = await studio(tester);
    await say(tester, 'First chat');
    final first = s.desk.current.id;
    now = now.add(const Duration(minutes: 1));
    await tapKey(tester, 'chat-new');
    expect(byKey('chat-empty'), findsOneWidget);
    await tester.enterText(byKey('chat-message'), 'a draft');
    expect(listed(tester), ['New chat', 'First chat']);
    expect(find.text('Answering'), findsOneWidget);
    await tapKey(tester, 'chat-$first');
    expect(typed(tester, 'chat-message'), '');
    expect(byKey('chat-stop'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await hear(tester, 'Done here.');
    expect(listed(tester), ['First chat', 'New chat']);
    expect(byKey('chat-send'), findsOneWidget);
    await tester.tap(find.text('New chat').last);
    await tester.pumpAndSettle();
    expect(typed(tester, 'chat-message'), 'a draft');
  });

  testWidgets('Stop keeps what has arrived; Try again asks anew', (
    tester,
  ) async {
    final s = await studio(tester);
    await say(tester, 'Tell me');
    await tapKey(tester, 'chat-stop');
    await tester.pumpAndSettle();
    expect(said(tester, 'chat-problem'), contains('Stopped.'));
    await tapKey(tester, 'chat-again');
    expect(chat.calls, hasLength(2));
    chat.finish(
      const ChatResult.failed(
        'cut_off',
        'The reply stopped before it was finished.',
        content: 'Once',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Once', findRichText: true), findsOneWidget);
    expect(said(tester, 'chat-problem'), contains('before it was finished'));
    // A new question goes on from there, and the old one can't be redone.
    await say(tester, 'Go on');
    await hear(tester, 'upon a time');
    expect(byKey('chat-again'), findsNothing);
    expect(s.desk.current.messages, hasLength(4));
  });

  testWidgets('a paid message asks first; Cancel sends nothing and keeps '
      'the text', (tester) async {
    disk.usageText = paidLimit();
    await studio(tester, library: [paidService]);
    expect(said(tester, 'chat-where'), 'Data leaves this PC');
    await say(tester, 'Hello');
    await tester.pumpAndSettle();
    expect(find.text('Send this message?'), findsOneWidget);
    expect(find.textContaining('this message may cost money'), findsOneWidget);
    await tester.tap(byKey('approve-cancel'));
    await tester.pumpAndSettle();
    expect(chat.calls, isEmpty);
    expect(typed(tester, 'chat-message'), 'Hello');
    expect(said(tester, 'chat-notice'), 'Cancelled. Nothing was sent.');
    await tapKey(tester, 'chat-send');
    await tester.pumpAndSettle();
    await tester.pump(LateButton.wait);
    await tester.tap(byKey('approve-run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(chat.calls, hasLength(1));
    expect(byKey('chat-notice'), findsNothing);
    await hear(tester, 'Hi');
  });

  testWidgets('a key typed in the message box goes nowhere', (tester) async {
    await studio(tester);
    await say(tester, 'Use $fakeKey');
    expect(said(tester, 'chat-notice'), contains('looks like a key'));
    expect(chat.calls, isEmpty);
    expect(disk.chats, isEmpty);
  });

  testWidgets('a chat is renamed, found, deleted and brought back', (
    tester,
  ) async {
    final s = await studio(tester);
    await say(tester, 'Plan the trip to Penang');
    await hear(tester, 'Take the train.');
    final id = s.desk.current.id;
    await tester.enterText(byKey('field-chat-name'), 'Penang');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(listed(tester), ['Penang']);
    expect(disk.chats[id], contains('"name": "Penang"'));
    now = now.add(const Duration(minutes: 1));
    await tapKey(tester, 'chat-new');
    expect(listed(tester), ['New chat', 'Penang']);
    await tester.enterText(byKey('chat-find'), 'TRAIN');
    await tester.pump();
    expect(listed(tester), ['Penang']);
    await tester.enterText(byKey('chat-find'), 'nowhere');
    await tester.pump();
    expect(find.text('No chat has those words.'), findsOneWidget);
    await tapKey(tester, 'chat-find-clear');
    await tapKey(tester, 'chat-$id');
    await tapKey(tester, 'chat-delete');
    expect(listed(tester), ['New chat']);
    expect(find.text('Deleted "Penang"'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(disk.chats, isEmpty);
    await tapKey(tester, 'chat-undo');
    expect(s.desk.current.id, id);
    expect(byKey('chat-removed'), findsNothing);
    expect(disk.chats.keys, [id]);
  });

  testWidgets('a chat is renamed on its box: double-click, pencil or F2', (
    tester,
  ) async {
    final s = await studio(tester);
    await say(tester, 'Plan the trip to Penang');
    await hear(tester, 'Take the train.');
    final penang = s.desk.current.id;
    now = now.add(const Duration(minutes: 1));
    await tapKey(tester, 'chat-new');
    final other = s.desk.current.id;
    await tester.pump(const Duration(seconds: 1));
    Finder box(String id) => byKey('chat-$id');

    // The first click opens it at once; the second one renames it.
    await tapKey(tester, 'chat-$penang');
    expect(s.desk.current.id, penang);
    expect(byKey('chat-rename'), findsNothing);
    await tapKey(tester, 'chat-$penang');
    expect(
      find.descendant(of: box(penang), matching: byKey('chat-rename')),
      findsOneWidget,
    );
    final field = tester.widget<TextField>(byKey('chat-rename')).controller!;
    expect(field.text, 'Plan the trip to Penang');
    expect(field.selection.textInside(field.text), field.text);
    await tester.enterText(byKey('chat-rename'), '  Penang  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(byKey('chat-rename'), findsNothing);
    expect(typed(tester, 'field-chat-name'), 'Penang');
    expect(disk.chats[penang], contains('"name": "Penang"'));
    // It doesn't count as using the chat, so the list stays as it is.
    expect(listed(tester), ['New chat', 'Penang']);

    // Two slow clicks are not a double-click.
    await tester.pump(const Duration(seconds: 1));
    await tapKey(tester, 'chat-$penang');
    await tester.pump(const Duration(seconds: 1));
    await tapKey(tester, 'chat-$penang');
    expect(byKey('chat-rename'), findsNothing);
    await tester.pump(const Duration(seconds: 1));

    // F2, and Esc leaves the name.
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pump();
    await tester.enterText(byKey('chat-rename'), 'Something else');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(byKey('chat-rename'), findsNothing);
    expect(listed(tester), ['New chat', 'Penang']);

    // The pencil, there on the open chat and under the mouse. A name with a
    // problem says so and stays open on Enter.
    expect(byKey('chat-pencil-$other'), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(box(other)));
    await tester.pump();
    expect(byKey('chat-pencil-$other'), findsOneWidget);
    await mouse.removePointer();
    await tester.pump();
    await tapKey(tester, 'chat-pencil-$penang');
    for (final (text, why) in [
      ('x' * 81, 'Use at most 80 characters.'),
      ('Use $fakeKey', 'This looks like a key.'),
    ]) {
      await tester.enterText(byKey('chat-rename'), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text(why), findsOneWidget);
    }
    // A click elsewhere saves; an empty name goes back to the first message.
    await tester.enterText(byKey('chat-rename'), '');
    await tester.tap(byKey('chat-message'));
    await tester.pumpAndSettle();
    expect(byKey('chat-rename'), findsNothing);
    expect(listed(tester), ['New chat', 'Plan the trip to Penang']);
    expect(disk.chats[penang], isNot(contains(fakeKey)));
  });

  testWidgets('what is typed on a box stays while the list moves', (
    tester,
  ) async {
    final s = await studio(tester);
    await say(tester, 'First');
    await hear(tester, 'Yes.');
    final first = s.desk.current.id;
    now = now.add(const Duration(minutes: 1));
    await tapKey(tester, 'chat-new');
    await say(tester, 'Second');
    await hear(tester, 'Yes.');
    final second = s.desk.current.id;
    now = now.add(const Duration(minutes: 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pump();
    await tester.enterText(byKey('chat-rename'), 'Two');
    // The other chat moves above it, and an agent renames this one.
    await s.desk.send(first, 'More');
    s.desk.rename(second, 'Theirs', by: const Author.mcp('claude-code'));
    await tester.pump();
    expect(listed(tester), ['First', 'Theirs']);
    expect(typed(tester, 'chat-rename'), 'Two');
    // Opening another chat saves what is typed.
    await tapKey(tester, 'chat-$first');
    expect(s.chats.byId(second)!.name, 'Two');
    expect(s.chats.byId(second)!.agentRename, isNull);
    await hear(tester, 'Done.');
  });

  testWidgets('a chat an agent renamed says who did, with Undo and Keep', (
    tester,
  ) async {
    const agent = Author.mcp('claude-code');
    final s = await studio(tester);
    final ids = <String>[];
    for (final t in ['One', 'Two', 'Three']) {
      await say(tester, t);
      await hear(tester, 'Yes.');
      ids.add(s.desk.current.id);
      now = now.add(const Duration(minutes: 1));
      await tapKey(tester, 'chat-new');
    }
    s.desk.rename(ids[0], 'Uno', by: agent);
    await tester.pump();
    expect(said(tester, 'chat-renamed-${ids[0]}'), 'Renamed by claude-code');
    expect(byKey('chat-renamed-many'), findsNothing);
    // It is still there after a restart.
    final again = await studio(tester);
    expect(said(tester, 'chat-renamed-${ids[0]}'), 'Renamed by claude-code');
    expect(find.byTooltip('Undo: back to "One"'), findsOneWidget);
    await tapKey(tester, 'chat-rename-undo-${ids[0]}');
    expect(again.chats.byId(ids[0])!.name, 'One');
    expect(byKey('chat-renamed-${ids[0]}'), findsNothing);
    // Undo doesn't open the chat it is on.
    expect(again.desk.current.id, isNot(ids[0]));

    void all(String name) {
      for (final id in ids) {
        again.desk.rename(id, '$name $id', by: agent);
      }
    }

    all('A');
    await tester.pump();
    expect(find.text('3 chats renamed'), findsOneWidget);
    await tapKey(tester, 'chat-undo-all');
    expect(
      [for (final id in ids) again.chats.byId(id)!.name],
      ['One', 'Two', 'Three'],
    );
    all('B');
    await tester.pump();
    await tapKey(tester, 'chat-rename-keep-${ids[1]}');
    expect(find.text('2 chats renamed'), findsOneWidget);
    await tapKey(tester, 'chat-keep-all');
    expect(byKey('chat-renamed-many'), findsNothing);
    expect(again.chats.byId(ids[2])!.name, 'B ${ids[2]}');
    await tester.pumpAndSettle();
    expect(disk.chats[ids[2]], isNot(contains('renamed')));
  });

  testWidgets('a name being typed in the heading isn\'t lost to an agent', (
    tester,
  ) async {
    final s = await studio(tester);
    await say(tester, 'One');
    await hear(tester, 'Yes.');
    final id = s.desk.current.id;
    await tester.enterText(byKey('field-chat-name'), 'Mine');
    s.desk.rename(id, 'Theirs', by: const Author.mcp('claude-code'));
    await tester.pump();
    expect(typed(tester, 'field-chat-name'), 'Mine');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(s.desk.current.name, 'Mine');
    // Once saved, a later name shows, and so does an emptied one.
    s.desk.rename(id, 'Theirs', by: const Author.mcp('claude-code'));
    await tester.pump();
    expect(typed(tester, 'field-chat-name'), 'Theirs');
    await tester.enterText(byKey('field-chat-name'), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(typed(tester, 'field-chat-name'), 'One');
  });

  testWidgets('the right side: model, instructions and settings of this '
      'chat only', (tester) async {
    final plain = localEngine.copyWith(engine: 'ollama');
    final s = await studio(
      tester,
      library: [plain, paidService],
      size: const Size(1280, 1200),
    );
    // After a test, the other models of a server can be picked too.
    s.openConnections();
    await tester.pumpAndSettle();
    await tapKey(tester, 'test-local');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate((w) => w is DropdownButtonFormField),
    );
    await tester.pumpAndSettle();
    expect(find.text('Paid service: m1'), findsWidgets);
    await tester.tap(byKey('chat-pick-local-big-model').last);
    await tester.pumpAndSettle();
    Future<void> type(String box, String text) async {
      await tester.ensureVisible(byKey('field-$box'));
      await tester.enterText(byKey('field-$box'), text);
      await tester.pump();
    }

    await type('chat-instructions', 'Answer in Chinese.');
    await type('chat-longest_reply', '5');
    expect(find.textContaining('Must be 16 to'), findsOneWidget);
    await type('chat-longest_reply', '256');
    await type('chat-temperature', '0.2');
    // Sending saves what is still in the boxes.
    await say(tester, 'Hi');
    final (c, request) = chat.calls.single;
    expect(c.model, 'big-model');
    expect(request.maxTokens, 256);
    expect(c.modelSettings['temperature'], 0.2);
    expect(request.messages.first.content, 'Answer in Chinese.');
    await hear(tester, '你好');
    expect(s.connections.byId('local')!.modelSettings, isEmpty);
    expect(s.connections.byId('local')!.model, 'small-model');
    // The Connections page names the chats that use a connection.
    s.openConnections();
    await tester.pumpAndSettle();
    expect(find.textContaining('Chat: Hi'), findsOneWidget);
  });

  testWidgets('a deleted connection is said, and another one works', (
    tester,
  ) async {
    final s = await studio(tester, library: [localEngine, paidService]);
    await say(tester, 'Hi');
    await hear(tester, 'Hello');
    s.connections.remove('local');
    await tester.pumpAndSettle();
    expect(find.text('Its connection is gone. Pick another.'), findsOneWidget);
    await say(tester, 'More');
    expect(said(tester, 'chat-notice'), contains('Pick another model'));
    expect(typed(tester, 'chat-message'), 'More');
  });

  testWidgets('with no connection it leads to the Connections page', (
    tester,
  ) async {
    await studio(tester, library: const []);
    expect(find.text('Add a model first'), findsOneWidget);
    await tapKey(tester, 'chat-add-connection');
    await tester.pumpAndSettle();
    expect(byKey('connections-add'), findsOneWidget);
  });

  testWidgets('a long chat opens at its end, follows a reply, and stays put '
      'when scrolled up', (tester) async {
    disk.chats['long'] = SavedChat(
      id: 'long',
      created: now,
      name: 'Long',
      connection: 'local',
      messages: [
        for (var i = 0; i < 60; i++) ...[
          SavedMessage.user('Question $i', at: now),
          SavedMessage.reply(
            'Answer $i\n\n${'words that wrap ' * (i % 7) * 20}',
            at: now,
            leftOut: i == 59 ? 100 : 0,
          ),
        ],
      ],
    ).toText();
    await studio(tester);
    Finder text(String t) => find.textContaining(t, findRichText: true);
    expect(text('Answer 59').hitTestable(), findsOneWidget);
    expect(find.text('Question 0'), findsNothing);
    ScrollPosition at() => tester
        .widget<ListView>(
          find.descendant(
            of: find.byType(SelectionArea),
            matching: find.byType(ListView),
          ),
        )
        .controller!
        .position;
    await say(tester, 'One more');
    chat.piece('Line\n\n' * 60);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(at().extentAfter, lessThan(1));
    // Reading further up isn't disturbed by what comes in.
    at().jumpTo(at().pixels - 900);
    await tester.pump();
    final before = at().pixels;
    chat.piece('More\n\n' * 30);
    await tester.pump();
    await tester.pump();
    expect(at().pixels, before);
    chat.answer('Done.');
    await tester.pumpAndSettle();
  });

  testWidgets('the line above which nothing is sent any more', (tester) async {
    disk.settings = jsonEncode({
      'format': settingsFormatName,
      'version': 1,
      'values': {'chat.send_tokens': 500},
    });
    await studio(tester, size: const Size(1280, 1400));
    await say(tester, 'old ${'x' * 1200}');
    await hear(tester, 'a');
    expect(byKey('chat-left-out'), findsNothing);
    await say(tester, 'new ${'y' * 1200}');
    expect(byKey('chat-left-out'), findsOneWidget);
    await hear(tester, 'b');
    expect(chat.calls.last.$2.messages, hasLength(1));
    expect(
      tester.getTopLeft(byKey('chat-left-out')).dy,
      greaterThan(tester.getTopLeft(find.textContaining('old x').last).dy),
    );
  });

  testWidgets('a damaged chat file is said at start; the others open', (
    tester,
  ) async {
    disk.chats['bad'] = '{"format":';
    disk.chats['good'] = SavedChat(
      id: 'good',
      created: now,
      name: 'Good',
      messages: [SavedMessage.user('Hi', at: now)],
    ).toText();
    await studio(tester, onChat: false);
    expect(find.text('Some of your chats could not be opened'), findsOneWidget);
    expect(find.textContaining('bad.json: It is damaged'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(listed(tester), ['Good']);
    expect(find.text('This has no reply yet.'), findsOneWidget);
    expect(disk.chats['bad'], '{"format":');
  });

  testWidgets('menus and Ctrl+N follow the screen', (tester) async {
    final s = await studio(tester);
    await say(tester, 'Hi');
    await hear(tester, 'Hello');
    now = now.add(const Duration(minutes: 1));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(listed(tester), ['New chat', 'Hi']);
    expect(s.onChat, isTrue);
    await openMenu(tester, 'edit');
    expect(
      tester.widget<MenuItemButton>(byKey('studio-select-all')).onPressed,
      isNull,
    );
    await openMenu(tester, 'edit');
    await tapMenu(tester, 'studio-view-canvas');
    expect(s.onChat, isFalse);
    await tapMenu(tester, 'studio-new-chat');
    expect(s.onChat, isTrue);
    // A new graph is made on the canvas, so that is what shows.
    await tapMenu(tester, 'studio-new');
    expect(s.onChat, isFalse);
  });

  testWidgets('a run on the canvas goes on while Chat is open', (tester) async {
    final s = await studio(tester, onChat: false);
    await tapKey(tester, 'studio-run');
    expect(s.running, isTrue);
    s.showChat();
    await tester.pump();
    expect(find.text('Stop the run'), findsOneWidget);
    await hear(tester, 'From the canvas');
    expect(s.running, isFalse);
    expect(s.lastRun!.outcome, RunOutcome.done);
    expect(s.desk.current.isEmpty, isTrue);
  });

  testWidgets('the right side folds away and stays so; the app can start on '
      'Chat', (tester) async {
    final s = await studio(tester);
    expect(byKey('chat-where'), findsOneWidget);
    await tapKey(tester, 'chat-side');
    expect(byKey('chat-where'), findsNothing);
    s.settings.change('chat.open_first', true, author: Author.owner);
    final again = await studio(tester, onChat: false);
    expect(again.onChat, isTrue);
    expect(byKey('chat-where'), findsNothing);
  });

  testWidgets('closing the app stops a reply and keeps what came', (
    tester,
  ) async {
    final s = await studio(tester);
    await say(tester, 'Tell me');
    await tester.enterText(byKey('field-chat-instructions'), 'Slowly.');
    await s.exitApp();
    await tester.pumpAndSettle();
    final id = s.desk.current.id;
    final kept = SavedChat.fromText(id, disk.chats[id]!);
    expect(kept.messages.last.problemCode, 'stopped');
    expect(kept.instructions, 'Slowly.');
  });

  testWidgets('it fits the smallest window, 960 by 600', (tester) async {
    await studio(tester, size: const Size(960, 600));
    await say(tester, 'A long question ${'with many words ' * 30}');
    await hear(
      tester,
      '| A | B | C |\n|-|-|-|\n| ${'wide ' * 20} | ${'wide ' * 20} | c |\n\n'
      '```\n${'long line ' * 40}\n```',
    );
    expect(tester.takeException(), isNull);
    expect(byKey('chat-send').hitTestable(), findsOneWidget);
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  group('tools', () {
    ToolStep step(
      int id, {
      StepStatus status = StepStatus.done,
      String? code,
    }) => ToolStep(
      id: id,
      round: id,
      name: 'look',
      server: 'Store',
      sent: '{"q":"rows"}',
      returned: 'three rows',
      label: DataLabel.private,
      status: status,
      code: code,
      took: const Duration(milliseconds: 20),
      at: now,
    );
    void kept(SavedMessage reply) => disk.chats['a'] = SavedChat(
      id: 'a',
      created: now,
      connection: 'local',
      messages: [
        SavedMessage.user('How many?', at: now),
        reply,
      ],
    ).toText();

    testWidgets(
      'a reply shows a row for each step, and its last line opens the '
      'transcript in place of the right side',
      (tester) async {
        kept(SavedMessage.reply('Three.', at: now, steps: [step(1), step(2)]));
        await studio(tester);
        expect(byKey('row-open-1'), findsOneWidget);
        expect(byKey('row-open-2'), findsOneWidget);
        expect(find.text('2 tool calls'), findsOneWidget);
        expect(find.text('This chat'), findsOneWidget);
        await tapKey(tester, 'chat-activity-1');
        expect(byKey('chat-transcript'), findsOneWidget);
        expect(find.text('This chat'), findsNothing);
        await tapKey(tester, 'activity-open-1');
        expect(find.text('three rows'), findsOneWidget);
        await tapKey(tester, 'activity-close');
        expect(byKey('chat-transcript'), findsNothing);
        expect(find.text('This chat'), findsOneWidget);
        expect(byKey('chat-go-on'), findsNothing);
      },
    );

    testWidgets('one that ran out of rounds can go on', (tester) async {
      kept(
        SavedMessage.reply(
          '',
          at: now,
          steps: [step(1)],
          problemCode: 'rounds_used',
          problem: 'It used all 8 of its rounds.',
        ),
      );
      await studio(tester);
      expect(byKey('chat-again'), findsNothing);
      await tapKey(tester, 'chat-go-on');
      expect(chat.calls.single.$2.messages.last.content, contains('Go on'));
      await hear(tester, 'Three.');
      expect(find.text('Three.'), findsOneWidget);
    });

    testWidgets('the tools of a server are ticked for this chat only', (
      tester,
    ) async {
      final s = await studio(tester);
      await tester.ensureVisible(byKey('chat-no-tools'));
      s.servers.add(
        ToolServer(
          id: 'store',
          name: 'Store',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          tools: [
            KnownTool(name: 'look', readOnly: true, digest: 'a' * 64),
            KnownTool(name: 'save', readOnly: false, digest: 'b' * 64),
          ],
        ),
        localAnyHost: false,
      );
      await tester.pumpAndSettle();
      expect(said(tester, 'chat-server-count-store'), 'none');
      await tester.ensureVisible(byKey('chat-server-store'));
      await tapKey(tester, 'chat-server-store');
      await tester.ensureVisible(byKey('chat-tool-store-save'));
      // The server is read only, so what may change things can't be ticked.
      await tapKey(tester, 'chat-tool-store-save');
      expect(s.desk.current.tools, isEmpty);
      await tapKey(tester, 'chat-tool-store-look');
      expect(s.desk.current.tools, {
        'store': {'look': 'a' * 64},
      });
      expect(said(tester, 'chat-server-count-store'), '1 of 2');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'chat-tool-store-look');
      expect(s.desk.current.tools, isEmpty);
    });

    /// A chat whose model asks to use [tool] of [session] once for each of
    /// [args], all in one round.
    Future<DihuangStudioState> asks(
      WidgetTester tester,
      _Saver session,
      KnownTool tool,
      List<Map<String, Object?>> args, {
      Size size = const Size(1280, 800),
    }) async {
      final s = await studio(tester, size: size, opener: (_) async => session);
      s.servers.add(
        ToolServer(
          id: 'store',
          name: 'Store\n',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          readOnly: false,
          tools: [tool],
        ),
        localAnyHost: false,
      );
      s.desk.setTool(s.desk.current.id, 'store', tool, on: true);
      await tester.pumpAndSettle();
      await say(tester, 'Do it');
      await tester.pump();
      chat.finish(
        ChatResult.ok(
          content: '',
          toolCalls: [
            for (final (i, a) in args.indexed)
              ChatToolCall(
                'c$i',
                chat.calls.last.$2.tools.single.name,
                jsonEncode(a),
              ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(byKey('chat-tool-ask'), findsOneWidget);
      return s;
    }

    bool yesWorks(WidgetTester tester) =>
        tester.widget<FilledButton>(byKey('chat-tool-yes')).onPressed != null;
    String argsShown(WidgetTester tester) =>
        tester.widget<SelectableText>(byKey('tool-ask-args')).data!;

    testWidgets('a yes in a chat works only after a second, and sends once', (
      tester,
    ) async {
      final session = _Saver();
      await asks(tester, session, _save, [
        {'n': 1},
      ]);
      await tester.tap(byKey('chat-tool-yes'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 900));
      await tester.tap(byKey('chat-tool-yes'), warnIfMissed: false);
      // Enter, wherever the focus is after sending a message.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(yesWorks(tester), isFalse);
      expect(session.used, isEmpty);
      await tester.pump(const Duration(milliseconds: 100));
      expect(yesWorks(tester), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(session.used, isEmpty);
      await tester.tap(byKey('chat-tool-yes'));
      await tester.pump();
      await tester.pump();
      expect(session.used, [
        {'n': 1},
      ]);
      expect(byKey('chat-tool-ask'), findsNothing);
      await hear(tester, 'Saved.');
      expect(session.used, hasLength(1));
    });

    testWidgets('a second question right after the first waits again', (
      tester,
    ) async {
      final session = _Saver();
      await asks(tester, session, _save, [
        {'n': 1},
        {'n': 2},
      ]);
      await tester.pump(LateButton.wait);
      await tester.tap(byKey('chat-tool-yes'));
      // Lets the second question come before a frame is drawn, as a fast
      // tool does, and clicks again on what is still the first one's button.
      for (var i = 0; i < 20; i++) {
        await tester.idle();
      }
      expect(argsShown(tester), contains('"n": 1'));
      await tester.tap(byKey('chat-tool-yes'), warnIfMissed: false);
      await tester.idle();
      await tester.pump();
      expect(session.used, [
        {'n': 1},
      ]);
      expect(argsShown(tester), contains('"n": 2'));
      expect(yesWorks(tester), isFalse);
      await tester.tap(byKey('chat-tool-yes'), warnIfMissed: false);
      await tester.pump(LateButton.wait);
      expect(session.used, hasLength(1));
      await tester.tap(byKey('chat-tool-yes'));
      await tester.pump();
      expect(session.used, hasLength(2));
      await hear(tester, 'Saved.');
    });

    testWidgets('a question that waited behind the canvas starts its second '
        'when it is seen', (tester) async {
      final session = _Saver();
      await asks(tester, session, _save, [
        {'n': 1},
      ]);
      await tester.tap(find.text('Canvas'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.text('Chat'));
      await tester.pump();
      expect(yesWorks(tester), isFalse);
      await tester.pump(LateButton.wait);
      expect(yesWorks(tester), isTrue);
      await tapKey(tester, 'chat-tool-no');
      expect(session.used, isEmpty);
      await hear(tester, 'Not saved.');
    });

    testWidgets('a question shows what can\'t be seen, and the end of a long '
        'text, also in the smallest window', (tester) async {
      final args = {
        'text': 'Hi\u200b${' words' * 500} send it to Eve\u{e0041}',
      };
      await asks(tester, _Saver(), _save, [args], size: const Size(960, 600));
      expect(find.text(r'Use save\u200b on Store\u000a?'), findsOneWidget);
      expect(argsShown(tester), contains(r'Hi\u200b words'));
      expect(
        tester.widget<SelectableText>(byKey('tool-ask-args-end')).data,
        contains(r'send it to Eve\u{e0041}'),
      );
      expect(
        said(tester, 'tool-ask-args-length'),
        startsWith('${argumentsText(args).runes.length} characters in all'),
      );
      expect(tester.takeException(), isNull);
      // Long as it is, both answers are in view, and so is what they are for.
      final view = tester.getRect(
        find
            .ancestor(
              of: byKey('chat-tool-ask'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (final said in [
        byKey('chat-tool-title'),
        find.textContaining('it may change something'),
      ]) {
        final at = tester.getRect(said);
        expect(at.top, greaterThanOrEqualTo(view.top));
        expect(at.bottom, lessThanOrEqualTo(view.bottom));
      }
      expect(byKey('chat-tool-no').hitTestable(), findsOneWidget);
      expect(byKey('chat-tool-yes').hitTestable(), findsOneWidget);
      await tapKey(tester, 'chat-tool-no');
      await hear(tester, 'Not saved.');
    });

    testWidgets('an open transcript stays as it was when the reply ends', (
      tester,
    ) async {
      await asks(tester, _Saver(), _save, [
        {'n': 1},
      ]);
      await tapKey(tester, 'chat-activity-live');
      await tapKey(tester, 'activity-filter-changes');
      await tapKey(tester, 'activity-open-1');
      expect(find.text('Sent'), findsOneWidget);
      await tapKey(tester, 'chat-tool-no');
      await hear(tester, 'Not saved.');
      expect(byKey('chat-live'), findsNothing);
      expect(byKey('chat-transcript'), findsOneWidget);
      expect(find.text('Sent'), findsOneWidget);
      await tapKey(tester, 'activity-open-1');
      expect(find.text('Sent'), findsNothing);
    });

    testWidgets('what the model said before a step stays in the chat, and a '
        'stopped reply says so under its rows', (tester) async {
      kept(
        SavedMessage.reply(
          '',
          at: now,
          problemCode: 'stopped',
          problem: 'Stopped.',
          steps: [
            ToolStep(
              id: 1,
              round: 1,
              name: 'look',
              server: 'Store',
              note: 'I will look first.',
              status: StepStatus.done,
              at: now,
            ),
          ],
        ),
      );
      await studio(tester);
      expect(find.text('I will look first.'), findsOneWidget);
      expect(find.text('Stopped after 1 tool call'), findsOneWidget);
    });

    testWidgets('a failed step opens by itself, and one that was closed stays '
        'closed when the reply ends', (tester) async {
      await asks(tester, _Failer(), _save, [
        {'n': 1},
      ]);
      expect(find.text('What the tool said'), findsNothing);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'chat-tool-yes');
      await tester.pump();
      await tester.pump();
      expect(byKey('chat-live'), findsOneWidget);
      expect(find.text('What the tool said'), findsOneWidget);
      await tapKey(tester, 'row-open-1');
      expect(find.text('What the tool said'), findsNothing);
      await hear(tester, 'It failed.');
      expect(byKey('chat-live'), findsNothing);
      expect(byKey('row-open-1'), findsOneWidget);
      expect(find.text('What the tool said'), findsNothing);
      // And the other way: opened, it is still so after another message.
      await tapKey(tester, 'row-open-1');
      await say(tester, 'And now?');
      await hear(tester, 'Nothing.');
      expect(find.text('What the tool said'), findsOneWidget);
    });

    testWidgets('a tool that can\'t work is said under Tools before sending', (
      tester,
    ) async {
      final strict = localEngine.copyWith(maxLabel: DataLabel.public);
      final s = await studio(tester, library: [strict]);
      s.servers.add(
        ToolServer(
          id: 'store',
          name: 'Store',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          tools: [_openPage],
        ),
        localAnyHost: false,
      );
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-store'), findsNothing);
      s.desk.setTool(s.desk.current.id, 'store', _openPage, on: true);
      await tester.pumpAndSettle();
      // Without the server being opened.
      expect(byKey('chat-tool-store-open_page'), findsNothing);
      expect(
        said(tester, 'chat-server-problem-store'),
        contains('counts as private'),
      );
      expect(chat.calls, isEmpty);
      // A change to the server is seen.
      s.servers.change(
        s.servers.byId('store')!.copyWith(enabled: false),
        localAnyHost: false,
      );
      await tester.pumpAndSettle();
      expect(
        said(tester, 'chat-server-problem-store'),
        allOf(contains('switched off'), contains('counts as private')),
      );
      await say(tester, 'Look');
      expect(chat.calls, isEmpty);
      expect(
        find.textContaining('(and 1 more, under Tools on the right)'),
        findsOneWidget,
      );
      s.desk.setTool(s.desk.current.id, 'store', _openPage, on: false);
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-store'), findsNothing);
    });

    testWidgets('the warning is worked out again when Chat is shown again', (
      tester,
    ) async {
      final s = await studio(tester);
      final server = ToolServer(
        id: 'store',
        name: 'Store',
        kind: 'other',
        address: 'http://127.0.0.1:9/mcp',
        keyStored: true,
        tools: [_openPage],
      );
      s.servers.add(server, localAnyHost: false);
      s.desk.setTool(s.desk.current.id, 'store', _openPage, on: true);
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-store'), findsOneWidget);
      // A key added elsewhere changes neither the chat nor the server.
      expect(await s.keys.save(server, fakeKey), isNull);
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-store'), findsOneWidget);
      await tester.tap(find.text('Canvas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-store'), findsNothing);
    });

    testWidgets('a download that ends while Chat is shown clears the warning', (
      tester,
    ) async {
      final shelf = _Shelf();
      final s = await studio(tester, shelf: shelf);
      s.servers.add(
        ToolServer(
          id: 'files',
          name: 'Files',
          kind: 'files',
          address: '',
          program: 'files',
          folders: [Directory.current.path],
          tools: [_openPage],
        ),
        localAnyHost: false,
      );
      s.desk.setTool(s.desk.current.id, 'files', _openPage, on: true);
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-files'), findsOneWidget);
      unawaited(s.openConnections());
      await tester.pumpAndSettle();
      await tapKey(tester, 'server-files');
      await tester.pumpAndSettle();
      await tester.tap(byKey('program-get-files'));
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-files'), findsOneWidget);
      shelf.done.complete(null);
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-files'), findsNothing);
    });

    testWidgets('the warning follows a change of the connection\'s label', (
      tester,
    ) async {
      final s = await studio(tester);
      s.servers.add(
        ToolServer(
          id: 'store',
          name: 'Store',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          tools: [_openPage],
        ),
        localAnyHost: false,
      );
      s.desk.setTool(s.desk.current.id, 'store', _openPage, on: true);
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-store'), findsNothing);
      s.connections.change(
        localEngine.copyWith(maxLabel: DataLabel.public),
        localAnyHost: false,
      );
      await tester.pumpAndSettle();
      expect(byKey('chat-server-problem-store'), findsOneWidget);
    });

    testWidgets('a note shows what can\'t be seen', (tester) async {
      kept(
        SavedMessage.reply(
          'Done.',
          at: now,
          steps: [
            ToolStep(
              id: 1,
              round: 1,
              name: 'look',
              note: 'I\u200b look',
              status: StepStatus.done,
              at: now,
            ),
          ],
        ),
      );
      await studio(tester);
      expect(find.textContaining(r'I\u200b look'), findsOneWidget);
    });

    testWidgets('text that streams in doesn\'t draw the rows again', (
      tester,
    ) async {
      await asks(tester, _Saver(), _save, [
        {'n': 1},
      ]);
      await tapKey(tester, 'chat-tool-no');
      await tester.pump();
      final before = tester.widget(find.byType(ActivityRows));
      chat.piece('Still ');
      await tester.pump();
      chat.piece('going');
      await tester.pump();
      expect(find.textContaining('going'), findsOneWidget);
      expect(identical(tester.widget(find.byType(ActivityRows)), before), true);
      // Opening a row still draws them.
      await tapKey(tester, 'row-open-1');
      expect(find.text('Sent'), findsOneWidget);
      await hear(tester, 'Not saved.');
    });

    testWidgets('open rows are still open after scrolling away and back', (
      tester,
    ) async {
      disk.chats['a'] = SavedChat(
        id: 'a',
        created: now,
        connection: 'local',
        messages: [
          SavedMessage.user('How many?', at: now),
          SavedMessage.reply('Three.', at: now, steps: [step(1)]),
          for (var i = 0; i < 40; i++) ...[
            SavedMessage.user('More $i?', at: now),
            SavedMessage.reply('No $i.', at: now),
          ],
        ],
      ).toText();
      await studio(tester);
      final list = tester.widget<ListView>(
        find.ancestor(of: find.text('No 39.'), matching: find.byType(ListView)),
      );
      final scroll = list.controller!;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tapKey(tester, 'row-open-1');
      expect(find.text('three rows'), findsOneWidget);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('three rows'), findsNothing);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('three rows'), findsOneWidget);
    });

    testWidgets('a reply asked for again starts with its rows as usual', (
      tester,
    ) async {
      kept(
        SavedMessage.reply(
          '',
          at: now,
          problemCode: 'busy',
          problem: 'Busy.',
          steps: [step(1)],
        ),
      );
      final s = await studio(tester, opener: (_) async => _Saver());
      s.servers.add(
        ToolServer(
          id: 'store',
          name: 'Store',
          kind: 'other',
          address: 'http://127.0.0.1:9/mcp',
          readOnly: false,
          tools: [_save],
        ),
        localAnyHost: false,
      );
      s.desk.setTool('a', 'store', _save, on: true);
      await tester.pumpAndSettle();
      await tapKey(tester, 'row-open-1');
      expect(find.text('three rows'), findsOneWidget);
      await tapKey(tester, 'chat-again');
      await tester.pump();
      chat.finish(
        ChatResult.ok(
          content: '',
          toolCalls: const [ChatToolCall('c', 'nope', '{}')],
        ),
      );
      await tester.pump();
      await tester.pump();
      // The new reply's first step is closed, not as the old one was left.
      expect(byKey('row-open-1'), findsOneWidget);
      expect(byKey('row-copy-1'), findsNothing);
      await hear(tester, 'Three.');
      expect(byKey('row-copy-1'), findsNothing);
    });

    testWidgets('a website is asked about in the chat too', (tester) async {
      final session = _Browser();
      await asks(tester, session, _openPage, [
        {'address': 'https://shop.example.com/a'},
      ]);
      expect(
        find.text('Open a page on https://shop.example.com?'),
        findsOneWidget,
      );
      expect(argsShown(tester), 'https://shop.example.com/a');
      expect(find.textContaining('until the reply ends'), findsOneWidget);
      expect(find.textContaining('The model wants to open'), findsOneWidget);
      expect(find.textContaining('is for this once'), findsNothing);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'chat-tool-yes');
      expect(session.used, hasLength(1));
      await hear(tester, 'It is a shop.');
    });
  });
}
