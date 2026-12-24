import 'connection.dart';
import 'key.dart';
import 'key_shape.dart';
import 'problem.dart';
import 'saved_list.dart';

/// Whether a server takes a key.
enum KeyNeed {
  /// It takes none.
  none,

  /// It works without one, with less.
  optional,

  /// It refuses every call without one.
  required;

  static KeyNeed? byName(Object? s) => values.asNameMap()[s];
}

/// A tool as its server described it the last time it was asked. Everything
/// here is the server's own word, so none of it is proof: [readOnly] is what
/// the server claims.
class KnownTool {
  const KnownTool({
    required this.name,
    this.title = '',
    this.about = '',
    required this.readOnly,
    required this.digest,
  });

  /// As the server names it, for a call.
  final String name;

  /// Its title and the start of its description, for a person to read.
  final String title, about;

  /// True only when the server marks it as changing nothing.
  final bool readOnly;

  /// Changes when anything in the server's description of the tool does, so a
  /// tool a person allowed can't turn into another one unseen.
  final String digest;

  /// The longest name, and the most of a description that is kept.
  static const nameMax = 128, aboutMax = 200;

  static final _name = RegExp(r'^[\x21-\x7e]{1,128}$');
  static final _digest = RegExp(r'^[0-9a-f]{64}$');

  static bool isName(String s) => _name.hasMatch(s);

  /// [text] on one line and at most [max] long. Empty when it holds what looks
  /// like a key, as an example in a description may.
  static String line(String? text, [int max = aboutMax]) {
    final t = (text ?? '')
        .replaceAll(RegExp(r'[\s\x00-\x1f\x7f\u2028\u2029]+'), ' ')
        .replaceAll(RegExp(r'[\u200b-\u200f\u202a-\u202e\u2066-\u2069]'), '')
        .trim();
    // The same check as at loading, or one line would lose the whole server.
    if (valueHoldsKey(t)) return '';
    final runes = t.runes;
    return runes.length <= max
        ? t
        : '${String.fromCharCodes(runes.take(max - 1)).trimRight()}…';
  }

  Map<String, Object?> toJson() => {
    'name': name,
    if (title.isNotEmpty) 'title': title,
    if (about.isNotEmpty) 'about': about,
    'read_only': readOnly,
    'digest': digest,
  };

  static KnownTool? fromJson(Object? json) => switch (json) {
    {'name': final String name, 'digest': final String digest}
        when isName(name) && _digest.hasMatch(digest) =>
      KnownTool(
        name: name,
        title: line(json['title'] is String ? json['title'] as String : ''),
        about: line(json['about'] is String ? json['about'] as String : ''),
        readOnly: json['read_only'] == true,
        digest: digest,
      ),
    _ => null,
  };
}

/// A saved way to reach a server that gives agents tools, over MCP. Like a
/// [Connection], it never holds its key.
class ToolServer implements KeyUser {
  const ToolServer({
    required this.id,
    required this.name,
    required this.kind,
    required this.address,
    this.key = KeyNeed.none,
    this.credentialRef,
    this.keyStored = false,
    this.enabled = true,
    this.readOnly = true,
    this.label = DataLabel.private,
    this.perMinute = 30,
    this.tools = const [],
    this.program,
    this.folders = const [],
    this.builtIn,
  });

  @override
  final String id;
  @override
  final String name;

  /// What the app knows it as, such as `context7`, or [otherKind].
  final String kind;

  /// Its whole address, with the path, such as `https://example.com/mcp`.
  /// Empty for a [program]. For one that is [builtIn] it is the service that
  /// it uses, if any.
  final String address;

  /// The program on this PC that it is, by the name the app knows it by, or
  /// null for one with an address. What is started comes with the app: a file
  /// can only name it, so no file can make the app run something else.
  final String? program;
  bool get isProgram => program != null;

  /// The tools that are part of the app, by name, or null. They reach the
  /// internet.
  final String? builtIn;
  bool get isBuiltIn => builtIn != null;

  /// The folders a [program] may see.
  final List<String> folders;
  final KeyNeed key;
  @override
  final String? credentialRef;
  @override
  final bool keyStored;

  /// False while the person has switched it off: nothing is sent to it.
  final bool enabled;

  /// True while only tools marked as reading may be used.
  final bool readOnly;

  /// How private what it gives back counts as.
  final DataLabel label;

  /// The most calls of its tools in any one minute.
  final int perMinute;

  /// Its tools at the last test, in its own order.
  final List<KnownTool> tools;

  static const otherKind = 'other';
  static const perMinuteMax = 1000;

  @override
  Uri? get uri => address.trim().isEmpty ? null : Uri.tryParse(address.trim());
  @override
  String get origin => originOf(uri);
  @override
  String get kindName => 'server';

