import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('curve', () {
    test('a link leaves rightwards and arrives from the left', () {
      final c = LinkCurve.between(
        const CanvasPoint(0, 0),
        const CanvasPoint(200, 100),
      );
      expect(c.at(0), const CanvasPoint(0, 0));
      expect(c.at(1), const CanvasPoint(200, 100));
      expect(c.c1.y, 0);
      expect(c.c1.x, greaterThan(0));
      expect(c.c2.y, 100);
      expect(c.c2.x, lessThan(200));
      // Symmetric, so the middle of the curve is the middle of the ends.
      expect(c.at(.5), const CanvasPoint(100, 50));
    });

    test('a backwards link still loops out of the output', () {
      final c = LinkCurve.between(
        const CanvasPoint(300, 0),
        const CanvasPoint(0, 0),
      );
      expect(c.c1.x, greaterThan(300));
      expect(c.c2.x, lessThan(0));
    });
  });

  group('path', () {
    final path = LinkPath.through(
      const CanvasPoint(0, 0),
      const CanvasPoint(400, 0),
      const [CanvasPoint(200, 100)],
    );

    test('passes through its reroute points, one curve per stretch', () {
      expect(path.curves, hasLength(2));
      expect(path.distanceTo(const CanvasPoint(200, 100)), lessThan(.001));
      expect(path.points.first, const CanvasPoint(0, 0));
      expect(path.points.last, const CanvasPoint(400, 0));
    });

    test('distance, middle, crossing', () {
      final straight = LinkPath.through(
        const CanvasPoint(0, 0),
        const CanvasPoint(200, 0),
      );
      expect(straight.distanceTo(const CanvasPoint(100, 10)), closeTo(10, .01));
      expect(straight.middle.x, closeTo(100, .5));
      expect(straight.middle.y, closeTo(0, .01));
      expect(
        straight.crosses(
          const CanvasPoint(100, -20),
          const CanvasPoint(100, 20),
        ),
        isTrue,
      );
      expect(
        straight.crosses(const CanvasPoint(100, 5), const CanvasPoint(100, 20)),
        isFalse,
      );
      // A stroke whose corner lies on the link still cuts it.
      expect(
        straight.crosses(
          const CanvasPoint(101, -20),
          const CanvasPoint(101, 0),
        ),
        isTrue,
      );
      // A stroke along the link does not.
      expect(
        straight.crosses(const CanvasPoint(10, 0), const CanvasPoint(50, 0)),
        isFalse,
      );
    });

    test('a new reroute point goes in order along the link', () {
      // Near the first stretch: before the existing point.
      expect(path.insertIndexFor(const CanvasPoint(60, 30)), 0);
      // Near the second stretch: after it.
      expect(path.insertIndexFor(const CanvasPoint(340, 30)), 1);
    });
  });

  group('sockets', () {
    late GraphEditor e;
    late String text, show, number, log;
    late Map<String, NodeLayout> layouts;

    setUp(() {
      e = newEditor();
      text = add(e, 'test.text', 0, 0);
      show = add(e, 'test.show', 400, 0);
      number = add(e, 'test.number', 0, 300);
      log = add(e, 'test.log', 400, 300);
      layouts = layoutGraph(e.graph, e.types);
    });

    test('socket hit within the radius, nearest wins', () {
      final dot = layouts[show]!.inputs['in']!;
      final hit = socketAt(CanvasPoint(dot.x + 3, dot.y), layouts, 10);
      expect(hit, SocketHit(inp(show), true, dot));
      expect(socketAt(CanvasPoint(dot.x + 30, dot.y), layouts, 10), isNull);
    });

    test('which sockets a link may join', () {
      final textOut = SocketHit(
        out(text),
        false,
        layouts[text]!.outputs['out']!,
      );
      final showIn = SocketHit(inp(show), true, layouts[show]!.inputs['in']!);
      final numberIn = SocketHit(
        inp(number),
        true,
        layouts[number]!.inputs['in']!,
      );
      final numberOut = SocketHit(
        out(number),
        false,
        layouts[number]!.outputs['out']!,
      );
      final logIn = SocketHit(inp(log), true, layouts[log]!.inputs['in']!);
      expect(canJoin(e.graph, e.types, textOut, showIn), isTrue);
      // Starting from the input works the same way.
      expect(canJoin(e.graph, e.types, showIn, textOut), isTrue);
      expect(linkBetween(showIn, textOut), (from: out(text), to: inp(show)));
      expect(canJoin(e.graph, e.types, textOut, numberIn), isFalse); // type
      expect(canJoin(e.graph, e.types, textOut, logIn), isTrue); // any
      expect(canJoin(e.graph, e.types, numberOut, numberIn), isFalse); // self
      expect(canJoin(e.graph, e.types, showIn, numberIn), isFalse); // sides
    });

    test('socketAt can skip sockets that do not fit', () {
      final textOut = SocketHit(
        out(text),
        false,
        layouts[text]!.outputs['out']!,
      );
      final numberIn = layouts[number]!.inputs['in']!;
      expect(
        socketAt(
          numberIn,
          layouts,
          10,
          where: (s) => canJoin(e.graph, e.types, textOut, s),
        ),
        isNull,
      );
    });

    test('types that fit a dropped link, with the socket to join', () {
      final textOut = SocketHit(
        out(text),
        false,
        layouts[text]!.outputs['out']!,
      );
      final fits = typesThatFit(e.graph, e.types, textOut);
      expect([for (final f in fits) f.type.typeId], ['test.show', 'test.log']);
      expect(fits.first.socket, 'in');
      final showIn = SocketHit(inp(show), true, layouts[show]!.inputs['in']!);
      expect(
        [for (final f in typesThatFit(e.graph, e.types, showIn)) f.type.typeId],
        ['test.text', 'test.log'],
      );
    });

    test('link ends follow the layout; links found and cut', () {
      final id = e.applyOne(AddLink(out(text), inp(show))).created.single;
      layouts = layoutGraph(e.graph, e.types);
      final ends = linkEnds(e.graph.links[id]!, layouts)!;
      expect(ends.start, layouts[text]!.outputs['out']);
      expect(ends.end, layouts[show]!.inputs['in']);
      final mid = linkPath(e.graph.links[id]!, layouts)!.middle;
      expect(linkAt(mid, e.graph, layouts, 6), id);
      expect(
        linkAt(CanvasPoint(mid.x, mid.y + 40), e.graph, layouts, 6),
        isNull,
      );
      expect(
        linksCrossed(
          CanvasPoint(mid.x, mid.y - 30),
          CanvasPoint(mid.x, mid.y + 30),
          e.graph,
          layouts,
        ),
        [id],
      );
    });

    test('a collapsed node keeps its link ends on the title bar', () {
      final id = e.applyOne(AddLink(out(text), inp(show))).created.single;
      e.applyOne(SetCollapsed(show, true));
      layouts = layoutGraph(e.graph, e.types);
      final ends = linkEnds(e.graph.links[id]!, layouts)!;
      final title = layouts[show]!.title;
      expect(ends.end, CanvasPoint(title.left, title.center.y));
    });
  });

  group('reroute points', () {
    test('kept in the file, set and undone', () {
      final e = newEditor();
      final a = add(e, 'test.text'), b = add(e, 'test.show', 400);
      final id = e.applyOne(AddLink(out(a), inp(b))).created.single;
      expect(e.graph.links[id]!.toJson().containsKey('via'), isFalse);
      e.applyOne(SetLinkVia(id, const [CanvasPoint(200, 80)]));
      expect(e.graph.links[id]!.via, const [CanvasPoint(200, 80)]);

      final copy = graphFromText(graphToText(e.graph), e.types).graph;
      expect(copy.links[id]!.via, const [CanvasPoint(200, 80)]);

      e.undo();
      expect(e.graph.links[id]!.via, isEmpty);
      expect(
        e.applyOne(const SetLinkVia('l99', [])).problems.single.code,
        'no_link',
      );
    });

    test('a command list with reroute points round-trips as JSON', () {
      const c = AddLink(
        SocketRef('n1', 'out'),
        SocketRef('n2', 'in'),
        via: [CanvasPoint(1, 2)],
      );
      final back = GraphCommand.fromJson(c.toJson()) as AddLink;
      expect(back.via, const [CanvasPoint(1, 2)]);
      final set = GraphCommand.fromJson(
        const SetLinkVia('l1', [CanvasPoint(3, 4)]).toJson(),
      ) as SetLinkVia;
      expect(set.via, const [CanvasPoint(3, 4)]);
    });

    test('deleting a node and undoing keeps the points on its links', () {
      final e = newEditor();
      final a = add(e, 'test.text'), b = add(e, 'test.show', 400);
      final id = e
          .applyOne(AddLink(out(a), inp(b), via: const [CanvasPoint(5, 5)]))
          .created
          .single;
      e.applyOne(RemoveItems(nodes: [a]));
      expect(e.graph.links, isEmpty);
      e.undo();
      expect(e.graph.links[id]!.via, const [CanvasPoint(5, 5)]);
    });
  });

  test('a node can be added and linked in one undo step', () {
    final e = newEditor();
    final a = add(e, 'test.text');
    final id = e.graph.nextNodeId;
    final r = e.apply([
      const AddNode('test.show', CanvasPoint(300, 0)),
      AddLink(out(a), inp(id)),
    ]);
    expect(r.problems, isEmpty);
    expect(r.created, [id, 'l1']);
    e.undo();
    expect(e.graph.nodes.keys, [a]);
    expect(e.graph.links, isEmpty);
  });

  test('the link snap setting', () {
    final store = SettingsStore(coreSettings);
    expect(CanvasPrefs.fromStore(store).linkSnap, 20);
    store.change('canvas.link_snap', 35, author: Author.owner);
    expect(CanvasPrefs.fromStore(store).linkSnap, 35);
    expect(
      store.change('canvas.link_snap', 61, author: Author.owner).status,
      'bad_value',
    );
  });
}
