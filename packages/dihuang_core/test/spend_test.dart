// The spending limit: what is set aside before a paid call, what counts
// after it, and a record that is only ever added to.
import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// The record's file in memory, one turn at a time as on disk.
class MemoryFile {
  List<int> bytes = [];
  bool broken = false;
  int writes = 0;

  Future<bool> call(int from, String? Function(List<int> more) next) async {
    await Future<void>.delayed(Duration.zero);
    if (broken) throw StateError('disk full');
    if (from > bytes.length) return false;
    final add = next(bytes.sublist(from));
    if (add != null) {
      bytes = [...bytes, ...utf8.encode(add)];
      writes++;
    }
    return true;
  }

  String get text => utf8.decode(bytes);
  set text(String t) => bytes = utf8.encode(t);
  List<Map<String, Object?>> get lines => [
    for (final l in const LineSplitter().convert(text))
      if (l.isNotEmpty) (jsonDecode(l) as Map).cast(),
  ];
}

/// US$1 for a million tokens sent, US$0.10 kept, US$2 written; half that
/// outside 01:00 to 04:00 UTC.
final service = EngineProfile.fromJson({
  'engine': 'known',
  'start_limit': '0.01',
  'prices': {
    'as_of': '2026-12-24',
    'models': {
      'm1': {'input': '1', 'cached': '0.1', 'output': '2'},
    },
    'off_peak': {
      'models': {
        'm1': {'input': '0.5', 'cached': '0.05', 'output': '1'},
      },
      'peak_hours_utc': [
        ['01:00', '04:00'],
      ],
      'peak_weekdays': [1, 2, 3, 4, 5, 6, 7],
    },
  },
}).$1!;

Connection paid({
  String id = 'p',
  String engine = 'known',
  String url = 'https://api.example.com',
  String model = 'm1',
  bool hosted = true,
  PriceList? own,
}) => Connection(
  id: id,
  name: 'Paid',
  engine: engine,
  hosted: hosted,
  baseUrl: url,
  models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
  model: model,
  ownPrices: own,
);

ChatRequest ask({String text = 'Hi', int most = 1000}) =>
    ChatRequest(messages: [ChatMessage('user', text)], maxTokens: most);

ChatResult answer(int input, int output, {int? cached}) => ChatResult.ok(
  content: 'Yes.',
  counts: ReplyCounts(input: input, output: output, cached: cached),
);

