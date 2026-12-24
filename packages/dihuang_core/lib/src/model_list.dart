import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'connection.dart';
import 'json_call.dart';
import 'key.dart';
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

/// What a server says about one of its models, when it says it.
class ModelFacts {
  const ModelFacts({this.context, this.longestReply, this.thinking = const []});

  /// The most tokens a chat may hold, and the most a reply may have.
  final int? context, longestReply;

  /// The thinking levels the model takes, such as low and high.
  final List<String> thinking;

  bool get isEmpty =>
      context == null && longestReply == null && thinking.isEmpty;
}

/// What a model list test found: the models, or one plain problem.
class ModelListResult {
  const ModelListResult.ok(this.models, {this.facts = const {}})
    : code = null,
      message = null;
  const ModelListResult.failed(this.code, this.message)
    : models = const [],
      facts = const {};

  final List<String> models;

  /// What the server says of a model, by its name; only what it says.
  final Map<String, ModelFacts> facts;

  /// A short stable name, such as `not_running` or `key_refused`.
  final String? code;

  /// One plain sentence for a person. Never holds the key.
  final String? message;

  bool get ok => code == null;

  @override
  String toString() => ok ? 'models: $models' : '$code: $message';
}

/// The one sentence for a connection that is switched off.
String offMessage(Connection c) =>
    '${c.name} is switched off. Switch it on on the Connections page.';

/// The one sentence for a key that the server [where] refused, or wants.
String keyRefused(Connection c, String where) => !c.usesKey
    ? '$where needs a key. Add it on the Connections page.'
    : c.credentialRef == null
    ? '$where refused the key. Check that it is the whole key and still '
          'works, then add it again.'
    : '$where refused the key in ${c.credentialRef}. Check the key.';

/// Asks the server behind [c] for its models.
///
/// The key is read from [readEnvironment] or through [storedKey] now, at call
/// time, and is never kept. It is sent only over https or to this machine.
/// Redirects are not followed. [limits] bound the wait and the size of the
/// answer.
Future<ModelListResult> listModels(
  Connection c, {
  ConnectionLimits limits = const ConnectionLimits(),
  ReadEnvironment? readEnvironment,
  ReadStoredKey? storedKey,
}) async {
  if (!c.enabled) return ModelListResult.failed('off', offMessage(c));
  final problems = c.check(localAnyHost: limits.localAnyHost);
  if (problems.isNotEmpty) {
    return ModelListResult.failed(problems.first.code, problems.first.message);
  }
  final found = await findKey(
    c,
    readEnvironment: readEnvironment ?? _platformEnvironment,
    storedKey: storedKey,
  );
  if (found.code != null) {
    return ModelListResult.failed(found.code, found.message);
  }
  return modelListFrom(
    await askJson(
      c,
      path: c.models.path,
      key: found.key,
      limits: limits,
      what: 'model list',
    ),
    c,
  );
}

/// Reads the answer to a model list question.
ModelListResult modelListFrom(JsonAnswer a, Connection c) {
  if (a.ok) return _modelList(a.json, c.models, serverOf(c));
  return ModelListResult.failed(switch (a.code) {
    'not_found' => 'no_model_list',
    'not_json' => 'not_a_model_list',
    final other => other,
  }, a.message);
}

/// Reads a model list answer the way [spec] says. Public for tests.
ModelListResult readModelList(
  List<int> body,
  ModelListSpec spec,
  String where,
) {
  Object? json;
  try {
    json = jsonDecode(utf8.decode(body));
  } on FormatException {
    // Falls to "not a model list".
  }
  return _modelList(json, spec, where);
}

ModelListResult _modelList(Object? json, ModelListSpec spec, String where) {
  final notAList = ModelListResult.failed(
    'not_a_model_list',
    '$where answered, but not with a model list. Check the engine.',
  );
  if (json is! Map<String, Object?>) return notAList;
  final list = json[spec.list];
  if (list is! List<Object?>) return notAList;
  final models = <String>[];
  final facts = <String, ModelFacts>{};
  for (final item in list) {
    if (item is Map<String, Object?> && item[spec.id] is String) {
      final id = (item[spec.id] as String).trim();
      if (id.isEmpty || models.contains(id)) continue;
      models.add(id);
      final f = _factsIn(item);
      if (!f.isEmpty) facts[id] = f;
    }
  }
  if (models.isEmpty && list.isNotEmpty) return notAList;
  return ModelListResult.ok(models, facts: facts);
}

/// The sizes and thinking levels of a model, under the names servers in the
/// OpenAI style use for them.
ModelFacts _factsIn(Map<String, Object?> item) {
  int? size(List<String> names) {
    for (final n in names) {
      final v = item[n];
      if (v is int && v > 0) return v;
    }
    return null;
  }

  final effort = item['effort'];
  final levels = effort is Map<String, Object?>
      ? effort['supported_levels']
      : null;
  return ModelFacts(
    context: size(const ['context_window', 'context_length', 'max_model_len']),
    longestReply: size(const ['max_output_tokens', 'max_completion_tokens']),
    thinking: [
      if (levels is List<Object?>)
        for (final l in levels.take(10))
          if (l is String && l.length <= 20) l,
    ],
  );
}
