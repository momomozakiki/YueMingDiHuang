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
  '.home.arpa',
  '.internal',
];

/// True when [host], as written in an address, is on the open internet. The
/// name is judged by how it looks and never looked up, so the answer is the
/// same offline and nobody is told of it: a name with no dot or with a local
/// ending is on the person's own network, any other name is not.
bool isPublicHost(String host) {
  var h = host.toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  final ip = InternetAddress.tryParse(h);
  if (ip != null) return isPublicAddress(ip);
  return h.contains('.') && !_localEndings.any(h.endsWith);
}
