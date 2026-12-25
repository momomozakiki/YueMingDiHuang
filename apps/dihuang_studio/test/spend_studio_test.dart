// The spending limit in the whole studio: the record on disk, a paid chat, a
// run on the canvas, and "Usage and limit" on the Connections page.
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'run_test.dart'
    show FakeChat, fakeKey, localEngine, paidLimit, paidService;

late MemoryStorage disk;
late FakeChat chat;
late FakeFilePicker picker;
late DateTime now;

Finder byKey(String key) => find.byKey(ValueKey(key));

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  List<Connection> library = const [],
  Size size = const Size(1280, 1000),
  bool onChat = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  disk.connections = jsonEncode({
    'format': 'yueming_dihuang.connections',
    'version': 1,
    'connections': [for (final c in library) c.toJson()],
  });
  await tester.pumpWidget(
    DihuangStudio(
      key: UniqueKey(),
      storage: disk,
      chat: chat.call,
      picker: picker,
      readEnvironment: (name) => name == 'PAID_API_KEY' ? fakeKey : null,
      clock: () => now,
      retryWait: (_) async {},
    ),
  );
  await tester.pumpAndSettle();
  final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
  if (onChat) s.showChat();
  await tester.pumpAndSettle();
  return s;
}

/// A DeepSeek connection with its key in the test's environment.
Connection deepseek({String model = 'deepseek-flash'}) => Connection.fromJson(
  jsonDecode(File('presets/connections/deepseek.json').readAsStringSync()),
).$1!.copyWith(model: model, credentialRef: () => 'PAID_API_KEY');

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(byKey(key));
  await tester.tap(byKey(key));
  await tester.pumpAndSettle();
}

/// Sends [text] in the open chat, with a yes where it is asked for. True when
/// it was. Never settles: a reply under way moves all the time.
Future<bool> say(WidgetTester tester, String text) async {
  Future<void> wait() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  await tester.enterText(byKey('chat-message'), text);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await wait();
  final asked = byKey('approve-run').evaluate().isNotEmpty;
  if (asked) {
    await tester.pump(LateButton.wait);
    await tester.tap(byKey('approve-run'));
    await wait();
  }
  return asked;
}

Future<void> hear(WidgetTester tester, {ReplyCounts? counts}) async {
  chat.finish(ChatResult.ok(content: 'Yes.', counts: counts));
  await tester.pumpAndSettle();
}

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

