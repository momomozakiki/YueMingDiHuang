import 'dart:io' show InternetAddress;

import 'address.dart';
import 'graph.dart';
import 'key.dart' show KeyUser, originOf;
import 'key_shape.dart';
import 'node_type.dart';
import 'price.dart';
import 'problem.dart';
import 'saved_list.dart';

/// How private the data sent over a connection may be, lowest first. Same
/// names and order as the host app's (Yueming) `DataLabel`.
enum DataLabel {
  public,
  private,
  secret;

  static DataLabel? byName(Object? s) => values.asNameMap()[s];
}

/// What happens when a message is more private than a connection allows.
/// Same names as the host app's (Yueming) `OnExceed`.
enum OnExceed {
  block,
  redact;

  static OnExceed? byName(Object? s) => values.asNameMap()[s];
}

/// Where a server lists its models and how to read the answer: `GET path`,
/// then the array in field [list], then the text in field [id] of each item.
/// Data, not code, so the core names no engine (the presets do).
class ModelListSpec {
  const ModelListSpec({
    required this.path,
    required this.list,
    required this.id,
  });

  final String path;
  final String list;
  final String id;

  Map<String, Object?> toJson() => {'path': path, 'list': list, 'id': id};

  static final _field = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');
  static final _path = RegExp(r'^(/[A-Za-z0-9._~-]+)+$');

  /// True for a plain path such as `/v1/models`: no query, no `..`.
  static bool isPath(String path) =>
      _path.hasMatch(path) && !path.split('/').contains('..');

  /// Null when [path], [list] and [id] are usable, else why not.
  String? problem() {
    if (!isPath(path)) {
      return 'The model list path must look like /v1/models.';
    }
    if (!_field.hasMatch(list) || !_field.hasMatch(id)) {
      return 'The model list fields must be plain names, such as data and id.';
    }
    return null;
  }
}

/// Field names that suggest someone put a key in a file.
final _keyField = RegExp(
  r'key|token|secret|password|passwd|authori[sz]ation|bearer',
  caseSensitive: false,
);

/// True when [json], read from a file, has a field or a value that looks like
/// a key. The name of an environment variable (`credential_ref`) is none, and
/// nor are the models in `own_prices`: a model may be called `Keye-VL-8B`, so
/// their names are only checked for the shape of a key.
bool fileHoldsKey(Map<String, Object?> json) {
  bool inside(Object? value, {bool namesAreFields = true}) => switch (value) {
    String s => valueHoldsKey(s),
    Map<String, Object?> m => m.entries.any(
      (e) =>
          (namesAreFields ? _keyField.hasMatch(e.key) : holdsKey(e.key)) ||
          inside(e.value),
    ),
    List<Object?> l => l.any(inside),
    _ => false,
  };
  return json.entries.any(
    (e) => switch (e) {
      MapEntry(key: 'credential_ref', :final value) => inside(value),
      MapEntry(key: 'own_prices', value: final Map<String, Object?> prices) =>
        prices.entries.any(
          (p) => p.key == 'models'
              ? inside(p.value, namesAreFields: false)
              : inside({p.key: p.value}),
        ),
      _ => inside({e.key: e.value}),
    },
  );
}

/// A saved way to reach one model server. Its fields follow the host app's (Yueming)
/// `Binding`: [id] is the `endpointRef`, [credentialRef] the name of the
/// environment variable that holds the key. Without one, [keyStored] says
/// that the app keeps the key in the system's own key store. The key itself
/// is never part of a connection; it is read only when a call is made.
class Connection implements KeyUser {
  Connection({
    required this.id,
    required this.name,
    required this.engine,
    required this.hosted,
    required this.baseUrl,
    required this.models,
    this.chatPath = defaultChatPath,
    this.model = '',
    this.credentialRef,
    DataLabel? maxLabel,
    this.onExceed = OnExceed.block,
    this.sendThinkingBack = false,
    this.enabled = true,
    this.keyStored = false,
    this.modelSettings = const {},
    this.ownPrices,
  }) : maxLabel = _labelFor(hosted, baseUrl, maxLabel);

  /// Lower case letters, digits, `_` and `-`, starting with a letter.
  @override
  final String id;
  @override
  final String name;
  final String engine;

