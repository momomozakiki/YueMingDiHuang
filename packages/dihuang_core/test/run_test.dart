import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

const _list = ModelListSpec(path: '/v1/models', list: 'data', id: 'id');

Connection local(String url, {String id = 'eng', String model = 'm1'}) =>
    Connection(
      id: id,
      name: 'Engine',
      engine: 'test',
      hosted: false,
      baseUrl: url,
      models: _list,
      model: model,
    );

Connection hostedConn({String url = 'https://api.example.com'}) => Connection(
  id: 'cloud',
  name: 'Cloud',
  engine: 'test',
  hosted: true,
  baseUrl: url,
  models: _list,
  model: 'm1',
);

NodeTypeRegistry registry() {
  final r = NodeTypeRegistry()..register(connectionNodeType());
  for (final t in agentNodeTypes()) {
    r.register(t);
  }
  r.register(
    NodeType(
      typeId: 'demo.show',
      title: 'Show',
      inputs: const [SocketSpec('text', 'text')],
    ),
  );
  return r;
}

/// Prompt n1 and Connection n2 into Agent n3, Agent n3 into Output n4.
GraphEditor agentGraph({
  String prompt = 'Hi',
  String connection = 'eng',
  String instructions = '',
}) {
  final e = GraphEditor(Graph(), registry());
  e.apply([
    AddNode(
      promptNodeTypeId,
      const CanvasPoint(0, 0),
      settings: {'text': prompt},
    ),
    AddNode(
      connectionNodeTypeId,
      const CanvasPoint(0, 200),
      settings: {'connection': connection},
    ),
    AddNode(
      agentNodeTypeId,
      const CanvasPoint(300, 0),
      settings: {'instructions': instructions},
    ),
    const AddNode(outputNodeTypeId, CanvasPoint(600, 0)),
    const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
    const AddLink(SocketRef('n2', 'connection'), SocketRef('n3', 'connection')),
    const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
  ]);
  return e;
}

/// A fake chat server; [handle] answers request number n (from 1).
class Server {
  Server._(this._s);
  final HttpServer _s;
  final bodies = <Map<String, Object?>>[];

  static Future<Server> start(
    FutureOr<void> Function(HttpRequest r, int n) handle, {
    InternetAddress? address,
  }) async {
    final s = await HttpServer.bind(address ?? InternetAddress.loopbackIPv4, 0);
    final server = Server._(s);
    s.listen((r) async {
      final text = await utf8.decoder.bind(r).join();
      server.bodies.add((jsonDecode(text) as Map).cast());
      try {
        await handle(r, server.bodies.length);
      } catch (_) {
        // closed by the client on purpose
      }
    });
    return server;
  }

  String url([String host = '127.0.0.1']) => 'http://$host:${_s.port}';
  Future<void> stop() => _s.close(force: true);
}

Future<void> reply(
  HttpRequest r,
  List<String> pieces, {
  Duration gap = Duration.zero,
}) async {
  r.response.headers.contentType = ContentType('text', 'event-stream');
  r.response.bufferOutput = false;
  for (final p in pieces) {
    r.response.write(
      'data: ${jsonEncode({
        'choices': [
          {
            'index': 0,
            'delta': {'content': p},
            'finish_reason': null,
          },
        ],
      })}\n\n',
    );
    await r.response.flush();
    if (gap > Duration.zero) await Future<void>.delayed(gap);
  }
  r.response.write(
    'data: ${jsonEncode({
      'choices': [
        {'index': 0, 'delta': {}, 'finish_reason': 'stop'},
      ],
      'usage': {'prompt_tokens': 3, 'completion_tokens': pieces.length},
    })}\n\ndata: [DONE]\n\n',
  );
  await r.response.close();
}

Future<void> fail(HttpRequest r, int status) async {
  r.response.statusCode = status;
  r.response.headers.contentType = ContentType.json;
  r.response.write(
    jsonEncode({
      'error': {'message': 'busy now'},
    }),
  );
  await r.response.close();
}

