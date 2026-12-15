import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('every command has a JSON form that reads back to the same command', () {
    final node = Node(
      id: 'n5',
      typeId: 'test.text',
      typeVersion: 1,
      position: const CanvasPoint(1, 2),
    );
    final link = Link(id: 'l3', from: out('n5'), to: inp('n6'));
    final commands = <GraphCommand>[
      AddNode(
        'test.number',
        const CanvasPoint(10, 20),
        settings: const {'n': 3},
        title: 'Count',
      ),
      MoveNodes({'n1': const CanvasPoint(5, 6)}),
      RemoveItems(nodes: const ['n1'], links: const ['l1']),
      RestoreItems(nodes: [node], links: [link]),
      AddLink(out('n1'), inp('n2')),
      SetSetting('n1', 'n', 4),
      SetTitle('n1', 'Hello'),
      SetCollapsed('n1', true),
    ];
    final ops = <String>{};
    for (final c in commands) {
      final json = jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>;
      ops.add(json['op'] as String);
      expect(GraphCommand.fromJson(json).toJson(), c.toJson(), reason: c.op);
    }
    expect(
      ops,
      hasLength(commands.length),
      reason: 'each command has its own name',
    );
    expect(
      () => GraphCommand.fromJson({'op': 'explode'}),
      throwsFormatException,
    );
  });

  test('a command read from JSON changes the graph like the original', () {
    final e = newEditor();
    final json = jsonDecode(
      '{"op":"add_node","type":"test.number","pos":[3,4],"settings":{"n":7}}',
    );
    final r = e.applyOne(GraphCommand.fromJson(json));
    final n = e.graph.nodes[r.created.single]!;
    expect(n.settings['n'], 7);
    expect(n.position, const CanvasPoint(3, 4));
  });

  test('add_node refuses an unknown type and bad settings', () {
    final e = newEditor();
    expect(
      e.applyOne(AddNode('nope', const CanvasPoint(0, 0))).problems.single.code,
      'unknown_type',
    );
    expect(
      e
          .applyOne(
            AddNode(
              'test.number',
              const CanvasPoint(0, 0),
              settings: const {'n': 50},
            ),
          )
          .problems
          .single
          .code,
      'bad_setting',
    );
    expect(
      e
          .applyOne(
            AddNode(
              'test.number',
              const CanvasPoint(0, 0),
              settings: const {'zz': 1},
            ),
          )
          .problems
          .single
          .code,
      'no_setting',
    );
    expect(e.graph.nodes, isEmpty);
    expect(e.graph.takeNodeId(), 'n1', reason: 'a refused add uses up no id');
  });

  test('set_setting checks limits, and null goes back to the default', () {
    final e = newEditor();
    final n = add(e, 'test.number');
    expect(
      e.applyOne(SetSetting(n, 'n', 11)).problems.single.code,
      'bad_setting',
    );
    expect(
      e.applyOne(SetSetting(n, 'nope', 1)).problems.single.code,
      'no_setting',
    );
    expect(e.applyOne(SetSetting(n, 'n', 9)).applied, isTrue);
    expect(e.graph.nodes[n]!.settings['n'], 9);
    e.applyOne(SetSetting(n, 'n', null));
    expect(e.graph.nodes[n]!.settings.containsKey('n'), isFalse);
    e.undo();
    expect(e.graph.nodes[n]!.settings['n'], 9);
  });

  test('title, collapse and move undo exactly', () {
    final e = newEditor();
    final n = add(e, 'test.text', 1, 1);
    e.applyOne(SetTitle(n, 'Prompt'));
    e.applyOne(SetCollapsed(n, true));
    e.applyOne(MoveNodes({n: const CanvasPoint(50, 60)}));
    expect(e.graph.nodes[n]!.title, 'Prompt');
    expect(e.graph.nodes[n]!.collapsed, isTrue);
    e.undo();
    e.undo();
    e.undo();
    expect(e.graph.nodes[n]!.title, isNull);
    expect(e.graph.nodes[n]!.collapsed, isFalse);
    expect(e.graph.nodes[n]!.position, const CanvasPoint(1, 1));
  });

  // Audit PERF-2: restore now reads the taken inputs once; it must refuse
  // the same links as before.
  test('restore refuses a link into an input that is taken', () {
    final e = newEditor();
    final a = add(e, 'test.text'), b = add(e, 'test.text');
    final s = add(e, 'test.show');
    e.applyOne(AddLink(out(a), inp(s)));
    final clash = Link(id: 'l90', from: out(b), to: inp(s));
    final r = e.applyOne(RestoreItems(links: [clash]));
    expect(r.applied, isFalse);
    expect(r.problems.single.code, 'input_taken');
    expect(e.graph.links.containsKey('l90'), isFalse);
  });

  test('restore refuses two restored links into one input', () {
    final e = newEditor();
    final a = add(e, 'test.text'), b = add(e, 'test.text');
    final s = add(e, 'test.show');
    final r = e.applyOne(
      RestoreItems(
        links: [
          Link(id: 'l90', from: out(a), to: inp(s)),
          Link(id: 'l91', from: out(b), to: inp(s)),
        ],
      ),
    );
    expect(r.applied, isFalse);
    expect(r.problems.map((p) => p.code), ['input_taken']);
    expect(e.graph.links, isEmpty);
  });

  test('restore puts back links into free inputs', () {
    final e = newEditor();
    final a = add(e, 'test.text'), s = add(e, 'test.show');
    final r = e.applyOne(
      RestoreItems(
        links: [Link(id: 'l90', from: out(a), to: inp(s))],
      ),
    );
    expect(r.applied, isTrue);
    expect(e.graph.linkInto(inp(s))?.id, 'l90');
  });
}
