import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where secrets are kept: the system's own store in the app, memory in
/// tests.
abstract class KeyVault {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

/// The system's key store. On Windows the values are encrypted for the
/// signed-in Windows user, so another user or a copy of the file on another
/// PC can't read them.
class SystemKeyVault implements KeyVault {
  const SystemKeyVault([this._store = const FlutterSecureStorage()]);
  final FlutterSecureStorage _store;

  @override
  Future<String?> read(String name) => _store.read(key: name);
  @override
  Future<void> write(String name, String value) =>
      _store.write(key: name, value: value);
  @override
  Future<void> delete(String name) => _store.delete(key: name);
}

/// Keeps values in memory, for tests.
class MemoryKeyVault implements KeyVault {
  final values = <String, String>{};

  /// Makes every call fail, as a broken or locked store does.
  bool broken = false;
  void _check() {
    if (broken) throw StateError('The store is broken.');
  }

  @override
  Future<String?> read(String name) async {
    _check();
    return values[name];
  }

  @override
  Future<void> write(String name, String value) async {
    _check();
    values[name] = value;
  }

  @override
  Future<void> delete(String name) async {
    _check();
    values.remove(name);
  }
}

/// What the app knows of a connection's kept key, without the key.
enum KeyState {
  /// No key is kept.
  none,

  /// Kept, for the address the connection has now.
  saved,

  /// Kept for another address: it isn't sent, and is asked for again.
  otherAddress,

  /// The system's store couldn't be read.
  unreadable,
}

/// The keys a person pasted on the Connections page, one for each
/// connection, each tied to the address it was given for.
///
/// Only the addresses stay in memory. A key is read from the [vault] when a
/// call is made, and goes nowhere else: not in a file of the app, not in a
/// message, not in a log.
class KeyStore extends ChangeNotifier {
  KeyStore(this.vault);

  final KeyVault vault;

  /// The address of each kept key by connection id; null when the store
  /// couldn't be read or holds something else.
  final _origins = <String, String?>{};

  static String _name(String id) => 'yueming_dihuang.connection.$id';

  /// Looks up which of [connections] have a key; done once at start.
  Future<void> load(Iterable<Connection> connections) async {
    for (final c in connections) {
      if (!c.keyStored) continue;
      try {
        final text = await vault.read(_name(c.id));
        if (text == null) {
          _origins.remove(c.id);
        } else {
          _origins[c.id] = _read(text)?.$1;
        }
      } on Object {
        _origins[c.id] = null;
      }
    }
    notifyListeners();
  }

  static (String, String)? _read(String text) {
    try {
      final m = jsonDecode(text);
      if (m is Map && m['origin'] is String && m['value'] is String) {
        return (m['origin'] as String, m['value'] as String);
      }
    } on FormatException {
      // Not written by this app.
    }
    return null;
  }

  KeyState stateOf(Connection c) {
    if (!_origins.containsKey(c.id)) return KeyState.none;
    final origin = _origins[c.id];
    if (origin == null) return KeyState.unreadable;
    return origin == c.origin ? KeyState.saved : KeyState.otherAddress;
  }

  /// The address the kept key was given for, for a person to read.
  String? addressOf(Connection c) => _origins[c.id];

  /// Why the kept key of [c] can't be used, or null when it can.
  String? problem(Connection c) => switch (stateOf(c)) {
    KeyState.saved => null,
    KeyState.none => noKeyMessage(c),
    KeyState.otherAddress =>
      'The address of ${c.name} changed. Add its key again on the '
          'Connections page: the old key is only sent to the old address.',
    KeyState.unreadable =>
      'The key of ${c.name} couldn\'t be read from this PC\'s key store. '
          'Add it again on the Connections page.',
  };

  /// The key for a call to [c] now, or null when none is kept for exactly
  /// its address.
  Future<String?> keyFor(Connection c) async {
    try {
      final text = await vault.read(_name(c.id));
      final kept = text == null ? null : _read(text);
      if (kept == null || c.origin.isEmpty || kept.$1 != c.origin) return null;
      return kept.$2;
    } on Object {
      return null;
    }
  }

  /// Keeps [key] for [c] at its address now, and reads it back to be sure.
  /// Null when it worked, else a sentence that never holds the key.
  Future<String?> save(Connection c, String key) async {
    final wrong = keyTextProblem(key);
    if (wrong != null) return wrong;
    if (c.origin.isEmpty) return 'Add the address first.';
    final text = jsonEncode({'origin': c.origin, 'value': key.trim()});
    try {
      await vault.write(_name(c.id), text);
      if (await vault.read(_name(c.id)) != text) throw StateError('changed');
    } on Object {
      return 'This PC\'s key store didn\'t keep the key, so it is not saved. '
          'Try again, or use an environment variable under Advanced.';
    }
    _origins[c.id] = c.origin;
    notifyListeners();
    return null;
  }

  /// Deletes the key of connection [id]. False when the store refused.
  Future<bool> delete(String id) async {
    try {
      await vault.delete(_name(id));
      if (await vault.read(_name(id)) != null) return false;
    } on Object {
      return false;
    }
    _origins.remove(id);
    notifyListeners();
    return true;
  }
}
