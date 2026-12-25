import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

String? siteOf(String address) => SiteAddress.read(address).$1?.site.toString();

void main() {
  test('one site has one plain form', () {
    const forms = {
      'https://Example.com': 'https://example.com',
      'HTTPS://example.com:443/a?b#c': 'https://example.com',
      'https://example.com:8443/': 'https://example.com:8443',
      'https://xn--pypal-4ve.com/x': 'https://xn--pypal-4ve.com',
      'https://8.8.8.8/': 'https://8.8.8.8',
      'http://localhost:3000/a': 'http://localhost:3000',
      'http://127.0.0.1': 'http://127.0.0.1',
      'http://[::1]:80/': 'http://[::1]',
      'http://[0:0:0:0:0:0:0:1]:80/': 'http://[::1]',
      'https://[2606:4700::1111]/': 'https://[2606:4700:0:0:0:0:0:1111]',
    };
    forms.forEach((a, site) => expect(siteOf(a), site, reason: a));
  });

  test('only an app on this PC is an own app', () {
    bool own(String a) => SiteAddress.read(a).$1!.site.isOwnApp;
    expect(own('http://localhost:3000'), isTrue);
    expect(own('https://127.0.0.1'), isTrue);
    expect(own('http://[::1]:5000'), isTrue);
    expect(own('https://localhost.example.com'), isFalse);
    expect(own('https://127.0.0.1.example.com'), isFalse);
  });

  group('refuses', () {
    const refused = {
      'other schemes': [
        'ftp://example.com',
        'file:///c:/x',
        'javascript:alert(1)',
        'data:text/html,x',
        'about:blank',
        'chrome://settings',
        'example.com',
        '',
      ],
      'what a browser mends': [
        'https:example.com',
        'https:/example.com',
        'https:///example.com',
        r'https:\\example.com',
        r'https://example.com\@evil.com',
        ' https://example.com',
        'https://exam\nple.com',
        'https://exam\tple.com',
        'https://example.com:',
        'https://example.com:99999',
        'https://example.com:0443',
        'https://exa%6dple.com',
      ],
      'a user name': [
        'https://example.com@evil.com',
        'https://a:b@example.com/',
        'https://@example.com',
      ],
      'letters outside a to z': [
        'https://p\u0430ypal.com',
        'https://例え.jp',
        'https://example\u3002com',
        'https://example.com\uff0fevil.com',
        'https://exam\u200bple.com',
        'https://example.com/\u202egnp',
      ],
      'odd IP addresses': [
        'http://127.1',
        'http://2130706433',
        'http://0x7f000001',
        'http://0x7f.0.0.1',
        'http://0177.0.0.1',
        'https://1.1',
        'https://8.8.8.010',
        'https://8.8.8.256',
        'https://8.8.8.8.',
        'https://example.0x1',
      ],
      'addresses inside': [
        'https://0.0.0.0',
        'http://0.0.0.0:3000',
        'https://127.0.0.2',
        'https://10.0.0.1',
        'https://172.16.0.1',
        'https://192.168.1.1',
        'https://169.254.169.254',
        'https://100.64.0.1',
        'https://224.0.0.1',
        'https://240.0.0.1',
        'https://255.255.255.255',
        'https://[::]',
        'https://[fe80::1]',
        'https://[fc00::1]',
        'https://[ff02::1]',
        'https://[2001:db8::1]',
        'https://[64:ff9b::a00:1]',
        'https://[::ffff:127.0.0.1]',
        'https://[::ffff:10.0.0.1]',
        'https://[::ffff:8.8.8.8]',
        'https://[::127.0.0.1]',
      ],
      'names inside': [
        'https://printer',
        'https://nas.local',
        'https://nas.lan',
        'https://api.internal',
        'https://app.localhost',
        'https://localhost.',
        'https://nas.local.',
        'https://example..com',
        'https://-a.com',
      ],
      'plain http on the internet': ['http://example.com', 'http://8.8.8.8'],
    };
    refused.forEach((what, addresses) {
      test(what, () {
        for (final a in addresses) {
          final (address, why) = SiteAddress.read(a);
          expect(address, isNull, reason: a);
          expect(why!.message, isNotEmpty);
        }
      });
    });

    test('one longer than can be judged', () {
      final (a, why) = SiteAddress.read('https://a.com/${'x' * 5000}');
      expect(a, isNull);
      expect(why!.code, 'address_too_long');
    });

    test('a name in other letters, and says how to write it', () {
      expect(
        SiteAddress.read('https://p\u0430ypal.com').$2!.message,
        contains('xn--'),
      );
    });
  });
}
