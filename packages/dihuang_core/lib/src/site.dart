import 'dart:io' show InternetAddress, InternetAddressType;

import 'address.dart';
import 'problem.dart';
import 'unseen.dart';

/// One site: a scheme, an exact host and a port. Two addresses are on the same
/// site only when all three are the same.
class Site {
  const Site._(this.scheme, this.host, this.port);
  final String scheme, host;
  final int port;

  /// An app on this PC. Told by the address alone: nothing a page says can
  /// make it one.
  bool get isOwnApp => _ownHosts.contains(host);

  static const _ownHosts = {'localhost', '127.0.0.1', '[::1]'};

  /// In plain technical form, such as `https://xn--pypal-4ve.com`.
  @override
  String toString() =>
      '$scheme://$host${port == _normalPort(scheme) ? '' : ':$port'}';

  @override
  bool operator ==(Object other) => other is Site && '$other' == '$this';
  @override
  int get hashCode => toString().hashCode;
}

int _normalPort(String scheme) => scheme == 'https' ? 443 : 80;

/// An address that a browser may be sent to, read strictly: what a browser
/// could take for another address than we do is refused, not mended.
///
/// Only how it looks is judged. A public name can still point at a home
/// network, so what it leads to is checked again by the filter that the
/// browser goes through, once there is one.
class SiteAddress {
  const SiteAddress._(this.site, this._rest, this._fragment, this.length);
  final Site site;
  final String _rest, _fragment;

  /// The longer of how it was written and how it is sent.
  final int length;

  /// The longest that is read at all.
  static const most = 4096;

  /// Without the part after `#`, which most often is the same page.
  String get page => '$site$_rest';

  @override
  String toString() => '$page$_fragment';

  /// The scheme, then everything up to the path. A browser also takes
  /// `https:host` and `https:\\host`; those are refused.
  static final _parts = RegExp(
    r'^(https?)://([^/?#]*)([/?#].*)?$',
    caseSensitive: false,
  );
  static final _hostPort = RegExp(
    r'^(\[[0-9a-f:.]+\]|[a-z0-9.-]+)(?::([1-9][0-9]{0,4}))?$',
  );

  /// Reads [text], or says why it isn't one that may be opened.
  static (SiteAddress?, GraphProblem?) read(String text) {
    (SiteAddress?, GraphProblem?) no(String code, String message) =>
        (null, GraphProblem(code, message));
    if (text.length > most) {
      return no('address_too_long', 'That address is too long to open.');
    }
    // A browser drops line breaks and turns "\" into "/", so with those it
    // could go elsewhere than what was checked.
    if (text.contains(RegExp(r'[\s\\]')) ||
        showUnseen(text, oneLine: true) != text) {
      return no(
        'bad_address',
        'The address has a space, a backslash or a character that can\'t be '
            'seen in it.',
      );
    }
    final parts = _parts.firstMatch(text);
    if (parts == null || parts[2]!.isEmpty) {
      return no(
        'bad_address',
        'Only a whole http or https address can be opened, such as '
            'https://example.com/a.',
      );
    }
    final scheme = parts[1]!.toLowerCase(), place = parts[2]!.toLowerCase();
    if (place.contains('@')) {
      return no(
        'bad_address',
        'The address has a user name in it, which can hide where it leads.',
      );
    }
    if (place.runes.any((c) => c > 0x7e)) {
      return no(
        'bad_address',
        'The site\'s name has letters outside plain a to z. Use its technical '
            'form, which has xn-- in it.',
      );
    }
    final hostPort = _hostPort.firstMatch(place);
    if (hostPort == null) {
      return no('bad_address', 'The site\'s name isn\'t written plainly.');
    }
    final port = int.parse(hostPort[2] ?? '${_normalPort(scheme)}');
    if (port > 65535) return no('bad_address', 'There is no such port.');
    final (host, why) = _host(hostPort[1]!);
    if (host == null) return no('not_public', why);
    final site = Site._(scheme, host, port);
    if (scheme == 'http' && !site.isOwnApp) {
      return no(
        'not_secure',
        'A site on the internet is only opened over https.',
      );
    }
    final uri = Uri.tryParse('$site${parts[3] ?? ''}');
    if (uri == null) return no('bad_address', 'The address can\'t be read.');
    final rest =
        '${uri.path.isEmpty ? '/' : uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
    final fragment = uri.hasFragment ? '#${uri.fragment}' : '';
    final length = '$site$rest$fragment'.length;
    return (
      SiteAddress._(
        site,
        rest,
        fragment,
        length > text.length ? length : text.length,
      ),
      null,
    );
  }

  /// [h] in the one form it is known by, or null and why it is refused.
  static (String?, String) _host(String h) {
    const inside =
        'That address is on this PC or its own network, or kept for something '
        'else, so it isn\'t opened.';
    const odd = 'Write the address of the site in the ordinary way.';
    if (Site._ownHosts.contains(h)) return (h, '');
    if (h.startsWith('[')) {
      final a = InternetAddress.tryParse(h.substring(1, h.length - 1));
      if (a == null || a.type != InternetAddressType.IPv6) return (null, odd);
      final b = a.rawAddress;
      if (b.take(15).every((x) => x == 0) && b[15] == 1) return ('[::1]', '');
      // An older address inside a new one is a second way to write a site.
      final older =
          b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
      if (older || !isPublicAddress(a)) return (null, inside);
      final groups = [
        for (var i = 0; i < 16; i += 2)
          (b[i] << 8 | b[i + 1]).toRadixString(16),
      ];
      return ('[${groups.join(':')}]', '');
    }
    final labels = h.split('.');
    // A browser reads a name that ends in a number as an IP address, so
    // 127.1, 2130706433 and 0x7f.1 are all this PC.
    if (RegExp(r'^([0-9]+|0x[0-9a-f]*)$').hasMatch(labels.last)) {
      final plain =
          labels.length == 4 &&
          labels.every(
            (l) =>
                RegExp(r'^(0|[1-9][0-9]{0,2})$').hasMatch(l) &&
                int.parse(l) < 256,
          );
      if (!plain) return (null, odd);
      return isPublicAddress(InternetAddress(h)) ? (h, '') : (null, inside);
    }
    if (h.length > 253 ||
        labels.any(
          (l) =>
              l.isEmpty ||
              l.length > 63 ||
              l.startsWith('-') ||
              l.endsWith('-'),
        )) {
      return (null, odd);
    }
    return labels.length > 1 && isPublicHost(h) ? (h, '') : (null, inside);
  }
}
