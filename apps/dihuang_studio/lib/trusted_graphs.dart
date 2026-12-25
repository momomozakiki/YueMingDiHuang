import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The graphs whose ticked tools the owner stands behind: each one this studio
/// saved, or that the owner said yes to. A file that isn't one of them may
/// come from anyone, so its ticks are asked about.
///
/// Only a SHA-256 digest of each file's exact text is kept: no path, no name
/// and nothing of what is in it.
class TrustedGraphs {
  static const formatName = 'yueming_dihuang.trusted';
  static const formatVersion = 1;

  /// The most that are kept; then the oldest goes, and is asked about again.
  static const most = 2000;

  static final _digest = RegExp(r'^[0-9a-f]{64}$');

  /// The newest last.
  final _known = <String>{};

  static String _of(String text) => '${sha256.convert(utf8.encode(text))}';

  bool knows(String text) => _known.contains(_of(text));

  void remember(String text) => _add([_of(text)]);

  void _add(Iterable<String> digests) {
    for (final d in digests) {
      _known
        ..remove(d)
        ..add(d);
    }
    while (_known.length > most) {
      _known.remove(_known.first);
    }
  }

  Map<String, Object?> toJson() => {
    'format': formatName,
    'version': formatVersion,
    'graphs': _known.toList(),
  };

  /// Reads the file's [text]; what was remembered before stays, as the newest.
  /// False when any of it can't be used: then nothing in it counts.
  bool load(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return false;
    }
    if (json
        case {
          'format': formatName,
          'version': formatVersion,
          'graphs': final List<Object?> graphs,
        }
        when graphs.every((g) => g is String && _digest.hasMatch(g))) {
      final early = _known.toList();
      _known.clear();
      _add(graphs.cast<String>());
      _add(early);
      return true;
    }
    return false;
  }
}
