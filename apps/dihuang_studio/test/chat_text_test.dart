import 'package:dihuang_studio/chat_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Runs as "text" with a letter for each look: b, i, s, c.
List<String> runs(String text) => [
  for (final r in chatRuns(text))
    '${r.bold ? 'b' : ''}${r.italic ? 'i' : ''}${r.struck ? 's' : ''}'
        '${r.code ? 'c' : ''}|${r.text}',
];

List<String> blocks(String text) => [for (final b in chatBlocks(text)) '$b'];

void main() {
  test('blocks: paragraphs, headings, lists, quotes, rules and code', () {
    expect(
      blocks(
        '# Title #\nFirst line\nsecond line\n\nNext.\n'
        '- one\n  goes on\n  - inner\n- two\n\n3. three\n4) four\n'
        '> said\n> more\n---\n```dart\nfinal a = 1;\n\n  b();\n```\nEnd',
      ),
      [
        'heading1(|Title)',
        'paragraph(|First line\nsecond line)',
        'paragraph(|Next.)',
        'item(•|one\ngoes on)',
        'item1(•|inner)',
        'item(•|two)',
        'item(3.|three)',
        'item(4)|four)',
        'quote(|said\nmore)',
        'line(|)',
        'code(dart|final a = 1;\n\n  b();)',
        'paragraph(|End)',
      ],
    );
  });

  test('code that is still coming in is code already', () {
    expect(blocks('Look:\n```\nSELECT *'), [
      'paragraph(|Look:)',
      'code(|SELECT *)',
    ]);
    // Longer fences hold shorter ones, and marks inside code stay.
    expect(blocks('````\n```\n# no\n```\n````'), ['code(|```\n# no\n```)']);
    // Code under a list item loses the item's indent only.
    expect(blocks('1. Run\n   ```sh\n   a\n     b\n   ```\n2. Next'), [
      'item(1.|Run)',
      'code(sh|a\n  b)',
      'item(2.|Next)',
    ]);
  });

  test('tables, with short and long rows', () {
    expect(
      blocks('| A | B |\n|---|:-:|\n| 1 | x\\|y |\n| 2 |\n| 3 | 4 | 5 |'),
      ['table(|[[A, B], [1, x|y], [2, ], [3, 4 | 5]])'],
    );
    // A bar in a sentence is no table.
    expect(blocks('a | b\nc | d'), ['paragraph(|a | b\nc | d)']);
  });

  test('bold, italic, struck and code; marks alone are plain text', () {
    expect(runs('a **b _c_** `d*e*` ~~f~~'), [
      '|a ',
      'b|b ',
      'bi|c',
      '| ',
      'c|d*e*',
      '| ',
      's|f',
    ]);
    for (final plain in [
      '2 * 3 * 4',
      'file_name_here and other_name',
      'a ** b',
      'just one * here',
      'an open `tick',
      'price: 5\$ (**)',
    ]) {
      expect(runs(plain).map((r) => r.substring(1)).join(), plain);
      expect(runs(plain).every((r) => r.startsWith('|')), isTrue);
    }
    expect(runs(r'\*not\* bold'), ['|*not* bold']);
    expect(runs('你好**世界**'), ['|你好', 'b|世界']);
  });

  test('a link shows where it goes', () {
    expect(runs('See [the guide](https://example.com/a).'), [
      '|See ',
      '|the guide',
      '| (https://example.com/a)',
      '|.',
    ]);
    expect(runs('[https://a.b](https://a.b)'), ['|https://a.b']);
  });

  test('a very long or strange reply is read quickly', () {
    final clock = Stopwatch()..start();
    chatBlocks('word **bold** `code` and more. ' * 20000);
    for (final odd in ['*', '_', '`', '**a ', '[', '|', '> ', '- ', '#']) {
      final text = odd * 20000;
      for (final b in chatBlocks(text)) {
        chatRuns(b.text);
      }
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
  });

  testWidgets('it draws every kind of block, and copies code', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChatText(
              '# H\n\ntext ![pic](https://example.com/p.png)\n\n- a\n\n> q\n\n'
              '---\n\n| A | B |\n|-|-|\n| 1 | 2 |\n\n```\ncode\n```',
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Table), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(
      find.textContaining('https://example.com/p.png', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();
    expect(copied, 'code');
    expect(find.byTooltip('Copied'), findsOneWidget);
  });
}
