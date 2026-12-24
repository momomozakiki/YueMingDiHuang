import 'dart:convert';

import 'key_shape.dart';
import 'settings.dart' show coreSettings;
import 'tool_server.dart' show KeyNeed;

const _words = 'key|token|secret|password|passwd|authori[sz]ation|bearer';

final _field = RegExp(_words, caseSensitive: false);

/// True when a field called [name] suggests that someone put a key in a file.
bool isKeyField(String name) => _field.hasMatch(name);

/// The same, and what the app never reads back as a connection: how a server
/// takes its key is `credential`, and only `credential_ref` (the name of an
/// environment variable) and `credential_stored` are surely no key.
const _hiddenWords = '(?:$_words|credential(?!_ref|_stored))';
final _hiddenField = RegExp(_hiddenWords, caseSensitive: false);

/// A name with such a word in text that isn't whole JSON, up to its value. A
/// lost quote must not hide it, so the quotes around it don't matter.
final _named = RegExp(
  _hiddenWords + r'''[^"'\\{}\[\],:=\r\n]{0,200}\\*["']?\s*[:=]\s*''',
  caseSensitive: false,
);
final _bearer = RegExp(
  r'''(bearer(?:\s|\\[nrt])+)[^\s"'\\,}\]]+''',
  caseSensitive: false,
);
final _plain = RegExp(
  r'^(?:-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false|null)$',
);

/// A private key with its lines, to its end or that of the text.
final _privateKey = RegExp(
  r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*-----|$)',
);

const _mark = '•••';

/// The app's own words in such a field: how a server takes its key, and the
/// name of a setting in the list of changes.
final _ownWords = {
  for (final k in KeyNeed.values) k.name,
  for (final s in coreSettings) s.key,
};

/// [text], a file that may be damaged, with what is or may be a key taken out.
/// It finds all that `fileHoldsKey` refuses and more: in a copy that is only
/// there to be looked at, a word too few is the lesser harm. Numbers, true and
/// false stay. The same [text] comes back when there was nothing to take out.
String fileWithoutKeys(String text) {
  Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return _loose(text);
  }
  var found = false;
  String hide() {
    found = true;
    return _mark;
  }

  String clean(String s) {
    final out = _shapes(s);
    if (out != s) found = true;
    return valueHoldsKey(out) ? hide() : out;
  }

  Object? walk(
    Object? v, {
    bool hidden = false,
    bool names = true,
    bool prices = false,
  }) => switch (v) {
    String s when hidden => _ownWords.contains(s) ? s : hide(),
    String s => clean(s),
    Map<String, Object?> m when hidden && m.isNotEmpty => hide(),
    // Models are listed by their names, and one may be called Keye.
    Map<String, Object?> m => {
      for (final e in m.entries)
        clean(e.key): walk(
          e.value,
          hidden: names && _hiddenField.hasMatch(e.key),
          names: !prices || e.key != 'models',
          prices: e.key == 'own_prices',
        ),
    },
    List<Object?> l => [for (final i in l) walk(i, hidden: hidden)],
    _ => v,
  };
  final out = walk(json);
  return found ? const JsonEncoder.withIndent('  ').convert(out) : text;
}

String _shapes(String text) => withoutKeys(text.replaceAll(_privateKey, _mark));

/// For text that isn't JSON, where nothing says for sure what is a name and
/// what a value.
String _loose(String text) {
  // A letter may be written as its number.
  final plain = text.replaceAllMapped(RegExp(r'\\u00([2-7][0-9A-Fa-f])'), (m) {
    final c = String.fromCharCode(int.parse(m[1]!, radix: 16));
    return RegExp('[A-Za-z0-9_-]').hasMatch(c) ? c : m[0]!;
  });
  final out = StringBuffer();
  var at = 0;
  while (true) {
    final name = _named.allMatches(plain, at).firstOrNull;
    if (name == null) break;
    out.write(plain.substring(at, name.end));
    at = name.end;
    final end = _valueEnd(plain, at);
    final value = plain.substring(at, end);
    final word = value.replaceAll(RegExp(r'''^[\\"']+|[\\"'\s]+$'''), '');
    out.write(
      word.isEmpty || _plain.hasMatch(value.trim()) || _ownWords.contains(word)
          ? value
          : '"$_mark"',
    );
    at = end;
  }
  out.write(plain.substring(at));
  final clean = _shapes('$out')
      .replaceAllMapped(_bearer, (m) => '${m[1]}$_mark');
  return clean == plain ? text : clean;
}

/// Where the value that starts at [at] ends: at its quote or bracket, or at
/// the end of the text when that is missing.
int _valueEnd(String text, int at) {
  var i = at;
  while (i < text.length && text[i] == r'\') {
    i++;
  }
  if (i >= text.length) return i;
  final slashes = i - at, first = text[i];
  if (first == '"' || first == "'") {
    var before = 0;
    for (var j = i + 1; j < text.length; j++) {
      if (text[j] == first &&
          (slashes == 0 ? before.isEven : before <= slashes)) {
        return j + 1;
      }
      before = text[j] == r'\' ? before + 1 : 0;
    }
    return text.length;
  }
  if (first == '{' || first == '[') {
    var depth = 0;
    for (var j = i; j < text.length; j++) {
      switch (text[j]) {
        case '"':
          j = _valueEnd(text, j) - 1;
        case '{' || '[':
          depth++;
        case '}' || ']':
          if (--depth == 0) return j + 1;
      }
    }
    return text.length;
  }
  final end = text.indexOf(RegExp(r'[,}\]\r\n]'), i);
  return end < 0 ? text.length : end;
}