  /// True when it was added as a service on the internet, false for an engine
  /// of one's own. Such an engine can still be given a public address, so
  /// anything about cost or privacy asks [onInternet] instead.
  final bool hosted;

  /// True when calls go to a service on the internet, whatever it was added
  /// as: they may cost money, and the text leaves the person's own network.
  /// The one place that decides this.
  bool get onInternet => _isOnInternet(hosted, baseUrl);

  static bool _isOnInternet(bool hosted, String baseUrl) =>
      hosted || isPublicHost(Uri.tryParse(baseUrl.trim())?.host ?? '');

  /// "Secret" on a local engine only means that nothing leaves the PC. It was
  /// never a yes to a public address, so there it falls back to what a service
  /// gets, also for a connection saved before. Only one added as a service can
  /// be given secret text.
  static DataLabel _labelFor(bool hosted, String baseUrl, DataLabel? label) =>
      !hosted &&
          (label ?? DataLabel.secret) == DataLabel.secret &&
          _isOnInternet(hosted, baseUrl)
      ? DataLabel.public
      : label ?? (hosted ? DataLabel.public : DataLabel.secret);

  final String baseUrl;
  final String model;
  @override
  final String? credentialRef;
  final DataLabel maxLabel;
  final OnExceed onExceed;
  final ModelListSpec models;

  /// Where the server takes chat requests in the OpenAI style
  /// (`POST path`, answers streamed as server-sent events).
  final String chatPath;

  /// The chat path most engines use; a connection file without `chat_path`
  /// gets this one.
  static const defaultChatPath = '/v1/chat/completions';

  /// True when the server wants the model's thinking sent back with each
  /// earlier reply while tools are in use (`reasoning_content` on assistant
  /// messages). One hosted service's docs say a request without it is
  /// refused with error 400; other engines are not sent it.
  final bool sendThinkingBack;

  /// False while the person has switched this connection off: nothing is
  /// sent to it, not even a test.
  final bool enabled;

  /// True when the app keeps this connection's key itself, tied to its
  /// [origin]. An environment variable in [credentialRef] goes before it.
  @override
  final bool keyStored;

  /// What the person set for its models, such as the longest reply, by the
  /// setting's id: a number, a word or a list of texts. What each means, its
  /// range and where it goes in a request is in the engine's profile. A
  /// setting that isn't here is left to the server.
  final Map<String, Object> modelSettings;

  /// Prices the person typed, by model. They go before the ones the app
  /// knows; a service the app has no prices for needs them.
  final PriceList? ownPrices;

  /// True when the key comes from the app's own key store.
  bool get usesStoredKey => credentialRef == null && keyStored;

  /// True when a call to this connection carries a key.
  bool get usesKey => credentialRef != null || keyStored;

  static final idPattern = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
  static final keyNamePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');
  static final _engine = RegExp(r'^[a-z][a-z0-9_.-]{0,63}$');

  static const _fields = {
    'id',
    'name',
    'engine',
    'hosted',
    'base_url',
    'model',
    'credential_ref',
    'max_label',
    'on_exceed',
    'models',
    'chat_path',
    'send_thinking_back',
    'enabled',
    'credential_stored',
    'model_settings',
    'own_prices',
  };

