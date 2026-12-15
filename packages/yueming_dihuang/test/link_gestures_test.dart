import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'support.dart';

// At 100% with no pan, screen and canvas points are the same. A node at
// (x, y) has its first socket row's dots at (x, y + 45) and (x + 220, y + 45).
const textOut = Offset(320, 145); // n1, Text at (100, 100)
const showIn = Offset(500, 145); // n2, Show at (500, 100)
const numberIn = Offset(100, 345); // n3, Number at (100, 300)
const numberOut = Offset(320, 345);

Future<Setup> three(
  WidgetTester tester, {
  CanvasPrefs prefs = const CanvasPrefs(),
}) => pumpGraph(tester, (e) {
  add(e, 't.text', 100, 100);
  add(e, 't.show', 500, 100);
  add(e, 't.number', 100, 300);
}, prefs: prefs);

LinkOverlayPainter overlay(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.byKey(const ValueKey('dihuang-link-overlay')),
            )
            .painter!
        as LinkOverlayPainter;

LinksPainter linksPainter(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(find.byKey(const ValueKey('dihuang-links')))
            .painter!
        as LinksPainter;

String link(Setup t, String from, String to) => t.editor
    .applyOne(AddLink(SocketRef(from, 'out'), SocketRef(to, 'in')))
    .created
    .single;

Offset middleOf(Setup t, String id) {
  final m = shownLinkPath(t.c, t.graph.links[id]!)!.middle;
  return Offset(m.x, m.y);
}

/// A mouse that hovers, then presses and lets go, on one pointer.
Future<TestGesture> mouseAt(WidgetTester tester, Offset at) async {
  final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await g.addPointer(location: at);
  await g.moveTo(at);
  await tester.pump();
  return g;
}

void main() {
  group('make a link', () {
    testWidgets('drag from an output to an input; one undo step', (
      tester,
    ) async {
      final t = await three(tester);
      final g = await tester.startGesture(
        textOut,
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(90, 30));
      await tester.pump();
      // While dragging, sockets that can take a text link are marked and
      // the others fade: Show's input fits; Number's sockets, the Text
      // node's own output and outputs in general do not.
      final o = overlay(tester);
      expect(o.lastFitting, 1);
      expect(o.lastFaded, 2);
      expect(t.c.linkDrag!.end, const CanvasPoint(410, 175));
      await g.moveTo(showIn);
      await tester.pump();
      expect(t.c.linkDrag!.target!.ref, const SocketRef('n2', 'in'));
      await g.up();
      await tester.pump();
      final l = t.graph.links.values.single;
      expect(l.from, const SocketRef('n1', 'out'));
      expect(l.to, const SocketRef('n2', 'in'));
      expect(linksPainter(tester).lastDrawn, 1);
      t.editor.undo();
      expect(t.graph.links, isEmpty);
    });

    testWidgets('dragging from the input to the output works too', (
      tester,
    ) async {
      final t = await three(tester);
      await drag(tester, showIn, textOut - showIn);
      expect(t.graph.links.values.single.from, const SocketRef('n1', 'out'));
    });

    testWidgets('snaps to a fitting socket within 20 px, as set', (
      tester,
    ) async {
      final t = await three(tester);
      await drag(tester, textOut, showIn - textOut + const Offset(-15, 8));
      expect(t.graph.links, hasLength(1));
      t.editor.undo();

      // 25 px away is too far by default: the link falls in space and the
      // add-node search opens instead.
      await drag(tester, textOut, showIn - textOut + const Offset(-25, 0));
      expect(t.graph.links, isEmpty);
      expect(find.byKey(const ValueKey('dihuang-search')), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const ValueKey('dihuang-search')), findsNothing);

      t.c.prefs = const CanvasPrefs(linkSnap: 30);
      await tester.pump();
      await drag(tester, textOut, showIn - textOut + const Offset(-25, 0));
      expect(t.graph.links, hasLength(1));
    });

    testWidgets('a socket of the wrong type does not take the link', (
      tester,
    ) async {
      final t = await three(tester);
      await drag(tester, textOut, numberIn - textOut);
      expect(t.graph.links, isEmpty);
      // Dropped next to a socket that can't take it: the link fell in space.
      expect(find.byKey(const ValueKey('dihuang-search')), findsOneWidget);
    });

    testWidgets('click one socket, then the other', (tester) async {
      final t = await three(tester);
      await click(tester, textOut);
      expect(t.c.linkDrag, isNotNull);
      await click(tester, showIn);
      expect(t.graph.links, hasLength(1));
      expect(t.c.linkDrag, isNull);
    });

    testWidgets('a click elsewhere or Esc cancels a clicked link', (
      tester,
    ) async {
      final t = await three(tester);
      await click(tester, textOut);
      await click(tester, const Offset(700, 500));
      expect(t.c.linkDrag, isNull);
      expect(t.graph.links, isEmpty);
      await click(tester, textOut);
      await press(tester, LogicalKeyboardKey.escape);
      expect(t.c.linkDrag, isNull);
      expect(t.graph.links, isEmpty);
    });

    testWidgets('the clicked link follows the mouse', (tester) async {
      final t = await three(tester);
      final g = await mouseAt(tester, textOut);
      await g.down(textOut);
      await g.up();
      await tester.pump();
      await g.moveTo(const Offset(420, 220));
      await tester.pump();
      expect(t.c.linkDrag!.end, const CanvasPoint(420, 220));
      await g.moveTo(showIn + const Offset(-6, 4));
      await tester.pump();
      expect(t.c.linkDrag!.target!.ref.node, 'n2');
      await g.down(showIn + const Offset(-6, 4));
      await g.up();
      await tester.pump();
      expect(t.graph.links, hasLength(1));
    });

    testWidgets('a touch drag from a socket links', (tester) async {
      final t = await three(tester);
      await drag(
        tester,
        textOut,
        showIn - textOut,
        kind: PointerDeviceKind.touch,
      );
      expect(t.graph.links, hasLength(1));
    });

    testWidgets('a collapsed node can not be linked from its title bar', (
      tester,
    ) async {
      final t = await three(tester);
      t.editor.applyOne(const SetCollapsed('n2', true));
      await tester.pump();
      // The input dot moved to the middle of the title bar's left edge.
      await drag(tester, textOut, const Offset(500, 114) - textOut);
      expect(t.graph.links, isEmpty);
    });
  });

  group('change a link', () {
    testWidgets('a new link into a used input replaces the old one', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.text', 100, 100);
        add(e, 't.show', 500, 100);
        add(e, 't.text', 100, 300);
      });
      link(t, 'n1', 'n2');
      await tester.pump();
      await drag(
        tester,
        const Offset(320, 345),
        showIn - const Offset(320, 345),
      );
      final l = t.graph.links.values.single;
      expect(l.from.node, 'n3');
      t.editor.undo();
      expect(t.graph.links.values.single.from.node, 'n1');
    });

    testWidgets(
      'drag a linked input: drop elsewhere moves, in space takes off',
      (tester) async {
        final t = await pumpGraph(tester, (e) {
          add(e, 't.text', 100, 100);
          add(e, 't.show', 500, 100);
          add(e, 't.show', 500, 300);
        });
        link(t, 'n1', 'n2');
        await tester.pump();
        final g = await tester.startGesture(
          showIn,
          kind: PointerDeviceKind.mouse,
        );
        await g.moveBy(const Offset(-40, 40));
        await tester.pump();
        // While picked up, the link is drawn at the pointer, not in place.
        expect(linksPainter(tester).lastDrawn, 0);
        await g.moveTo(const Offset(500, 345));
        await tester.pump();
        await g.up();
        await tester.pump();
        expect(t.graph.links.values.single.to, const SocketRef('n3', 'in'));
        expect(t.editor.canUndo, isTrue);
        t.editor.undo();
        expect(t.graph.links.values.single.to, const SocketRef('n2', 'in'));

        await drag(tester, showIn, const Offset(-150, 200));
        expect(t.graph.links, isEmpty);
        expect(find.byKey(const ValueKey('dihuang-search')), findsNothing);
        t.editor.undo();
        expect(t.graph.links, hasLength(1));
      },
    );

    testWidgets('dropping a picked-up link back where it was changes nothing', (
      tester,
    ) async {
      final t = await three(tester);
      final id = link(t, 'n1', 'n2');
      await tester.pump();
      await drag(tester, showIn, const Offset(0, 0.1) + const Offset(-8, 0));
      expect(t.graph.links.keys, [id]);
    });

    testWidgets('Ctrl+drag from an output moves all its links', (tester) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.text', 100, 100);
        add(e, 't.show', 500, 100);
        add(e, 't.show', 500, 300);
        add(e, 't.text', 100, 300);
      });
      link(t, 'n1', 'n2');
      link(t, 'n1', 'n3');
      await tester.pump();
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        await drag(tester, textOut, const Offset(320, 345) - textOut);
      });
      expect([for (final l in t.graph.links.values) l.from.node], ['n4', 'n4']);
      t.editor.undo();
      expect([for (final l in t.graph.links.values) l.from.node], ['n1', 'n1']);
    });

    testWidgets('links follow a node while it is dragged', (tester) async {
      final t = await three(tester);
      final id = link(t, 'n1', 'n2');
      await tester.pump();
      final g = await tester.startGesture(
        const Offset(560, 110),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(30, 50));
      await tester.pump();
      expect(
        shownLinkPath(t.c, t.graph.links[id]!)!.points.last,
        const CanvasPoint(530, 195),
      );
      await g.up();
    });
  });

  group('drop a new link in space', () {
    testWidgets('the search lists only types that fit; a pick adds and links', (
      tester,
    ) async {
      final t = await three(tester);
      await drag(tester, textOut, const Offset(120, 250));
      final search = find.byKey(const ValueKey('dihuang-search'));
      expect(search, findsOneWidget);
      // Text output: Show (text in) and Log (any in) fit; Number does not.
      expect(find.byKey(const ValueKey('search-item-t.show')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-item-t.log')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-item-t.number')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-item-t.log')));
      await tester.pump();
      expect(search, findsNothing);
      final n = t.graph.nodes['n4']!;
      expect(n.typeId, 't.log');
      final l = t.graph.links.values.single;
      expect(l.from, const SocketRef('n1', 'out'));
      expect(l.to, const SocketRef('n4', 'in'));
      // Its input dot sits where the link was let go.
      expect(t.c.layouts['n4']!.inputs['in'], const CanvasPoint(440, 395));
      expect(t.c.isSelected('n4'), isTrue);
      t.editor.undo();
      expect(t.graph.nodes.keys, ['n1', 'n2', 'n3']);
      expect(t.graph.links, isEmpty);
    });

    testWidgets('typing filters; Enter picks; from an input it adds a source', (
      tester,
    ) async {
      final t = await three(tester);
      await drag(tester, showIn, const Offset(-120, 250));
      expect(find.byKey(const ValueKey('search-item-t.text')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-item-t.log')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('dihuang-search-field')),
        'log',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('search-item-t.text')), findsNothing);
      await press(tester, LogicalKeyboardKey.enter);
      final l = t.graph.links.values.single;
      expect(l.from, const SocketRef('n4', 'out'));
      expect(l.to, const SocketRef('n2', 'in'));
      expect(t.c.layouts['n4']!.outputs['out'], const CanvasPoint(380, 395));
    });

    testWidgets('a click outside the search closes it with no change', (
      tester,
    ) async {
      final t = await three(tester);
      await drag(tester, textOut, const Offset(120, 250));
      await click(tester, const Offset(750, 50));
      expect(find.byKey(const ValueKey('dihuang-search')), findsNothing);
      expect(t.graph.nodes, hasLength(3));
      // The canvas has its keys back.
      await press(tester, LogicalKeyboardKey.equal);
      expect(t.c.viewport.zoom, closeTo(1.1, 1e-9));
    });
  });

  group('pick, delete and cut links', () {
    testWidgets('click a link to pick it; Delete removes it; undo', (
      tester,
    ) async {
      final t = await three(tester);
      final id = link(t, 'n1', 'n2');
      await tester.pump();
      await click(tester, middleOf(t, id) + const Offset(0, 3));
      expect(t.c.selectedLinks, {id});
      expect(t.c.selected, isEmpty);
      await press(tester, LogicalKeyboardKey.delete);
      expect(t.graph.links, isEmpty);
      t.editor.undo();
      expect(t.graph.links.keys, [id]);
    });

    testWidgets('picking a node lets go of the link and back', (tester) async {
      final t = await three(tester);
      final id = link(t, 'n1', 'n2');
      await tester.pump();
      await click(tester, middleOf(t, id));
      await click(tester, const Offset(150, 110));
      expect(t.c.selectedLinks, isEmpty);
      expect(t.c.selected, {'n1'});
    });

    testWidgets('the × on the link under the mouse deletes it', (tester) async {
      final t = await three(tester);
      final id = link(t, 'n1', 'n2');
      await tester.pump();
      final near = middleOf(t, id) + const Offset(0, 30);
      final g = await mouseAt(tester, near);
      expect(t.c.hoverLink, isNull); // 30 px below the link is off it
      final on = shownLinkPath(t.c, t.graph.links[id]!)!.points[6];
      await g.moveTo(Offset(on.x, on.y));
      await tester.pump();
      expect(t.c.hoverLink, id);
      await g.moveTo(middleOf(t, id));
      await g.down(middleOf(t, id));
      await g.up();
      await tester.pump();
      expect(t.graph.links, isEmpty);
    });

    testWidgets('Ctrl+right drag cuts the links it crosses, one undo step', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.text', 100, 100);
        add(e, 't.show', 500, 100);
        add(e, 't.text', 100, 300);
        add(e, 't.show', 500, 300);
      });
      final a = link(t, 'n1', 'n2');
      final b = link(t, 'n3', 'n4');
      await tester.pump();
      final top = middleOf(t, a);
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        final g = await tester.startGesture(
          top + const Offset(0, -30),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await g.moveBy(const Offset(0, 30));
        await tester.pump();
        await g.moveBy(const Offset(0, 30));
        await tester.pump();
        await g.up();
        await tester.pump();
      });
      expect(t.graph.links.keys, [b]);
      t.editor.undo();
      expect(t.graph.links.keys.toSet(), {a, b});
    });
  });

  group('reroute points', () {
    testWidgets('Alt+click adds one, drag moves it, Delete removes it', (
      tester,
    ) async {
      final t = await three(tester);
      final id = link(t, 'n1', 'n2');
      await tester.pump();
      final mid = middleOf(t, id);
      await withKey(tester, LogicalKeyboardKey.altLeft, () async {
        await click(tester, mid);
      });
      final p0 = t.graph.links[id]!.via.single;
      expect(p0.x, closeTo(mid.dx, .01));
      expect(t.c.selectedPoint, (link: id, index: 0));

      await drag(tester, mid, const Offset(0, 120));
      expect(t.graph.links[id]!.via.single.y, closeTo(p0.y + 120, .01));
      // The link now passes through the moved point.
      final path = linkPath(t.graph.links[id]!, t.c.layouts)!;
      expect(path.distanceTo(t.graph.links[id]!.via.single), lessThan(.01));

      await press(tester, LogicalKeyboardKey.delete);
      expect(t.graph.links[id]!.via, isEmpty);
      expect(t.graph.links, hasLength(1));
      t.editor.undo(); // delete
      t.editor.undo(); // move
      expect(t.graph.links[id]!.via.single, p0);
      t.editor.undo(); // add
      expect(t.graph.links[id]!.via, isEmpty);
    });

    testWidgets('a moved link keeps its reroute points', (tester) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.text', 100, 100);
        add(e, 't.show', 500, 100);
        add(e, 't.show', 500, 300);
      });
      final id = link(t, 'n1', 'n2');
      t.editor.applyOne(SetLinkVia(id, const [CanvasPoint(420, 60)]));
      await tester.pump();
      await drag(tester, showIn, const Offset(500, 345) - showIn);
      expect(t.graph.links.values.single.via, const [CanvasPoint(420, 60)]);
    });
  });

  testWidgets('200 links draw and pan', (tester) async {
    final t = await pumpGraph(tester, (e) {
      for (var i = 0; i < 200; i++) {
        add(e, 't.text', (i % 10) * 600.0, (i ~/ 10) * 200.0);
        add(e, 't.show', (i % 10) * 600.0 + 300, (i ~/ 10) * 200.0 + 40);
      }
    });
    t.editor.apply([
      for (var i = 0; i < 200; i++)
        AddLink(
          SocketRef('n${2 * i + 1}', 'out'),
          SocketRef('n${2 * i + 2}', 'in'),
        ),
    ]);
    t.c.fit();
    await tester.pump();
    expect(linksPainter(tester).lastDrawn, 200);
    final w = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      t.c.panBy(3, 2);
      await tester.pump();
    }
    w.stop();
    // Moving the mouse looks for the link under it on every move.
    final g = await mouseAt(tester, const Offset(400, 300));
    final h = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      await g.moveBy(const Offset(4, 3));
      await tester.pump();
    }
    h.stop();
    // ignore: avoid_print
    print(
      'measure (debug test run): 400 nodes and 200 links as boxes, pan '
      '${(w.elapsedMicroseconds / 20000).toStringAsFixed(1)} ms a frame, '
      'mouse move ${(h.elapsedMicroseconds / 20000).toStringAsFixed(1)} ms',
    );
    expect(w.elapsedMilliseconds / 20, lessThan(150));
    expect(h.elapsedMilliseconds / 20, lessThan(150));
  });
}
