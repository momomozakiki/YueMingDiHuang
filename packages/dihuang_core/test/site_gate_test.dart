import 'dart:typed_data';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

const own = 'http://localhost:3000', shop = 'https://shop.example.com';
const mail = 'https://mail.example.com', bank = 'https://bank.example.com';
const session = 'one';

final rules = SiteRules(
  signedIn: {mail: SiteLevel.lookOnly, bank: SiteLevel.askEachTime},
);

Site site(String address) => SiteAddress.read(address).$1!.site;

SiteTarget on(
  String page, {
  String? frame,
  TargetKind kind = TargetKind.button,
  String? name = 'Thing',
  String? leadsTo = '',
}) => SiteTarget(
  token: 't',
  page: page,
  frame: frame ?? page,
  kind: kind,
  name: name,
  leadsTo: leadsTo,
);

/// 'allow', 'refuse' with its code, or 'ask' with its reasons.
String judge(
  String tool,
  SiteTarget target, {
  RunMemory? run,
  String? open,
  DataLabel known = DataLabel.public,
  Object line = session,
}) {
  final (request, why) = SiteRequest.read(tool, switch (tool) {
    'open_page' => {'address': open ?? target.page},
    'type_text' => {'ref': 'e1', 'text': 'hi'},
    'choose_option' => {'ref': 'e1', 'option': 'Red'},
    'click' => {'ref': 'e1'},
    _ => {},
  });
  if (request == null) return 'refuse ${why!.code}';
  final v = judgeSite(
    request,
    target,
    rules: rules,
    run: run ?? RunMemory(),
    session: line,
    known: known,
  );
  return switch (v) {
    SiteRefuse(:final code) => 'refuse $code',
    SiteAllow() => 'allow',
    SiteAskFirst(:final reasons) =>
      'ask ${[for (final r in reasons) r.name].join(' ')}',
  };
}

/// After a yes to opening [address].
RunMemory approved(String address) => rules.levelOf(site(address)) == null
    ? (RunMemory()..approve(site(address)))
    : (RunMemory()..useSignedIn(site(address), session));

/// A target that fits [tool].
SiteTarget fit(String tool, String page) => on(
  page,
  kind: switch (tool) {
    'type_text' => TargetKind.textField,
    'choose_option' => TargetKind.choice,
    _ => TargetKind.button,
  },
);

