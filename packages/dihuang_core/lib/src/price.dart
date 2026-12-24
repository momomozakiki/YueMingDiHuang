/// Money is counted in whole billionths of a US dollar ("nano"), so adding
/// many small amounts never rounds.
const nanoPerDollar = 1000000000;

/// Reads a plain amount such as `0.50` into units of a dollar's
/// 10^[decimals]th part, or null when it isn't one or has more decimals.
int? readAmount(String text, {int decimals = 9, int most = 1000000}) {
  final m = RegExp(r'^(\d{1,7})(?:\.(\d*))?$').firstMatch(text.trim());
  if (m == null) return null;
  final part = m[2] ?? '';
  if (part.length > decimals) return null;
  final unit = int.parse('1${'0' * decimals}');
  final n =
      int.parse(m[1]!) * unit +
      (part.isEmpty ? 0 : int.parse(part.padRight(decimals, '0')));
  return n > most * unit ? null : n;
}

/// [n], in a dollar's 10^[decimals]th parts, as a plain amount: no digit is
/// lost and no more zeros are shown than two decimals need.
String writeAmount(int n, {int decimals = 9}) {
  final unit = int.parse('1${'0' * decimals}');
  final part = '${n % unit}'
      .padLeft(decimals, '0')
      .replaceFirst(RegExp(r'0+$'), '')
      .padRight(2, '0');
  return '${n ~/ unit}.$part';
}

/// Money for a person: two decimals from a dollar up and for nothing, up to
/// four below that, always rounded up so it never says less than was counted.
String showMoney(int nano) {
  final places = nano == 0 || nano >= nanoPerDollar ? 2 : 4;
  final step = places == 2 ? 10000000 : 100000;
  final up = (nano + step - 1) ~/ step * step;
  final text = '${up % nanoPerDollar}'
      .padLeft(9, '0')
      .substring(0, places)
      .replaceFirst(RegExp(r'0{1,2}$'), '')
      .padRight(2, '0');
  final whole = '${up ~/ nanoPerDollar}'.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
  return 'US\$$whole.$text';
}

/// What one model costs, in US dollars for a million tokens. Kept in
/// millionths of a dollar, so a price may have six decimals.
class ModelPrice {
  const ModelPrice({
    required this.input,
    required this.cached,
    required this.output,
  });

  /// For tokens sent, for those of them the server had kept, and for tokens
  /// written.
  final int input, cached, output;

  static const decimals = 6;

  /// What a call cost, in nano and rounded up. Tokens nobody said were kept
  /// count at the full price.
  int cost({required int input, required int output, int cached = 0}) {
    final kept = cached.clamp(0, input);
    // A millionth of a dollar for a million tokens is a thousandth of a nano
    // for one.
    final n =
        (input - kept) * this.input + kept * this.cached + output * this.output;
    return (n + 999) ~/ 1000;
  }

  /// The most a call can cost, when nothing is kept.
  int most({required int input, required int output}) =>
      (input * (this.input > cached ? this.input : cached) +
          output * this.output +
          999) ~/
      1000;

  Map<String, Object?> toJson() => {
    'input': writeAmount(input, decimals: decimals),
    'cached': writeAmount(cached, decimals: decimals),
    'output': writeAmount(output, decimals: decimals),
  };

  /// Prices are texts in a file, so none is rounded on its way. Without
  /// `cached`, kept tokens cost the same as others.
  static ModelPrice? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    int? at(String key) => switch (json[key]) {
      final String s => readAmount(s, decimals: decimals, most: 10000),
      _ => null,
    };
    final input = at('input'), output = at('output');
    final cached = json['cached'] == null ? input : at('cached');
    if (input == null || output == null || cached == null) return null;
    return ModelPrice(input: input, cached: cached, output: output);
  }

  @override
  bool operator ==(Object other) =>
      other is ModelPrice &&
      other.input == input &&
      other.cached == cached &&
      other.output == output;

  @override
  int get hashCode => Object.hash(input, cached, output);
}

/// The prices of a service's models, as its own page gave them on [asOf].
/// Where the price changes with the hour, [models] holds the higher one.
class PriceList {
  const PriceList({
    required this.asOf,
    required this.models,
    this.source = '',
    this.host = '',
    this.offPeak = const {},
    this.peakHours = const [],
    this.peakDays = const {1, 2, 3, 4, 5, 6, 7},
  });

  /// A day such as `2026-12-24`.
  final String asOf;

  /// The page the prices came from.
  final String source;

  /// The only address these prices hold for, such as `api.example.com`; empty
  /// for any. Someone else may sell the same model at another price.
  final String host;
  final Map<String, ModelPrice> models;

  /// The lower prices, outside [peakHours] on [peakDays].
  final Map<String, ModelPrice> offPeak;

  /// Minutes of the day in UTC, from and up to.
  final List<(int, int)> peakHours;

  /// Days of the week in UTC, 1 for Monday.
  final Set<int> peakDays;

  bool isPeak(DateTime at) {
    if (offPeak.isEmpty) return true;
    final t = at.toUtc();
    final minute = t.hour * 60 + t.minute;
    return peakDays.contains(t.weekday) &&
        peakHours.any((h) => minute >= h.$1 && minute < h.$2);
  }

  /// The price that likely held for [model] at [at]. The app knows no public
  /// holidays, so it can be too high.
  ModelPrice? likely(String model, DateTime at) =>
      isPeak(at) ? models[model] : offPeak[model] ?? models[model];

  static final day = RegExp(r'^\d{4}-\d\d-\d\d$');

  Map<String, Object?> toJson() => {
    'as_of': asOf,
    'models': {for (final e in models.entries) e.key: e.value.toJson()},
  };

  static PriceList? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    Map<String, ModelPrice>? all(Object? list) {
      if (list is! Map<String, Object?> || list.length > 1000) return null;
      final out = <String, ModelPrice>{};
      for (final e in list.entries) {
        final p = ModelPrice.fromJson(e.value);
        if (p == null) return null;
        out[e.key] = p;
      }
      return out;
    }

    final asOf = json['as_of'];
    final models = all(json['models']);
    if (asOf is! String || !day.hasMatch(asOf) || models == null) return null;
    final off = json['off_peak'];
    final source = json['source'] is String ? json['source'] as String : '';
    final host = json['host'] ?? '';
    if (host is! String) return null;
    if (off == null) {
      return PriceList(asOf: asOf, models: models, source: source, host: host);
    }
    if (off is! Map<String, Object?>) return null;
    final offPeak = all(off['models']);
    final hours = off['peak_hours_utc'], days = off['peak_weekdays'];
    if (offPeak == null || hours is! List<Object?> || days is! List<Object?>) {
      return null;
    }
    final spans = <(int, int)>[];
    for (final h in hours) {
      if (h case [final String from, final String to]) {
        final a = _minute(from), b = _minute(to);
        if (a == null || b == null || a >= b) return null;
        spans.add((a, b));
      } else {
        return null;
      }
    }
    if (days.any((d) => d is! int || d < 1 || d > 7)) return null;
    return PriceList(
      asOf: asOf,
      models: models,
      source: source,
      host: host,
      offPeak: offPeak,
      peakHours: spans,
      peakDays: days.cast<int>().toSet(),
    );
  }

  static int? _minute(String t) {
    final m = RegExp(r'^(\d\d):(\d\d)$').firstMatch(t);
    if (m == null) return null;
    final n = int.parse(m[1]!) * 60 + int.parse(m[2]!);
    return n <= 24 * 60 && int.parse(m[2]!) < 60 ? n : null;
  }
}
