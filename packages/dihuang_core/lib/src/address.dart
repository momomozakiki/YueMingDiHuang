import 'dart:io' show InternetAddress, InternetAddressType;

/// True when [a] is a place on the open internet, and not this PC, its home
/// or office network, or an address kept for something else.
bool isPublicAddress(InternetAddress a) {
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) return _isPublic4(b);
  if (a.type != InternetAddressType.IPv6) return false;
  // An older address written as a new one.
  if (b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) {
    return _isPublic4(b.sublist(12));
  }
  // Only what is given out for the internet, without the parts of it that
  // carry another address inside or are for books.
  return b[0] & 0xe0 == 0x20 &&
      !(b[0] == 0x20 && b[1] == 0x02) &&
      !(b[0] == 0x20 && b[1] == 0x01 && b[2] < 0x02) &&
      !(b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) &&
      !(b[0] == 0x3f && b[1] == 0xff);
}

bool _isPublic4(List<int> b) => switch ((b[0], b[1], b[2])) {
  (0 || 10 || 127, _, _) => false,
  (100, final x, _) when x >= 64 && x < 128 => false,
  (169, 254, _) => false,
  (172, final x, _) when x >= 16 && x < 32 => false,
  (192, 168, _) || (192, 0, 0 || 2) || (192, 88, 99) => false,
  (198, 18 || 19, _) || (198, 51, 100) || (203, 0, 113) => false,
  (final x, _, _) when x >= 224 => false,
  _ => true,
};

/// Endings of names that only mean something on a home or office network.
const _localEndings = [
  '.localhost',
  '.local',
  '.lan',
  '.home',
  '.fritz.box',
  '.home.arpa',
  '.internal',
];

/// A name without a dot, as a home network gives them. One of digits only, or
/// after 0x, is an address in disguise.
final _oneWord = RegExp(r'^(?!0x)(?=[0-9_-]*[a-z])[a-z0-9_-]+$');

/// True when [host], as written in an address, may be on the open internet.
/// Not public means trusted with private text and free of charge, so only what
/// is surely on this PC or its own network is not, and what is unclear is. The
/// name is judged by how it looks and never looked up, so the answer is the
/// same offline and nobody is told of it.
///
/// [isPublicAddress] is the other way round: there, what is unclear is refused
/// by not being public.
bool isPublicHost(String host) {
  var h = host.toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  // The part after % only names a network card of this PC.
  final zone = h.contains(':') ? h.indexOf('%') : -1;
  final ip = InternetAddress.tryParse(zone < 0 ? h : h.substring(0, zone));
  if (ip != null) return !_isLocal(ip.rawAddress);
  return !_oneWord.hasMatch(h) && !_localEndings.any(h.endsWith);
}

/// This PC, or a network of its own.
bool _isLocal(List<int> b) {
  if (b.length == 4) {
    return switch ((b[0], b[1])) {
      (10 || 127, _) || (169, 254) || (192, 168) => true,
      (100, final x) => x >= 64 && x < 128,
      (172, final x) => x >= 16 && x < 32,
      _ => b.every((x) => x == 0),
    };
  }
  if (b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) {
    return _isLocal(b.sublist(12));
  }
  return b[0] & 0xfe == 0xfc ||
      (b[0] == 0xfe && b[1] & 0xc0 == 0x80) ||
      (b.take(15).every((x) => x == 0) && b[15] < 2);
}
