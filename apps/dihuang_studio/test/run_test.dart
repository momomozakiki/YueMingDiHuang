import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'menu.dart';

/// Runs in the studio, with a fake chat call: nothing leaves the test.

const _list = ModelListSpec(path: '/v1/models', list: 'data', id: 'id');

final localEngine = Connection(
  id: 'local',
  name: 'Engine on this PC',
  engine: 'test',
  hosted: false,
  baseUrl: 'http://127.0.0.1:11434',
  models: _list,
  model: 'small-model',
);

final paidService = Connection(
  id: 'paid',
  name: 'Paid service',
  engine: 'test',
  hosted: true,
  baseUrl: 'https://api.example.com',
  models: _list,
  model: 'm1',
  credentialRef: 'PAID_API_KEY',
  ownPrices: const PriceList(
    asOf: '2026-12-24',
    models: {
      'm1': ModelPrice(input: 1000000, cached: 1000000, output: 2000000),
    },
  ),
);

/// A usage record in which [paidService] has a limit of [dollars].
String paidLimit([String dollars = '1']) =>
    UsageLog.header +
    UsageLog.limitLine(
      DateTime.utc(2026, 12, 24),
      SpendGuard.serviceOf(paidService, null),
      readAmount(dollars)!,
    );

/// A made-up key, built at run time so the secret scan never sees one.
final fakeKey = ['sk', 'fakeRUN0123456789abcdef'].join('-');

/// The fake chat: each call waits for [FakeChat.answer] or a stop.
class FakeChat {
  final calls = <(Connection, ChatRequest)>[];
  void Function(ChatPiece)? _onPiece;
  Completer<ChatResult>? _done;

  Future<ChatResult> call(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) {
    calls.add((c, request));
    _onPiece = onPiece;
    final done = _done = Completer<ChatResult>();
    stop?.whenStopped.then((_) {
      if (!done.isCompleted) {
        done.complete(const ChatResult.failed('stopped', 'Stopped.'));
      }
    });
    return done.future;
  }

  void piece(String content, {String thinking = ''}) =>
      _onPiece!(ChatPiece(content: content, thinking: thinking));

  void answer(String content, {String thinking = ''}) =>
      finish(ChatResult.ok(content: content, thinking: thinking));

  void finish(ChatResult r) => _done!.complete(r);
}

late MemoryStorage disk;
late FakeChat chat;

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  List<Connection> library = const [],
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (library.isNotEmpty) {
    disk.connections = jsonEncode({
      'format': 'yueming_dihuang.connections',
      'version': 1,
      'connections': [for (final c in library) c.toJson()],
    });
  }
  await tester.pumpWidget(
    DihuangStudio(
      storage: disk,
      chat: chat.call,
      readEnvironment: (name) => name == 'PAID_API_KEY' ? fakeKey : null,
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

String statusText(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('dihuang-run-status-text')))
    .data!;

String outputText(WidgetTester tester) => tester
    .widget<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('result-text-n4')),
        matching: find.byType(RichText),
      ),
    )
    .text
    .toPlainText();

