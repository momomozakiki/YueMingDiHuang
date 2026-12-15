import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'connection.dart';
import 'settings.dart';

/// Reads an environment variable by name; null when it isn't set.
typedef ReadEnvironment = String? Function(String name);

String? _platformEnvironment(String name) => Platform.environment[name];

/// The limits a connection call works within, from settings.
class ConnectionLimits {
  const ConnectionLimits({
    this.seconds = 10,
    this.answerKb = 1024,
    this.localAnyHost = false,
  });

  factory ConnectionLimits.of(SettingsStore s) => ConnectionLimits(
    seconds: s.value('connections.test_seconds') as int,
    answerKb: s.value('connections.answer_kb') as int,
    localAnyHost: s.value('connections.local_any_host') as bool,
  );

  final int seconds;
  final int answerKb;
  final bool localAnyHost;
}

/// What a model list test found: the models, or one plain problem.
class ModelListResult {
  const ModelListResult.ok(this.models) : code = null, message = null;
  const ModelListResult.failed(this.code, this.message) : models = const [];

  final List<String> models;

  /// A short stable name, such as `not_running` or `key_refused`.
  final String? code;

  /// One plain sentence for a person. Never holds the key.
  final String? message;

  bool get ok => code == null;

  @override
  String toString() => ok ? 'models: $models' : '$code: $message';
}

/// Asks the server behind [c] for its models.
///
/// The key, when the connection names one, is read from [readEnvironment] by
/// name now, at call time, and is never kept. It is sent only over https or
/// to this machine. Redirects are not followed. [limits] bound the wait and
/// the size of the answer.
Future<ModelListResult> listModels(
  Connection c, {
  ConnectionLimits limits = const ConnectionLimits(),
  ReadEnvironment? readEnvironment,
}) async {
  final problems = c.check(localAnyHost: limits.localAnyHost);
  if (problems.isNotEmpty) {
    return ModelListResult.failed(problems.first.code, problems.first.message);
  }
  final base = c.uri!;
  final where =
      '${base.scheme}://${base.host}${base.hasPort ? ':${base.port}' : ''}';

  String? key;
  final ref = c.credentialRef;
  if (ref != null) {
    key = (readEnvironment ?? _platformEnvironment)(ref);
    if (key == null || key.trim().isEmpty) {
      return ModelListResult.failed(
        'key_missing',
        'No key found. Set the environment variable $ref to your key, then '
            'restart the app.',
      );
    }
    key = key.trim();
    if (base.scheme != 'https' && !Connection.isThisMachine(base.host)) {
      return const ModelListResult.failed(
        'key_not_safe',
        'The key is only sent over https:// or to this machine.',
      );
    }
  }

  ModelListResult safe(ModelListResult r) {
    final k = key;
    if (r.ok || k == null || k.isEmpty || !r.message!.contains(k)) return r;
    return ModelListResult.failed(r.code!, r.message!.replaceAll(k, '•••'));
  }

  final client = HttpClient()
    ..connectionTimeout = Duration(seconds: limits.seconds)
    // A local engine is reached directly, never through a proxy.
    ..findProxy = c.hosted
        ? HttpClient.findProxyFromEnvironment
        : (_) => 'DIRECT';
  final url = base.replace(path: c.models.path);
  try {
    final result = await _fetch(client, url, key, c, limits, where).timeout(
      Duration(seconds: limits.seconds),
      onTimeout: () => ModelListResult.failed(
        'timed_out',
        'No answer from $where within ${limits.seconds} seconds.',
      ),
    );
    return safe(result);
  } on SocketException catch (e) {
    if (e.message.contains('host lookup') ||
        (e.osError?.message.contains('host') ?? false)) {
      return safe(
        ModelListResult.failed(
          'wrong_address',
          'Couldn\'t find the server $where. Check the address.',
        ),
      );
    }
    return safe(
      ModelListResult.failed(
        'not_running',
        'Nothing answered at $where. Is the engine running?',
      ),
    );
  } on HandshakeException {
    return safe(
      ModelListResult.failed(
        'tls_failed',
        'Couldn\'t make a secure connection to $where.',
      ),
    );
  } on HttpException {
    return safe(
      ModelListResult.failed(
        'not_running',
        'The connection to $where broke off. Is it the right address?',
      ),
    );
  } finally {
    client.close(force: true);
  }
}

Future<ModelListResult> _fetch(
  HttpClient client,
  Uri url,
  String? key,
  Connection c,
  ConnectionLimits limits,
  String where,
) async {
  final request = await client.getUrl(url);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  if (key != null) {
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
  }
  final response = await request.close();
  final status = response.statusCode;
  if (status >= 300 && status < 400) {
    await response.drain<void>().catchError((_) {});
    return ModelListResult.failed(
      'redirect',
      '$where sent the request somewhere else. Check the address; this app '
          'doesn\'t follow a redirect.',
    );
  }
  if (status == 401 || status == 403) {
    await response.drain<void>().catchError((_) {});
    return ModelListResult.failed(
      'key_refused',
      c.credentialRef == null
          ? '$where needs a key. Give the name of the environment variable '
                'that holds it.'
          : '$where refused the key in ${c.credentialRef}. Check the key.',
    );
  }
  if (status == 404) {
    await response.drain<void>().catchError((_) {});
    return ModelListResult.failed(
      'no_model_list',
      '$where is answering, but has no model list at ${c.models.path}. '
          'Check the engine and the address.',
    );
  }
  if (status != 200) {
    await response.drain<void>().catchError((_) {});
    return ModelListResult.failed(
      'server_error',
      '$where answered with error $status.',
    );
  }
  final limit = limits.answerKb * 1024;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    bytes.add(chunk);
    if (bytes.length > limit) {
      return ModelListResult.failed(
        'too_big',
        'The model list from $where is over ${limits.answerKb} KB. You can '
            'raise "Answer kb" under Connections in Settings.',
      );
    }
  }
  return readModelList(bytes.takeBytes(), c.models, where);
}

/// Reads a model list answer the way [spec] says. Public for tests.
ModelListResult readModelList(
  List<int> body,
  ModelListSpec spec,
  String where,
) {
  final notAList = ModelListResult.failed(
    'not_a_model_list',
    '$where answered, but not with a model list. Check the engine.',
  );
  Object? json;
  try {
    json = jsonDecode(utf8.decode(body));
  } on FormatException {
    return notAList;
  }
  if (json is! Map<String, Object?>) return notAList;
  final list = json[spec.list];
  if (list is! List<Object?>) return notAList;
  final models = <String>[];
  for (final item in list) {
    if (item is Map<String, Object?> && item[spec.id] is String) {
      final id = (item[spec.id] as String).trim();
      if (id.isNotEmpty && !models.contains(id)) models.add(id);
    }
  }
  if (models.isEmpty && list.isNotEmpty) return notAList;
  return ModelListResult.ok(models);
}
