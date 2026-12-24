// GitHub's server, as far as it can be shown without GitHub: what the app
// sends for it, and that a change is refused twice over.
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/presets.dart';
import 'package:dihuang_studio/server_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pretend_server.dart';

/// Made up, and put together here so the secret scan never sees it.
final token = ['github', 'pat', 'fake0123456789abcdefghij'].join('_');

Map<String, Object?> tool(String name, {bool reads = true}) => {
  'name': name,
  'description': 'About $name.',
  'inputSchema': {'type': 'object'},
  'annotations': {'readOnlyHint': reads},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PretendServer server;
  late ServerPreset preset;
  setUp(() async {
    HttpOverrides.global = null;
    preset = (await loadServerPresets(rootBundle))['github']!;
    server = await PretendServer.start();
    server.key = token;
    bool readsOnly() => server.headers.last.value('x-mcp-readonly') == 'true';
    final all = [
      for (final t in [
        'get_me',
        'get_commit',
        'get_file_contents',
        'get_label',
        'get_latest_release',
        'issue_read',
        'list_branches',
        'list_commits',
        'list_issues',
        'list_pull_requests',
        'list_releases',
        'pull_request_read',
        'search_code',
        'search_issues',
      ])
        tool(t),
      tool('merge_pull_request', reads: false),
    ];
    server.instead = (method, r) async {
      if (method == 'tools/list') {
        server.tools = [
          for (final t in all)
            if (!readsOnly() ||
                (t['annotations']! as Map)['readOnlyHint'] == true)
              t,
        ];
      }
      return false;
    };
    server.onCall = (name, args) => name == 'merge_pull_request' && readsOnly()
        ? {
            'isError': true,
            'content': [
              {'type': 'text', 'text': 'read-only'},
            ],
          }
        : {
            'content': [
              {'type': 'text', 'text': '#33 The MCP server box (draft)'},
            ],
          };
  });
  tearDown(() => server.stop());

  /// The preset as it comes, at the pretend server's address.
  ToolServer here({bool readOnly = true}) => preset.server.copyWith(
    address: server.address,
    keyStored: true,
    readOnly: readOnly,
  );

  /// The headers that the real address gets.
  Map<String, String> headers({bool readOnly = true}) =>
      preset.headersFor(preset.server.copyWith(readOnly: readOnly));

  Future<ServerSession> open({bool readOnly = true}) => ServerSession.open(
    here(readOnly: readOnly),
    headers: headers(readOnly: readOnly),
    storedKey: (_) async => token,
  );

  test('starts with a key needed, reading only, and private', () {
    final s = preset.server;
    expect(s.check(), isEmpty);
    expect(s.address, 'https://api.githubcopilot.com/mcp/');
    expect(s.key, KeyNeed.required);
    expect((s.readOnly, s.label), (true, DataLabel.private));
    expect(headers(), {'X-MCP-Readonly': 'true'});
    expect(headers(readOnly: false), isEmpty);
    expect(
      preset.headersFor(s.copyWith(address: 'https://example.com/mcp/')),
      isEmpty,
      reason: 'they are for GitHub\'s address only',
    );
  });

  test('without its token nothing is sent', () async {
    expect(
      () => ServerSession.open(
        preset.server.copyWith(address: server.address),
        storedKey: (_) async => null,
      ),
      throwsA(
        isA<ServerProblem>().having((e) => e.code, 'code', 'key_missing'),
      ),
    );
    expect(server.asked, isEmpty);
  });

  test('every request says read only, and only reading is offered', () async {
    final line = await open();
    addTearDown(line.close);
    expect(
      line.tools.map((t) => t.name),
      isNot(contains('merge_pull_request')),
    );
    final a = await line.call('list_pull_requests', {}, time: seconds5);
    expect(a.text, contains('#33'));
    expect(server.headers.map((h) => h.value('x-mcp-readonly')).toSet(), {
      'true',
    });
    expect(server.keys.toSet(), {'Bearer $token'});
  });

  test('a change is refused by the app, and by the service', () async {
    // The app: a box with the changing tool ticked, from when changes were
    // allowed, can't run once access is read only.
    final writes = await open(readOnly: false);
    final known = writes.tools;
    await writes.close();
    final merge = known.firstWhere((t) => t.name == 'merge_pull_request');
    final library = ServerLibrary()
      ..add(here().copyWith(tools: known), localAnyHost: false);
    final (box, why) = readMcpBox(
      'n1',
      {
        'server': 'github',
        'tools': {merge.name: merge.digest},
      },
      ServerAccess(
        library: library,
        open: (_) async => throw StateError('not opened'),
        ask: (_, _) async => true,
        problem: (_) => null,
      ),
    );
    expect(box, isNull);
    expect(why.single, contains('is read only'));

    // The service: even when a call gets that far.
    final line = await open();
    addTearDown(line.close);
    final a = await line.call('merge_pull_request', {}, time: seconds5);
    expect((a.failed, a.text), (true, 'read-only'));
  });

  test('a box starts with a few tools of the many', () async {
    final line = await open();
    await line.close();
    final access = ServerAccess(
      library: ServerLibrary(),
      open: (_) async => throw StateError('not opened'),
      ask: (_, _) async => false,
      problem: (_) => null,
    )..starts = {'github': preset.startTools};
    expect(
      access.startPicks(here().copyWith(tools: line.tools)).keys,
      unorderedEquals([
        'get_file_contents',
        'issue_read',
        'list_commits',
        'list_issues',
        'list_pull_requests',
        'pull_request_read',
      ]),
    );
  });

  test('its token is known as a key everywhere', () {
    expect(Connection.keyShape.hasMatch(token), isTrue);
    expect(KnownTool.line('Use $token'), isEmpty);
    expect(
      fileHoldsKey({'name': token}),
      isTrue,
      reason: 'a file with one isn\'t kept',
    );
  });

  test('a preset file can\'t set just any header', () {
    final p = ServerPreset.fromJson(
      {
        ...jsonDecode(jsonEncode({'server': preset.server.toJson()})) as Map,
        'headers': {
          'X-Fine': 'yes',
          'Authorization': 'no',
          'Host': 'no',
          'X-Bad': 'a\r\nB: c',
        },
      }.cast<String, Object?>(),
    )!;
    expect(p.headers, {'X-Fine': 'yes'});
  });
}

const seconds5 = Duration(seconds: 5);