void main() {
  setUp(() {
    rootBundle.clear();
    disk = MemoryStorage();
    chat = FakeChat();
  });

  testWidgets('the starter graph picks the first saved connection', (
    tester,
  ) async {
    final s = await studio(tester, library: [localEngine, paidService]);
    expect(s.doc.editor.graph.nodes['n2']!.settings['connection'], 'local');
    // Picking it is not a change to save.
    expect(s.doc.dirty, isFalse);
    expect(s.doc.editor.canUndo, isFalse);
  });

  testWidgets('Run on this PC: no question, the reply streams into Output', (
    tester,
  ) async {
    final s = await studio(tester, library: [localEngine]);
    expect(find.byKey(const ValueKey('studio-stop')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('studio-run')));
    await tester.pump();
    expect(find.byKey(const ValueKey('approve-dialog')), findsNothing);
    expect(chat.calls, hasLength(1));
    final (c, request) = chat.calls.single;
    expect(c.id, 'local');
    expect(request.messages.last.content, 'Say hello in five words.');
    // Run became Stop; the status bar says it is running.
    expect(find.byKey(const ValueKey('studio-stop')), findsOneWidget);
    expect(find.byKey(const ValueKey('studio-run')), findsNothing);
    expect(statusText(tester), 'Running…');
    expect(find.byKey(const ValueKey('run-n3-running')), findsOneWidget);
    expect(find.byKey(const ValueKey('run-n1-done')), findsOneWidget);

    chat.piece('', thinking: 'A short greeting.');
    chat.piece('Hello there');
    await tester.pump();
    expect(outputText(tester), contains('A short greeting.'));
    expect(outputText(tester), contains('Hello there'));

    chat.answer('Hello there, nice to meet!', thinking: 'A short greeting.');
    await tester.pumpAndSettle();
    expect(statusText(tester), 'Done.');
    expect(find.byKey(const ValueKey('studio-run')), findsOneWidget);
    expect(find.byKey(const ValueKey('run-n3-done')), findsOneWidget);
    expect(find.byKey(const ValueKey('run-n4-done')), findsOneWidget);
    expect(outputText(tester), endsWith('Hello there, nice to meet!'));
    // A run changes nothing in the graph file.
    expect(s.doc.dirty, isFalse);

    await tapKey(tester, 'dihuang-run-status-close');
    expect(find.byKey(const ValueKey('dihuang-run-status')), findsNothing);
    // The reply stays on the Output node.
    expect(outputText(tester), endsWith('Hello there, nice to meet!'));
  });

  testWidgets('a paid service asks first; Cancel sends nothing', (
    tester,
  ) async {
    disk.usageText = paidLimit();
    await studio(tester, library: [paidService]);
    await tester.tap(find.byKey(const ValueKey('studio-run')));
    await tester.pumpAndSettle();
    final dialog = find.byKey(const ValueKey('approve-dialog'));
    expect(dialog, findsOneWidget);
    Finder inDialog(String t) =>
        find.descendant(of: dialog, matching: find.textContaining(t));
    expect(inDialog('Paid service at https://api.example.com'), findsOneWidget);
    expect(inDialog('may cost money'), findsOneWidget);
    expect(inDialog('US\$0.00 of your US\$1.00 limit'), findsOneWidget);
    expect(inDialog('leave this PC'), findsOneWidget);
    // The key is never shown.
    expect(find.textContaining(fakeKey), findsNothing);

    await tapKey(tester, 'approve-cancel');
    expect(chat.calls, isEmpty);
    expect(statusText(tester), 'Not run: you said no, so nothing was sent.');

    // A no is not remembered: the next run asks again. Yes runs it.
    await tester.tap(find.byKey(const ValueKey('studio-run')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('approve-dialog')), findsOneWidget);
    await tester.pump(LateButton.wait);
    await tapKey(tester, 'approve-run');
    expect(chat.calls, hasLength(1));
    chat.answer('Hi!');
    await tester.pumpAndSettle();
    expect(statusText(tester), 'Done.');

    // Cost is asked every run by default (Settings > Runs changes it).
    await tester.tap(find.byKey(const ValueKey('studio-run')));
    await tester.pumpAndSettle();
    final again = find.byKey(const ValueKey('approve-dialog'));
    expect(again, findsOneWidget);
    expect(
      find.descendant(of: again, matching: find.textContaining('cost money')),
      findsOneWidget,
    );
    // Text leaving the PC was asked the first time only.
    expect(
      find.descendant(of: again, matching: find.textContaining('leave this')),
      findsNothing,
    );
    await tapKey(tester, 'approve-cancel');
    expect(chat.calls, hasLength(1));
  });

  testWidgets('Enter and the second half of a double-click don\'t send a '
      'run', (tester) async {
    disk.usageText = paidLimit();
    await studio(tester, library: [paidService]);
    await tapKey(tester, 'studio-run');
    await tapKey(tester, 'approve-run');
    expect(chat.calls, isEmpty);
    expect(find.byKey(const ValueKey('approve-dialog')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('approve-dialog')), findsNothing);
    expect(chat.calls, isEmpty);
    expect(statusText(tester), 'Not run: you said no, so nothing was sent.');
  });

  testWidgets('problems are listed before anything is sent, and point to '
      'the node', (tester) async {
    final s = await studio(tester);
    // No connections at all: the Connection node picks nothing.
    await tapKey(tester, 'studio-run');
    expect(chat.calls, isEmpty);
    expect(statusText(tester), contains('Can\'t run yet'));
    expect(find.byKey(const ValueKey('dihuang-run-problem-0')), findsOneWidget);
    final problem = s.lastRun!.problems.first;
    expect(problem.ids, contains('n2'));
    s.canvas.clearSelection();
    await tapKey(tester, 'dihuang-run-problem-0');
    expect(s.canvas.selected, contains('n2'));
  });

  testWidgets('Stop ends the run where it is', (tester) async {
    await studio(tester, library: [localEngine]);
    await tapKey(tester, 'studio-run');
    chat.piece('Hello th');
    await tester.pump();
    await tapKey(tester, 'studio-stop');
    expect(statusText(tester), 'Stopped.');
    expect(find.byKey(const ValueKey('run-n3-stopped')), findsOneWidget);
    expect(find.byKey(const ValueKey('studio-run')), findsOneWidget);
  });

  testWidgets('a failed agent says why on the node and in Output', (
    tester,
  ) async {
    final s = await studio(tester, library: [localEngine]);
    await tapKey(tester, 'studio-run');
    chat._done!.complete(
      const ChatResult.failed('not_found', 'The model was not found.'),
    );
    await tester.pumpAndSettle();
    expect(statusText(tester), contains('failed'));
    expect(find.byKey(const ValueKey('run-n3-failed')), findsOneWidget);
    expect(find.byKey(const ValueKey('run-note-n3')), findsOneWidget);
    expect(outputText(tester), contains('The model was not found.'));
    s.canvas.clearSelection();
    await tapKey(tester, 'dihuang-run-show-failed');
    expect(s.canvas.selected, contains('n3'));
  });

  testWidgets('Ctrl+Enter runs, also while typing the prompt', (tester) async {
    await studio(tester, library: [localEngine]);
    Future<void> ctrlEnter() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    await ctrlEnter();
    expect(chat.calls, hasLength(1));
    chat.answer('One');
    await tester.pumpAndSettle();

    // Type a new prompt, then Ctrl+Enter from inside the text box.
    await tester.tap(find.byKey(const ValueKey('setting-n1-text')));
    await tester.pump();
    await tester.pump();
    final field = find.descendant(
      of: find.byKey(const ValueKey('setting-n1-text')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'Count to three.');
    await tester.pump();
    await ctrlEnter();
    await tester.pump();
    expect(chat.calls, hasLength(2));
    expect(chat.calls.last.$2.messages.last.content, 'Count to three.');
    chat.answer('1, 2, 3');
    await tester.pumpAndSettle();
  });

  testWidgets('a second Run while one goes does nothing', (tester) async {
    final s = await studio(tester, library: [localEngine]);
    await tapKey(tester, 'studio-run');
    await s.run();
    expect(chat.calls, hasLength(1));
    chat.answer('ok');
    await tester.pumpAndSettle();
  });

  testWidgets('opening another graph stops the run and clears its marks', (
    tester,
  ) async {
    final s = await studio(tester, library: [localEngine]);
    await tapKey(tester, 'studio-run');
    expect(s.canvas.runStates, isNotEmpty);
    await tapMenu(tester, 'studio-new');
    expect(s.running, isFalse);
    expect(s.canvas.runStates, isEmpty);
    expect(find.byKey(const ValueKey('dihuang-run-status')), findsNothing);
    // The old run's late news is dropped.
    await tester.pumpAndSettle();
    expect(s.canvas.runStates, isEmpty);
  });

  testWidgets('the run settings are on the Settings page under Runs', (
    tester,
  ) async {
    await studio(tester);
    await tapMenu(tester, 'studio-settings');
    await tapKey(tester, 'settings-nav-runs');
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('settings-section-title')))
          .data,
      'Runs',
    );
    for (final key in [
      'runs.call_seconds',
      'runs.retries',
      'runs.max_output_tokens',
      'runs.cost_ask',
      'runs.data_ask',
    ]) {
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('setting-$key')),
        100,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('settings-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.byKey(ValueKey('setting-$key')), findsOneWidget);
    }
  });
}
