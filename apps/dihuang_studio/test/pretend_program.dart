// A pretend MCP server that runs as a program, for `program_test.dart`. It is
// written without the package the app uses. What it does depends on its first
// argument; the rest are its folders.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final how = args.first;
  stderr.writeln('Starting with ${Platform.environment.length} settings');
  if (how == 'dies-at-once') exit(3);
  if (how == 'silent') {
    await stdin.drain<void>();
    return;
  }
  void say(Object? json) => stdout.writeln(jsonEncode(json));
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final m = jsonDecode(line) as Map<String, Object?>;
    final id = m['id'], method = m['method'];
    if (id == null) continue;
    void answer(Object? result) =>
        say({'jsonrpc': '2.0', 'id': id, 'result': result});
    switch (method) {
      case 'initialize':
        answer({
          'protocolVersion': '2025-06-18',
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': 'Pretend files', 'version': '1'},
        });
      case 'tools/list':
        answer({
          'tools': [
            for (final (name, reads) in [
              ('read', true),
              ('environment', true),
              ('arguments', true),
              ('crash', true),
              ('hang', true),
              ('flood', true),
              if (!args.contains('--read-only')) ('write', false),
            ])
              {
                'name': name,
                'inputSchema': {'type': 'object'},
                'annotations': {'readOnlyHint': reads},
              },
          ],
        });
      case 'tools/call':
        final name = (m['params']! as Map)['name'];
        void text(String t) => answer({
          'content': [
            {'type': 'text', 'text': t},
          ],
        });
        switch (name) {
          case 'environment':
            text((Platform.environment.keys.toList()..sort()).join(' '));
          case 'arguments':
            text(jsonEncode(args));
          case 'crash':
            exit(9);
          case 'hang':
            break;
          case 'flood':
            text('x' * (5 * 1024 * 1024));
          default:
            text('$name is done, pid $pid');
        }
      default:
        say({
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32601, 'message': 'Method not found'},
        });
    }
  }
}