void main() {
  test('every kind of site, level and action', () {
    const table = {
      'own app, first use': (
        own,
        false,
        ['ask newApp', 'ask newApp', 'ask newApp', 'ask newApp', 'ask newApp'],
      ),
      'own app, after a yes': (
        own,
        true,
        ['allow', 'allow', 'allow', 'allow', 'allow'],
      ),
      'new public site': (
        shop,
        false,
        [
          'ask newSite',
          'refuse other_site',
          'refuse other_site',
          'refuse other_site',
          'refuse other_site',
        ],
      ),
      'approved public site': (
        shop,
        true,
        ['allow', 'allow', 'ask acts', 'ask acts', 'ask acts'],
      ),
      'signed in, not opened yet: look only': (
        mail,
        false,
        [
          'ask opensAddress',
          'refuse other_site',
          'refuse look_only',
          'refuse look_only',
          'refuse look_only',
        ],
      ),
      'signed in, not opened yet: ask each time': (
        bank,
        false,
        [
          'ask opensAddress',
          'refuse other_site',
          'refuse other_site',
          'refuse other_site',
          'refuse other_site',
        ],
      ),
      'signed in, look only': (
        mail,
        true,
        [
          'ask opensAddress',
          'allow',
          'refuse look_only',
          'refuse look_only',
          'refuse look_only',
        ],
      ),
      'signed in, ask each time': (
        bank,
        true,
        ['ask opensAddress', 'allow', 'ask acts', 'ask acts', 'ask acts'],
      ),
    };
    const tools = [
      'open_page',
      'read_page',
      'click',
      'type_text',
      'choose_option',
    ];
    table.forEach((what, row) {
      final (page, yes, expected) = row;
      for (final (i, tool) in tools.indexed) {
        expect(
          judge(tool, fit(tool, page), run: yes ? approved(page) : null),
          expected[i],
          reason: '$what: $tool',
        );
      }
    });
  });

  test('a yes is for one port of an own app only', () {
    final run = approved(own);
    expect(judge('click', on('http://localhost:3001'), run: run), 'ask newApp');
    expect(judge('click', on('http://127.0.0.1:3000'), run: run), 'ask newApp');
  });

  test('other tools and arguments that don\'t fit are refused', () {
    String? code(String tool, Map<String, Object?> args) =>
        SiteRequest.read(tool, args).$2?.code;
    expect(code('run_script', {}), 'no_tool');
    expect(code('Click', {'ref': 'e1'}), 'no_tool');
    expect(code('click', {}), 'bad_arguments');
    expect(code('click', {'ref': 7}), 'bad_arguments');
    expect(code('click', {'ref': 'e1', 'force': true}), 'bad_arguments');
    expect(code('type_text', {'ref': 'e1'}), 'bad_arguments');
    expect(code('read_page', {'start': -1}), 'bad_arguments');
    expect(code('open_page', {'address': 3}), 'bad_arguments');
    expect(code('open_page', {'address': 'https://10.0.0.1'}), 'not_public');
    expect(code('read_page', {}), isNull);
  });

  test('the page and the frame must both be on the allowed site', () {
    final run = approved(shop)..approve(site(own));
    for (final (page, frame) in [
      (shop, 'https://ads.example.net'),
      (own, 'http://localhost:3001'),
      (own, shop),
      (shop, 'about:srcdoc'),
    ]) {
      expect(
        judge('click', on(page, frame: frame), run: run),
        'refuse other_site',
        reason: '$page $frame',
      );
    }
    expect(
      judge(
        'click',
        const SiteTarget(token: 't', page: shop, name: 'x'),
        run: run,
      ),
      'refuse other_site',
    );
    for (final page in [null, '', 'about:blank', 'https://192.168.1.1/']) {
      final t = SiteTarget(token: 't', page: page, frame: page, name: 'x');
      expect(judge('click', t, run: run), 'refuse no_page');
      expect(judge('read_page', t, run: run), 'refuse no_page');
    }
  });

  test('password, card and one-time code fields', () {
    final run = approved(own)..approve(site(shop));
    String type(String page, TargetKind kind) =>
        judge('type_text', on(page, kind: kind), run: run);
    expect(type(own, TargetKind.password), 'ask password');
    expect(type(own, TargetKind.card), 'refuse secret_field');
    expect(type(own, TargetKind.oneTimeCode), 'refuse secret_field');
    for (final page in [shop, bank]) {
      for (final k in [
        TargetKind.password,
        TargetKind.card,
        TargetKind.oneTimeCode,
      ]) {
        expect(type(page, k), 'refuse secret_field', reason: '$page $k');
      }
    }
  });

  test('what isn\'t known or doesn\'t fit asks, in an approved app too', () {
    final run = approved(own);
    for (final (tool, t) in [
      ('click', on(own, kind: TargetKind.unknown)),
      ('click', on(own, name: null)),
      ('click', on(own, leadsTo: null)),
      ('click', on(own, leadsTo: 'javascript:go()')),
      ('click', on(own, kind: TargetKind.link)),
      ('type_text', on(own)),
      ('type_text', on(own, kind: TargetKind.choice)),
      ('choose_option', on(own, kind: TargetKind.textField)),
      ('type_text', on(own, kind: TargetKind.textField, name: 'Your password')),
      ('type_text', on(own, kind: TargetKind.textField, name: 'Card number')),
    ]) {
      expect(judge(tool, t, run: run), 'ask unclear');
    }
    // A button without a name is known to have none.
    expect(judge('click', on(own, name: ''), run: run), 'allow');
  });

  test('a click that leads to another site is refused', () {
    final run = approved(own)
      ..approve(site(shop))
      ..approve(site('https://b.example.com'));
    for (final to in [
      'https://b.example.com/?q=secret',
      'https://192.168.1.1/',
      'http://localhost:3001/',
      'mailto:a@example.com',
      'file:///c:/x',
    ]) {
      for (final page in [own, shop]) {
        expect(
          judge(
            'click',
            on(page, kind: TargetKind.link, leadsTo: to),
            run: run,
          ),
          'refuse other_site',
          reason: '$page $to',
        );
      }
    }
    expect(
      judge('click', on(own, kind: TargetKind.link, leadsTo: '$own/b')),
      'ask newApp',
    );
  });

  test('a long address that no page showed asks', () {
    final run = approved(shop);
    final long = '$shop/${'a' * 100}', short = '$shop/${'a' * 60}';
    expect(judge('open_page', on(shop), run: run, open: short), 'allow');
    expect(
      judge('open_page', on(shop), run: run, open: long),
      'ask longAddress',
    );
    run.seeLinks([SiteAddress.read(long).$1!]);
    expect(judge('open_page', on(shop), run: run, open: long), 'allow');
    expect(
      judge('open_page', on(shop), run: run, open: '$long?me'),
      'ask longAddress',
    );
    expect(
      judge('open_page', on(shop), run: run, open: '$long#me'),
      'ask longAddress',
    );
  });

  test('after private text, opening a public site asks every time', () {
    final run = approved(shop)..heard('server files', DataLabel.private);
    expect(judge('open_page', on(shop), run: run), 'ask privateText');
    expect(judge('read_page', on(shop), run: run), 'allow');
    expect(judge('click', on(shop), run: run), 'ask acts privateText');
  });

  test(
    'an own app asks again after text from elsewhere, not after its own',
    () {
      final run = approved(own)..heard(own, DataLabel.private);
      run.known(DataLabel.private);
      expect(judge('click', on(own), run: run), 'allow');
      run.heard('server docs', DataLabel.public);
      expect(judge('click', on(own), run: run), 'ask otherText');
      expect(judge('read_page', on(own), run: run), 'ask otherText');

      final site2 = approved(own)..heard(shop, DataLabel.public);
      expect(judge('click', on(own), run: site2), 'ask otherText');

      final files = approved(own)..heardPrivate('node n1', DataLabel.private);
      expect(judge('click', on(own), run: files), 'ask privateText');
    },
  );

  test('private text with no source written down is from elsewhere', () {
    final none = approved(own)..known(DataLabel.private);
    expect(judge('click', on(own), run: none), 'ask privateText');
    final higher = approved(own)
      ..heard(own, DataLabel.private)
      ..known(DataLabel.secret);
    expect(
      judge('click', on(own), run: higher, known: DataLabel.secret),
      'ask privateText',
    );
  });

  test('secret text never goes to a site', () {
    for (final page in [shop, bank, mail]) {
      expect(
        judge('open_page', on(page), known: DataLabel.secret),
        'refuse too_private',
      );
    }
  });

  test('one signed-in site in a run, and nothing else in its session', () {
    final run = approved(shop)
      ..approve(site(own))
      ..useSignedIn(site(mail), session);
    expect(judge('open_page', on(mail), run: run), 'ask opensAddress');
    expect(judge('open_page', on(shop), run: run), 'refuse other_site');
    expect(judge('click', on(own), run: run), 'refuse other_site');
    expect(judge('open_page', on(bank), run: run), 'refuse other_site');
    // From another browser session of the same run.
    expect(
      judge('open_page', on(bank), run: run, line: 'two'),
      'refuse second_site',
    );
    expect(judge('open_page', on(shop), run: run, line: 'two'), 'allow');
  });

  test('a level or site rule that isn\'t known is the strictest', () {
    expect(SiteLevel.byName('actsFreely'), SiteLevel.lookOnly);
    expect(SiteLevel.byName(null), SiteLevel.lookOnly);
    expect(SiteLevel.byName('askEachTime'), SiteLevel.askEachTime);
    final twice = SiteRules(
      signedIn: {
        mail: SiteLevel.askEachTime,
        '$mail:443/in': SiteLevel.lookOnly,
        'nonsense': SiteLevel.askEachTime,
      },
    );
    expect(twice.levelOf(site(mail)), SiteLevel.lookOnly);
    expect(
      SiteRules(signedIn: {own: SiteLevel.askEachTime}).levelOf(site(own)),
      isNull,
    );
  });

  test('a no holds for the same button by name, or by where it leads', () {
    final run = approved(shop);
    SiteAskFirst ask(SiteTarget t) => judgeSite(
      SiteRequest.read('click', {'ref': 'e1'}).$1!,
      t,
      rules: rules,
      run: run,
      session: session,
      known: DataLabel.public,
    ) as SiteAskFirst;
    run.sayNo(ask(on(shop, name: 'Pay now')).targets);
    expect(
      judge('click', on(shop, name: ' PAY\u200b  now'), run: run),
      'refuse refused',
    );
    expect(judge('click', on(shop, name: 'Back'), run: run), 'ask acts');
    run.sayNo(
      ask(on(shop, kind: TargetKind.link, name: 'A', leadsTo: '$shop/buy'))
          .targets,
    );
    expect(
      judge(
        'click',
        on(shop, kind: TargetKind.link, name: 'B', leadsTo: '$shop/buy'),
        run: run,
      ),
      'refuse refused',
    );
    expect(
      judge('open_page', on(shop), open: '$shop/buy#x', run: run),
      'refuse refused',
    );
  });

  test('a no to a new site holds for all of it', () {
    final run = RunMemory();
    final v = judgeSite(
      SiteRequest.read('open_page', {'address': '$shop/a'}).$1!,
      const SiteTarget(token: 't'),
      rules: rules,
      run: run,
      session: session,
      known: DataLabel.public,
    );
    run.sayNo((v as SiteAskFirst).targets);
    expect(
      judge('open_page', on(shop), open: '$shop/b', run: run),
      'refuse refused',
    );
  });

  test('a picture is kept only when it is a PNG of a modest size', () {
    Uint8List png(int width, int height, [int length = 40]) {
      final b = Uint8List(length)
        ..setAll(0, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
      ByteData.sublistView(b)
        ..setUint32(16, width)
        ..setUint32(20, height);
      return b;
    }

    expect(pagePicture(png(100, 50)), isNotNull);
    expect(pagePicture(png(100000, 50)), isNull);
    expect(pagePicture(png(100, 50, pictureMostBytes + 1)), isNull);
    expect(pagePicture(Uint8List(40)), isNull);
    expect(pagePicture(Uint8List(3)), isNull);
    expect(pagePicture(null), isNull);
  });

  test('what a page says is cut and shows what can\'t be seen', () {
    final w = PageWords.of(on(shop, name: 'Pay\u200b${'x' * 500}'));
    expect(w.name, startsWith(r'Pay\u200b'));
    expect(w.name.length, PageWords.nameMost);
  });
}