  /// True when what is sent to it leaves this PC.
  bool get hosted =>
      isBuiltIn || !isProgram && !Connection.isThisMachine(uri?.host ?? '');

  /// Where it is, for a person to read.
  String get place => isProgram
      ? 'A program on this PC'
      : isBuiltIn
      ? 'the internet'
      : address;

  bool get usesKey => credentialRef != null || keyStored;

  /// The tools that may be picked now.
  Iterable<KnownTool> get allowed =>
      tools.where((t) => t.readOnly || !readOnly);

  ToolServer copyWith({
    String? id,
    String? name,
    String? address,
    String? Function()? credentialRef,
    bool? keyStored,
    bool? enabled,
    bool? readOnly,
    DataLabel? label,
    int? perMinute,
    List<KnownTool>? tools,
    List<String>? folders,
  }) => ToolServer(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: kind,
    address: address ?? this.address,
    key: key,
    credentialRef: credentialRef == null ? this.credentialRef : credentialRef(),
    keyStored: keyStored ?? this.keyStored,
    enabled: enabled ?? this.enabled,
    readOnly: readOnly ?? this.readOnly,
    label: label ?? this.label,
    perMinute: perMinute ?? this.perMinute,
    tools: tools ?? this.tools,
    program: program,
    folders: folders ?? this.folders,
    builtIn: builtIn,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    if (isProgram) ...{
      'program': program,
      'folders': folders,
    } else if (address.isNotEmpty)
      'address': address,
    'built_in': ?builtIn,
    'credential': key.name,
    'credential_ref': ?credentialRef,
    if (keyStored) 'credential_stored': true,
    if (!enabled) 'enabled': false,
    'read_only': readOnly,
    'label': label.name,
    'per_minute': perMinute,
    if (tools.isNotEmpty) 'tools': [for (final t in tools) t.toJson()],
  };

  static const _fields = {
    'id',
    'name',
    'kind',
    'address',
    'program',
    'folders',
    'built_in',
    'credential',
    'credential_ref',
    'credential_stored',
    'enabled',
    'read_only',
    'label',
    'per_minute',
    'tools',
  };

  /// Reads one server. No message repeats a value from [json], because it may
  /// be a key; a file with a key in it isn't loaded, so it isn't saved again.
  static (ToolServer?, List<GraphProblem>) fromJson(Object? json) {
    (ToolServer?, List<GraphProblem>) no(String code, String message) =>
        (null, [GraphProblem(code, message)]);
    if (json is! Map<String, Object?>) {
      return no('bad_server', 'A server must be a JSON object.');
    }
    if (fileHoldsKey(json)) {
      return no(
        'key_in_file',
        'A server in the file holds what looks like a key, so it was not '
            'loaded. Add the key on the Connections page instead.',
      );
    }
    if (json.keys.any((k) => !_fields.contains(k))) {
      return no(
        'unknown_field',
        'A server has a field this app doesn\'t know.',
      );
    }
    T? get<T>(String field, T normal) {
      final v = json[field] ?? normal;
      return v is T ? v : null;
    }

    final program = json['program'], builtIn = json['built_in'];
    final id = json['id'], name = json['name'];
    final address =
        json['address'] ?? (program == null && builtIn == null ? null : '');
    final folders = json['folders'] ?? const <Object?>[];
    final kind = json['kind'];
    final ref = json['credential_ref'];
    final need = KeyNeed.byName(json['credential'] ?? 'none');
    final label = DataLabel.byName(json['label'] ?? 'private');
    final stored = get('credential_stored', false);
    final enabled = get('enabled', true), readOnly = get('read_only', true);
    final perMinute = get('per_minute', 30);
    final list = json['tools'] ?? const <Object?>[];
    if (id is! String ||
        name is! String ||
        address is! String ||
        program is! String? ||
        builtIn is! String? ||
        folders is! List<Object?> ||
        folders.any((f) => f is! String) ||
        kind is! String ||
        ref is! String? ||
        need == null ||
        label == null ||
        stored == null ||
        enabled == null ||
        readOnly == null ||
        perMinute == null ||
        list is! List<Object?>) {
      return no('bad_server', 'A server in the file has a wrong part.');
    }
    final s = ToolServer(
      id: id,
      name: name,
      kind: kind,
      address: address,
      key: need,
      credentialRef: ref,
      keyStored: stored,
      enabled: enabled,
      readOnly: readOnly,
      label: label,
      perMinute: perMinute,
      // The list is only a memory of the last test, so a damaged entry is left
      // out, which leaves its tool not allowed.
      tools: [for (final t in list) ?KnownTool.fromJson(t)],
      program: program,
      folders: folders.cast<String>().toList(),
      builtIn: builtIn,
    );
    final problems = s.check();
    return problems.isEmpty ? (s, problems) : (null, problems);
  }