  Connection copyWith({
    String? id,
    String? name,
    String? engine,
    bool? hosted,
    String? baseUrl,
    String? model,
    String? Function()? credentialRef,
    DataLabel? maxLabel,
    OnExceed? onExceed,
    ModelListSpec? models,
    String? chatPath,
    bool? sendThinkingBack,
    bool? enabled,
    bool? keyStored,
    Map<String, Object>? modelSettings,
    PriceList? Function()? ownPrices,
  }) => Connection(
    id: id ?? this.id,
    name: name ?? this.name,
    engine: engine ?? this.engine,
    hosted: hosted ?? this.hosted,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    credentialRef: credentialRef == null ? this.credentialRef : credentialRef(),
    maxLabel: maxLabel ?? this.maxLabel,
    onExceed: onExceed ?? this.onExceed,
    models: models ?? this.models,
    chatPath: chatPath ?? this.chatPath,
    sendThinkingBack: sendThinkingBack ?? this.sendThinkingBack,
    enabled: enabled ?? this.enabled,
    keyStored: keyStored ?? this.keyStored,
    modelSettings: modelSettings ?? this.modelSettings,
    ownPrices: ownPrices == null ? this.ownPrices : ownPrices(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'engine': engine,
    'hosted': hosted,
    'base_url': baseUrl,
    'model': model,
    if (credentialRef != null) 'credential_ref': credentialRef,
    'max_label': maxLabel.name,
    'on_exceed': onExceed.name,
    'models': models.toJson(),
    'chat_path': chatPath,
    if (sendThinkingBack) 'send_thinking_back': true,
    // Written only when they differ from what an older file means, so a
    // file made before them stays as it was.
    if (!enabled) 'enabled': false,
    if (keyStored) 'credential_stored': true,
    if (modelSettings.isNotEmpty) 'model_settings': modelSettings,
    'own_prices': ?ownPrices?.toJson(),
  };

  /// Reads one connection. Returns null with the problems when it can't be
  /// used; anything that looks like a key refuses the whole connection, so a
  /// key is never loaded and saved again. No message repeats a value from
  /// [json], because that value may be a key.
  static (Connection?, List<GraphProblem>) fromJson(Object? json) {
    final problems = <GraphProblem>[];
    GraphProblem p(String code, String message, [List<String> ids = const []]) {
      final problem = GraphProblem(code, message, ids: ids);
      problems.add(problem);
      return problem;
    }

    if (json is! Map<String, Object?>) {
      p('bad_connection', 'A connection must be a JSON object.');
      return (null, problems);
    }
    final id = json['id'] is String ? json['id'] as String : '';
    final ids = idPattern.hasMatch(id) ? [id] : const <String>[];

    if (fileHoldsKey(json)) {
      p(
        'key_in_file',
        'This connection holds what looks like a key. Keys are never kept in '
            'a connection: put the key in an environment variable and give its '
            'name as the key name. The connection was not loaded.',
        ids,
      );
      return (null, problems);
    }
    for (final field in json.keys) {
      if (!_fields.contains(field)) {
        p('unknown_field', 'A connection has a field this app doesn\'t know.', [
          ...ids,
          if (field.length <= 40 && RegExp(r'^[A-Za-z0-9_]+$').hasMatch(field))
            field,
        ]);
      }
    }
    String? text(String field, {bool required = true}) {
      final v = json[field];
      if (v == null && !required) return null;
      if (v is String) return v;
      p('bad_connection', 'The connection field "$field" must be text.', ids);
      return null;
    }

    final name = text('name');
    final engine = text('engine');
    final baseUrl = text('base_url');
    final model = text('model', required: false) ?? '';
    final credentialRef = text('credential_ref', required: false);
    final chatPath =
        text('chat_path', required: false) ?? Connection.defaultChatPath;
    bool flag(String field, bool normal) {
      final v = json[field] ?? normal;
      if (v is bool) return v;
      p(
        'bad_connection',
        'The connection field "$field" must be true or false.',
        ids,
      );
      return normal;
    }

    final thinkingBack = flag('send_thinking_back', false);
    final enabled = flag('enabled', true);
    final keyStored = flag('credential_stored', false);
    final hosted = json['hosted'];
    if (hosted is! bool) {
      p(
        'bad_connection',
        'The connection field "hosted" must be true or false.',
        ids,
      );
    }
    DataLabel? maxLabel;
    if (json['max_label'] != null) {
      maxLabel = DataLabel.byName(json['max_label']);
      if (maxLabel == null) {
        p(
          'bad_connection',
          'max_label must be public, private or secret.',
          ids,
        );
      }
    }
    var onExceed = OnExceed.block;
    if (json['on_exceed'] != null) {
      final o = OnExceed.byName(json['on_exceed']);
      if (o == null) {
        p('bad_connection', 'on_exceed must be block or redact.', ids);
      } else {
        onExceed = o;
      }
    }
    final settings = _modelSettings(json['model_settings']);
    if (settings == null) {
      p(
        'bad_connection',
        'The connection\'s "model_settings" must be names with a number, a '
            'word or a list of texts.',
        ids,
      );
    }
    ModelListSpec? models;
    final m = json['models'];
    if (m is Map<String, Object?> &&
        m['path'] is String &&
        m['list'] is String &&
        m['id'] is String) {
      models = ModelListSpec(
        path: m['path'] as String,
        list: m['list'] as String,
        id: m['id'] as String,
      );
    } else {
      p(
        'bad_connection',
        'The connection needs "models" with path, list and id.',
        ids,
      );
    }
    final ownPrices = PriceList.fromJson(json['own_prices']);
    if (json['own_prices'] != null && ownPrices == null) {
      p('bad_connection', '"own_prices" has a wrong part.', ids);
    }
    if (problems.isNotEmpty ||
        name == null ||
        engine == null ||
        baseUrl == null ||
        hosted is! bool ||
        models == null) {
      return (null, problems);
    }
    final c = Connection(
      id: id,
      name: name,
      engine: engine,
      hosted: hosted,
      baseUrl: baseUrl,
      model: model,
      credentialRef: credentialRef,
      maxLabel: maxLabel,
      onExceed: onExceed,
      models: models,
      chatPath: chatPath,
      sendThinkingBack: thinkingBack,
      enabled: enabled,
      keyStored: keyStored,
      modelSettings: settings ?? const {},
      ownPrices: ownPrices,
    );
    // The host rule depends on a setting that may change, so loading checks
    // the shape only; a call checks the host again.
    final shape = c.check(localAnyHost: true);
    if (shape.isNotEmpty) return (null, [...problems, ...shape]);
    return (c, problems);
  }

  static final _settingId = RegExp(r'^[a-z][a-z_]{0,39}$');

  /// The model settings in a file, or null when their shape is wrong. Their
  /// ranges are the engine's, so they are checked before a call instead.
  static Map<String, Object>? _modelSettings(Object? json) {
    if (json == null) return const {};
    if (json is! Map<String, Object?> || json.length > 60) return null;
    final out = <String, Object>{};
    for (final MapEntry(:key, :value) in json.entries) {
      if (!_settingId.hasMatch(key)) return null;
      switch (value) {
        case final num n when n.isFinite:
          out[key] = n;
        case final String s when s.length <= 64:
          out[key] = s;
        case final List<Object?> l
            when l.length <= 64 &&
                l.every((x) => x is String && x.length <= 2048):
          out[key] = l.cast<String>().toList();
        default:
          return null;
      }
    }
    return out;
  }

  /// The problems that stop this connection from being used, each in one
  /// plain sentence. [localAnyHost] is the safety setting
  /// `connections.local_any_host`.
  List<GraphProblem> check({required bool localAnyHost}) {
    final out = <GraphProblem>[];
    final ids = idPattern.hasMatch(id) ? [id] : const <String>[];
    void p(String code, String message) =>
        out.add(GraphProblem(code, message, ids: ids));

    if (!idPattern.hasMatch(id)) {
      p(
        'bad_id',
        'A connection id uses lower case letters, digits, _ and -, starts '
            'with a letter and is at most 64 long.',
      );
    }
    if (name.trim().isEmpty) p('bad_name', 'A connection needs a name.');
    if (!_engine.hasMatch(engine)) {
      p('bad_engine', 'The engine name must be a short lower case word.');
    }
    final ref = credentialRef;
    if (ref != null && !keyNamePattern.hasMatch(ref)) {
      p(
        'bad_key_name',
        'The key name is the name of an environment variable, such as '
            'MY_API_KEY: letters, digits and _, not the key itself.',
      );
    }
    final spec = models.problem();
    if (spec != null) p('bad_model_list', spec);
    if (!ModelListSpec.isPath(chatPath)) {
      p('bad_chat_path', 'The chat path must look like /v1/chat/completions.');
    }
    final urlProblem = baseUrlProblem(localAnyHost: localAnyHost);
    if (urlProblem != null) p(urlProblem.$1, urlProblem.$2);
    return out;
  }

  /// The base URL as a [Uri], or null when it can't be read.
  @override
  Uri? get uri => Uri.tryParse(baseUrl.trim());

  /// The server's scheme, host and port, such as `https://example.com:443`,
  /// or empty when the address can't be read. A kept key belongs to one of
  /// these and is never sent to another.
  @override
  String get origin => originOf(uri);

  @override
  String get kindName => 'connection';

  /// Null when the base URL may be used, else a code and a sentence. The
  /// sentence never repeats the address, which might hold a password.
  (String, String)? baseUrlProblem({required bool localAnyHost}) {
    final u = uri;
    if (u == null || !u.hasScheme || u.host.isEmpty) {
      return ('bad_url', 'The address must look like http://127.0.0.1:11434.');
    }
    if (u.scheme != 'http' && u.scheme != 'https') {
      return ('bad_url', 'The address must start with http:// or https://.');
    }
    if (u.userInfo.isNotEmpty) {
      return (
        'bad_url',
        'The address must not hold a user name or password. Give the key '
            'as a key name instead.',
      );
    }
    if (u.path.isNotEmpty && u.path != '/') {
      return (
        'bad_url',
        'The address is the server only, such as https://example.com, '
            'without a path after it.',
      );
    }
    if (u.hasQuery || u.hasFragment) {
      return ('bad_url', 'The address must not have a ? or # part.');
    }
    if (hosted && u.scheme != 'https') {
      return (
        'not_https',
        'A service on the internet must use https://, so the key and your '
            'messages are not sent in the open.',
      );
    }
    if (!hosted && !localAnyHost && !isThisMachine(u.host)) {
      return (
        'not_local',
        'A local engine must be on this machine (127.0.0.1). To use another '
            'computer, turn on "Local any host" under Connections in Settings.',
      );
    }
    return null;
  }

  /// True for `localhost` and loopback addresses such as 127.0.0.1 and ::1.
  static bool isThisMachine(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost') return true;
    final bare = h.startsWith('[') && h.endsWith(']')
        ? h.substring(1, h.length - 1)
        : h;
    return InternetAddress.tryParse(bare)?.isLoopback ?? false;
  }

  @override
  bool operator ==(Object other) =>
      other is Connection && _jsonText(other.toJson()) == _jsonText(toJson());

  @override
  int get hashCode => _jsonText(toJson()).hashCode;

  static String _jsonText(Map<String, Object?> m) => m.toString();
}

/// The connections a person has made, kept in the app's data folder and never
/// in a graph file. A graph refers to a connection by its id only.
class ConnectionLibrary extends SavedList<Connection> {
  ConnectionLibrary()
    : super(
        formatName: ConnectionLibrary.formatName,
        formatVersion: ConnectionLibrary.formatVersion,
        listName: 'connections',
        one: 'connection',
      );

