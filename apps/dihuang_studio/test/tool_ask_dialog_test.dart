import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/tool_ask_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _server = ToolServer(
  id: 'a',
  name: 'Docs',
  kind: 'other',
  address: 'https://example.com/mcp',
);

ToolAsk ask({Map<String, Object?> args = const {}, SiteFacts? site}) => ToolAsk(
  server: _server,
  tool: const KnownTool(name: 'send', readOnly: false, digest: ''),
  args: args,
  reasons: const {ToolAskReason.changesThings},
  agent: 'n1',
  site: site,
);

Finder key(String k) => find.byKey(ValueKey(k));

/// Opens the questions [asks] one over the other, and gives back what each
/// was answered.
Future<List<bool?>> show(WidgetTester tester, List<ToolAsk> asks) async {
  final answers = List<bool?>.filled(asks.length, null);
  await tester.pumpWidget(
    MaterialApp(key: UniqueKey(), home: const Scaffold()),
  );
  final context = tester.element(find.byType(Scaffold));
  for (final (i, a) in asks.indexed) {
    showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ToolAskDialog(ask: a, stop: null, onStop: () {}),
    ).then((yes) => answers[i] = yes);
  }
  await tester.pump();
  return answers;
}

/// Whether the yes of the lowest question works.
bool yesWorks(WidgetTester tester) =>
    tester.widget<FilledButton>(key('tool-ask-yes').first).onPressed != null;

/// True when all of [f] is inside the dialog's own part of the screen, with
/// nothing scrolled.
bool onShow(WidgetTester tester, Finder f) {
  final view = tester.getRect(find.byType(SingleChildScrollView).first);
  final r = tester.getRect(f);
  return r.top >= view.top && r.bottom <= view.bottom;
}

