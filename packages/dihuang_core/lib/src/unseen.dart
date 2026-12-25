/// [text] with every character that a person can't see, or could take for an
/// ordinary space, written out as its code, such as `\u200b` or `\u{e0041}`.
/// Else a question could hide part of what it is about.
///
/// With [oneLine], for a name, line breaks and other control characters are
/// written out too, so that it can't look like more than a name. Without it,
/// line breaks and tabs stay.
String showUnseen(String text, {bool oneLine = false}) =>
    text.replaceAllMapped(oneLine ? _inNames : _inTexts, (m) {
      final code = m[0]!.runes.first;
      final hex = code.toRadixString(16);
      return code > 0xffff ? '\\u{$hex}' : '\\u${hex.padLeft(4, '0')}';
    });

// Whole code points (`unicode: true`), so an emoji is never taken for the
// half of a pair it is made of. From Unicode's Default_Ignorable_Code_Point
// and White_Space lists, and the few letters that are drawn as nothing.
const _unseen =
    // Control characters, odd spaces and the soft hyphen.
    r'\u007f-\u00a0\u00ad\u1680\u2000-\u200a\u202f\u205f\u3000'
    // Joiners, marks that turn the direction of text, and line separators.
    r'\u034f\u061c\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff'
    // Blank letters: Hangul, Khmer, Mongolian and Braille.
    r'\u115f\u1160\u3164\uffa0\u17b4\u17b5\u180b-\u180f\u2800'
    // Variation selectors, tags, and format marks of scripts and music.
    r'\ufe00-\ufe0f\ufff0-\ufffc\u{13430}-\u{1343f}\u{1bca0}-\u{1bca3}'
    r'\u{1d159}\u{1d173}-\u{1d17a}\u{e0000}-\u{e0fff}'
    // Half of a pair, which is no character at all.
    r'\ud800-\udfff';

final _inNames = RegExp('[\\u0000-\\u001f$_unseen]', unicode: true);
final _inTexts = RegExp(
  '[\\u0000-\\u0008\\u000b\\u000c\\u000e-\\u001f$_unseen]|\\r(?!\\n)',
  unicode: true,
);

/// [text] without the characters that [showUnseen] writes out, to compare names
/// that look the same.
String withoutUnseen(String text) => text.replaceAll(_inNames, '');

/// [text] without the characters inside it that have no width or turn its
/// direction. Fewer than [withoutUnseen] takes: this is for text to pass on,
/// where an emoji's parts and wide spaces have to stay.
String withoutHidden(String text) => text.replaceAll(_hidden, '');

final _hidden = RegExp(
  r'[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]',
);

/// [name] for a person to read: [showUnseen] on one line, at most [max]
/// characters.
String shownName(String name, {int max = 64}) {
  // Cut first, so a huge name costs nothing.
  final cut = String.fromCharCodes(name.runes.take(max + 1));
  final shown = showUnseen(cut, oneLine: true).runes;
  return shown.length <= max
      ? String.fromCharCodes(shown)
      : '${String.fromCharCodes(shown.take(max - 1))}…';
}