  /// Why [address] can't be used, in one sentence that doesn't repeat it, or
  /// null when it can.
  static String? addressProblem(String address) {
    final u = Uri.tryParse(address.trim());
    if (u == null ||
        !(u.isScheme('http') || u.isScheme('https')) ||
        u.host.isEmpty) {
      return 'The address must look like https://example.com/mcp.';
    }
    if (u.userInfo.isNotEmpty) {
      return 'The address must not hold a user name or password.';
    }
    if (u.hasQuery || u.hasFragment) {
      return 'The address must not have a ? or # part.';
    }
    if (u.pathSegments.any(looksLikeKey)) {
      return 'The address holds what looks like a key, and this app never '
          'keeps a key in a file.';
    }
    if (!u.isScheme('https') && !Connection.isThisMachine(u.host)) {
      return 'A server that isn\'t on this PC must use https://, so nothing '
          'is sent in the open.';
    }
    return null;
  }

  static const foldersMax = 20;

  static final _wholeDrive = RegExp(r'^(?:[A-Za-z]:[\\/]*|[\\/]+)$');
  static final _fromTheTop = RegExp(r'^(?:[A-Za-z]:[\\/]|/|\\\\)');

  /// Why a program may not be given [folder], in one sentence, or null.
  static String? folderProblem(String folder) {
    if (_wholeDrive.hasMatch(folder)) {
      return 'Pick a folder, not a whole drive.';
    }
    if (folder.length > 1024 ||
        !_fromTheTop.hasMatch(folder) ||
        folder.contains(RegExp(r'[\x00-\x1f]')) ||
        folder.split(RegExp(r'[\\/]')).contains('..')) {
      return 'A folder must be given by its whole path.';
    }
    return null;
  }

  static final _kind = RegExp(r'^[a-z][a-z0-9_-]{0,39}$');

  /// The problems that stop it from being used, each in one plain sentence.
  List<GraphProblem> check() {
    final ids = Connection.idPattern.hasMatch(id) ? [id] : const <String>[];
    final ref = credentialRef;
    return [
      for (final (code, message) in [
        if (ids.isEmpty)
          (
            'bad_id',
            'A server id uses lower case letters, digits, _ and -, starts '
                'with a letter and is at most 64 long.',
          ),
        if (name.trim().isEmpty || name.length > 80)
          ('bad_name', 'A server needs a name of at most 80 characters.'),
        if (!_kind.hasMatch(kind)) ('bad_kind', 'The kind of server is wrong.'),
        if (ref != null && !Connection.keyNamePattern.hasMatch(ref))
          (
            'bad_key_name',
            'The key name is the name of an environment variable, such as '
                'MY_API_KEY, not the key itself.',
          ),
        if (perMinute < 1 || perMinute > perMinuteMax)
          ('bad_limit', 'The most calls in a minute is from 1 to 1,000.'),
        if (program case final p?) ...[
          if (!_kind.hasMatch(p) || address.isNotEmpty || usesKey || isBuiltIn)
            ('bad_program', 'What it says about its program is wrong.'),
          if (folders.length > foldersMax)
            ('bad_folder', 'A server can see at most $foldersMax folders.'),
          for (final f in folders)
            if (folderProblem(f) case final why?) ('bad_folder', why),
        ] else ...[
          if (builtIn case final b? when !_kind.hasMatch(b) || usesKey)
            ('bad_built_in', 'What it says about its tools is wrong.'),
          if (!isBuiltIn || address.isNotEmpty)
            if (addressProblem(address) case final why?) ('bad_url', why),
          if (folders.isNotEmpty)
            ('bad_folder', 'Only a program on this PC takes folders.'),
        ],
      ])
        GraphProblem(code, message, ids: ids),
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is ToolServer && '${other.toJson()}' == '${toJson()}';

  @override
  int get hashCode => '${toJson()}'.hashCode;
}

/// The servers a person has added, kept in the app's data folder. A graph
/// refers to one by its id only.
class ServerLibrary extends SavedList<ToolServer> {
  ServerLibrary()
    : super(
        formatName: ServerLibrary.formatName,
        formatVersion: ServerLibrary.formatVersion,
        listName: 'servers',
        one: 'server',
      );

  static const formatName = 'yueming_dihuang.servers';
  static const formatVersion = 1;

  @override
  List<GraphProblem> add(ToolServer item, {bool localAnyHost = false}) =>
      super.add(item, localAnyHost: localAnyHost);
  @override
  List<GraphProblem> change(ToolServer item, {bool localAnyHost = false}) =>
      super.change(item, localAnyHost: localAnyHost);

  @override
  String idOf(ToolServer item) => item.id;
  @override
  Map<String, Object?> write(ToolServer item) => item.toJson();
  @override
  (ToolServer?, List<GraphProblem>) read(Object? json) =>
      ToolServer.fromJson(json);
  @override
  List<GraphProblem> check(ToolServer item, {bool localAnyHost = false}) =>
      item.check();
}

/// A program that the app gets from npm at one version and starts with
/// Node.js. It comes with the app, never from a person's file.
class ProgramSpec {
  const ProgramSpec({
    required this.name,
    required this.version,
    required this.entry,
    required this.nodeAtLeast,
    this.args = const [],
    this.readOnlyArgs = const [],
  });

  /// What it is called, for a person to read, and its version.
  final String name, version;

  /// The file that Node.js starts, inside the program's own folder.
  final String entry;

  /// The oldest Node.js it works with.
  final int nodeAtLeast;

  /// What it is started with before the folders: always, and while access is
  /// read only.
  final List<String> args, readOnlyArgs;

  /// What Node.js is given to start it for [s], after its file.
  List<String> argsFor(ToolServer s) => [
    ...args,
    if (s.readOnly) ...readOnlyArgs,
    '--',
    ...s.folders,
  ];

  static ProgramSpec? fromJson(Object? json) => switch (json) {
    {
      'name': final String name,
      'version': final String version,
      'entry': final String entry,
      'node_at_least': final int node,
      'args': final List<Object?> args,
      'read_only_args': final List<Object?> reading,
    }
        when RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) &&
            !entry.startsWith('/') &&
            !entry.split('/').contains('..') =>
      ProgramSpec(
        name: name,
        version: version,
        entry: entry,
        nodeAtLeast: node,
        args: args.whereType<String>().toList(),
        readOnlyArgs: reading.whereType<String>().toList(),
      ),
    _ => null,
  };
}

/// What the app knows of a kind of server, besides its address.
class ServerPreset {
  const ServerPreset({
    required this.server,
    this.about = '',
    this.keyHelp = '',
    this.headers = const {},
    this.readOnlyHeaders = const {},
    this.startTools = const {},
    this.program,
  });

