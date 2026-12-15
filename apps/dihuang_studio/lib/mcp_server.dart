import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// A new token: 32 random bytes from the system's secure source.
String newMcpToken() {
  final r = Random.secure();
  return base64Url
      .encode([for (var i = 0; i < 32; i++) r.nextInt(256)])
      .replaceAll('=', '');
}

/// True when [given] equals [token], taking the same time whatever the
/// first wrong character, so the token can't be guessed by timing.
bool sameToken(String given, String token) {
  final a = utf8.encode(given), b = utf8.encode(token);
  var diff = a.length ^ b.length;
  for (var i = 0; i < b.length; i++) {
    diff |= (i < a.length ? a[i] : 0) ^ b[i];
  }
  return diff == 0 && b.isNotEmpty;
}

/// The command that adds this server to Claude Code.
String claudeCodeCommand(int port, String token) =>
    'claude mcp add --transport http dihuang http://127.0.0.1:$port/mcp '
    '--header "Authorization: Bearer $token"';

/// The studio's MCP server: the canvas tools for agents outside the app,
/// such as Claude Code. It listens on this PC only (127.0.0.1) and every
/// request needs the token. Edits land in the open graph as the agent's own
/// undo steps, so they show on the canvas at once and the owner can undo
/// them.
class StudioMcpServer {
  StudioMcpServer({
    required this.tools,
    required this.limits,
    required this.token,
    this.onChange,
  });

  final CanvasTools tools;

  /// The MCP settings now; read on every call, so a change applies at once.
  final McpLimits Function() limits;

  /// The token now; a new one locks out everyone who had the old one.
  final String Function() token;

  /// Called when the server starts or stops or an agent connects.
  final void Function()? onChange;

  StreamableMcpServer? _server;
  final _clients = <String, String>{};

  bool get running => _server != null;

  /// The port it listens on, when running.
  int? get port => _server?.boundPort;

  /// The agents connected now, by the name they gave.
  List<String> get clients => _clients.values.toSet().toList()..sort();

  /// Why it could not start, such as the port being in use.
  String? error;

  /// Starts on [port] (0 lets the system pick one, for tests).
  Future<void> start(int port) async {
    if (running) return;
    final server = StreamableMcpServer(
      serverFactory: _session,
      host: '127.0.0.1',
      port: port,
      path: '/mcp',
      authenticator: (request) {
        final header = request.headers.value(HttpHeaders.authorizationHeader);
        const bearer = 'Bearer ';
        return header != null &&
            header.startsWith(bearer) &&
            sameToken(header.substring(bearer.length), token());
      },
      enableDnsRebindingProtection: true,
      allowedHosts: const {'127.0.0.1', 'localhost'},
      eventStore: InMemoryEventStore(),
    );
    try {
      await server.start();
    } on SocketException catch (e) {
      error =
          'Port $port on this PC is in use or not allowed (${e.osError?.message ?? e.message}). '
          'Pick another under MCP in Settings.';
      onChange?.call();
      return;
    }
    error = null;
    _server = server;
    onChange?.call();
  }

  Future<void> stop() async {
    final s = _server;
    if (s == null) return;
    _server = null;
    _clients.clear();
    await s.stop();
    onChange?.call();
  }

  McpServer _session(String sessionId) {
    final mcp = McpServer(
      const Implementation(name: 'yueming-dihuang-studio', version: '0.4.0'),
      options: const McpServerOptions(
        protocol: McpProtocol.stable,
        capabilities: ServerCapabilities(tools: ServerCapabilitiesTools()),
        instructions:
            'Tools for the YueMingDiHuang canvas open in the studio. Call '
            'list_node_types and get_graph first. Every edit is one undo '
            'step the owner can see and undo. run_graph asks the owner first.',
      ),
    );
    // Newer clients name themselves on every request, older ones once when
    // they connect.
    String client(RequestHandlerExtra extra) {
      final name =
          extra.clientInfo?.name ?? mcp.server.getClientVersion()?.name ?? '';
      if (name.isNotEmpty && _clients[sessionId] != name) {
        _clients[sessionId] = name;
        onChange?.call();
      }
      return name.isEmpty ? 'MCP client' : name;
    }

    final readOnly = limits().readOnly;
    for (final spec in tools.specs(readOnly: readOnly)) {
      mcp.registerTool(
        spec.name,
        title: spec.title,
        description: spec.description,
        inputSchema: JsonObject.fromJson(spec.inputSchema),
        annotations: ToolAnnotations(
          title: spec.title,
          readOnlyHint: spec.readOnly,
          destructiveHint: spec.name == 'remove' || spec.name == 'edit_graph',
          openWorldHint: false,
        ),
        callback: (args, extra) async {
          final now = limits();
          final r = await tools.call(
            spec.name,
            Map<String, Object?>.from(args),
            author: Author.mcp(client(extra)),
            readOnly: now.readOnly,
            perMinute: now.requestsPerMinute,
          );
          final json = r.toJson();
          return CallToolResult(
            content: [TextContent(text: jsonEncode(json))],
            structuredContent: json,
            isError: !r.ok,
          );
        },
      );
    }
    return mcp;
  }
}