Future<void> type(WidgetTester tester, String box, String text) async {
  await tester.ensureVisible(byKey('field-$box'));
  await tester.enterText(byKey('field-$box'), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

String? boxProblem(WidgetTester tester, String box) =>
    tester.widget<TextField>(byKey('field-$box')).decoration!.errorText;

/// The table of calls, a line of texts for each row.
List<List<String>> table(WidgetTester tester, String id) {
  final t = tester.widget<Table>(byKey('usage-table-$id'));
  return [
    for (final r in t.children)
      [for (final c in r.children) ((c as Padding).child! as Text).data!],
  ];
}

void main() {
  setUp(() {
    rootBundle.clear();
    disk = MemoryStorage();
    chat = FakeChat();
    picker = FakeFilePicker();
    now = DateTime.utc(2026, 12, 24, 12);
  });

  group('the record on disk', () {
    late Directory dir;
    late DiskStorage storage;
    File file() => File('${dir.path}${Platform.pathSeparator}usage.jsonl');

    setUp(() {
      dir = Directory.systemTemp.createTempSync('dihuang_usage');
      addTearDown(() => dir.deleteSync(recursive: true));
      storage = DiskStorage(dir);
    });

    test('is made when needed, only added to, and read from a place', () async {
      Future<String> read(int from) async {
        var more = '';
        expect(
          await storage.usage(from, (b) {
            more = utf8.decode(b);
            return null;
          }),
          isTrue,
        );
        return more;
      }

      expect(await read(0), '');
      await storage.usage(0, (_) => 'one é\n');
      await storage.usage(0, (b) => 'two after ${b.length}\n');
      expect(file().readAsStringSync(), 'one é\ntwo after 7\n');
      expect(await read(7), 'two after 7\n');
      expect(await storage.usage(999, (_) => fail('not asked')), isFalse);
      await expectLater(
        storage.usage(0, (_) => throw StateError('no')),
        throwsStateError,
      );
      expect(await read(0), 'one é\ntwo after 7\n');
    });

    test('a guard and the next one agree', () async {
      SpendGuard guard() =>
          SpendGuard(file: storage.usage, profileOf: (_) async => null);
      final a = guard();
      expect(await a.setLimit(paidService, null, nanoPerDollar), isNull);
      final send = a.guard(
        (
          c,
          r, {
          limits = const ChatLimits(),
          readEnvironment,
          onPiece,
          stop,
        }) async => const ChatResult.ok(
          content: 'x',
          counts: ReplyCounts(input: 10, output: 5),
        ),
        () => const UsagePlace.canvas(),
      );
      const ask = ChatRequest(
        messages: [ChatMessage('user', 'Hi')],
        maxTokens: 9,
      );
      for (var i = 0; i < 3; i++) {
        expect((await send(paidService, ask)).ok, isTrue);
      }
      final b = guard();
      await b.load();
      expect(b.stateOf(paidService, null).counted, 60000);
      expect(b.stateOf(paidService, null).limit, nanoPerDollar);
    });
  });

  testWidgets('a paid chat shows its cost, the limit and a word at 80%', (
    tester,
  ) async {
    disk.usageText = paidLimit('0.05');
    await studio(tester, library: [paidService], onChat: true);
    expect(said(tester, 'chat-cost'), 'US\$0.00');
    expect(said(tester, 'chat-limit'), 'US\$0.00 of US\$0.05');
    await say(tester, 'One');
    // Set aside while it is under way.
    expect(find.byKey(const ValueKey('chat-cost-held')), findsOneWidget);
    await hear(tester, counts: const ReplyCounts(input: 20000, output: 1000));
    expect(said(tester, 'chat-cost'), 'US\$0.022');
    expect(byKey('chat-cost-held'), findsNothing);
    expect(byKey('chat-near-limit'), findsNothing);
    await say(tester, 'Two');
    await hear(tester, counts: const ReplyCounts(input: 20000, output: 500));
    expect(said(tester, 'chat-cost'), 'US\$0.043');
    expect(
      said(tester, 'chat-near-limit'),
      '86% of your US\$0.05 limit for Paid service is used.',
    );
    // The next one could pass it: it isn't sent, and the text stays typed.
    final calls = chat.calls.length;
    await say(tester, 'Three');
    expect(chat.calls, hasLength(calls));
    expect(said(tester, 'chat-notice'), contains('raise the limit'));
    expect(byKey('approve-dialog'), findsNothing, reason: 'not even asked');
    expect(
      tester.widget<TextField>(byKey('chat-message')).controller!.text,
      'Three',
    );
    // All of it is there after a restart.
    await studio(tester, library: [paidService], onChat: true);
    expect(said(tester, 'chat-cost'), 'US\$0.043');
  });

  testWidgets('a chat on this PC has no cost', (tester) async {
    await studio(tester, library: [localEngine], onChat: true);
    await say(tester, 'One');
    await hear(tester, counts: const ReplyCounts(input: 5, output: 5));
    expect(said(tester, 'chat-no-cost'), contains('No cost'));
    expect(byKey('chat-limit'), findsNothing);
    expect(disk.usageText, isEmpty);
  });

  testWidgets('DeepSeek counts at the peak price and says the likely bill', (
    tester,
  ) async {
    await studio(tester, library: [deepseek()], onChat: true);
    expect(said(tester, 'chat-limit'), 'US\$0.00 of US\$0.50');
    await say(tester, 'One');
    await hear(
      tester,
      counts: const ReplyCounts(input: 10000, cached: 0, output: 1000),
    );
    expect(said(tester, 'chat-cost'), 'US\$0.0042');
    expect(said(tester, 'chat-cost-likely'), 'US\$0.0021');
    expect(find.textContaining('at the peak price'), findsOneWidget);
  });

  testWidgets('asking on the first message only, when that is set', (
    tester,
  ) async {
    disk.usageText = paidLimit();
    final s = await studio(tester, library: [paidService], onChat: true);
    Future<bool> asks(String text) async {
      final asked = await say(tester, text);
      await hear(tester);
      return asked;
    }

    expect(await asks('One'), isTrue);
    expect(await asks('Two'), isTrue, reason: 'every message, as shipped');
    expect(
      s.settings
          .change(
            'chat.cost_ask',
            'first_message',
            author: const Author.mcp('helper'),
          )
          .done,
      isFalse,
      reason: 'an agent can only propose it',
    );
    s.settings.change('chat.cost_ask', 'first_message', author: Author.owner);
    expect(await asks('Three'), isFalse);
    s.desk.create();
    await tester.pumpAndSettle();
    expect(await asks('A new chat'), isTrue);
    expect(await asks('And on'), isFalse);
  });

  testWidgets('a run on the canvas counts too, and can\'t start without a '
      'limit', (tester) async {
    final s = await studio(tester, library: [paidService]);
    await tapKey(tester, 'studio-run');
    expect(
      said(tester, 'approve-blocked-paid'),
      contains('no spending limit yet'),
    );
    expect(tester.widget<FilledButton>(byKey('approve-run')).onPressed, isNull);
    await tapKey(tester, 'approve-cancel');
    expect(await s.spend.setLimit(paidService, null, nanoPerDollar), isNull);
    await tapKey(tester, 'studio-run');
    await tester.pump(LateButton.wait);
    await tester.tap(byKey('approve-run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await hear(tester, counts: const ReplyCounts(input: 1000, output: 100));
    final c = s.spend.callsOf(SpendGuard.serviceOf(paidService, null)).single;
    expect((c.place.isCanvas, c.cost), (true, 1200000));
  });

  group('Connections page', () {
    testWidgets('DeepSeek: listed price, a limit, and one\'s own price', (
      tester,
    ) async {
      final s = await studio(tester, library: [deepseek()]);
      s.openConnections();
      await tester.pumpAndSettle();
      expect(said(tester, 'counted-deepseek'), 'US\$0.00 of US\$0.50 counted');
      expect(
        said(tester, 'price-deepseek'),
        contains('US\$0.30 sent, US\$0.006 from cache, US\$1.20 written'),
      );
      expect(find.textContaining('shares this count'), findsOneWidget);
      for (final wrong in ['', 'lots', '-1', '1001', '0.0000000001']) {
        await type(tester, 'limit', wrong);
        expect(
          boxProblem(tester, 'limit'),
          contains('0 to 1,000'),
          reason: wrong,
        );
      }
      expect(s.spend.stateOf(deepseek(), s.profiles['deepseek']).limit, 5e8);
      await type(tester, 'limit', '2.5');
      expect(said(tester, 'counted-deepseek'), 'US\$0.00 of US\$2.50 counted');
      expect(disk.usageText, contains('"nano":2500000000'));

      await tapKey(tester, 'price-own-deepseek');
      await type(tester, 'price-input', '0.4');
      final own = s.connections.byId('deepseek')!.ownPrices!;
      expect(own.asOf, '2026-12-24');
      expect(
        own.models['deepseek-flash'],
        const ModelPrice(input: 400000, cached: 6000, output: 1200000),
      );
      expect(disk.connections, contains('own_prices'));
      await type(tester, 'price-output', 'much');
      expect(boxProblem(tester, 'price-output'), contains('such as 0.30'));
      await tapKey(tester, 'price-listed-deepseek');
      expect(s.connections.byId('deepseek')!.ownPrices, isNull);
      expect(byKey('price-deepseek'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('another service needs a price and a limit', (tester) async {
      final other = paidService.copyWith(ownPrices: () => null);
      final s = await studio(tester, library: [other]);
      s.openConnections();
      await tester.pumpAndSettle();
      expect(said(tester, 'counted-paid'), contains('no limit yet'));
      expect(said(tester, 'price-help-paid'), contains('nothing is sent'));
      await type(tester, 'price-input', '1');
      expect(
        s.connections.byId('paid')!.ownPrices,
        isNull,
        reason: 'one half of a price is none',
      );
      await type(tester, 'price-output', '2.125');
      expect(
        s.connections.byId('paid')!.ownPrices!.models['m1'],
        const ModelPrice(input: 1000000, cached: 1000000, output: 2125000),
      );
      await type(tester, 'limit', '3');
      expect(said(tester, 'counted-paid'), 'US\$0.00 of US\$3.00 counted');
    });

    testWidgets('the calls by day, chat and model, and a file of them', (
      tester,
    ) async {
      disk.usageText = paidLimit('0.05');
      final s = await studio(tester, library: [paidService], onChat: true);
      await say(tester, 'Alpha');
      await hear(
        tester,
        counts: const ReplyCounts(input: 20000, cached: 5000, output: 1000),
      );
      final gone = s.desk.current.id;
      now = now.add(const Duration(days: 1));
      s.desk.create();
      await tester.pumpAndSettle();
      await say(tester, 'Beta');
      await hear(tester);
      s.desk.remove(gone);
      s.desk.library.forgetRemoved();
      s.openConnections();
      await tester.pumpAndSettle();
      expect(said(tester, 'state-paid'), isNot('Limit reached'));
      expect(said(tester, 'held-paid'), contains('isn\'t known'));
      var rows = table(tester, 'paid');
      expect(rows.first.first, 'Day');
      expect(rows, hasLength(3));
      expect(rows[1].sublist(1, 5), [
        '1',
        'not reported',
        'not reported',
        'not reported',
      ]);
      expect(rows[2].sublist(1), ['1', '20,000', '25%', '1,000', 'US\$0.022']);
      await tester.ensureVisible(find.text('By chat'));
      await tester.tap(find.text('By chat'));
      await tester.pumpAndSettle();
      expect(table(tester, 'paid').map((r) => r.first), [
        'Used in',
        'Beta',
        'Deleted chat',
      ]);
      await tester.tap(find.text('By model'));
      await tester.pumpAndSettle();
      expect(table(tester, 'paid')[1].sublist(0, 3), [
        'm1',
        '2',
        '20,000 or more',
      ]);

      picker.save = null;
      await tapKey(tester, 'usage-export-paid');
      expect(disk.files, isEmpty, reason: 'Cancel saves nothing');
      picker.save = '/out/usage.csv';
      await tapKey(tester, 'usage-export-paid');
      expect(picker.lastSuggested, 'usage-2026-12-25.csv');
      final csv = disk.files['/out/usage.csv']!;
      expect(csv, startsWith('\uFEFF"start (UTC)"'));
      expect(csv, contains('"Deleted chat","ok",20000,5000,15000,1000'));
      expect(csv, isNot(contains('Alpha')));
      expect(find.text('Saved.'), findsOneWidget);

      await type(tester, 'limit', '0.01');
      expect(said(tester, 'state-paid'), 'Limit reached');
      expect(said(tester, 'near-paid'), contains('paid messages stop'));
    });

    testWidgets('a server on this PC has none', (tester) async {
      final s = await studio(tester, library: [localEngine]);
      s.openConnections();
      await tester.pumpAndSettle();
      expect(byKey('no-cost-local'), findsOneWidget);
      expect(byKey('field-limit'), findsNothing);
    });

    testWidgets('it fits the smallest window', (tester) async {
      disk.usageText = paidLimit();
      final s = await studio(
        tester,
        library: [deepseek(), paidService],
        size: const Size(960, 600),
      );
      s.openConnections();
      await tester.pumpAndSettle();
      await tapKey(tester, 'connection-paid');
      await tester.ensureVisible(byKey('field-price-output'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a damaged record is said, and nothing paid is sent', (
    tester,
  ) async {
    disk.usageText = '${paidLimit()}{"t":}\n{"t":"cut?"}\n';
    final s = await studio(tester, library: [paidService], onChat: true);
    await say(tester, 'Hello');
    expect(chat.calls, isEmpty);
    expect(said(tester, 'chat-notice'), contains('usage.jsonl'));
    s.openConnections();
    await tester.pumpAndSettle();
    expect(said(tester, 'usage-problem'), contains('line 3'));
  });
}
