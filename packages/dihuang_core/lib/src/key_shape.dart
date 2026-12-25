/// Where a key may start: not inside a word, so `task-management-app-v2` and
/// `flask-sqlalchemy-extension` aren't taken for one at their "sk-". A `-`,
/// `_`, `/` or `\` before it does count as a start: a key in an address or
/// after a label must be found, and a rare word such as `my-sk-learn-app-v2`
/// is the lesser harm, as the person is told. The last three parts are for
/// text inside other text, where `%3D`, `\n` and `\u003d` end in a letter.
const _start =
    r'(?:(?<![A-Za-z0-9])|(?<=%[0-9A-Fa-f]{2})|(?<=\\[nrt])|'
    r'(?<=\\u[0-9A-Fa-f]{4}))';

const _shapes =
    r'sk-(?=[A-Za-z_-]{0,200}\d)[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|'
    r'github_pat_[A-Za-z0-9_]{20,}|tvly-[A-Za-z0-9-]{16,}|AKIA[0-9A-Z]{16}|'
    r'AIza[0-9A-Za-z_-]{30,}|xox[baprs]-[A-Za-z0-9-]{10,}|'
    r'[Bb]earer\s+(?=[A-Za-z._~+/=-]*\d)[A-Za-z0-9._~+/=-]{20,}';
const _privateKey = r'-----BEGIN [A-Z ]*PRIVATE KEY-----';

/// Text shaped like a key: the same shapes the repository's secret scan looks
/// for, and a long word after "Bearer". A `sk-` word needs a digit near its
/// start, so names such as `sk-chasing-dot-before` aren't taken for one. This
/// is the app's only list of key shapes, so that no place refuses what
/// another let in.
final _keyShape = RegExp('$_start(?:$_shapes)|$_privateKey');

/// The same right after a key that was taken out, where any place is a start.
final _nextKey = RegExp('$_shapes|$_privateKey');
final _privateKeyEnd = RegExp(r'-----END [A-Z ]*-----');

/// A whole value that is an Authorization header, whatever its key is like.
/// In running text "bearer tokens" are plain words, so [holdsKey] doesn't
/// use it.
final _header = RegExp(r'^\s*bearer\s+\S+\s*$', caseSensitive: false);

/// True when [text] holds something shaped like a key.
bool holdsKey(String text) => _keyShape.hasMatch(text);

/// True when [value], one field of something saved, holds a key or is an
/// Authorization header.
bool valueHoldsKey(String value) => holdsKey(value) || _header.hasMatch(value);

/// True when a text anywhere in [json] holds a key, the names of its fields
/// too. For values as they are: written as JSON, a line break before a key
/// becomes a letter.
bool jsonHoldsKey(Object? json) => switch (json) {
  final String s => holdsKey(s),
  final Map<Object?, Object?> m =>
    m.keys.any(jsonHoldsKey) || m.values.any(jsonHoldsKey),
  final Iterable<Object?> l => l.any(jsonHoldsKey),
  _ => false,
};

/// [text] with everything shaped like a key taken out, so that [holdsKey] is
/// never true of what is left. A private key goes with its lines, to its end or
/// that of the text. Each part of [text] is looked at once, however many keys
/// there are.
String withoutKeys(String text) {
  Match? found = _keyShape.firstMatch(text);
  if (found == null) return text;
  final out = StringBuffer();
  var at = 0;
  while (found != null) {
    out
      ..write(text.substring(at, found.start))
      ..write('•••');
    // Keys can follow each other with nothing between them.
    for (Match? key = found; key != null;) {
      at = key.end;
      if (key[0]!.startsWith('-----BEGIN')) {
        final end = _privateKeyEnd.allMatches(text, at).firstOrNull;
        at = end?.end ?? text.length;
      }
      key = _nextKey.matchAsPrefix(text, at);
    }
    found = _keyShape.allMatches(text, at).firstOrNull;
  }
  out.write(text.substring(at));
  return out.toString();
}