  static const formatName = 'yueming_dihuang.connections';
  static const formatVersion = 1;

  @override
  String idOf(Connection item) => item.id;
  @override
  Map<String, Object?> write(Connection item) => item.toJson();
  @override
  (Connection?, List<GraphProblem>) read(Object? json) =>
      Connection.fromJson(json);
  @override
  List<GraphProblem> check(Connection item, {required bool localAnyHost}) =>
      item.check(localAnyHost: localAnyHost);
}

/// The type id of the Connection node.
const connectionNodeTypeId = 'core.connection';

/// The Connection node: picks one connection from the library. Agent nodes
/// take its output, so changing the pick here swaps the server for every
/// agent linked to it. The graph keeps only the connection's id.
NodeType connectionNodeType() => NodeType(
  typeId: connectionNodeTypeId,
  title: 'Connection',
  category: 'Connections',
  description:
      'Picks a model server from your connections. Link it into agents; '
      'change the pick here to swap the server for all of them.',
  outputs: const [SocketSpec('connection', 'connection')],
  settings: const [
    SettingSpec('connection', SettingKind.connection, label: 'Use'),
  ],
);

/// A problem for each connection setting in [graph] whose id isn't in the
/// library ([has] says which ids are). The graph still opens; the node
/// shows the id as missing until another connection is picked.
List<GraphProblem> missingConnections(
  Graph graph,
  NodeTypeRegistry types,
  bool Function(String id) has,
) => [
  for (final node in graph.nodesInOrder)
    for (final spec in types.typeOf(node)?.settings ?? const <SettingSpec>[])
      if (spec.kind == SettingKind.connection)
        if (node.settings[spec.key] case final String id
            when id.isNotEmpty && !has(id))
          GraphProblem(
            'missing_connection',
            'Node ${node.id} uses the connection "$id", which is not in your '
                'connections. Add it on the Connections page or pick another.',
            ids: [node.id, spec.key, id],
          ),
];
