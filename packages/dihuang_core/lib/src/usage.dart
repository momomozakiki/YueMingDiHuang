import 'dart:convert';

import 'chat.dart';

/// What a paid call was made for: a chat, by its id, or the canvas.
class UsagePlace {
  const UsagePlace.chat(this.chat);
  const UsagePlace.canvas() : chat = '';

  /// The chat's id; empty for the canvas.
  final String chat;
  bool get isCanvas => chat.isEmpty;
}

/// One paid call in the record. It holds no text of a message and no key.
class UsageCall {
  UsageCall({
    required this.id,
    required this.at,
    required this.service,
    required this.model,
    required this.place,
    required this.held,
  });

  final String id;
  final DateTime at;

  /// Whose limit it counts for; see [SpendGuard.serviceOf].
  final String service;
  final String model;
  final UsagePlace place;

  /// The most it could cost, set aside before it was sent, in nano.
  final int held;

  /// What it cost at the listed price, in nano; null while it is under way
  /// and for good when nobody said how many tokens it took.
  int? cost;

  /// What it likely cost at the price of its hour, where that differs.
  int? likely;

  /// `ok`, or the problem it ended with; null while it is under way.
  String? status;
  ReplyCounts counts = ReplyCounts.none;

  /// What it counts for against the limit.
  int get counted => cost ?? held;
}

/// The record of what paid calls cost and of every limit set, read from a
/// file of one JSON object a line that is only ever added to: a line before
/// each call with the most it could cost, and one after it.
class UsageLog {
  final _calls = <String, UsageCall>{};
  final _limits = <String, int>{};
  final _counted = <String, int>{};
  int _lines = 0;

  /// The line that couldn't be read, unless the next one says it was cut off.
  int? _broken;

  /// Why the record can't be trusted, or null.
  String? problem;

  static const formatName = 'yueming_dihuang.usage';
  static const formatVersion = 1;

  static final header = _line({'format': formatName, 'version': formatVersion});

  /// Marks the line before it as one that a crash cut off. Such a line was
  /// never relied on: nothing is sent until its line is written whole.
  static final cutOff = _line({'t': 'cut'});

  static String _line(Map<String, Object?> json) => '${jsonEncode(json)}\n';

  bool get isEmpty => _lines == 0;
  Iterable<UsageCall> get calls => _calls.values;
  UsageCall? callOf(String id) => _calls[id];
  Iterable<UsageCall> of(String service) =>
      _calls.values.where((c) => c.service == service);

  /// What counts against the limit of [service]: every known cost, and the
  /// most a call could have cost where that isn't known.
  int counted(String service) => _counted[service] ?? 0;
  int? limitOf(String service) => _limits[service];

  /// Reads more lines, whole ones only.
  void read(String text) {
    for (final line in const LineSplitter().convert(text)) {
      _lines++;
      if (problem != null) return;
      if (line.trim().isEmpty) continue;
      if (!_readLine(line)) {
        if (_broken != null) return _stop(_broken!);
        _broken = _lines;
      } else if (_broken != null) {
        return _stop(_broken!);
      }
    }
  }

  /// True once no unreadable line waits for its mark.
  bool get whole => _broken == null;

  void _stop(int line) => problem = 'line $line can\'t be read';

  bool _readLine(String line) {
    final Object? read;
    try {
      read = jsonDecode(line);
    } on FormatException {
      return false;
    }
    if (read is! Map<String, Object?>) return false;
    final json = read;
    if (_lines == 1 || json.containsKey('format')) {
      if (json['format'] != formatName) {
        problem = 'it isn\'t a usage record';
        return true;
      }
      final version = json['version'];
      if (version is int && version <= formatVersion) return true;
      problem = 'it is from a newer version of the app';
      return true;
    }
    if (json['t'] == 'cut') {
      _broken = null;
      return true;
    }
    final at = json['at'] is String ? DateTime.tryParse('${json['at']}') : null;
    if (at == null) return false;
    int? count(String key) => switch (json[key]) {
      final int n when n >= 0 => n,
      _ => null,
    };
    final id = json['id'], service = json['service'];
    switch (json['t']) {
      case 'limit':
        final nano = count('nano');
        if (service is! String || nano == null) return false;
        _limits[service] = nano;
        return true;
      case 'hold':
        final nano = count('nano'), model = json['model'], chat = json['chat'];
        if (id is! String ||
            service is! String ||
            model is! String ||
            nano == null ||
            _calls.containsKey(id)) {
          return false;
        }
        _calls[id] = UsageCall(
          id: id,
          at: at,
          service: service,
          model: model,
          place: chat is String && chat.isNotEmpty
              ? UsagePlace.chat(chat)
              : const UsagePlace.canvas(),
          held: nano,
        );
        _counted[service] = counted(service) + nano;
        return true;
      case 'free':
        final c = id is String ? _calls.remove(id) : null;
        if (c == null) return false;
        _counted[c.service] = counted(c.service) - c.counted;
        return true;
      case 'done':
        final c = id is String ? _calls[id] : null;
        final status = json['status'];
        if (c == null || c.status != null || status is! String) return false;
        final before = c.counted;
        Duration? span(String key) => switch (count(key)) {
          null => null,
          final n => Duration(milliseconds: n),
        };
        c
          ..status = status
          ..cost = count('nano')
          ..likely = count('likely_nano')
          ..counts = ReplyCounts(
            input: count('input_tokens'),
            cached: count('cached_tokens'),
            output: count('output_tokens'),
            thinking: count('thinking_tokens'),
            firstWord: span('first_word_ms'),
            took: span('took_ms'),
          );
        _counted[c.service] = counted(c.service) + c.counted - before;
        return true;
      default:
        return false;
    }
  }

