import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final types = testTypes();

  Node node(
    String type, {
    double x = 0,
    double y = 0,
    bool collapsed = false,
  }) => Node(
    id: 'n1',
    typeId: type,
    position: CanvasPoint(x, y),
    collapsed: collapsed,
  );

  group('layout', () {
    test('sizes come from the fixed metrics', () {
      final l = NodeLayout.of(
        node('test.number', x: 100, y: 50),
        types['test.number'],
      );
      // Title 28, padding 6, one socket row 22, three setting rows of 26
      // with 2 between, padding 6.
      expect(
        l.bounds,
        const CanvasRect(100, 50, 320, 50 + 28 + 6 + 22 + 3 * 28 + 6),
      );
      expect(l.inputs['in'], const CanvasPoint(100, 50 + 28 + 6 + 11));
      expect(l.outputs['out'], const CanvasPoint(320, 50 + 28 + 6 + 11));
      expect([for (final r in l.settings) r.key], ['n', 'mode', 'on']);
    });

    test('a multiline setting gets a taller row', () {
      final l = NodeLayout.of(node('test.text'), types['test.text']);
      expect(l.settings.single.rect.height, NodeMetrics.multilineRow);
    });

    test('inputs on the left edge, outputs on the right, one row each', () {
      final t = NodeType(
        typeId: 'x',
        title: 'X',
        inputs: const [SocketSpec('a', 'text'), SocketSpec('b', 'text')],
        outputs: const [SocketSpec('c', 'text')],
      );
      final l = NodeLayout.of(node('x'), t);
      expect(l.inputs['a']!.x, 0);
      expect(l.inputs['b']!.y - l.inputs['a']!.y, NodeMetrics.socketRow);
      expect(l.outputs['c']!.x, NodeMetrics.width);
      expect(l.height, 28 + 6 + 2 * 22 + 6);
    });

    test('collapsed: only the title bar, sockets on its edges', () {
      final l = NodeLayout.of(
        node('test.number', collapsed: true),
        types['test.number'],
      );
      expect(l.bounds, const CanvasRect(0, 0, 160, 28));
      expect(l.inputs['in'], const CanvasPoint(0, 14));
      expect(l.outputs['out'], const CanvasPoint(160, 14));
      expect(l.settings, isEmpty);
    });

    test('a result node gets a text area under its rows', () {
      final out = agentNodeTypes().firstWhere(
        (t) => t.typeId == outputNodeTypeId,
      );
      final l = NodeLayout.of(node(outputNodeTypeId), out);
      // Title 28, padding 6, one socket row 22, result 160 + 2, padding 6.
      expect(l.result, const CanvasRect(6, 28 + 6 + 22, 214, 56 + 160));
      expect(l.height, 28 + 6 + 22 + 162 + 6);
      expect(l.partAt(l.result!.center), NodePart.result);
      final shut = NodeLayout.of(node(outputNodeTypeId, collapsed: true), out);
      expect(shut.result, isNull);
      final plain = NodeLayout.of(node('test.number'), types['test.number']);
      expect(plain.result, isNull);
    });

    test('a node with a missing type still has a size', () {
      final l = NodeLayout.of(node('gone.type'), null);
      expect(l.height, 28 + 6 + 22 + 6);
    });
  });

  group('hit tests', () {
    final l = NodeLayout.of(node('test.number'), types['test.number']);

    test('parts of a node', () {
      expect(l.partAt(const CanvasPoint(5, 5)), NodePart.arrow);
      expect(l.partAt(const CanvasPoint(100, 10)), NodePart.title);
      expect(l.partAt(const CanvasPoint(100, 40)), NodePart.body);
      expect(l.partAt(l.settings.first.rect.center), NodePart.setting);
      expect(l.partAt(const CanvasPoint(-1, 10)), isNull);
      expect(l.partAt(CanvasPoint(10, l.bounds.bottom + 1)), isNull);
    });

    test('topmost node wins by drawing order', () {
      final g = Graph();
      g.nodes['a'] = const Node(
        id: 'a',
        typeId: 'test.show',
        position: CanvasPoint(0, 0),
      );
      g.nodes['b'] = const Node(
        id: 'b',
        typeId: 'test.show',
        position: CanvasPoint(50, 10),
      );
      final layouts = layoutGraph(g, types);
      const p = CanvasPoint(60, 20);
      expect(nodeAt(p, layouts, ['a', 'b']), 'b');
      expect(nodeAt(p, layouts, ['b', 'a']), 'a');
      expect(nodeAt(const CanvasPoint(5, 5), layouts, ['a', 'b']), 'a');
      expect(nodeAt(const CanvasPoint(-50, 5), layouts, ['a', 'b']), isNull);
    });

    test('a box picks nodes it touches, even a corner', () {
      final g = Graph();
      g.nodes['a'] = const Node(
        id: 'a',
        typeId: 'test.show',
        position: CanvasPoint(0, 0),
      );
      g.nodes['b'] = const Node(
        id: 'b',
        typeId: 'test.show',
        position: CanvasPoint(500, 0),
      );
      final layouts = layoutGraph(g, types);
      final box = CanvasRect.corners(
        const CanvasPoint(400, 300),
        const CanvasPoint(219, 55),
      );
      expect(nodesTouching(box, layouts), {'a'});
      expect(nodesTouching(const CanvasRect(-10, -10, 1000, 10), layouts), {
        'a',
        'b',
      });
      expect(
        nodesTouching(const CanvasRect(230, 0, 490, 50), layouts),
        isEmpty,
      );
    });

    test('box around the whole graph', () {
      final g = Graph();
      expect(graphBounds(layoutGraph(g, types).values), isNull);
      g.nodes['a'] = const Node(
        id: 'a',
        typeId: 'test.show',
        position: CanvasPoint(-100, 0),
      );
      g.nodes['b'] = const Node(
        id: 'b',
        typeId: 'test.show',
        position: CanvasPoint(300, 200),
      );
      final box = graphBounds(layoutGraph(g, types).values)!;
      expect(box.left, -100);
      expect(box.top, 0);
      expect(box.right, 300 + NodeMetrics.width);
    });
  });

  test('snap to the grid', () {
    expect(
      snapToGrid(const CanvasPoint(29, -31), 20),
      const CanvasPoint(20, -40),
    );
    expect(
      snapToGrid(const CanvasPoint(30, 10), 20),
      const CanvasPoint(40, 20),
    );
  });

  test('new canvas settings: snap, node warning, detail zoom', () {
    final s = SettingsStore(coreSettings);
    expect(CanvasPrefs.fromStore(s).snapAlways, false);
    expect(CanvasPrefs.fromStore(s).nodesWarning, 500);
    expect(CanvasPrefs.fromStore(s).detailZoom, .5);
    s.change('canvas.snap_always', true, author: Author.owner);
    s.change('canvas.nodes_warning', 50, author: Author.owner);
    s.change('canvas.detail_zoom', 0, author: Author.owner);
    expect(CanvasPrefs.fromStore(s).snapAlways, true);
    expect(CanvasPrefs.fromStore(s).nodesWarning, 50);
    expect(CanvasPrefs.fromStore(s).detailZoom, 0);
  });
}