void main() {
  late MemoryFile file;
  late DateTime now;
  late SpendGuard guard;
  late List<Connection> sent;
  late FutureOr<ChatResult> Function() reply;

  SpendGuard open() => SpendGuard(
    file: file.call,
    profileOf: (c) async => c.engine == 'known' ? service : null,
    clock: () => now,
  );

  Future<ChatResult> chat(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) async {
    sent.add(c);
    return reply();
  }

  Future<ChatResult> send(
    Connection c, {
    ChatRequest? request,
    String chatId = 'c1',
    SpendGuard? by,
  }) => (by ?? guard).guard(chat, () => UsagePlace.chat(chatId))(
    c,
    request ?? ask(),
  );

  int counted([Connection? c]) => guard.stateOf(c ?? paid(), service).counted;

  setUp(() {
    file = MemoryFile();
    now = DateTime.utc(2026, 12, 24, 2);
    guard = open();
    sent = [];
    reply = () => answer(100, 50, cached: 40);
  });

  test('the most is set aside before a call, the cost counts after', () async {
    final go = Completer<ChatResult>();
    reply = () => go.future;
    final done = send(paid());
    await pumpEventQueue();
    expect(sent, hasLength(1));
    final held = counted();
    // At most a token for each byte, and 1,000 written.
    expect(held, greaterThan(2000000));
    expect(held, lessThan(2600000));
    expect(file.lines.map((l) => l['t']), [null, 'hold']);
    go.complete(answer(100, 50, cached: 40));
    await done;
    const cost = 60 * 1000 + 40 * 100 + 50 * 2000;
    expect(counted(), cost);
    final c = guard.callsOfChat('c1').single;
    expect((c.cost, c.likely, c.status, c.model), (cost, null, 'ok', 'm1'));
    expect(c.counts.cached, 40);
    // The same after a restart, from the file alone.
    final again = open();
    await again.load();
    expect(again.stateOf(paid(), service).counted, cost);
    expect(file.text, isNot(contains('Hi')), reason: 'no text of a message');
  });

  test('the count is at the peak price; the likely one is beside it', () async {
    now = DateTime.utc(2026, 12, 24, 12);
    await send(paid());
    final c = guard.callsOfChat('c1').single;
    expect(c.likely, c.cost! ~/ 2);
    expect(counted(), c.cost);
  });

  test('a call that could pass the limit isn\'t made', () async {
    final c = paid();
    final most = SpendGuard.mostFor(
      c,
      ask(),
      service,
      service.prices!.models['m1']!,
    );
    await guard.setLimit(c, service, most - 1);
    final r = await send(c);
    expect(
      (r.code, r.notCharged, r.retryable),
      ('spending_limit', true, false),
    );
    expect(r.message, contains('raise the limit'));
    expect(await guard.refusal(c, ask()), r.message);
    expect(sent, isEmpty);
    expect(counted(), 0);
    // Exactly at the limit it goes.
    await guard.setLimit(c, service, most);
    expect(await guard.refusal(c, ask()), isNull);
    expect((await send(c)).ok, isTrue);
    expect(sent, hasLength(1));
    // What was counted leaves no room for the next one.
    expect((await send(c)).code, 'spending_limit');
  });

  test('two at once can\'t both take the last of it', () async {
    final c = paid();
    final most = SpendGuard.mostFor(
      c,
      ask(),
      service,
      service.prices!.models['m1']!,
    );
    await guard.setLimit(c, service, most + most ~/ 2);
    final go = Completer<ChatResult>();
    reply = () => go.future;
    // The second one from another window of the app, on the same file.
    final a = send(c), b = send(c, by: open());
    await pumpEventQueue();
    expect(sent, hasLength(1));
    go.complete(answer(1, 1));
    final codes = [(await a).code, (await b).code];
    expect(codes, unorderedEquals([null, 'spending_limit']));
  });

  test(
    'a reply with no counts, or one that broke off, counts at its most',
    () async {
      reply = () => const ChatResult.ok(content: 'Yes.');
      await send(paid());
      final held = counted();
      expect(held, greaterThan(2000000));
      expect(guard.callsOfChat('c1').single.cost, isNull);
      reply = () => const ChatResult.failed('cut_off', 'It broke off.');
      await send(paid());
      expect(counted(), 2 * held);
      expect(guard.callsOfChat('c1').last.status, 'cut_off');
      // Counts that came before it broke off are used.
      reply = () => const ChatResult.failed(
        'cut_off',
        'It broke off.',
        counts: ReplyCounts(input: 10, output: 0),
      );
      await send(paid());
      expect(counted(), 2 * held + 10000);
    },
  );

  test('a refused request gives back what was set aside', () async {
    reply = () =>
        const ChatResult.failed('key_refused', 'No.', notCharged: true);
    await send(paid());
    expect(counted(), 0);
    expect(guard.callsOfChat('c1'), isEmpty);
    expect(file.lines.last['t'], 'free');
  });

  test('every try is set aside on its own', () async {
    reply = () =>
        const ChatResult.failed('server_error', 'Busy.', retryable: true);
    final r = await chatWithRetries(
      paid(),
      ask(),
      const RunLimits(retries: 2),
      null,
      null,
      (_) async {},
      guard.guard(chat, () => const UsagePlace.canvas()),
      (_) {},
    );
    expect(r.code, 'server_error');
    expect(sent, hasLength(3));
    final calls = guard.callsOf('known');
    expect(calls, hasLength(3));
    expect(calls.every((c) => c.place.isCanvas && c.cost == null), isTrue);
  });

  test('a call that breaks stays counted', () async {
    reply = () => throw StateError('broke');
    await expectLater(send(paid()), throwsStateError);
    expect(counted(), greaterThan(0));
  });

  test('without a price or a limit nothing paid is sent', () async {
    final unknown = await send(paid(model: 'm9'));
    expect(unknown.message, contains('no price for m9'));
    final other = paid(engine: 'other', url: 'https://api.other.example');
    expect((await send(other)).message, contains('no price'));
    final priced = other.copyWith(
      ownPrices: () => PriceList(
        asOf: '2026-12-24',
        models: {'m1': service.prices!.models['m1']!},
      ),
    );
    expect((await send(priced)).message, contains('no spending limit'));
    expect(await guard.setLimit(priced, null, nanoPerDollar), isNull);
    expect((await send(priced)).ok, isTrue);
    expect(counted(), 0, reason: 'each service has its own count');
    expect(guard.stateOf(priced, null).counted, 164000);
  });

  test('a server on this PC costs nothing and leaves no record', () async {
    final local = paid(hosted: false, engine: 'x', url: 'http://127.0.0.1:1');
    expect((await send(local)).ok, isTrue);
    expect(await guard.refusal(local, ask()), isNull);
    expect(file.bytes, isEmpty);
  });

  test('a "local" one at a public address costs like a service', () async {
    final c = paid(hosted: false, engine: 'x');
    expect(SpendGuard.costs(c), isTrue);
    expect((await send(c)).message, contains('no price'));
    expect(sent, isEmpty);
    // The same for one saved before.
    final (saved, _) = Connection.fromJson(c.toJson());
    expect(await guard.refusal(saved!, ask()), contains('no price'));
    final asks = RunApprovals().needed([saved], const RunLimits());
    expect(asks.single.reasons, {AskReason.costsMoney, AskReason.leavesPc});
    // Another computer at home costs nothing.
    final home = paid(hosted: false, engine: 'x', url: 'http://10.0.0.5:1');
    expect(SpendGuard.costs(home), isFalse);
  });

  test(
    'connections to one service share a count; its own price goes first',
    () async {
      final own = PriceList(
        asOf: '2026-12-24',
        models: const {'m1': ModelPrice(input: 0, cached: 0, output: 4000000)},
      );
      await send(paid());
      await send(paid(id: 'second', own: own));
      expect(guard.callsOf('known').map((c) => c.cost), [164000, 200000]);
      expect(counted(), 364000);
    },
  );

  test('80% is near, and a limit of 0 stops all', () async {
    expect(const SpendState(79, 100).near, isFalse);
    expect(const SpendState(80, 100).near, isTrue);
    expect(const SpendState(5, null).near, isFalse);
    expect(const SpendState(150, 100).share, 1);
    await guard.setLimit(paid(), service, 0);
    expect((await send(paid())).code, 'spending_limit');
    expect(guard.stateOf(paid(), service).limit, 0);
  });

  test('the counts for sums, and a file for a spreadsheet', () async {
    await send(paid());
    reply = () => answer(100, 50);
    now = now.add(const Duration(days: 1));
    await send(paid(), chatId: '=gone');
    reply = () => const ChatResult.failed('cut_off', 'It broke off.');
    now = now.add(const Duration(minutes: 1));
    await send(paid(), chatId: 'c1');
    final calls = guard.callsOf('known');
    final all = UsageSum(calls);
    expect(all.calls, 3);
    expect((all.input.sum, all.input.someMissing), (200, true));
    expect((all.cached.sum, all.cacheShare), (40, .4));
    expect(all.cost, 164000 + 200000);
    expect(all.held, greaterThan(2000000));
    expect(all.counted, counted());
    final byChat = sumBy(calls, (c) => c.place.chat);
    expect(byChat.map((l) => l.$1), ['c1', '=gone'], reason: 'newest first');
    expect(byChat.first.$2.calls, 2);
    final csv = usageCsv(
      calls,
      chatName: (id) => id == 'c1' ? 'A "quoted", name' : '=1+1',
    ).split('\r\n');
    expect(csv, hasLength(5));
    expect(csv.first, startsWith('"start (UTC)","service"'));
    expect(csv[1], contains('"A ""quoted"", name"'));
    expect(csv[1], contains(',100,40,60,50,,,,0.000164000,0.000000000,'));
    expect(csv[2], contains('"\'=1+1"'));
    expect(csv[3], contains('"cut_off",,,,,,,,,0.002'));
  });

  group('the record', () {
    test('a line a crash cut off is marked, and nothing is lost', () async {
      await send(paid());
      final before = counted();
      for (final torn in [
        utf8.encode('{"t":"ho'),
        utf8.encode('{"t":"hold"}'),
        [0x7B, 0xC3],
      ]) {
        file.bytes = [...file.bytes, ...torn];
        guard = open();
        await guard.load();
        expect(guard.problem, isNull, reason: 'reading alone changes nothing');
        expect(counted(), before);
      }
      await send(paid());
      expect(counted(), 2 * before);
      guard = open();
      await guard.load();
      expect(guard.problem, isNull);
      expect(counted(), 2 * before);
    });

    test('a file that starts with a torn line is mended too', () async {
      file.text = '{"form';
      await send(paid());
      guard = open();
      await guard.load();
      expect((guard.problem, counted()), (null, 164000));
    });

    test('a damaged line stops paid calls, and local ones go on', () async {
      await send(paid());
      file.text = file.text.replaceFirst('"t":"hold"', '"t":hold"');
      guard = open();
      final r = await send(paid());
      expect(r.message, contains('line 2 can\'t be read'));
      expect(sent, hasLength(1));
      expect(await guard.refusal(paid(), ask()), contains('usage.jsonl'));
      final local = paid(hosted: false, engine: 'x', url: 'http://127.0.0.1:1');
      expect((await send(local)).ok, isTrue);
    });

    test('one from a newer version, or another file, isn\'t used', () async {
      file.text = '{"format":"yueming_dihuang.usage","version":2}\n';
      expect((await send(paid())).message, contains('newer version'));
      file.text = '{"hello":1}\n';
      guard = open();
      expect((await send(paid())).message, contains('isn\'t a usage record'));
      expect(file.writes, 0);
    });

    test(
      'when it can\'t be written nothing is sent, and later it is',
      () async {
        await send(paid());
        file.broken = true;
        expect((await send(paid())).message, contains('can\'t be read or'));
        expect(sent, hasLength(1));
        file.broken = false;
        expect((await send(paid())).ok, isTrue);
        expect(counted(), 2 * 164000);
      },
    );

    test('a cost that can\'t be written leaves the most counted', () async {
      reply = () {
        file.broken = true;
        return answer(100, 50);
      };
      expect((await send(paid())).ok, isTrue);
      file.broken = false;
      await guard.load();
      expect(guard.problem, isNull);
      expect(counted(), greaterThan(2000000));
    });

    test('a file taken away meanwhile starts a new one', () async {
      await send(paid());
      file.bytes = [];
      await send(paid());
      expect(counted(), 164000);
      expect(file.lines.first['format'], UsageLog.formatName);
      reply = () {
        file.bytes = [];
        return answer(1, 1);
      };
      expect((await send(paid())).ok, isTrue);
      expect(counted(), 0);
    });
  });
}
