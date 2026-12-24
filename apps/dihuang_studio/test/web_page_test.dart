import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart' hide Link;
import 'package:dihuang_studio/key_store.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'connections_test.dart' show addFromPreset, byKey, textOf, type;

class _RealHttp extends HttpOverrides {}

void main() {
  testWidgets('add Web, test it without and with SearXNG, and tick it', (
    tester,
  ) async {
    rootBundle.clear();
    tester.view.physicalSize = const Size(1280, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final before = HttpOverrides.current;
    HttpOverrides.global = _RealHttp();
    addTearDown(() => HttpOverrides.global = before);
    var status = 403;
    final asked = <Uri>[];
    final searx = (await tester.runAsync(
      () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    ))!;
    addTearDown(() => tester.runAsync(() => searx.close(force: true)));
    searx.listen((r) {
      asked.add(r.uri);
      r.response.statusCode = status;
      r.response.close();
    });
    final disk = MemoryStorage();
    await tester.pumpWidget(
      DihuangStudio(storage: disk, vault: MemoryKeyVault(), mcpPort: 0),
    );
    await tester.pumpAndSettle();
    final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
    s.openConnections().ignore();
    await tester.pumpAndSettle();

    Future<void> test(String state) async {
      await tester.tap(byKey('test-web'));
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 1));
        if (textOf(tester, 'server-state-web') == state) break;
      }
      await tester.pumpAndSettle();
      expect(textOf(tester, 'server-state-web'), state);
    }

    await addFromPreset(tester, 'server-web');
    expect(find.text('Data leaves this PC'), findsOneWidget);
    expect(find.text('What it may do'), findsNothing);
    expect(byKey('key-state-web'), findsNothing);
    await test('Ready');
    expect(find.textContaining('Search is off until'), findsOneWidget);
    ToolServer web() => s.servers.byId('web')!;
    expect(web().tools.map((t) => t.name), ['open_page']);

    await type(tester, 'address-web', 'http://192.168.1.9:8888');
    expect(web().address, isEmpty, reason: 'not in the open over the network');
    await type(tester, 'address-web', 'http://127.0.0.1:${searx.port}');
    await test('Test failed');
    expect(find.textContaining('Add json to "formats"'), findsOneWidget);
    status = 400;
    await test('Ready');
    expect(web().tools.map((t) => t.name), ['open_page', 'search_web']);
    expect(asked.every((u) => '$u' == '/search?format=json'), isTrue);
    expect(s.serverAccess.startPicks(web()).keys, ['open_page', 'search_web']);
    expect(s.serverAccess.problem(web()), isNull);
    final line = await s.serverAccess.open(web());
    expect(line.offered, hasLength(2));
    await line.close();
  });
}