  /// How a new one starts.
  final ToolServer server;

  /// What it is for, and what to know of its key, a sentence or two each.
  final String about, keyHelp;

  /// What this service takes with every request besides the key, and what
  /// switches the service itself to reading only.
  final Map<String, String> headers, readOnlyHeaders;

  /// The tools a box starts with, of a service that has many.
  final Set<String> startTools;

  /// How to get and start it, for a program on this PC.
  final ProgramSpec? program;

  /// The headers for [s], which only go to the address they were made for.
  Map<String, String> headersFor(ToolServer s) =>
      s.origin != server.origin || !s.hosted
      ? const {}
      : {...headers, if (s.readOnly) ...readOnlyHeaders};

  static final _headerName = RegExp(r'^X-[A-Za-z0-9-]{1,60}$');
  static final _headerValue = RegExp(r'^[\x20-\x7e]{1,200}$');

  static ServerPreset? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final (s, _) = ToolServer.fromJson(json['server']);
    if (s == null) return null;
    String text(String field) =>
        json[field] is String ? json[field] as String : '';
    Map<String, String> pairs(String field) => {
      if (json[field] case final Map<Object?, Object?> m)
        for (final MapEntry(:key, :value) in m.entries)
          if (key is String &&
              value is String &&
              _headerName.hasMatch(key) &&
              _headerValue.hasMatch(value))
            key: value,
    };
    return ServerPreset(
      server: s,
      about: text('about'),
      keyHelp: text('credential_help'),
      headers: pairs('headers'),
      readOnlyHeaders: pairs('read_only_headers'),
      program: s.isProgram ? ProgramSpec.fromJson(json['program']) : null,
      startTools: {
        if (json['start_tools'] case final List<Object?> l)
          for (final t in l)
            if (t is String) t,
      },
    );
  }
}

/// What asking a server for its tools found, or one plain problem. No tool is
/// run for it.
class ServerReport {
  const ServerReport.ok({
    required this.tools,
    this.skipped = 0,
    this.usedKey = false,
    this.title = '',
  }) : code = null,
       message = null;
  const ServerReport.failed(String this.code, String this.message)
    : tools = const [],
      skipped = 0,
      usedKey = false,
      title = '';

  final List<KnownTool> tools;

  /// How many tools the app can't use, such as one with no usable name.
  final int skipped;
  final bool usedKey;

  /// The server's own name and version.
  final String title;
  final String? code, message;
  bool get ok => code == null;
}
