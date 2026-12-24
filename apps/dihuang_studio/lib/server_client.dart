import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dihuang_core/dihuang_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:mcp_dart/mcp_dart.dart' hide ToolAnnotations;

/// Why a server can't be used: a short code and one plain sentence, which
/// never holds a key or anything the server wrote.
class ServerProblem implements Exception {
  const ServerProblem(this.code, this.message);
  final String code, message;
  @override
  String toString() => '$code: $message';
}

/// The most tools of one server that the app lists.
const serverToolsMax = 500;

/// An open line to a tool server. It talks to exactly the address of its
/// [ToolServer], and closing it ends whatever is under way.
class ServerSession {
  ServerSession._(this._door, this._client, this.title, this._tools);

  final _Door _door;
  final McpClient _client;

  /// The server's own name and version.
  final String title;
  final List<(KnownTool, Tool)> _tools;

  /// The tools as the server lists them now.
  List<KnownTool> get tools => [for (final (k, _) in _tools) k];

  /// How many tools the server listed that the app can't use.
  int get skipped => _skipped;
  int _skipped = 0;
  bool get usedKey => _door.key != null;

  /// Opens a line to [s] and lists its tools, within the time and size of
  /// [limits]. Runs none of them. Throws a [ServerProblem].
  static Future<ServerSession> open(
    ToolServer s, {
    ConnectionLimits limits = const ConnectionLimits(),
    ReadEnvironment? readEnvironment,
    ReadStoredKey? storedKey,
  }) async {
    // The package writes errors, which can hold what a server sent, to the
    // console.
    silenceMcpLogs();
    if (!s.enabled) {
      throw ServerProblem('off', '${s.name} is switched off.');
    }
    if (s.check().firstOrNull case final p?) {
      throw ServerProblem(p.code, p.message);
    }
    if (s.key == KeyNeed.required && !s.usesKey) {
      throw ServerProblem('key_missing', noKeyMessage(s));
    }
    final found = await findKey(
      s,
      readEnvironment: readEnvironment ?? (name) => Platform.environment[name],
      storedKey: storedKey,
    );
    if (found.code != null) throw ServerProblem(found.code!, found.message!);
    final end = DateTime.now().add(Duration(seconds: limits.seconds));
    try {
      return await _open(s, found.key, limits, end, McpProtocol.stable);
    } on _TryOlder {
      // It turned the newest way of starting away, as an older server may.
      return _open(s, found.key, limits, end, McpProtocol.legacy);
    }
  }

  static Future<ServerSession> _open(
    ToolServer s,
    String? key,
    ConnectionLimits limits,
    DateTime end,
    McpProtocol protocol,
  ) async {
    final door = _Door(s, key, limits);
    final client = McpClient(
      const Implementation(name: 'YueMingDiHuang Studio', version: '1'),
      options: McpClientOptions(protocol: protocol),
    )..onerror = (_) {};
    var left = end.difference(DateTime.now());
    if (left < Duration.zero) left = Duration.zero;
    Future<ServerSession> start() async {
      await client.connect(
        http.runWithClient(
          () => StreamableHttpClientTransport(s.uri!),
          () => door,
        ),
      );
      final v = client.getServerVersion();
      final session = ServerSession._(
        door,
        client,
        KnownTool.line('${v?.name ?? ''} ${v?.version ?? ''}', 80),
        [],
      );
      await session._list();
      return session;
    }

    final starting = start();
    try {
      return await starting.timeout(left);
    } on Object catch (e) {
      // What fails later, once the line is closed, was said already.
      starting.ignore();
      unawaited(client.close().catchError((_) {}));
      door.close();
      if (protocol == McpProtocol.stable && door.mayBeOlder) throw _TryOlder();
      throw door.problemFor(e);
    }
  }

  Future<void> _list() async {
    final seen = <String>{};
    String? cursor;
    do {
      final page = await _client.listTools(
        params: cursor == null ? null : ListToolsRequest(cursor: cursor),
      );
      for (final t in page.tools) {
        // Two tools with one name can't be told apart, so neither the second
        // nor any other odd one is offered.
        if (!KnownTool.isName(t.name) ||
            _tools.length >= serverToolsMax ||
            _tools.any((k) => k.$1.name == t.name)) {
          _skipped++;
        } else {
          _tools.add((knownTool(t), t));
        }
      }
      cursor = page.nextCursor;
    } while (cursor != null && seen.length < 100 && seen.add(cursor));
  }

  Future<void> close() async {
    try {
      await _client.close();
    } on Object {
      // It is closed either way.
    }
    _door.close();
  }
}

/// [t] as the app keeps it.
KnownTool knownTool(Tool t) {
  final json = t.toJson()
    ..remove('icons')
    ..remove('icon')
    ..remove('_meta');
  return KnownTool(
    name: t.name,
    title: KnownTool.line(t.title ?? t.annotations?.title),
    about: KnownTool.line(t.description),
    readOnly: t.annotations?.readOnlyHint == true,
    digest: '${sha256.convert(utf8.encode(jsonEncode(_sorted(json))))}',
  );
}

/// The same JSON whatever order its fields came in.
Object? _sorted(Object? v) => switch (v) {
  Map<Object?, Object?> m => {
    for (final k in m.keys.map((k) => '$k').toList()..sort()) k: _sorted(m[k]),
  },
  List<Object?> l => [for (final x in l) _sorted(x)],
  _ => v,
};

