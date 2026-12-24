import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// Money and prices, in whole units, and what a preset may say of them.
void main() {
  test('amounts are read and written without losing a digit', () {
    for (final (text, nano) in [
      ('0', 0),
      ('0.5', 500000000),
      ('0.50', 500000000),
      ('12', 12000000000),
      (' 0.000000001 ', 1),
      ('5.', 5000000000),
    ]) {
      expect(readAmount(text), nano, reason: text);
    }
    for (final wrong in [
      '',
      '-1',
      '.5',
      '1,000',
      '1e3',
      'US\$1',
      '0.0000000001',
      '1000000.01',
      'NaN',
    ]) {
      expect(readAmount(wrong), isNull, reason: wrong);
    }
    expect(writeAmount(500000000), '0.50');
    expect(writeAmount(1), '0.000000001');
    expect(writeAmount(6000, decimals: 6), '0.006');
  });

  test('money for a person is rounded up', () {
    for (final (nano, text) in [
      (0, 'US\$0.00'),
      (1, 'US\$0.0001'),
      (12345678, 'US\$0.0124'),
      (500000000, 'US\$0.50'),
      (505000000, 'US\$0.505'),
      (999999999, 'US\$1.00'),
      (1230000001, 'US\$1.24'),
      (1234567000000000, 'US\$1,234,567.00'),
    ]) {
      expect(showMoney(nano), text);
    }
  });

  const flash = ModelPrice(input: 300000, cached: 6000, output: 1200000);

  test('a cost is exact, and rounded up only at the end', () {
    expect(flash.cost(input: 1000000, output: 0), 300000000);
    expect(
      flash.cost(input: 1000000, cached: 1000000, output: 1000000),
      6000000 + 1200000000,
    );
    expect(flash.cost(input: 1000, cached: 640, output: 200), 351840);
    const small = ModelPrice(input: 37500, cached: 2800, output: 1);
    expect(small.cost(input: 1, output: 0), 38);
    expect(small.cost(input: 0, output: 0), 0);
    expect(flash.cost(input: 10, cached: 99, output: 0), 60);
    // Kept tokens that cost more than others don't make the most too low.
    const odd = ModelPrice(input: 1000, cached: 9000, output: 0);
    expect(odd.most(input: 10, output: 0), 90);
  });

  group('DeepSeek\'s own list', () {
    final p = EngineProfile.fromJson(
      jsonDecode(
        File('../../apps/dihuang_studio/presets/engines/deepseek.json')
            .readAsStringSync(),
      ),
    ).$1!;
    final l = p.prices!;

    test('holds for DeepSeek\'s own address only', () {
      expect(l.host, 'api.deepseek.com');
      Connection at(String url) => Connection(
        id: 'c',
        name: 'C',
        engine: 'deepseek',
        hosted: true,
        baseUrl: url,
        models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
        model: 'deepseek-flash',
      );
      final own = at('https://API.deepseek.com/v1');
      expect(SpendGuard.serviceOf(own, p), 'deepseek');
      expect(SpendGuard.pricesOf(own, p), l);
      for (final url in [
        'https://cheap.example.com',
        'https://api.deepseek.com.example.com',
        'https://deepseek.com',
      ]) {
        final other = at(url);
        expect(SpendGuard.serviceOf(other, p), other.origin);
        expect(SpendGuard.pricesOf(other, p), isNull);
        final guard = SpendGuard(
          file: (_, _) async => true,
          profileOf: (_) async => p,
        );
        expect(guard.stateOf(other, p).limit, isNull);
        expect(guard.blocked(other, p), contains('There is no price'));
      }
    });

    test('has both models and starts at half a dollar', () {
      expect(p.startLimit, 500000000);
      expect(l.models['deepseek-flash'], flash);
      expect(
        l.models['deepseek-v4-pro'],
        const ModelPrice(input: 1320000, cached: 44000, output: 3960000),
      );
      for (final e in l.models.entries) {
        final off = l.offPeak[e.key]!;
        expect(
          [off.input * 2, off.cached * 2, off.output * 2],
          [e.value.input, e.value.cached, e.value.output],
        );
      }
    });

    test('the lower price holds outside the peak hours', () {
      // 24 December 2026 is a Thursday, 26 December a Saturday.
      for (final (at, peak) in [
        ('2026-12-24T00:59:59Z', false),
        ('2026-12-24T01:00:00Z', true),
        ('2026-12-24T03:59:59Z', true),
        ('2026-12-24T04:00:00Z', false),
        ('2026-12-24T06:00:00Z', true),
        ('2026-12-24T10:00:00Z', false),
        ('2026-12-26T02:00:00Z', false),
        ('2026-12-24T09:30:00+08:00', true),
      ]) {
        expect(l.isPeak(DateTime.parse(at)), peak, reason: at);
      }
      final night = DateTime.parse('2026-12-24T12:00:00Z');
      expect(l.likely('deepseek-flash', night)!.input, 150000);
      expect(l.likely('unknown', night), isNull);
    });
  });

  test('a list with a wrong part is refused whole', () {
    Map<String, Object?> list([Map<String, Object?> more = const {}]) => {
      'as_of': '2026-12-24',
      'models': {
        'm': {'input': '1', 'output': '2'},
      },
      ...more,
    };
    final p = PriceList.fromJson(list())!;
    expect(p.models['m']!.cached, 1000000, reason: 'the same as sent');
    expect(PriceList.fromJson(p.toJson())!.models, p.models);
    for (final wrong in [
      {'as_of': 'today'},
      {'models': <Object?>[]},
      {
        'models': {
          'm': {'input': 1, 'output': '2'},
        },
      },
      {
        'models': {
          'm': {'input': '-1', 'output': '2'},
        },
      },
      {
        'models': {
          'm': {'input': '1'},
        },
      },
      {'off_peak': 'half'},
      {
        'off_peak': {
          'models': <String, Object?>{},
          'peak_hours_utc': [
            ['04:00', '01:00'],
          ],
          'peak_weekdays': [1],
        },
      },
      {
        'off_peak': {
          'models': <String, Object?>{},
          'peak_hours_utc': <Object?>[],
          'peak_weekdays': [0],
        },
      },
    ]) {
      expect(PriceList.fromJson(list(wrong)), isNull, reason: '$wrong');
    }
    expect(
      EngineProfile.fromJson({'engine': 'x', 'start_limit': 0.5}).$1,
      isNull,
    );
  });

  test('a person\'s own prices are kept with the connection', () {
    final c = Connection(
      id: 'c',
      name: 'C',
      engine: 'other',
      hosted: true,
      baseUrl: 'https://api.example.com',
      models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
      ownPrices: const PriceList(asOf: '2026-12-24', models: {'m1': flash}),
    );
    final (back, problems) = Connection.fromJson(
      jsonDecode(jsonEncode(c.toJson())),
    );
    expect(problems, isEmpty);
    expect(back!.ownPrices!.models, {'m1': flash});
    expect(back, c);
    expect(
      c.copyWith(ownPrices: () => null).toJson(),
      isNot(contains('own_prices')),
    );
    final (none, why) = Connection.fromJson({
      ...c.toJson(),
      'own_prices': {'as_of': '2026-12-24', 'models': 3},
    });
    expect(none, isNull);
    expect(why.single.message, contains('own_prices'));
  });
}
