import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'subgraph_test.dart' show agentGraph, local, registry;

NodeTypeRegistry types() => registry()..register(builderNodeType());

/// Agent graph n1..n4 with Builder n5 at the top, then Agent n3 put into
/// Subgraph n6, then a second Agent (n7 inside n6) put into Subgraph n8
/// inside n6. Agents: n6/n3 (level 1) and n6/n8/n7 (level 2); Builder n5
/// (level 0).
GraphEditor nested() {
  final e = GraphEditor(agentGraph().graph, types());
  expect(
    e.apply([const AddNode(builderNodeTypeId, CanvasPoint(0, 400))]).problems,
    isEmpty,
  );
  expect(
    e.apply(collapseToSubgraph(e.graph, e.types, ['n3'])!).problems,
    isEmpty,
  );
  final inside = SubgraphEditor(e, ['n6']);
  expect(
    inside.apply([
      const AddNode(agentNodeTypeId, CanvasPoint(0, 300)),
    ]).problems,
    isEmpty,
  );
  final added = inside.graph.nodesInOrder.last.id;
  expect(
    inside.apply(collapseToSubgraph(inside.graph, e.types, [added])!).problems,
    isEmpty,
  );
  inside.close();
  return e;
}

void main() {
  group('edit events say where a change was made', () {
    test('a change at the top has no path', () {
      final e = GraphEditor(Graph(), types());
      final r = e.apply([const AddNode(agentNodeTypeId, CanvasPoint(0, 0))]);
      expect(r.event!.path, isEmpty);
      expect(r.event!.inside, isEmpty);
      expect(r.event!.toJson().containsKey('path'), isFalse);
    });

    test('a change inside a subgraph carries its path and inner ids, also '
        'on undo and redo', () {
      final e = nested();
      final events = <GraphEvent>[];
      e.events.listen(events.add);
      final deep = SubgraphEditor(e, ['n6', 'n8']);
      final r = deep.apply([
        const AddNode(promptNodeTypeId, CanvasPoint(0, 300)),
      ]);
      expect(r.problems, isEmpty);
      expect(events.last.path, ['n6', 'n8']);
      expect(events.last.inside, [r.created.single]);
      expect(events.last.touched, ['n6']);
      expect(events.last.toJson()['path'], ['n6', 'n8']);
      e.undo();
      expect(events.last.kind, GraphEventKind.undo);
      expect(events.last.path, ['n6', 'n8']);
      e.redo();
      expect(events.last.path, ['n6', 'n8']);
      deep.close();
    });
  });

  group('counts', () {
    test('Agent and Builder nodes in the whole file, by level', () {
      final e = nested();
      final s = DashboardTracker().summary(e.graph, e.types);
      expect(s.agentCount, 2);
      expect(s.builderCount, 1);
      expect([for (final a in s.agents) a.id], ['n5', 'n6/n3', 'n6/n8/n7']);
      expect([for (final a in s.agents) a.level], [0, 1, 2]);
      expect(s.byLevel, {0: 1, 1: 1, 2: 1});
      expect(s.agents.first.kind, AgentNodeKind.builder);
      expect(s.agents[1].path, ['n6']);
      expect(s.agents.every((a) => a.status == null), isTrue);
    });

    test('walks the file again only when its version changes', () {
      final e = nested();
      final t = DashboardTracker();
      DashboardSummary read() =>
          t.summary(e.graph, e.types, version: e.sequence);
      expect(read().builderCount, 1);
      // Changed behind the editor's back, so the version is the same: the
      // last walk is used.
      e.graph.nodes.remove('n5');
      expect(read().builderCount, 1);
      e.apply([const AddNode(agentNodeTypeId, CanvasPoint(0, 900))]);
      expect(read().builderCount, 0);
      expect(read().agentCount, 3);
    });

    test('an empty file counts nothing', () {
      final s = DashboardTracker().summary(Graph(), types());
      expect(s.agents, isEmpty);
      expect(s.byLevel, isEmpty);
      expect(s.runNodes, 0);
      expect(s.working, isFalse);
    });

    test('a node title is shown in place of the type title', () {
      final e = GraphEditor(Graph(), types());
      e.apply([
        const AddNode(agentNodeTypeId, CanvasPoint(0, 0), title: 'Writer'),
        const AddNode(agentNodeTypeId, CanvasPoint(0, 300)),
      ]);
      final s = DashboardTracker().summary(e.graph, e.types);
      expect([for (final a in s.agents) a.title], ['Writer', 'Agent']);
    });
  });

  group('progress', () {
    test('states, tokens and how long each node took, with no polling', () {
      var now = DateTime.utc(2026, 12, 15, 9);
      final t = DashboardTracker(clock: () => now);
      final e = nested();
      t.nodeState('n6/n3', const NodeRunState(NodeRunStatus.waiting));
      t.nodeState('n6/n8/n7', const NodeRunState(NodeRunStatus.waiting));
      var s = t.summary(e.graph, e.types);
      expect(s.count(NodeRunStatus.waiting), 2);
      expect(s.working, isTrue);

      t.nodeState('n6/n3', const NodeRunState(NodeRunStatus.running));
      now = now.add(const Duration(seconds: 2));
      t.nodeState('n6/n3', const NodeRunState(NodeRunStatus.running));
      now = now.add(const Duration(milliseconds: 1500));
      t.nodeState(
        'n6/n3',
        const NodeRunState(NodeRunStatus.done, outputTokens: 120),
      );
      t.nodeState(
        'n6/n8/n7',
        const NodeRunState(NodeRunStatus.skipped, message: 'Didn\'t run.'),
      );
      s = t.summary(e.graph, e.types);
      final a = s.agents.firstWhere((a) => a.id == 'n6/n3');
      expect(a.status, NodeRunStatus.done);
      expect(a.outputTokens, 120);
      expect(a.took, const Duration(milliseconds: 3500));
      final b = s.agents.firstWhere((a) => a.id == 'n6/n8/n7');
      expect(b.took, isNull);
      expect(b.message, 'Didn\'t run.');
      expect(s.count(NodeRunStatus.done), 1);
      expect(s.count(NodeRunStatus.skipped), 1);
      expect(s.outputTokens, 120);
      expect(s.runNodes, 2);
      expect(s.working, isFalse);

      // A new run starts the clock again.
      t.nodeState('n6/n3', const NodeRunState(NodeRunStatus.waiting));
      expect(
        t.summary(e.graph, e.types).agents[1].took,
        isNull,
        reason: 'waiting forgets the last time',
      );
      t.clearRun();
      s = t.summary(e.graph, e.types);
      expect(s.runNodes, 0);
      expect(s.agents.every((a) => a.status == null), isTrue);
    });

    test('a real run inside subgraphs feeds it through onNode', () async {
      final e = nested();
      // Only n6/n3 feeds the Output node, so only it runs.
      final t = DashboardTracker();
      final r = await runGraph(
        graph: e.graph,
        types: e.types,
        connectionById: (id) => id == 'eng' ? local : null,
        approvals: RunApprovals(),
        approve: (_) async => true,
        readEnvironment: (_) => null,
        chat: (
          c,
          request, {
          limits = const ChatLimits(),
          readEnvironment,
          onPiece,
          stop,
        }) async => const ChatResult.ok(content: 'hi', outputTokens: 7),
        onNode: t.nodeState,
      );
      expect(r.outcome, RunOutcome.done);
      final s = t.summary(e.graph, e.types);
      final agent = s.agents.firstWhere((a) => a.id == 'n6/n3');
      expect(agent.status, NodeRunStatus.done);
      expect(agent.outputTokens, 7);
      expect(agent.took, isNotNull);
      expect(s.outputTokens, 7);
      expect(s.count(NodeRunStatus.done), s.runNodes);
    });
  });

  group('who made what', () {
    test('records each change with its author, newest first', () {
      final t = DashboardTracker(clock: () => DateTime.utc(2026));
      final e = nested();
      e.events.listen(t.record);
      e.apply([
        const AddNode(promptNodeTypeId, CanvasPoint(0, 600)),
      ], label: 'Add Prompt');
      final byMcp = e.apply(
        [const AddNode(promptNodeTypeId, CanvasPoint(0, 800))],
        author: const Author.mcp('Claude Code'),
        label: 'Add Prompt',
      );
      final inside = SubgraphEditor(e, ['n6']);
      inside.apply(
        [const AddNode(promptNodeTypeId, CanvasPoint(0, 600))],
        author: const Author.builder('n5'),
        label: 'Build',
      );
      inside.close();
      e.undo();
      final s = t.summary(e.graph, e.types);
      expect(
        [for (final c in s.changes) c.who],
        ['You', 'Builder n5', 'Claude Code', 'You'],
      );
      expect(s.changes.first.what, 'Undo: Build');
      expect(s.changes.first.path, ['n6']);
      expect(s.changes[1].nodes, hasLength(1));
      expect(s.changes[1].nodes.single, startsWith('n6/'));
      expect(s.changes[2].nodes, byMcp.created);
      expect(s.changes[2].path, isEmpty);
      final json = s.changes[1].toJson();
      expect(json['who'], 'Builder n5');
      expect(json['path'], 'n6');
      expect(json['at'], '2026-01-01T00:00:00.000Z');
    });

    test('links are left out of a change\'s nodes', () {
      final t = DashboardTracker();
      final e = agentGraph();
      e.events.listen(t.record);
      e.apply([
        const AddNode(outputNodeTypeId, CanvasPoint(900, 0)),
        const AddLink(SocketRef('n3', 'reply'), SocketRef('n5', 'text')),
      ]);
      expect(t.summary(e.graph, e.types).changes.single.nodes, ['n5']);
    });

    test('keeps only as many changes as the setting says', () {
      final t = DashboardTracker(changesKept: 5);
      final e = GraphEditor(Graph(), types());
      e.events.listen(t.record);
      for (var i = 0; i < 8; i++) {
        e.apply([AddNode(promptNodeTypeId, CanvasPoint(0, i * 300.0))]);
      }
      var changes = t.summary(e.graph, e.types).changes;
      expect(changes, hasLength(5));
      expect(changes.first.sequence, 8);
      expect(changes.last.sequence, 4);
      t.changesKept = 2;
      changes = t.summary(e.graph, e.types).changes;
      expect([for (final c in changes) c.sequence], [8, 7]);
      t.clearChanges();
      expect(t.summary(e.graph, e.types).changes, isEmpty);
    });

    test('authors read plainly', () {
      expect(authorName(Author.owner), 'You');
      expect(authorName(const Author.mcp('')), 'An MCP agent');
      expect(authorName(const Author.builder('n2')), 'Builder n2');
      expect(authorName(Author.system), 'The studio');
    });
  });

  group('setting and JSON', () {
    test('dashboard.changes_kept is an ordinary setting, 50 by default', () {
      final s = SettingsStore(coreSettings);
      expect(s.value('dashboard.changes_kept'), 50);
      final def = coreSettings.firstWhere(
        (d) => d.key == 'dashboard.changes_kept',
      );
      expect(def.group, SettingGroup.ordinary);
      expect(def.min, 5);
      expect(def.max, 1000);
    });

    test('the summary as JSON', () {
      final e = nested();
      final t = DashboardTracker()
        ..nodeState(
          'n6/n3',
          const NodeRunState(NodeRunStatus.done, outputTokens: 3),
        );
      final json = t.summary(e.graph, e.types).toJson();
      expect(json['agents'], 2);
      expect(json['builders'], 1);
      expect(json['by_level'], {'0': 1, '1': 1, '2': 1});
      expect(json['run'], containsPair('done', 1));
      expect(json['run'], containsPair('output_tokens', 3));
      final rows = json['agent_nodes']! as List;
      expect(rows[1], containsPair('status', 'done'));
      expect(rows[0], containsPair('status', 'not_run'));
    });
  });

  group('get_dashboard tool', () {
    late GraphEditor e;
    late DashboardTracker t;
    late CanvasTools tools;
    setUp(() {
      e = nested();
      t = DashboardTracker();
      e.events.listen(t.record);
      tools = CanvasTools(
        editor: () => e,
        connections: () => [local],
        dashboard: () => t.summary(e.graph, e.types),
      );
    });

    test('is listed only when the app gives a dashboard, as read only', () {
      final without = CanvasTools(editor: () => e, connections: () => []);
      expect(
        without.specs().map((s) => s.name),
        isNot(contains('get_dashboard')),
      );
      final readOnly = tools.specs(readOnly: true).map((s) => s.name);
      expect(readOnly, contains('get_dashboard'));
      final spec = tools.specs().firstWhere((s) => s.name == 'get_dashboard');
      expect(
        (spec.inputSchema['properties']! as Map).containsKey('path'),
        isFalse,
      );
    });

    test('an outside agent sees counts, progress and who made what, even '
        'with read-only access', () async {
      const agent = Author.mcp('Claude Code');
      final made = await tools.call('add_node', {
        'type': agentNodeTypeId,
        'path': 'n6/n8',
      }, author: agent);
      expect(made.ok, isTrue, reason: made.message);
      t.nodeState('n6/n3', const NodeRunState(NodeRunStatus.running));
      final r = await tools.call(
        'get_dashboard',
        {},
        author: agent,
        readOnly: true,
      );
      expect(r.ok, isTrue);
      final data = r.data!;
      expect(data['agents'], 3);
      expect(data['by_level'], {'0': 1, '1': 1, '2': 2});
      expect(data['run'], containsPair('running', 1));
      expect(data['run'], containsPair('working', true));
      final change = (data['changes']! as List).first as Map;
      expect(change['who'], 'Claude Code');
      expect(change['path'], 'n6/n8');
      expect(change['nodes'], ['n6/n8/${made.data!['id']}']);
    });

    test('"changes" limits how many changes come back', () async {
      for (var i = 0; i < 25; i++) {
        e.apply([AddNode(promptNodeTypeId, CanvasPoint(900, i * 300.0))]);
      }
      Future<Map<String, Object?>> read(Map<String, Object?> args) async =>
          (await tools.call('get_dashboard', args, author: Author.owner)).data!;
      expect((await read({}))['changes'], hasLength(20));
      expect((await read({}))['changes_kept'], 25);
      expect((await read({'changes': 3}))['changes'], hasLength(3));
      expect((await read({'changes': 0}))['changes'], isEmpty);
      for (final bad in [-1, 'x']) {
        final r = await tools.call('get_dashboard', {
          'changes': bad,
        }, author: Author.owner);
        expect(r.code, 'bad_arguments');
      }
      final r = await tools.call('get_dashboard', {
        'path': 'n6',
      }, author: Author.owner);
      expect(r.code, 'bad_arguments');
    });
  });
}
