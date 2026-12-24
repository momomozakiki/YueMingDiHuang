import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'connection.dart';
import 'model_list.dart' show ConnectionLimits, keyRefused;

/// The answer to one small JSON question, or one plain problem.
class JsonAnswer {
  const JsonAnswer.ok(this.json) : code = null, message = null;
  const JsonAnswer.failed(this.code, this.message) : json = null;

  final Object? json;
  final String? code, message;
  bool get ok => code == null;
}

/// The server of [c] as shown to a person: scheme, host and port.
String serverOf(Connection c) {
  final u = c.uri!;
  return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
}

/// Asks the server behind [c] one question at [path]: a GET, or a POST when
/// there is a [body]. [key] is sent as it is, so the caller has checked it.
///
/// Redirects are not followed, a server on this machine is reached without a
/// proxy, [limits] bound the wait and the size of the answer, and no message
/// holds the key. [what] names the answer in messages, such as "model list".
Future<JsonAnswer> askJson(
  Connection c, {
  required String path,
  required String? key,
  required ConnectionLimits limits,
  required String what,
  Object? body,
}) async {
  final where = serverOf(c);
  final client = HttpClient()
    ..connectionTimeout = Duration(seconds: limits.seconds)
    // A local engine is reached directly, never through a proxy.
    ..findProxy = c.hosted
        ? HttpClient.findProxyFromEnvironment
        : (_) => 'DIRECT';
  JsonAnswer a;
  try {
    a = await _ask(client, c, path, key, limits, what, body, where).timeout(
      Duration(seconds: limits.seconds),
      onTimeout: () => JsonAnswer.failed(
        'timed_out',
        'No answer from $where within ${limits.seconds} seconds.',
      ),
    );
  } on SocketException catch (e) {
    a =
        e.message.contains('host lookup') ||
            (e.osError?.message.contains('host') ?? false)
        ? JsonAnswer.failed(
            'wrong_address',
            'Couldn\'t find the server $where. Check the address.',
          )
        : JsonAnswer.failed(
            'not_running',
            'Nothing answered at $where. Is the engine running?',
          );
  } on HandshakeException {
    a = JsonAnswer.failed(
      'tls_failed',
      'Couldn\'t make a secure connection to $where.',
    );
  } on HttpException {
    a = JsonAnswer.failed(
      'not_running',
      'The connection to $where broke off. Is it the right address?',
    );
  } finally {
    client.close(force: true);
  }
  if (a.ok || key == null || !a.message!.contains(key)) return a;
  return JsonAnswer.failed(a.code, a.message!.replaceAll(key, '•••'));
}

Future<JsonAnswer> _ask(
  HttpClient client,
  Connection c,
  String path,
  String? key,
  ConnectionLimits limits,
  String what,
  Object? body,
  String where,
) async {
  final url = c.uri!.replace(path: path);
  final request = body == null
      ? await client.getUrl(url)
      : await client.postUrl(url);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  if (key != null) {
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
  }
  if (body != null) {
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode(body)));
  }
  final response = await request.close();
  final status = response.statusCode;
  if (status != 200) {
    await response.drain<void>().catchError((_) {});
    final (code, message) = switch (status) {
      >= 300 && < 400 => (
        'redirect',
        '$where sent the request somewhere else. Check the address; this '
            'app doesn\'t follow a redirect.',
      ),
      401 || 403 => ('key_refused', keyRefused(c, where)),
      402 => (
        'no_balance',
        '$where says the account has no balance left. Add money to the '
            'account, then test again.',
      ),
      404 => (
        'not_found',
        '$where is answering, but has no $what at $path. Check the engine '
            'and the address.',
      ),
      429 => ('busy', '$where is busy. Wait a little, then test again.'),
      _ => ('server_error', '$where answered with error $status.'),
    };
    return JsonAnswer.failed(code, message);
  }
  final limit = limits.answerKb * 1024;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    bytes.add(chunk);
    if (bytes.length > limit) {
      return JsonAnswer.failed(
        'too_big',
        'The $what from $where is over ${limits.answerKb} KB. You can '
            'raise "Answer kb" under Connections in Settings.',
      );
    }
  }
  try {
    return JsonAnswer.ok(jsonDecode(utf8.decode(bytes.takeBytes())));
  } on FormatException {
    return JsonAnswer.failed(
      'not_json',
      '$where answered, but not with a $what. Check the engine.',
    );
  }
}
