import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'support.dart';

/// A pretend system clipboard. [fails] makes reading it throw, as when the
/// system refuses.
class FakeClipboard {
  String? text;
  bool fails = false;

  void install(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          text = (call.arguments as Map)['text'] as String?;
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          if (fails) throw PlatformException(code: 'refused');
          return text == null ? null : {'text': text};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }
}

Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) =>
    withKey(tester, LogicalKeyboardKey.controlLeft, () => press(tester, key));

/// Moves the mouse (already on the canvas from a click) to [at] without a
/// button down, so the canvas knows where it is.
Future<void> hover(WidgetTester tester, Offset at) async {
  final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await g.moveTo(at);
  await tester.pump();
}

/// Lets the clipboard's answer arrive.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  group('add nodes', () {
    testWidgets('double-click on empty canvas opens the search; a pick adds '
        'the node there, one undo step', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 0, 0));
      await doubleClick(tester, s(500, 400));
      expect(find.byKey(const ValueKey('dihuang-search')), findsOneWidget);
      expect(find.text('Add a node'), findsOneWidget);
      // Every type is listed.
      for (final id in ['t.text', 't.show', 't.number', 't.log']) {
        expect(find.byKey(ValueKey('search-item-$id')), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('search-item-t.number')));
      await tester.pump();
      expect(find.byKey(const ValueKey('dihuang-search')), findsNothing);
      expect(t.graph.nodes, hasLength(2));
      final added = t.graph.nodes.values.last;
      expect(added.typeId, 't.number');
      expect(added.position, const CanvasPoint(500, 400));
      expect(t.c.selected, {added.id});
      t.c.undo();
      expect(t.graph.nodes, hasLength(1));
    });

    testWidgets('two slow clicks, or a double-click on a node, open nothing', (
      tester,
    ) async {
      await pumpGraph(tester, (e) => add(e, 't.show', 0, 0));
      await click(tester, s(500, 400));
      await click(tester, s(500, 400));
      expect(find.byKey(const ValueKey('dihuang-search')), findsNothing);
      await doubleClick(tester, s(100, 10));
      expect(find.byKey(const ValueKey('dihuang-search')), findsNothing);
    });

    testWidgets('right-click on empty canvas lists types by category; '
        'typing filters, shows the description, Enter adds', (tester) async {
      final t = await pumpGraph(tester, (e) {});
      await rightClick(tester, s(300, 200));
      expect(find.byKey(const ValueKey('dihuang-search')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('search-heading-General')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('search-heading-Tools')),
        findsOneWidget,
      );
      // General comes first, sorted by title: Number, Show, Text; then Log.
      final rows = [
        for (final id in ['t.number', 't.show', 't.text', 't.log'])
          tester.getTopLeft(find.byKey(ValueKey('search-item-$id'))).dy,
      ];
      expect(rows, orderedEquals([...rows]..sort()));
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('search-heading-Tools')))
            .dy,
        greaterThan(rows[2]),
      );

      await tester.enterText(
        find.byKey(const ValueKey('dihuang-search-field')),
        'log',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('search-heading-Tools')), findsNothing);
      expect(
        find.text('Passes anything through and writes it to the log.'),
        findsOneWidget,
      );
      await press(tester, LogicalKeyboardKey.enter);
      expect(t.graph.nodes.values.single.typeId, 't.log');
      expect(t.graph.nodes.values.single.position, const CanvasPoint(300, 200));
    });

    testWidgets('a node added from the panel goes mid-view, never on top of '
        'the last one', (tester) async {
      final t = await pumpGraph(tester, (e) {});
      final type = t.editor.types['t.show']!;
      final a = t.c.addNodeInView(type)!;
      final b = t.c.addNodeInView(type)!;
      expect(t.pos(a), const CanvasPoint(320, 260)); // 400-90, 300-40 snapped
      expect(t.pos(b), const CanvasPoint(340, 280));
    });
  });

  group('node menu', () {
    testWidgets('right-click on a node: duplicate, collapse, delete', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await rightClick(tester, s(150, 110));
      expect(find.byKey(const ValueKey('dihuang-node-menu')), findsOneWidget);
      expect(t.c.selected, {'n1'});
      await tester.tap(find.byKey(const ValueKey('menu-duplicate')));
      await tester.pump();
      expect(find.byKey(const ValueKey('dihuang-node-menu')), findsNothing);
      expect(t.graph.nodes, hasLength(2));
      expect(t.pos('n2'), const CanvasPoint(120, 120));

      await rightClick(tester, s(150, 110));
      await tester.tap(find.byKey(const ValueKey('menu-collapse')));
      await tester.pump();
      expect(t.graph.nodes['n1']!.collapsed, isTrue);

      await rightClick(tester, s(110, 110));
      await tester.tap(find.byKey(const ValueKey('menu-delete')));
      await tester.pump();
      expect(t.graph.nodes.keys, ['n2']);
    });

    testWidgets('Esc or a click outside closes the menu with no change', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await rightClick(tester, s(150, 110));
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const ValueKey('dihuang-node-menu')), findsNothing);
      await rightClick(tester, s(150, 110));
      await click(tester, s(600, 400));
      expect(find.byKey(const ValueKey('dihuang-node-menu')), findsNothing);
      expect(t.graph.nodes, hasLength(1));
      expect(t.graph.nodes['n1']!.collapsed, isFalse);
    });
  });

  group('copy and paste', () {
    late Setup t;
    late FakeClipboard clip;
    Future<void> two(WidgetTester tester) async {
      clip = FakeClipboard()..install(tester);
      t = await pumpGraph(tester, (e) {
        add(e, 't.text', 100, 100); // n1
        add(e, 't.show', 400, 100); // n2
        e.applyOne(
          const AddLink(SocketRef('n1', 'out'), SocketRef('n2', 'in')),
        );
      });
      await click(tester, s(600, 450)); // focus the canvas
    }

    testWidgets('Ctrl+C then Ctrl+V pastes at the mouse with the links '
        'between them, one undo step', (tester) async {
      await two(tester);
      await ctrl(tester, LogicalKeyboardKey.keyA);
      await ctrl(tester, LogicalKeyboardKey.keyC);
      expect(readClip(clip.text), isNotNull);
      await hover(tester, s(200, 400));
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await settle(tester);
      expect(t.graph.nodes, hasLength(4));
      expect(t.pos('n3'), const CanvasPoint(200, 400));
      expect(t.pos('n4'), const CanvasPoint(500, 400));
      expect(t.graph.links, hasLength(2));
      expect(t.c.selected, {'n3', 'n4'});
      t.c.undo();
      expect(t.graph.nodes.keys, ['n1', 'n2']);
      expect(t.graph.links, hasLength(1));
    });

    testWidgets('Ctrl+Shift+V also keeps the link coming in; Ctrl+V not', (
      tester,
    ) async {
      await two(tester);
      await click(tester, s(450, 110)); // pick n2 only
      await ctrl(tester, LogicalKeyboardKey.keyC);
      await hover(tester, s(400, 300));
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await settle(tester);
      expect(t.graph.links, hasLength(1));
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        await withKey(tester, LogicalKeyboardKey.shiftLeft, () async {
          await press(tester, LogicalKeyboardKey.keyV);
        });
      });
      await settle(tester);
      expect(t.graph.nodes, hasLength(4));
      final last = t.graph.linksInOrder.last;
      expect(last.from, const SocketRef('n1', 'out'));
      expect(last.to.node, 'n4');
    });

    testWidgets('text that is not nodes, or a refused clipboard, pastes the '
        'last copy', (tester) async {
      await two(tester);
      await click(tester, s(150, 110));
      await ctrl(tester, LogicalKeyboardKey.keyC);
      clip.text = 'hello';
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await settle(tester);
      expect(t.graph.nodes, hasLength(3));
      clip.fails = true;
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await settle(tester);
      expect(t.graph.nodes, hasLength(4));
    });

    testWidgets('Ctrl+X cuts; Ctrl+V brings it back', (tester) async {
      await two(tester);
      await click(tester, s(450, 110));
      await ctrl(tester, LogicalKeyboardKey.keyX);
      expect(t.graph.nodes.keys, ['n1']);
      expect(t.graph.links, isEmpty);
      await ctrl(tester, LogicalKeyboardKey.keyV);
      await settle(tester);
      expect(t.graph.nodes, hasLength(2));
      expect(t.graph.nodes.values.last.typeId, 't.show');
    });

    testWidgets('Ctrl+D duplicates a grid step away and picks the copies', (
      tester,
    ) async {
      await two(tester);
      await ctrl(tester, LogicalKeyboardKey.keyA);
      await ctrl(tester, LogicalKeyboardKey.keyD);
      expect(t.pos('n3'), const CanvasPoint(120, 120));
      expect(t.pos('n4'), const CanvasPoint(420, 120));
      expect(t.graph.links, hasLength(2));
      expect(t.c.selected, {'n3', 'n4'});
    });
  });

  group('groups', () {
    late Setup t;
    Future<void> grouped(WidgetTester tester) async {
      t = await pumpGraph(tester, (e) {
        add(e, 't.show', 100, 100); // n1
        add(e, 't.show', 400, 100); // n2
        add(e, 't.show', 100, 350); // n3, outside
      });
      await click(tester, s(150, 110));
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        await click(tester, s(450, 110));
      });
      await ctrl(tester, LogicalKeyboardKey.keyG);
    }

    GroupsPainter painter(WidgetTester tester) =>
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('dihuang-groups')),
                )
                .painter!
            as GroupsPainter;

    testWidgets('Ctrl+G puts a group around the picked nodes', (tester) async {
      await grouped(tester);
      final g = t.graph.groups.values.single;
      final h = t.c.layouts['n1']!.bounds.height;
      expect(
        g.box,
        CanvasRect(84, 100 - 16 - 30, 400 + 220 + 16, 100 + h + 16),
      );
      expect(t.c.selectedGroup, g.id);
      expect(painter(tester).lastDrawn, 1);
    });

    testWidgets('dragging the title moves the group and the nodes in it, '
        'one undo step', (tester) async {
      await grouped(tester);
      final box = t.graph.groups['g1']!.box;
      await drag(tester, s(300, 65), const Offset(40, 60));
      expect(t.pos('n1'), const CanvasPoint(140, 160));
      expect(t.pos('n2'), const CanvasPoint(440, 160));
      expect(t.pos('n3'), const CanvasPoint(100, 350));
      expect(t.graph.groups['g1']!.box.left, box.left + 40);
      t.c.undo();
      expect(t.pos('n1'), const CanvasPoint(100, 100));
      expect(t.graph.groups['g1']!.box, box);
    });

    testWidgets('Shift while dragging the title snaps to the grid', (
      tester,
    ) async {
      await grouped(tester);
      await withKey(tester, LogicalKeyboardKey.shiftLeft, () async {
        await drag(tester, s(300, 65), const Offset(13, 7));
      });
      // The box's corner (84, 54) lands on the grid: (100, 60).
      expect(t.graph.groups['g1']!.box.left, 100);
      expect(t.graph.groups['g1']!.box.top, 60);
      expect(t.pos('n1'), const CanvasPoint(116, 106));
    });

    testWidgets('dragging the corner resizes, down to a smallest size', (
      tester,
    ) async {
      await grouped(tester);
      final box = t.graph.groups['g1']!.box;
      await drag(tester, s(box.right, box.bottom), const Offset(100, 50));
      expect(t.graph.groups['g1']!.box.right, box.right + 100);
      expect(t.graph.groups['g1']!.box.bottom, box.bottom + 50);
      // Nodes don't move.
      expect(t.pos('n1'), const CanvasPoint(100, 100));
      final now = t.graph.groups['g1']!.box;
      await drag(tester, s(now.right, now.bottom), const Offset(-1000, -400));
      final small = t.graph.groups['g1']!.box;
      expect(small.width, CanvasController.minGroupWidth);
      expect(small.height, CanvasController.minGroupHeight);
      t.c.undo();
      expect(t.graph.groups['g1']!.box, now);
    });

    testWidgets('double-click the title to rename; Esc keeps the old name', (
      tester,
    ) async {
      await grouped(tester);
      await doubleClick(tester, s(300, 65));
      await tester.pump();
      final field = find.byKey(const ValueKey('dihuang-group-title-field'));
      expect(field, findsOneWidget);
      await tester.enterText(field, 'Prompts');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(field, findsNothing);
      expect(t.graph.groups['g1']!.title, 'Prompts');

      await doubleClick(tester, s(300, 65));
      await tester.pump();
      await tester.enterText(field, 'Other');
      await press(tester, LogicalKeyboardKey.escape);
      expect(field, findsNothing);
      expect(t.graph.groups['g1']!.title, 'Prompts');
    });

    testWidgets('click the title and Delete removes the group, not the '
        'nodes; undo brings it back', (tester) async {
      await grouped(tester);
      await click(tester, s(600, 500));
      await click(tester, s(300, 65));
      expect(t.c.selectedGroup, 'g1');
      expect(t.c.selected, isEmpty);
      await press(tester, LogicalKeyboardKey.delete);
      expect(t.graph.groups, isEmpty);
      expect(t.graph.nodes, hasLength(3));
      t.c.undo();
      expect(t.graph.groups, hasLength(1));
    });

    testWidgets('a click inside the group body pans like empty canvas', (
      tester,
    ) async {
      await grouped(tester);
      await drag(tester, s(360, 150), const Offset(30, 0));
      expect(t.c.viewport.pan.x, 30);
      expect(t.pos('n1'), const CanvasPoint(100, 100));
    });
  });

  group('minimap', () {
    testWidgets('shows the graph; a click moves the view there', (
      tester,
    ) async {
      final t = await pumpGraph(tester, minimap: true, (e) {
        add(e, 't.show', 0, 0);
        add(e, 't.show', 1000, 0);
      });
      final map = find.byKey(const ValueKey('dihuang-minimap'));
      expect(map, findsOneWidget);
      expect(
        tester.getTopLeft(map),
        const Offset(800 - 12 - 200, 600 - 52 - 130),
      );
      // The map shows the graph and the view, with 40 px around: x -40 to
      // 1260 and y -40 to 640, at 200/1300 of the size, centred down.
      const scale = 200 / 1300;
      const top = (130 - 680 * scale) / 2;
      await tester.tapAt(tester.getTopLeft(map) + const Offset(100, 65));
      await tester.pump();
      final mid = t.c.viewCenter;
      expect(mid.x, closeTo(-40 + 100 / scale, .01));
      expect(mid.y, closeTo(-40 + (65 - top) / scale, .01));
    });

    testWidgets('hidden by the setting, and for an empty graph', (
      tester,
    ) async {
      await pumpGraph(
        tester,
        minimap: true,
        prefs: const CanvasPrefs(minimap: false),
        (e) => add(e, 't.show', 0, 0),
      );
      expect(find.byKey(const ValueKey('dihuang-minimap')), findsNothing);
      await pumpGraph(tester, minimap: true, (e) {});
      expect(find.byKey(const ValueKey('dihuang-minimap')), findsNothing);
    });
  });

  group('node library', () {
    testWidgets('lists types by category with descriptions; filter, fold '
        'and pick', (tester) async {
      final picked = <String>[];
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              height: 600,
              child: NodeLibrary(
                types: types().all,
                onPick: (t) => picked.add(t.typeId),
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('library-category-General')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('library-category-Tools')),
        findsOneWidget,
      );
      expect(
        find.text('Passes anything through and writes it to the log.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('library-item-t.show')));
      expect(picked, ['t.show']);

      await tester.tap(find.byKey(const ValueKey('library-category-General')));
      await tester.pump();
      expect(find.byKey(const ValueKey('library-item-t.show')), findsNothing);
      expect(find.byKey(const ValueKey('library-item-t.log')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('library-category-General')));
      await tester.pump();
      expect(find.byKey(const ValueKey('library-item-t.show')), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('dihuang-library-filter')),
        'numb',
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('library-item-t.number')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('library-item-t.show')), findsNothing);
      expect(
        find.byKey(const ValueKey('library-category-Tools')),
        findsNothing,
      );
    });
  });
}
