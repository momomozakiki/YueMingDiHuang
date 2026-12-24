import 'dart:convert' show utf8;

import 'connection.dart';

/// The [ModelSetting.id] of the longest reply. It is the one setting the
/// core knows by name: it takes the place of the app-wide limit.
const longestReplyId = 'longest_reply';

/// The most tokens a reply from [c] may have: its own setting, else the
/// app-wide limit [appLimit].
int longestReplyOf(Connection c, int appLimit) =>
    switch (c.modelSettings[longestReplyId]) {
      final int n when n > 0 => n,
      _ => appLimit,
    };

/// Where to raise the longest reply of [c], for a reply that was cut off.
String longestReplyAdvice(Connection c) =>
    c.modelSettings[longestReplyId] is int
    ? 'You can raise "Longest reply" on the Connections page.'
    : 'You can raise "Max output tokens" under Runs in Settings.';

enum ModelSettingKind { whole, number, choice, lines }

/// One option of a choice: what is saved, what a person reads, and what it
/// adds to a request.
class ModelSettingOption {
  const ModelSettingOption(this.value, this.label, this.send);

  /// Empty for the server's own default, which is neither saved nor sent.
  final String value;
  final String label;
  final Map<String, Object?> send;
}

/// One setting of the models behind a kind of server: its range, its words
/// for a person, and where it goes in a request. Data from the app's
/// presets. A setting left empty isn't sent, so the server uses its own.
class ModelSetting {
  const ModelSetting({
    required this.id,
    required this.label,
    required this.kind,
    this.hint = '',
    this.more = false,
    this.start,
    this.min = 0,
    this.max = 0,
    this.at = '',
    this.options = const [],
    this.maxLines = 0,
    this.maxEach = 0,
    this.bytes = false,
  });

  final String id, label, hint;
  final ModelSettingKind kind;

  /// Shown under "More model settings".
  final bool more;

  /// What a new connection starts with; null starts empty.
  final Object? start;
  final num min, max;

  /// Where the value goes in the request, such as `options.top_k`.
  final String at;

  /// For a choice.
  final List<ModelSettingOption> options;

  /// For lines: how many, how long each may be, and whether that counts
  /// bytes instead of characters.
  final int maxLines, maxEach;
  final bool bytes;

  /// Null when [v] can be used, else why not.
  String? problem(Object? v) {
    if (v == null) return null;
    switch (kind) {
      case ModelSettingKind.whole:
        if (v is! int) return 'Type a whole number.';
        return v < min || v > max ? _range : null;
      case ModelSettingKind.number:
        if (v is! num || !v.isFinite) return 'Type a number.';
        return v < min || v > max ? _range : null;
      case ModelSettingKind.choice:
        return options.any((o) => o.value == v) ? null : 'Pick one of these.';
      case ModelSettingKind.lines:
        if (v is! List) return 'Type one on each line.';
        if (v.any((x) => x is! String || x.isEmpty)) return 'No empty lines.';
        if (v.length > maxLines) return 'At most $maxLines lines.';
        final long = v.cast<String>().any(
          (x) => (bytes ? utf8.encode(x).length : x.length) > maxEach,
        );
        return long
            ? 'Each line has at most $maxEach ${bytes ? 'bytes' : 'characters'}.'
            : null;
    }
  }

  String get _range => 'Must be ${show(min)} to ${show(max)}.';

  /// The range in words, or empty for a choice.
  String get range => switch (kind) {
    ModelSettingKind.whole ||
    ModelSettingKind.number => '${show(min)} to ${show(max)}',
    ModelSettingKind.lines =>
      'Up to $maxLines, each at most $maxEach ${bytes ? 'bytes' : 'characters'}',
    ModelSettingKind.choice => '',
  };

