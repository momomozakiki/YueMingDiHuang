// A saved key on its way, through the whole studio and real sockets: Test, a
// run the owner starts, and a run Claude Code starts through MCP all find it,
// it goes to its own address only, and it ends up in no file.
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/key_store.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'menu.dart';

/// Real sockets, in place of the test's HTTP stand-in.
class _RealHttp extends HttpOverrides {}

/// Made up, and built at run time so the secret scan never sees it.
final fakeKey = ['sk', 'fakeRUN0123456789abcdef'].join('-');

/// A pretend model server that wants [fakeKey]. [seen] keeps each request's
/// path and Authorization header.
class _Server {
  _Server(this._http) {
    _http.listen((r) async {
      final auth = r.headers.value(HttpHeaders.authorizationHeader);
      seen.add((r.uri.path, auth));
      await utf8.decodeStream(r);
      final ok = auth == 'Bearer $fakeKey';
      r.response
        ..statusCode = ok ? 200 : 401
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode(
            !ok
                ? {
                    'error': {'message': 'no key'},
                  }
                : r.uri.path.endsWith('/models')
                ? {
                    'data': [
                      {'id': 'm1'},
                    ],
                  }
                : {
                    'choices': [
                      {
                        'message': {'content': 'Hello from the server.'},
                        'finish_reason': 'stop',
                      },
                    ],
                  },
          ),
        );
      await r.response.close();
    });
  }
  final HttpServer _http;
  final seen = <(String, String?)>[];

  static Future<_Server> start() async =>
      _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
  String get url => 'http://127.0.0.1:${_http.port}';
  Future<void> stop() => _http.close(force: true);
}

void main() {
  testWidgets('a saved key reaches its own address in a test, a run and an '
      'agent\'s run, and no other', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    rootBundle.clear();
    final before = HttpOverrides.current;
    HttpOverrides.global = _RealHttp();
    addTearDown(() => HttpOverrides.global = before);
    final (mine, other) = (await tester.runAsync(
      () async => (await _Server.start(), await _Server.start()),
    ))!;
    final disk = MemoryStorage();
    final logged = <String>[];
    final print = debugPrint;
    debugPrint = (text, {wrapWidth}) => logged.add('$text');
    addTearDown(() => debugPrint = print);

    await tester.pumpWidget(
      DihuangStudio(storage: disk, vault: MemoryKeyVault(), mcpPort: 0),
    );
    await tester.pumpAndSettle();
    final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
    s.connections.add(
      Connection(
        id: 'svc',
        name: 'Service',
        engine: 'test',
        hosted: false,
        baseUrl: mine.url,
        models: const ModelListSpec(path: '/models', list: 'data', id: 'id'),
        model: 'm1',
      ),
      localAnyHost: false,
    );
    s.doc.editor.apply([
      const SetSetting('n1', 'text', 'Say hello.'),
      const SetSetting('n2', 'connection', 'svc'),
    ]);
    await tapMenu(tester, 'studio-connections');

    /// Lets real sockets work until [done], redrawing in between.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done(), isTrue, reason: 'it took too long');
    }

    // Paste and test.
    await tester.tap(find.byKey(const ValueKey('key-add-svc')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('key-text-svc')), fakeKey);
    await tester.tap(find.byKey(const ValueKey('key-save-svc')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('test-svc')));
    await until(() => s.reports['svc'] != null);
    expect(s.reports['svc']!.ok, isTrue, reason: s.reports['svc']!.message);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // The owner's run.
    RunResult? ran;
    s.run().then((r) => ran = r);
    await until(() => ran != null);
    expect(ran!.outcome, RunOutcome.done, reason: ran!.message);

    // Claude Code's run, after the owner's yes.
    Map<String, Object?>? agent;
    s.mcp.tools
        .call('run_graph', {}, author: const Author.mcp('claude-code'))
        .then((r) => agent = r.data);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mcp-run-yes')));
    await until(() => agent != null);
    expect(agent!['outcome'], 'done', reason: '$agent');
    expect(jsonEncode(agent), isNot(contains(fakeKey)));

    expect(mine.seen, [
      ('/models', 'Bearer $fakeKey'),
      ('/v1/chat/completions', 'Bearer $fakeKey'),
      ('/v1/chat/completions', 'Bearer $fakeKey'),
    ]);

    // Another address: nothing is sent there at all.
    s.connections.change(
      s.connections.byId('svc')!.copyWith(baseUrl: other.url),
      localAnyHost: false,
    );
    ran = null;
    s.run().then((r) => ran = r);
    await until(() => ran != null);
    expect(ran!.outcome, RunOutcome.cantRun);
    expect(ran!.message, contains('The address of Service changed'));
    expect(other.seen, isEmpty);

    final written = [
      disk.settings,
      disk.connections,
      disk.recovery,
      ...disk.files.values,
      s.doc.text(),
      ...logged,
    ].join('\n');
    expect(written, isNot(contains(fakeKey)));
    await tester.runAsync(() async {
      await mine.stop();
      await other.stop();
    });
  });
}