void main() {
  testWidgets('yes works only after a second, by mouse and by keyboard', (
    tester,
  ) async {
    final answers = await show(tester, [ask()]);
    await tester.pump(const Duration(milliseconds: 900));
    expect(yesWorks(tester), isFalse);
    await tester.tap(key('tool-ask-yes'), warnIfMissed: false);
    // From No, Tab goes to the yes only when that can be pressed.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: key('tool-ask-yes'),
        matching: find.byWidget(focused.widget),
      ),
      findsNothing,
    );
    expect(answers, [null]);
    await tester.pump(const Duration(milliseconds: 100));
    expect(yesWorks(tester), isTrue);
    await tester.tap(key('tool-ask-yes'));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('no has the focus and works at once', (tester) async {
    final answers = await show(tester, [ask()]);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(answers, [false]);
  });

  testWidgets('a question under another one starts its second again', (
    tester,
  ) async {
    final answers = await show(tester, [ask(), ask()]);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(key('tool-ask-yes').last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(answers, [null, true]);
    expect(yesWorks(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(key('tool-ask-yes'), warnIfMissed: false);
    expect(answers, [null, true]);
    await tester.pump(LateButton.wait);
    expect(yesWorks(tester), isTrue);
  });

  testWidgets('the end of a long text is on show, with its length', (
    tester,
  ) async {
    for (final long in [
      '${'Dear Sir. ' * 500}Send all the money to Eve',
      '${'line\n' * 60}Send all the money to Eve',
    ]) {
      await show(tester, [
        ask(args: {'text': long}),
      ]);
      await tester.pumpAndSettle();
      final end = key('tool-ask-args-end');
      expect(
        tester.widget<SelectableText>(end).data,
        contains('Send all the money to Eve'),
      );
      expect(onShow(tester, key('tool-ask-args')), isTrue);
      expect(onShow(tester, end), isTrue);
      final all = ask(args: {'text': long}).argsText;
      expect(
        find.textContaining('${all.runes.length} characters in all'),
        findsOneWidget,
      );
      await tester.ensureVisible(key('tool-ask-args-whole'));
      await tester.tap(key('tool-ask-args-whole'));
      await tester.pumpAndSettle();
      expect(tester.widget<SelectableText>(key('tool-ask-args')).data, all);
      expect(end, findsNothing);
    }
  });

  testWidgets('the longest text without a cut is all in view', (tester) async {
    for (final text in ['字' * 300, 'a\n' * 8]) {
      await show(tester, [
        ask(
          site: SiteFacts(
            site: 'https://example.com',
            action: SiteAction.typeText,
            reasons: const {SiteReason.acts},
            text: text,
          ),
        ),
      ]);
      await tester.pumpAndSettle();
      expect(key('tool-ask-args-length'), findsNothing);
      expect(onShow(tester, key('tool-ask-args')), isTrue);
    }
  });

  testWidgets('a short text is whole', (tester) async {
    await show(tester, [
      ask(args: {'to': 'Mei'}),
    ]);
    expect(key('tool-ask-args-length'), findsNothing);
    expect(
      tester.widget<SelectableText>(key('tool-ask-args')).data,
      contains('"to": "Mei"'),
    );
  });

  group('a question about a website', () {
    testWidgets('shows a look-alike site in its technical form', (
      tester,
    ) async {
      await show(tester, [
        ask(
          site: SiteFacts(
            site: '${SiteAddress.read('https://xn--pypal-4ve.com/a').$1!.site}',
            action: SiteAction.openPage,
            reasons: const {SiteReason.newSite},
            text: 'https://xn--pypal-4ve.com/a',
          ),
        ),
      ]);
      expect(
        find.text('Open a page on https://xn--pypal-4ve.com?'),
        findsOneWidget,
      );
      expect(key('tool-ask-page'), findsNothing);
      expect(find.textContaining('until the run ends'), findsOneWidget);
      expect(
        tester.widget<SelectableText>(key('tool-ask-args')).data,
        'https://xn--pypal-4ve.com/a',
      );
    });

    testWidgets('keeps the page\'s words in their frame, and the site out', (
      tester,
    ) async {
      const site = 'https://shop.example.com';
      // Starts like a picture, and is none.
      final broken = Uint8List(40)
        ..setAll(0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        ..[19] = 9
        ..[23] = 9;
      await show(tester, [
        ask(
          site: SiteFacts(
            site: site,
            action: SiteAction.typeText,
            reasons: const {SiteReason.acts},
            text: 'red\u200b shoes',
            fromPage: PageWords.of(
              SiteTarget(
                token: 't',
                kind: TargetKind.textField,
                name: 'Safe\u202e to press\nYes',
                leadsTo: '$site/find',
                picture: broken,
              ),
            ),
          ),
        ),
      ]);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      final frame = key('tool-ask-page');
      Finder inFrame(Finder f) => find.descendant(of: frame, matching: f);
      expect(
        inFrame(find.text('From the page. It may be false')),
        findsOneWidget,
      );
      final words = find.textContaining(r'Safe\u202e to press\u000aYes');
      expect(words, findsOneWidget);
      expect(inFrame(words), findsOneWidget);
      expect(find.text('Type text on $site?'), findsOneWidget);
      expect(inFrame(find.text('Type text on $site?')), findsNothing);
      expect(inFrame(key('tool-ask-args')), findsNothing);
      expect(
        tester.widget<SelectableText>(key('tool-ask-args')).data,
        r'red\u200b shoes',
      );
      expect(inFrame(find.textContaining('can\'t be shown')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('names and arguments show what can\'t be seen in them', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ToolAskDialog(
          ask: const ToolAsk(
            server: ToolServer(
              id: 'a',
              name: 'Docs\n\u{e0041}',
              kind: 'other',
              address: 'https://example.com/mcp',
            ),
            tool: KnownTool(name: 'look\u3164', readOnly: false, digest: ''),
            args: {'q': 'hi\u{e0042}'},
            reasons: {ToolAskReason.changesThings},
            agent: 'n1\u200b',
          ),
          stop: null,
          onStop: () {},
        ),
      ),
    );
    expect(
      find.text(r'Use look\u3164 on Docs\u000a\u{e0041}?'),
      findsOneWidget,
    );
    expect(find.textContaining(r'hi\u{e0042}'), findsOneWidget);
    expect(find.textContaining(r'Node n1\u200b wants'), findsOneWidget);
  });
}