void main() {
  late Server server;
  tearDown(() => server.stop());

  /// Runs [e]'s graph with [connections], keeping every state change.
  Future<(RunResult, List<(String, NodeRunState)>, List<Duration>)> run(
    GraphEditor e,
    List<Connection> connections, {
    RunLimits limits = const RunLimits(),
    RunApprovals? approvals,
    Approve? approve,
    StopSignal? stop,
    void Function(String, NodeRunState)? also,
  }) async {
    final states = <(String, NodeRunState)>[];
    final waits = <Duration>[];
    final result = await runGraph(
      graph: e.graph,
      types: e.types,
      connectionById: (id) {
        for (final c in connections) {
          if (c.id == id) return c;
        }
        return null;
      },
      approvals: approvals ?? RunApprovals(),
      approve: approve ?? (_) async => fail_('nothing should ask'),
      limits: limits,
      readEnvironment: (_) => null,
      stop: stop,
      wait: (d) async => waits.add(d),
      onNode: (id, s) {
        states.add((id, s));
        also?.call(id, s);
      },
    );
    return (result, states, waits);
  }

  test('Prompt, Connection, Agent and Output run one chat, the reply '
      'streaming into the Output node', () async {
    server = await Server.start((r, _) => reply(r, ['Hel', 'lo', '!']));
    final (result, states, _) = await run(
      agentGraph(instructions: 'Be brief.'),
      [local(server.url())],
      limits: const RunLimits(maxOutputTokens: 77),
    );
    expect(result.outcome, RunOutcome.done, reason: result.message);
    expect(result.outputTokens, 3);

    final body = server.bodies.single;
    expect(body['model'], 'm1');
    expect(body['max_tokens'], 77);
    expect(body['messages'], [
      {'role': 'system', 'content': 'Be brief.'},
      {'role': 'user', 'content': 'Hi'},
    ]);

    final output = [
      for (final (id, s) in states)
        if (id == 'n4') '${s.status.name}:${s.text}',
    ];
    expect(output, [
      'waiting:',
      'running:',
      'running:Hel',
      'running:Hello',
      'running:Hello!',
      'done:Hello!',
    ]);
    // Nodes run in the order their inputs need.
    final order = [
      for (final (id, s) in states)
        if (s.status == NodeRunStatus.done) id,
    ];
    expect(order, ['n2', 'n1', 'n3', 'n4']);
  });

  test('without instructions only the prompt is sent', () async {
    server = await Server.start((r, _) => reply(r, ['ok']));
    await run(agentGraph(), [local(server.url())]);
    expect(server.bodies.single['messages'], [
      {'role': 'user', 'content': 'Hi'},
    ]);
  });

  test('every problem is listed before anything is sent', () async {
    server = await Server.start((r, _) => reply(r, ['x']));
    final e = agentGraph(prompt: '  ', connection: 'gone')
      ..apply([
        const AddNode(agentNodeTypeId, CanvasPoint(300, 300)), // n5
        const AddNode(outputNodeTypeId, CanvasPoint(600, 300)), // n6
        const AddLink(SocketRef('n5', 'reply'), SocketRef('n6', 'text')),
        const AddNode('demo.show', CanvasPoint(900, 0)), // n7
        const AddNode(outputNodeTypeId, CanvasPoint(600, 600)), // n8
      ]);
    final (result, states, _) = await run(e, [local(server.url())]);
    expect(result.outcome, RunOutcome.cantRun);
    expect(
      [for (final p in result.problems) p.code],
      [
        'missing_input', // n5 connection
        'missing_input', // n5 prompt
        'missing_input', // n8 text
        'missing_connection', // n2
        'empty_prompt', // n1
      ],
    );
    expect(
      result.problems[0].message,
      'Agent n5 needs a link into "connection".',
    );
    expect(server.bodies, isEmpty);
    expect(states, isEmpty);
  });

  test('a connection with no model, an Output with nothing linked, and no '
      'Output node are each said plainly', () async {
    server = await Server.start((r, _) => reply(r, ['x']));
    var (result, _, _) = await run(agentGraph(), [
      local(server.url(), model: ''),
    ]);
    expect(result.problems.single.code, 'no_model');
    expect(result.problems.single.message, contains('Connections page'));

    final lonely = GraphEditor(Graph(), registry())
      ..apply([const AddNode(outputNodeTypeId, CanvasPoint(0, 0))]);
    (result, _, _) = await run(lonely, []);
    expect(result.problems.single.code, 'missing_input');

    (result, _, _) = await run(GraphEditor(Graph(), registry()), []);
    expect(result.problems.single.code, 'no_output');
    expect(server.bodies, isEmpty);
  });

  test(
    'a node type that can\'t run yet stops the run before it starts',
    () async {
      server = await Server.start((r, _) => reply(r, ['x']));
      final types = registry()
        ..register(
          NodeType(
            typeId: 'demo.text',
            title: 'Text',
            outputs: const [SocketSpec('text', 'text')],
          ),
        );
      final e = GraphEditor(Graph(), types)
        ..apply([
          const AddNode('demo.text', CanvasPoint(0, 0)),
          const AddNode(outputNodeTypeId, CanvasPoint(300, 0)),
          const AddLink(SocketRef('n1', 'text'), SocketRef('n2', 'text')),
        ]);
      final (result, _, _) = await run(e, []);
      expect(result.problems.single.code, 'cant_run_node');
      expect(result.problems.single.message, contains('Text'));
    },
  );

  group('retries', () {
    test('a busy server is tried again after a wait, and the run '
        'finishes', () async {
      server = await Server.start(
        (r, n) => n == 1 ? fail(r, 503) : reply(r, ['ok']),
      );
      final (result, states, waits) = await run(agentGraph(), [
        local(server.url()),
      ]);
      expect(result.outcome, RunOutcome.done);
      expect(server.bodies, hasLength(2));
      expect(waits, [const Duration(seconds: 1)]);
      expect(
        [
          for (final (id, s) in states)
            if (id == 'n3') s.message,
        ],
        contains(allOf(contains('busy now'), contains('Trying again in 1 s'))),
      );
    });

    test('tries are capped by runs.retries, then the run fails and '
        'later nodes say why', () async {
      server = await Server.start((r, _) => fail(r, 503));
      var (result, states, waits) = await run(agentGraph(), [
        local(server.url()),
      ]);
      expect(result.outcome, RunOutcome.failed);
      expect(server.bodies, hasLength(3), reason: 'one try and 2 retries');
      expect(waits, [const Duration(seconds: 1), const Duration(seconds: 2)]);
      final last = {for (final (id, s) in states) id: s};
      expect(last['n3']!.status, NodeRunStatus.failed);
      expect(last['n3']!.message, contains('busy now'));
      expect(last['n4']!.status, NodeRunStatus.failed);

      await server.stop();
      server = await Server.start((r, _) => fail(r, 503));
      (result, states, waits) = await run(agentGraph(), [
        local(server.url()),
      ], limits: const RunLimits(retries: 0));
      expect(server.bodies, hasLength(1));
      expect(waits, isEmpty);
    });

    test('a refused key is not tried again', () async {
      server = await Server.start((r, _) => fail(r, 401));
      final (result, _, waits) = await run(agentGraph(), [local(server.url())]);
      expect(result.outcome, RunOutcome.failed);
      expect(server.bodies, hasLength(1));
      expect(waits, isEmpty);
    });
  });

  test('the call time limit comes from runs.call_seconds', () async {
    server = await Server.start(
      (r, _) => reply(r, ['a', 'b', 'c'], gap: const Duration(seconds: 4)),
    );
    final watch = Stopwatch()..start();
    // 10 s is the setting's least; a 12 s reply is stopped at 10 s.
    final (result, states, _) = await run(agentGraph(), [
      local(server.url()),
    ], limits: const RunLimits(callSeconds: 10));
    expect(watch.elapsed, lessThan(const Duration(seconds: 12)));
    expect(result.outcome, RunOutcome.failed);
    final n3 = [
      for (final (id, s) in states)
        if (id == 'n3') s,
    ].last;
    expect(n3.message, contains('10 seconds'));
    expect(n3.text, startsWith('a'), reason: 'the text so far is kept');
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('Stop ends the run while the reply streams', () async {
    final stop = StopSignal();
    server = await Server.start(
      (r, _) => reply(r, ['one', 'two'], gap: const Duration(seconds: 5)),
    );
    final watch = Stopwatch()..start();
    final (result, states, _) = await run(
      agentGraph(),
      [local(server.url())],
      stop: stop,
      also: (id, s) {
        if (s.text == 'one') stop.stop();
      },
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    expect(result.outcome, RunOutcome.stopped);
    final last = {for (final (id, s) in states) id: s};
    expect(last['n3']!.status, NodeRunStatus.stopped);
    expect(last['n3']!.text, 'one');
    expect(last['n4']!.status, NodeRunStatus.stopped);
  });

  test('Stop during the wait before a retry ends the run at once', () async {
    final stop = StopSignal();
    server = await Server.start((r, _) => fail(r, 503));
    final result = await runGraph(
      graph: agentGraph().graph,
      types: registry(),
      connectionById: (_) => local(server.url()),
      approvals: RunApprovals(),
      approve: (_) async => true,
      readEnvironment: (_) => null,
      stop: stop,
      wait: (d) => Completer<void>().future, // never ends by itself
      onNode: (id, s) {
        if (s.message.contains('Trying again in')) stop.stop();
      },
    );
    expect(result.outcome, RunOutcome.stopped);
    expect(server.bodies, hasLength(1));
  });

  group('asking first', () {
    test('a local engine on this machine never asks', () {
      final a = RunApprovals();
      expect(
        a.needed([local('http://127.0.0.1:1')], const RunLimits()),
        isEmpty,
      );
      expect(
        a.needed([local('http://localhost:1')], const RunLimits()),
        isEmpty,
      );
    });

    test('a hosted service asks about cost every run, and about data the '
        'first time', () {
      final a = RunApprovals();
      const limits = RunLimits();
      var asks = a.needed([hostedConn()], limits);
      expect(asks.single.reasons, {AskReason.costsMoney, AskReason.leavesPc});
      a.grant(asks);
      asks = a.needed([hostedConn()], limits);
      expect(asks.single.reasons, {AskReason.costsMoney});
      a.grant(asks);
      expect(a.needed([hostedConn()], limits).single.reasons, {
        AskReason.costsMoney,
      });
    });

    test('the looser choices ask once; the stricter one asks every run', () {
      final a = RunApprovals();
      const loose = RunLimits(costAsk: 'once_per_session');
      a.grant(a.needed([hostedConn()], loose));
      expect(a.needed([hostedConn()], loose), isEmpty);
      const strict = RunLimits(
        dataAsk: 'every_run',
        costAsk: 'once_per_session',
      );
      expect(a.needed([hostedConn()], strict).single.reasons, {
        AskReason.leavesPc,
      });
      // A new address asks again, and clear forgets every yes.
      expect(
        a.needed([hostedConn(url: 'https://other.example.com')], loose),
        hasLength(1),
      );
      a.clear();
      expect(a.needed([hostedConn()], loose), hasLength(1));
    });

    test('a no means nothing is sent', () async {
      server = await Server.start((r, _) => reply(r, ['x']));
      List<ApprovalAsk>? asked;
      final (result, states, _) = await run(
        agentGraph(connection: 'cloud'),
        [hostedConn()],
        approve: (asks) async {
          asked = asks;
          return false;
        },
      );
      expect(result.outcome, RunOutcome.refused);
      expect(result.message, contains('nothing was sent'));
      expect(asked!.single.connection!.id, 'cloud');
      expect(states, isEmpty);
      expect(server.bodies, isEmpty);
    });

    test('an engine on another computer asks before the text leaves, then '
        'runs; the next run doesn\'t ask again', () async {
      final address = await _nonLoopback();
      if (address == null) {
        markTestSkipped('this machine has no non-loopback address');
        return;
      }
      server = await Server.start((r, _) => reply(r, ['hi']), address: address);
      final approvals = RunApprovals();
      var asks = 0;
      Future<RunResult> once() async => (await run(
        agentGraph(),
        [local(server.url(address.address))],
        limits: const RunLimits(localAnyHost: true),
        approvals: approvals,
        approve: (a) async {
          asks++;
          expect(a.single.reasons, {AskReason.leavesPc});
          return true;
        },
      )).$1;
      expect((await once()).outcome, RunOutcome.done);
      expect((await once()).outcome, RunOutcome.done);
      expect(asks, 1);
      expect(server.bodies, hasLength(2));
    });

    test('without the safety setting, another computer can\'t be used at '
        'all', () async {
      server = await Server.start((r, _) => reply(r, ['x']));
      final (result, _, _) = await run(agentGraph(), [
        local('http://192.0.2.7:11434'),
      ]);
      expect(result.outcome, RunOutcome.cantRun);
      expect(result.problems.single.code, 'not_local');
    });
  });

  group('settings', () {
    test('defaults and limits match docs/settings.md', () {
      final s = SettingsStore(coreSettings);
      final l = RunLimits.of(s);
      expect(
        (l.callSeconds, l.retries, l.maxOutputTokens, l.costAsk, l.dataAsk),
        (300, 2, 4096, 'every_run', 'first_time'),
      );
      SettingDef def(String k) => coreSettings.firstWhere((d) => d.key == k);
      expect(
        (def('runs.call_seconds').min, def('runs.call_seconds').max),
        (10, 3600),
      );
      expect((def('runs.retries').min, def('runs.retries').max), (0, 10));
      expect(def('runs.call_seconds').group, SettingGroup.ordinary);
      expect(def('runs.retries').group, SettingGroup.ordinary);
      for (final k in [
        'runs.max_output_tokens',
        'runs.cost_ask',
        'runs.data_ask',
      ]) {
        expect(def(k).group, SettingGroup.safety, reason: k);
      }
    });

    test('an agent may make the run safety settings stricter but only '
        'propose looser ones', () {
      final s = SettingsStore(coreSettings);
      const agent = Author.mcp('helper');
      expect(
        s.change('runs.max_output_tokens', 1024, author: agent).done,
        isTrue,
      );
      expect(
        s.change('runs.max_output_tokens', 8192, author: agent).done,
        isFalse,
      );
      expect(
        s.change('runs.data_ask', 'every_run', author: agent).done,
        isTrue,
      );
      expect(
        s.change('runs.data_ask', 'first_time', author: agent).done,
        isFalse,
      );
      expect(
        s.change('runs.cost_ask', 'once_per_session', author: agent).done,
        isFalse,
      );
      expect(
        s
            .change('runs.cost_ask', 'once_per_session', author: Author.owner)
            .done,
        isTrue,
      );
      expect(s.change('runs.retries', 5, author: agent).done, isTrue);
    });
  });

  test('a host can put in its own chat call', () async {
    final seen = <ChatRequest>[];
    final states = <String, NodeRunState>{};
    final r = await runGraph(
      graph: agentGraph(prompt: 'Ping').graph,
      types: registry(),
      connectionById: (id) => local('http://127.0.0.1:1'),
      approvals: RunApprovals(),
      approve: (_) async => fail_('a local run does not ask'),
      onNode: (id, s) => states[id] = s,
      chat:
          (
            c,
            request, {
            limits = const ChatLimits(),
            readEnvironment,
            onPiece,
            stop,
          }) async {
            seen.add(request);
            onPiece?.call(const ChatPiece(content: 'Po', thinking: 't'));
            onPiece?.call(const ChatPiece(content: 'ng'));
            return const ChatResult.ok(content: 'Pong', thinking: 't');
          },
    );
    expect(r.outcome, RunOutcome.done);
    expect(seen.single.messages.last.content, 'Ping');
    expect(states['n4']!.text, 'Pong');
    expect(states['n4']!.thinking, 't');
  });
}

Never fail_(String why) => throw StateError(why);

Future<InternetAddress?> _nonLoopback() async {
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      if (!a.isLoopback) return a;
    }
  }
  return null;
}
