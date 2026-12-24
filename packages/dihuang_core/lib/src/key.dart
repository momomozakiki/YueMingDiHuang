import 'connection.dart';
import 'key_shape.dart';
import 'model_list.dart' show ReadEnvironment;

/// Something with an address that may need a key: a model connection or a
/// tool server. It says where its key is, never what it is.
abstract interface class KeyUser {
  String get id;
  String get name;

  /// The environment variable that holds the key. It goes before a key the
  /// app keeps ([keyStored]).
  String? get credentialRef;
  bool get keyStored;

  /// Its address, or null when it can't be read, and the scheme, host and
  /// port of it, or empty.
  Uri? get uri;
  String get origin;

  /// Which of the app's lists it is in, so that two with one id don't share
  /// a key.
  String get kindName;
}

/// The scheme, host and port of [u], such as `https://example.com:443`, or
/// empty when there is no such address.
String originOf(Uri? u) => u == null || !u.hasScheme || u.host.isEmpty
    ? ''
    : '${u.scheme}://${u.host.toLowerCase()}:${u.port}';

/// Reads the key the app keeps for [c] ([KeyUser.keyStored]), at call time;
/// null when there is none for its address. The app must check that the key
/// was given for [KeyUser.origin] and for no other address.
typedef ReadStoredKey = Future<String?> Function(KeyUser c);

/// Why the key the app keeps for a connection can't be used, in one plain
/// sentence, or null when it can. Never holds the key. Asked before a run.
typedef StoredKeyCheck = String? Function(Connection c);

/// A key, or the problem that stops the call: a short code and a sentence
/// that never holds the key. Both null when the connection needs no key.
class KeyResult {
  const KeyResult.none() : key = null, code = null, message = null;
  const KeyResult.ok(String this.key) : code = null, message = null;
  const KeyResult.failed(String this.code, String this.message) : key = null;

  final String? key, code, message;
}

/// Finds the key for [c] now: from the environment variable it names, else
/// from the app's own key store. A key goes only over https or to this
/// machine.
Future<KeyResult> findKey(
  KeyUser c, {
  required ReadEnvironment readEnvironment,
  ReadStoredKey? storedKey,
}) async {
  final ref = c.credentialRef;
  final String? found;
  if (ref != null) {
    found = readEnvironment(ref);
    if (found == null || found.trim().isEmpty) {
      return KeyResult.failed('key_missing', noKeyMessage(c));
    }
  } else if (c.keyStored) {
    found = await storedKey?.call(c);
    if (found == null || found.trim().isEmpty) {
      return KeyResult.failed('key_missing', noKeyMessage(c));
    }
  } else {
    return const KeyResult.none();
  }
  final key = found.trim();
  if (_notKeyText.hasMatch(key)) {
    return KeyResult.failed(
      'bad_key',
      'The key for ${c.name} has a space or a character that keys don\'t '
          'have. Copy it again.',
    );
  }
  final u = c.uri!;
  if (u.scheme != 'https' && !Connection.isThisMachine(u.host)) {
    return const KeyResult.failed(
      'key_not_safe',
      'The key is only sent over https:// or to this machine.',
    );
  }
  return KeyResult.ok(key);
}

/// The one sentence for a connection whose key can't be found.
String noKeyMessage(KeyUser c) => c.credentialRef != null
    ? 'No key found for ${c.name}. Set the environment variable '
          '${c.credentialRef} to your key, then restart the app.'
    : 'No key found for ${c.name}. Add it on the Connections page.';

/// Anything but the printable characters without a space.
final _notKeyText = RegExp(r'[^\x21-\x7e]');

/// The shortest and longest key a person may save.
const keyMinLength = 8, keyMaxLength = 512;

/// Null when [text] can be saved as a key, else why not. The sentence never
/// repeats the text.
String? keyTextProblem(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'Paste the key first.';
  if (_notKeyText.hasMatch(t)) {
    return 'A key has no spaces and only plain letters, digits and signs. '
        'Copy it again.';
  }
  if (t.length < keyMinLength || t.length > keyMaxLength) {
    return 'A key has $keyMinLength to $keyMaxLength characters. This one '
        'has ${t.length}.';
  }
  return null;
}

/// True when [text] looks like a key that was pasted in the wrong box, such
/// as a connection's name: a known key shape, or one long word of at least
/// 24 characters with letters and digits.
bool looksLikeKey(String text) {
  final t = text.trim();
  if (valueHoldsKey(t) || t.toLowerCase().startsWith('sk-')) {
    return true;
  }
  return t.length >= 24 &&
      !RegExp(r'\s').hasMatch(t) &&
      RegExp(r'[A-Za-z]').hasMatch(t) &&
      RegExp(r'\d').hasMatch(t);
}
