import 'dart:async';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/server_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pretend_server.dart';

const secret = 'pretend-key-for-tests-1234';

void main() {
  late PretendServer server;
  late ServerSession line;
  setUp(() async {
    server = await PretendServer.start();
    line = await ServerSession.open(
      ToolServer(
        id: 's',
        name: 'Library',
        kind: ToolServer.otherKind,
        address: server.address,
        key: KeyNeed.optional,
        keyStored: true,
      ),
      limits: const ConnectionLimits(seconds: 5, answerKb: 16),
      storedKey: (_) async => secret,
    );
  });
  tearDown(() async {
    await line.close();
    await server.stop();
  });

  Future<ToolAnswer> use({
    Map<String, Object?> args = const {'name': 'Dune'},
    int ms = 5000,
    StopSignal? stop,
  }) => line.call(
    'find-book',
    args,
    time: Duration(milliseconds: ms),
    stop: stop,
  );

  Future<String> why({int ms = 5000, StopSignal? stop}) async {
    try {
      final a = await use(ms: ms, stop: stop);
      return 'answered: ${a.text}';
    } on ServerProblem catch (e) {
      expect(e.toString(), isNot(contains(secret)));
      return e.code;
    }
  }

  for (final events in [false, true]) {
    test(
      'a call and its answer, ${events ? 'as events' : 'as JSON'}',
      () async {
        server.events = events;
        final a = await use();
        expect((a.text, a.failed), ('Done: find-book', false));
        expect(server.calls.single.$1, 'find-book');
        expect(server.calls.single.$2, {'name': 'Dune'});
        expect(server.keys.last, 'Bearer $secret');
      },
    );
  }

  test('offers each tool as the server describes it', () {
    final find = line.offered.first;
    expect(find.known.name, 'find-book');
    expect(find.description, 'Finds a book by its name.');
    expect(find.inputSchema['required'], ['name']);
  });

  test('keeps the text and names the rest', () async {
    server.onCall = (_, _) => {
      'content': [
        {'type': 'text', 'text': 'One'},
        {'type': 'image', 'data': 'aGk=', 'mimeType': 'image/png'},
        {
          'type': 'resource_link',
          'uri': 'https://example.com/a',
          'name': 'Page A',
        },
        {
          'type': 'resource',
          'resource': {'uri': 'file:///b.txt', 'text': 'Two'},
        },
        {
          'type': 'resource',
          'resource': {'uri': 'file:///c.bin', 'blob': 'aGk='},
        },
      ],
    };
    expect(
      (await use()).text,
      'One\n\n[A picture was left out.]\n\n[Page A: https://example.com/a]'
      '\n\nTwo\n\n[A file was left out: file:///c.bin]',
    );
    server.onCall = (_, _) => {
      'content': <Object>[],
      'structuredContent': {'a': 1},
    };
    expect((await use()).text, '{"a":1}');
    server.onCall = (_, _) => {'content': <Object>[]};
    expect((await use()).text, 'Done. It gave no text back.');
  });

  test('a tool that didn\'t work, and a server that says no', () async {
    server.onCall = (_, _) => {
      'isError': true,
      'content': [
        {'type': 'text', 'text': 'No such book'},
      ],
    };
    var a = await use();
    expect((a.text, a.failed), ('No such book', true));
    server.instead = (method, r) async {
      r.response.headers.contentType = ContentType.json;
      r.response.write(
        '{"jsonrpc":"2.0","id":${server.ids.last},'
        '"error":{"code":-32602,"message":"Bad name"}}',
      );
      return true;
    };
    a = await use();
    expect((a.text, a.failed), ('Bad name', true));
  });

  test('takes more than a list may hold, but not without end', () async {
    server.onCall = (_, _) => {
      'content': [
        {'type': 'text', 'text': 'x' * 100000},
      ],
    };
    expect((await use()).text, hasLength(100000));
    final watch = Stopwatch()..start();
    server.instead = (method, r) async {
      r.response.headers.contentType = ContentType.json;
      try {
        for (var i = 0; i < 100; i++) {
          r.response.write('x' * 100000);
          await r.response.flush();
        }
      } on Object {
        // The app hung up.
      }
      return true;
    };
    expect(await why(), 'too_big');
    expect(watch.elapsedMilliseconds, lessThan(4000));
  });

  test('a call that takes too long, and the next one after it', () async {
    server.onCall = (_, _) => Completer<Map<String, Object?>>().future;
    final watch = Stopwatch()..start();
    expect(await why(ms: 300), 'timed_out');
    expect(watch.elapsedMilliseconds, lessThan(2000));
    server.onCall = (_, _) => {
      'content': [
        {'type': 'text', 'text': 'Back'},
      ],
    };
    expect((await use()).text, 'Back');
  });

  test('Stop ends a call at once', () async {
    server.onCall = (_, _) => Completer<Map<String, Object?>>().future;
    final stop = StopSignal();
    Timer(const Duration(milliseconds: 100), stop.stop);
    final watch = Stopwatch()..start();
    expect(await why(stop: stop), 'stopped');
    expect(watch.elapsedMilliseconds, lessThan(2000));
    final before = server.calls.length;
    expect(await why(stop: stop), 'stopped');
    expect(server.calls, hasLength(before), reason: 'nothing more was sent');
  });

  test('refused, gone, moved, broken, not JSON and switched off', () async {
    for (final (status, code) in [
      (401, 'key_refused'),
      (404, 'line_ended'),
      (302, 'redirect'),
      (500, 'server_error'),
      (429, 'busy'),
    ]) {
      server.instead = (method, r) async {
        r.response.statusCode = status;
        r.response.headers.set('location', 'https://example.com/');
        r.response.write('No: ${r.headers.value('authorization')}');
        return true;
      };
      expect(await why(), code, reason: '$status');
    }
    server.instead = (method, r) async {
      r.response.headers.contentType = ContentType.json;
      r.response.write('<html>');
      return true;
    };
    expect(await why(ms: 1000), isNot(startsWith('answered')));
    server.instead = null;
    await server.stop();
    expect(await why(), anyOf('not_running', 'broke_off'));
  });
}
