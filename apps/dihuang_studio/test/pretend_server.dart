import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A pretend MCP server on this PC, written without the package the app
/// uses, so the two can't share a mistake. It knows the way of starting that
/// servers used through 2025 (`initialize`).
class PretendServer {
  PretendServer._(this._http);
  final HttpServer _http;

  static Future<PretendServer> start() async {
    final s = PretendServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    s._http.listen(s._serve);
    return s;
  }

  Future<void> stop() => _http.close(force: true);
  int get port => _http.port;
  String get address => 'http://127.0.0.1:$port/mcp';

  /// What it was asked, in order, and the headers of each.
  final asked = <String>[];
  final keys = <String?>[];
  final headers = <HttpHeaders>[];
  final methods = <String>{};
  final ids = <Object?>[];

  /// What it was told to do by `tools/call`: the name and the arguments.
  final calls = <(String, Object?)>[];

  /// The key it wants, if any.
  String? key;

  /// Answers as server-sent events, as many services do.
  bool events = false;
  String? session = 'session-1';

  /// What it does with a first request in the newest style.
  (int, Object?)? unknownFirst = (
    400,
    {
      'jsonrpc': '2.0',
      'id': null,
      'error': {'code': -32600, 'message': 'Bad Request'},
    },
  );

  /// Takes over an answer; true when it did.
  Future<bool> Function(String method, HttpRequest r)? instead;

  List<Map<String, Object?>> tools = [
    {
      'name': 'find-book',
      'title': 'Find a book',
      'description': 'Finds a book by its name.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'name': {'type': 'string'},
        },
        'required': ['name'],
      },
      'annotations': {'readOnlyHint': true},
    },
    {
      'name': 'lend-book',
      'description': 'Lends a book.',
      'inputSchema': {'type': 'object'},
    },
  ];

  /// The most tools on one page of the list.
  int page = 100;

  /// What a call gives back.
  FutureOr<Map<String, Object?>> Function(String name, Object? args) onCall =
      (name, args) => {
        'content': [
          {'type': 'text', 'text': 'Done: $name'},
        ],
      };

  Future<void> _serve(HttpRequest r) async {
    methods.add(r.method);
    final res = r.response;
    try {
      if (r.method != 'POST') {
        res.statusCode = r.method == 'DELETE' ? 200 : 405;
        return;
      }
      final body =
          jsonDecode(await utf8.decodeStream(r)) as Map<String, Object?>;
      final method = body['method']! as String;
      asked.add(method);
      ids.add(body['id']);
      headers.add(r.headers);
      keys.add(r.headers.value('authorization'));
      if (await instead?.call(method, r) ?? false) return;
      if (key != null && keys.last != 'Bearer $key') {
        res.statusCode = 401;
        // A careless server that repeats what it was sent.
        res.write('No: ${keys.last}');
        return;
      }
      if (method == 'server/discover') {
        final (status, json) = unknownFirst!;
        res.statusCode = status;
        if (json != null) {
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(json));
        }
        return;
      }
      if (body['id'] == null) {
        res.statusCode = 202;
        return;
      }
      final params = (body['params'] as Map?)?.cast<String, Object?>() ?? {};
      final result = switch (method) {
        'initialize' => {
          'protocolVersion': '2025-06-18',
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': 'Library', 'version': '1.2'},
        },
        'tools/list' => _page(params['cursor'] as String?),
        'tools/call' => await _called(params),
        _ => null,
      };
      if (method == 'initialize' && session != null) {
        res.headers.set('mcp-session-id', session!);
      }
      final answer = jsonEncode({
        'jsonrpc': '2.0',
        'id': body['id'],
        if (result != null)
          'result': result
        else
          'error': {'code': -32601, 'message': 'Method not found'},
      });
      if (events) {
        res.headers.contentType = ContentType('text', 'event-stream');
        res.write('event: message\ndata: $answer\n\n');
      } else {
        res.headers.contentType = ContentType.json;
        res.write(answer);
      }
    } on Object {
      // The app hung up, or a test closed the line.
    } finally {
      if (!_kept.contains(r)) await res.close().catchError((_) {});
    }
  }

  final _kept = <HttpRequest>{};

  /// Leaves [r] without an answer.
  bool hang(HttpRequest r) => _kept.add(r);

  Map<String, Object?> _page(String? cursor) {
    final from = int.parse(cursor ?? '0');
    final to = from + page;
    return {
      'tools': tools.skip(from).take(page).toList(),
      if (to < tools.length) 'nextCursor': '$to',
    };
  }

  Future<Map<String, Object?>> _called(Map<String, Object?> params) async {
    calls.add((params['name']! as String, params['arguments']));
    return onCall(params['name']! as String, params['arguments']);
  }
}
