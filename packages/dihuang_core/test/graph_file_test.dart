import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'support.dart';

Map<String, Object?> fileWith({
  List<Object?> nodes = const [],
  List<Object?> links = const [],
}) => {
  'format': graphFormatName,
  'version': graphFormatVersion,
  'id': 'gtest000001',
  'next': {'node': 10, 'link': 10},
  'view': {
    'pan': [0, 0],
    'zoom': 1.0,
  },
  'nodes': nodes,
  'links': links,
};

Map<String, Object?> nodeJson(String id, String type) => {
  'id': id,
  'type': type,
  'typeVersion': 1,
  'pos': [0, 0],
};

void main() {
  test('save and load give back the same graph, text for text', () {
    final e = newEditor();
    e.apply([
      AddNode(
        'test.number',
        const CanvasPoint(10.5, -20),
        settings: const {'n': 3, 'mode': 'b'},
      ),
      AddNode('test.log', const CanvasPoint(300, 40), title: 'Watch'),
      AddLink(out('n1'), inp('n2')),
      SetCollapsed('n2', true),
    ]);
    e.graph.view = const GraphView(pan: CanvasPoint(-100, 50), zoom: 1.5);
    final text = graphToText(e.graph);
    final loaded = graphFromText(text, testTypes());
    expect(loaded.problems, isEmpty);
    expect(graphToText(loaded.graph), text);
    final json = jsonDecode(text) as Map<String, Object?>;
    expect(json.keys, [
      'format',
      'version',
      'id',
      'next',
      'view',
      'nodes',
      'links',
    ]);
    expect(json['format'], 'yueming_dihuang.graph');
    expect(json['version'], 1);
  });

  test('the reserved sub-graph field is saved and read back unchanged', () {
    final node = {
      ...nodeJson('n1', 'test.text'),
      'subgraph': {'format': graphFormatName, 'version': 1, 'nodes': []},
    };
    final loaded = graphFromJson(fileWith(nodes: [node]), testTypes());
    expect(loaded.graph.nodes['n1']!.subgraph, isNotNull);
    expect(graphToJson(loaded.graph)['nodes'], [node]);
  });

  test(
    'a node of an unknown type is kept, reported and saved back unchanged',
    () {
      final node = {
        ...nodeJson('n1', 'someone.else'),
        'settings': {'x': 1},
      };
      final loaded = graphFromJson(fileWith(nodes: [node]), testTypes());
      expect(loaded.problems.single.code, 'missing_type');
      expect(loaded.graph.nodes['n1']!.typeId, 'someone.else');
      expect(graphToJson(loaded.graph)['nodes'], [node]);
    },
  );

  test('a link that breaks a type rule is kept and reported', () {
    final loaded = graphFromJson(
      fileWith(
        nodes: [nodeJson('n1', 'test.number'), nodeJson('n2', 'test.show')],
        links: [
          {
            'id': 'l1',
            'from': ['n1', 'out'],
            'to': ['n2', 'in'],
          },
        ],
      ),
      testTypes(),
    );
    expect(loaded.graph.links.keys, ['l1']);
    expect(loaded.problems.single.code, 'broken_link');
  });

  test('a link to a missing node or a second link into one input is dropped and reported', () {
    final loaded = graphFromJson(
      fileWith(
        nodes: [
          nodeJson('n1', 'test.text'),
          nodeJson('n2', 'test.text'),
          nodeJson('n3', 'test.show'),
        ],
        links: [
          {
            'id': 'l1',
            'from': ['n1', 'out'],
            'to': ['n3', 'in'],
          },
          {
            'id': 'l2',
            'from': ['n2', 'out'],
            'to': ['n3', 'in'],
          },
          {
            'id': 'l3',
            'from': ['n9', 'out'],
            'to': ['n3', 'in'],
          },
        ],
      ),
      testTypes(),
    );
    expect(loaded.graph.links.keys, ['l1']);
    expect(loaded.problems.map((p) => p.code), [
      'input_taken',
      'dangling_link',
    ]);
  });

  test('links to a node of a missing type are kept without a rule check', () {
    final loaded = graphFromJson(
      fileWith(
        nodes: [nodeJson('n1', 'someone.else'), nodeJson('n2', 'test.show')],
        links: [
          {
            'id': 'l1',
            'from': ['n1', 'out'],
            'to': ['n2', 'in'],
          },
        ],
      ),
      testTypes(),
    );
    expect(loaded.graph.links.keys, ['l1']);
    expect(loaded.problems.map((p) => p.code), ['missing_type']);
  });

  test('removing a missing-type node can be undone with its links', () {
    final loaded = graphFromJson(
      fileWith(
        nodes: [nodeJson('n1', 'someone.else'), nodeJson('n2', 'test.show')],
        links: [
          {
            'id': 'l1',
            'from': ['n1', 'out'],
            'to': ['n2', 'in'],
          },
        ],
      ),
      testTypes(),
    );
    final e = GraphEditor(loaded.graph, testTypes());
    e.applyOne(RemoveItems(nodes: ['n1']));
    expect(e.graph.links, isEmpty);
    e.undo();
    expect(e.graph.links.keys, ['l1']);
  });

  test('bad settings in a file are reported, not thrown', () {
    final node = {
      ...nodeJson('n1', 'test.number'),
      'settings': {'n': 99, 'ghost': true},
    };
    final codes = graphFromJson(
      fileWith(nodes: [node]),
      testTypes(),
    ).problems.map((p) => p.code);
    expect(codes, containsAll(['bad_setting', 'no_setting']));
  });

  test('a newer version is refused with a message that says to update', () {
    final file = fileWith()..['version'] = graphFormatVersion + 1;
    expect(
      () => graphFromJson(file, testTypes()),
      throwsA(
        isA<GraphFormatException>().having(
          (e) => e.message,
          'message',
          allOf(contains('newer version'), contains('Update the app')),
        ),
      ),
    );
  });

  test(
    'wrong format, no version, not JSON and a damaged shape are refused',
    () {
      expect(
        () => graphFromJson(fileWith()..['format'] = 'comfy', testTypes()),
        throwsA(isA<GraphFormatException>()),
      );
      expect(
        () => graphFromJson(fileWith()..remove('version'), testTypes()),
        throwsA(isA<GraphFormatException>()),
      );
      expect(
        () => graphFromText('{not json', testTypes()),
        throwsA(isA<GraphFormatException>()),
      );
      expect(
        () => graphFromText('[]', testTypes()),
        throwsA(isA<GraphFormatException>()),
      );
      expect(
        () => graphFromJson(fileWith(nodes: ['oops']), testTypes()),
        throwsA(isA<GraphFormatException>()),
      );
    },
  );

  test('the id counters in a file are honoured, so old ids stay unused', () {
    final loaded = graphFromJson(
      fileWith(nodes: [nodeJson('n1', 'test.text')]),
      testTypes(),
    );
    expect(loaded.graph.takeNodeId(), 'n10');
  });
}