  /// A number for a person: 393216 as 393,216.
  static String show(num n) {
    if (n is! int && n != n.roundToDouble()) return '$n';
    return '${n.toInt()}'.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (m) => '${m[1]},',
    );
  }

  /// Reads what a person typed: the value (null for empty), or why not.
  (Object?, String?) read(String text) {
    final Object? v;
    switch (kind) {
      case ModelSettingKind.whole || ModelSettingKind.number:
        final t = text.trim().replaceAll(',', '');
        if (t.isEmpty) return (null, null);
        final n = num.tryParse(t);
        if (n == null) return (null, 'Type a number.');
        v = kind == ModelSettingKind.whole && n is double
            ? (n == n.roundToDouble() && n.abs() < 1e15 ? n.toInt() : n)
            : n;
      case ModelSettingKind.choice:
        if (text.isEmpty) return (null, null);
        v = text;
      case ModelSettingKind.lines:
        final t = text.replaceAll('\r', '');
        if (t.isEmpty) return (null, null);
        v = t.split('\n');
    }
    final p = problem(v);
    return p == null ? (v, null) : (null, p);
  }

  /// The text a person edits for [v].
  static String write(Object? v) => switch (v) {
    null => '',
    final List<Object?> l => l.join('\n'),
    _ => '$v',
  };

  static final _id = RegExp(r'^[a-z][a-z_]{0,39}$');
  static final _at = RegExp(r'^[a-z_]{1,40}(\.[a-z_]{1,40}){0,2}$');

  /// Parts of a request that are never a setting's to change.
  static const _fixed = {
    'model',
    'messages',
    'tools',
    'stream',
    'stream_options',
  };

  /// Reads one setting of a profile, or null when it is wrong.
  static ModelSetting? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = json['id'], label = json['label'];
    final kind = ModelSettingKind.values.asNameMap()[json['kind']];
    if (id is! String || !_id.hasMatch(id)) return null;
    if (label is! String || label.isEmpty || kind == null) return null;
    final at = json['send'] ?? '';
    if (at is! String) return null;
    if (kind != ModelSettingKind.choice &&
        (!_at.hasMatch(at) || _fixed.contains(at.split('.').first))) {
      return null;
    }
    final options = <ModelSettingOption>[];
    if (kind == ModelSettingKind.choice) {
      final list = json['options'];
      if (list is! List<Object?> || list.isEmpty) return null;
      for (final o in list) {
        if (o is! Map<String, Object?>) return null;
        final value = o['value'], text = o['label'];
        final send = o['send'] ?? const <String, Object?>{};
        if (value is! String || text is! String) return null;
        if (send is! Map<String, Object?>) return null;
        if (value.isEmpty != send.isEmpty) return null;
        if (send.keys.any(_fixed.contains)) return null;
        options.add(ModelSettingOption(value, text, send));
      }
    }
    num number(String key) => json[key] is num ? json[key] as num : 0;
    final s = ModelSetting(
      id: id,
      label: label,
      kind: kind,
      hint: json['hint'] is String ? json['hint'] as String : '',
      more: json['more'] == true,
      start: json['start'],
      min: number('min'),
      max: number('max'),
      at: at,
      options: options,
      maxLines: number('max_lines').toInt(),
      maxEach: number('max_each').toInt(),
      bytes: json['unit'] == 'bytes',
    );
    return s.problem(s.start) == null ? s : null;
  }
}

/// When a setting does nothing: [say] is shown while another setting has one
/// of the values in [when] (and, with [models], on one of those models).
class NoEffectRule {
  const NoEffectRule({
    required this.setting,
    required this.when,
    required this.say,
    this.models = const [],
  });

  final String setting, say;
  final Map<String, List<Object?>> when;
  final List<String> models;

  bool applies(Connection c) =>
      c.modelSettings[setting] != null &&
      (models.isEmpty || models.contains(c.model)) &&
      when.entries.every((e) => e.value.contains(c.modelSettings[e.key] ?? ''));

  static NoEffectRule? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final setting = json['setting'], say = json['say'];
    final when = json['when'], models = json['models'] ?? const <Object?>[];
    if (setting is! String || say is! String) return null;
    if (when is! Map<String, Object?> || models is! List<Object?>) return null;
    if (when.values.any((v) => v is! List<Object?>)) return null;
    return NoEffectRule(
      setting: setting,
      say: say,
      when: {for (final e in when.entries) e.key: e.value! as List<Object?>},
      models: models.whereType<String>().toList(),
    );
  }
}

/// Puts [value] at the dotted path [at] of [body], making the maps on the
/// way.
void putAt(Map<String, Object?> body, String at, Object? value) {
  final parts = at.split('.');
  var here = body;
  for (final p in parts.take(parts.length - 1)) {
    final next = here[p];
    here = next is Map<String, Object?> ? next : here[p] = <String, Object?>{};
  }
  here[parts.last] = value;
}

/// Adds [more] to [body]: maps are joined, anything else takes the place.
void mergeInto(Map<String, Object?> body, Map<String, Object?> more) {
  for (final MapEntry(:key, :value) in more.entries) {
    final old = body[key];
    if (value is Map<String, Object?>) {
      final into = old is Map<String, Object?> ? old : <String, Object?>{};
      mergeInto(into, value);
      body[key] = into;
    } else {
      body[key] = value;
    }
  }
}