  // ---- lines to add -----------------------------------------------------------

  static String _at(DateTime t) => t.toUtc().toIso8601String();

  static String limitLine(DateTime at, String service, int nano) =>
      _line({'t': 'limit', 'at': _at(at), 'service': service, 'nano': nano});

  static String holdLine(UsageCall c) => _line({
    't': 'hold',
    'at': _at(c.at),
    'id': c.id,
    'service': c.service,
    'model': c.model,
    if (!c.place.isCanvas) 'chat': c.place.chat,
    'nano': c.held,
  });

  static String freeLine(DateTime at, String id) =>
      _line({'t': 'free', 'at': _at(at), 'id': id});

  static String doneLine(
    DateTime at,
    String id, {
    required String status,
    required ReplyCounts counts,
    int? cost,
    int? likely,
  }) => _line({
    't': 'done',
    'at': _at(at),
    'id': id,
    'status': status,
    'nano': ?cost,
    'likely_nano': ?likely,
    'input_tokens': ?counts.input,
    'cached_tokens': ?counts.cached,
    'output_tokens': ?counts.output,
    'thinking_tokens': ?counts.thinking,
    'first_word_ms': ?counts.firstWord?.inMilliseconds,
    'took_ms': ?counts.took?.inMilliseconds,
  });
}

/// A count over several calls: the sum of those that said, and whether some
/// didn't.
class UsageCount {
  int? sum;
  bool someMissing = false;

  void add(int? n) {
    if (n == null) {
      someMissing = true;
    } else {
      sum = (sum ?? 0) + n;
    }
  }
}

/// What several calls add up to.
class UsageSum {
  UsageSum([Iterable<UsageCall> calls = const []]) {
    calls.forEach(add);
  }

  int calls = 0;
  final input = UsageCount(), cached = UsageCount(), output = UsageCount();

  /// Known costs, and what is still set aside for calls without one, in nano.
  int cost = 0, held = 0;

  /// What it all likely cost at the price of each hour.
  int likely = 0;
  int _shareOf = 0, _share = 0;

  int get counted => cost + held;

  /// How much of what was sent came from cache, over the calls that said both.
  double? get cacheShare => _shareOf == 0 ? null : _share / _shareOf;

  void add(UsageCall c) {
    calls++;
    input.add(c.counts.input);
    cached.add(c.counts.cached);
    output.add(c.counts.output);
    if ((c.counts.input, c.counts.cached) case (final i?, final k?)) {
      _shareOf += i;
      _share += k;
    }
    if (c.cost case final n?) {
      cost += n;
      likely += c.likely ?? n;
    } else {
      held += c.held;
      likely += c.held;
    }
  }
}

/// [calls] summed by [name], the one used last first.
List<(T, UsageSum)> sumBy<T>(
  Iterable<UsageCall> calls,
  T Function(UsageCall c) name,
) {
  final sums = <T, UsageSum>{};
  final last = <T, DateTime>{};
  for (final c in calls) {
    final n = name(c);
    (sums[n] ??= UsageSum()).add(c);
    final t = last[n];
    if (t == null || c.at.isAfter(t)) last[n] = c.at;
  }
  final names = sums.keys.toList()
    ..sort((a, b) => last[b]!.compareTo(last[a]!));
  return [for (final n in names) (n, sums[n]!)];
}

/// [calls] as a file for a spreadsheet, a line each, oldest first. What nobody
/// said is an empty cell. [chatName] names a chat, or gives null for one that
/// was deleted.
String usageCsv(
  Iterable<UsageCall> calls, {
  required String? Function(String chat) chatName,
}) {
  final out = StringBuffer();
  void row(List<Object?> cells) =>
      out.write('${cells.map(_cell).join(',')}\r\n');
  row(const [
    'start (UTC)',
    'service',
    'model',
    'used in',
    'chat',
    'status',
    'tokens in',
    'from cache',
    'not from cache',
    'tokens out',
    'thinking tokens',
    'first text ms',
    'total ms',
    'cost USD',
    'held USD',
    'likely cost USD',
  ]);
  final all = calls.toList()..sort((a, b) => a.at.compareTo(b.at));
  for (final c in all) {
    final n = c.counts;
    row([
      c.at.toUtc().toIso8601String(),
      c.service,
      c.model,
      c.place.isCanvas ? 'Canvas' : 'Chat',
      c.place.isCanvas ? null : chatName(c.place.chat) ?? 'Deleted chat',
      c.status ?? 'not finished',
      n.input,
      n.cached,
      n.input == null || n.cached == null ? null : n.input! - n.cached!,
      n.output,
      n.thinking,
      n.firstWord?.inMilliseconds,
      n.took?.inMilliseconds,
      _Money.of(c.cost),
      _Money.of(c.cost == null ? c.held : 0),
      _Money.of(c.cost == null ? null : c.likely ?? c.cost),
    ]);
  }
  return '$out';
}

/// An amount written out whole, so a spreadsheet reads it as a number.
class _Money {
  const _Money(this.nano);
  final int nano;
  static _Money? of(int? nano) => nano == null ? null : _Money(nano);
  @override
  String toString() =>
      '${nano ~/ 1000000000}.${'${nano % 1000000000}'.padLeft(9, '0')}';
}

/// A text always stands in quotes, and one that a spreadsheet could run as a
/// formula gets a mark in front.
String _cell(Object? v) {
  if (v == null) return '';
  if (v is num || v is _Money) return '$v';
  final t = '$v'.replaceAllMapped(
    RegExp(r'(^|[;\t])(?=[\s"]*[=+\-@＝＋－＠])'),
    (m) => "${m[1]}'",
  );
  return '"${t.replaceAll('"', '""')}"';
}