/// Asks [s] for its tools and runs none of them.
Future<ServerReport> testServer(
  ToolServer s, {
  ConnectionLimits limits = const ConnectionLimits(),
  ReadEnvironment? readEnvironment,
  ReadStoredKey? storedKey,
}) async {
  try {
    final session = await ServerSession.open(
      s,
      limits: limits,
      readEnvironment: readEnvironment,
      storedKey: storedKey,
    );
    unawaited(session.close());
    return ServerReport.ok(
      tools: session.tools,
      skipped: session.skipped,
      usedKey: session.usedKey,
      title: session.title,
    );
  } on ServerProblem catch (e) {
    return ServerReport.failed(e.code, e.message);
  }
}

class _TryOlder implements Exception {}

class _TooBig implements Exception {}

/// The only way out to a server: one address, the key for it, no redirects,
/// no proxy for a server on this PC, and answers of a limited size.
class _Door extends http.BaseClient {
  _Door(this.server, this.key, this.limits)
    : _inner = IOClient(
        HttpClient()
          ..connectionTimeout = Duration(seconds: limits.seconds)
          ..findProxy = server.hosted
              ? HttpClient.findProxyFromEnvironment
              : (_) => 'DIRECT',
      );

  final ToolServer server;
  final String? key;
  final ConnectionLimits limits;
  final http.Client _inner;

  /// The status of the last answer when it was no success, and whether any
  /// was one.
  int? _status;
  bool _worked = false;
  bool _tooBig = false;

  String get _where => server.uri!.hasPort
      ? '${server.uri!.host}:${server.uri!.port}'
      : server.uri!.host;

  /// True when the server answered, but not to the newest way of starting.
  bool get mayBeOlder {
    final s = _status;
    return !_worked &&
        s != null &&
        s >= 400 &&
        !const {401, 402, 403, 429}.contains(s);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // A line held open for what the server might say by itself. Nothing here
    // listens to that, so it isn't opened.
    if (request.method == 'GET') {
      return http.StreamedResponse(const Stream.empty(), 405, request: request);
    }
    if (request.url != server.uri) {
      throw const ServerProblem('redirect', 'Another address was asked for.');
    }
    request.followRedirects = false;
    request.headers.removeWhere((k, _) => k.toLowerCase() == 'authorization');
    if (key != null) request.headers['authorization'] = 'Bearer $key';
    final r = await _inner.send(request);
    if (r.statusCode >= 200 && r.statusCode < 300) {
      _worked = true;
      // What a server said before it took the older way of starting isn't what
      // went wrong later.
      _status = null;
    } else {
      _status = r.statusCode;
    }
    return http.StreamedResponse(
      _bounded(r.stream),
      r.statusCode,
      request: r.request,
      headers: r.headers,
      isRedirect: r.isRedirect,
      reasonPhrase: r.reasonPhrase,
    );
  }

  Stream<List<int>> _bounded(Stream<List<int>> stream) async* {
    var size = 0;
    await for (final part in stream) {
      size += part.length;
      if (size > limits.answerKb * 1024) {
        _tooBig = true;
        throw _TooBig();
      }
      yield part;
    }
  }

  @override
  void close() => _inner.close();

  /// [e] in a plain sentence.
  ServerProblem problemFor(Object e) {
    if (e is ServerProblem) return e;
    if (_tooBig) {
      return ServerProblem(
        'too_big',
        'What $_where sent is over ${limits.answerKb} KB. You can raise '
            '"Answer kb" under Connections in Settings.',
      );
    }
    switch (_status) {
      case final s? when s >= 300 && s < 400:
        return ServerProblem(
          'redirect',
          '$_where sent the request somewhere else. Check the address; this '
              'app doesn\'t follow a redirect.',
        );
      case 401 || 403:
        return ServerProblem(
          'key_refused',
          key == null
              ? '$_where needs a key. Add it under Key.'
              : server.credentialRef == null
              ? '$_where refused the key. Check that it is the whole key and '
                    'still works, then add it again.'
              : '$_where refused the key in ${server.credentialRef}. Check '
                    'the key.',
        );
      case 429:
        return ServerProblem(
          'busy',
          '$_where has had too many questions. Wait a little, then try again.',
        );
      case 404 || 405:
        return ServerProblem(
          'not_found',
          '$_where answers, but not at this address. Check the whole address, '
              'with what comes after the name.',
        );
      case final s?:
        return ServerProblem('server_error', '$_where answered with error $s.');
    }
    return switch (e) {
      TimeoutException() => ServerProblem(
        'timed_out',
        'No answer from $_where within ${limits.seconds} seconds.',
      ),
      HandshakeException() || TlsException() => ServerProblem(
        'tls_failed',
        'Couldn\'t make a secure connection to $_where.',
      ),
      SocketException() => ServerProblem(
        'not_running',
        server.hosted
            ? 'Couldn\'t reach $_where. Check the address and the internet '
                  'connection.'
            : 'Nothing answered at $_where. Is the server running?',
      ),
      http.ClientException() || HttpException() => ServerProblem(
        'broke_off',
        'The connection to $_where broke off.',
      ),
      _ => ServerProblem(
        'not_mcp',
        '$_where answered, but not the way an MCP server does. Check the '
            'address.',
      ),
    };
  }
}
