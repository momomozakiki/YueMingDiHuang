import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

String shown(String text) => ToolAsk(
  server: const ToolServer(id: 'a', name: 'A', kind: 'other', address: ''),
  tool: const KnownTool(name: 't', readOnly: true, digest: ''),
  args: {'q': text},
  reasons: const {},
  agent: 'n1',
).argsText;

void main() {
  test('what can\'t be seen in the arguments is written out', () {
    for (final (code, written) in [
      (0x7f, r'\u007f'),
      (0xa0, r'\u00a0'),
      (0xad, r'\u00ad'),
      (0x34f, r'\u034f'),
      (0x115f, r'\u115f'),
      (0x1160, r'\u1160'),
      (0x1680, r'\u1680'),
      (0x17b4, r'\u17b4'),
      (0x17b5, r'\u17b5'),
      (0x180b, r'\u180b'),
      (0x2003, r'\u2003'),
      (0x200b, r'\u200b'),
      (0x202e, r'\u202e'),
      (0x202f, r'\u202f'),
      (0x205f, r'\u205f'),
      (0x2800, r'\u2800'),
      (0x3000, r'\u3000'),
      (0x3164, r'\u3164'),
      (0xfe00, r'\ufe00'),
      (0xfe0f, r'\ufe0f'),
      (0xfeff, r'\ufeff'),
      (0xffa0, r'\uffa0'),
      (0x1d173, r'\u{1d173}'),
      (0xe0001, r'\u{e0001}'),
      (0xe0041, r'\u{e0041}'),
      (0xe007f, r'\u{e007f}'),
      (0xe0100, r'\u{e0100}'),
      (0xe01ef, r'\u{e01ef}'),
    ]) {
      final char = String.fromCharCode(code);
      expect(shown('a${char}b'), contains('a${written}b'));
      expect(shown('a${char}b'), isNot(contains(char)));
    }
  });

  test('half of a pair is written out, by the encoder or by us', () {
    expect(shown('a\ud83db'), contains(r'a\ud83db'));
    expect(shown('a\udc00b'), contains(r'a\udc00b'));
  });

  test('a name is on one line, and a text keeps its lines', () {
    const odd = 'a\nb\tc\r\nd\re\u{e0041}\ud83d';
    expect(showUnseen(odd), 'a\nb\tc\r\nd\\u000de\\u{e0041}\\ud83d');
    expect(
      showUnseen(odd, oneLine: true),
      r'a\u000ab\u0009c\u000d\u000ad\u000de\u{e0041}\ud83d',
    );
    expect(shownName('Docs 文档 😀'), 'Docs 文档 😀');
    expect(shownName('😀' * 100000).runes, hasLength(64));
    expect(shownName(shownName('\u200b' * 99)), shownName('\u200b' * 99));
  });

  test('ordinary text stays as it is', () {
    for (final text in ['你好，世界', 'Fünf Äpfel', '日本語 한국어', 'a 😀 b 🍚', 'กิน']) {
      expect(shown(text), contains(text));
    }
  });
}
