import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

NodeTypeRegistry types() => NodeTypeRegistry()
  ..register(
    NodeType(
      typeId: 't.text',
      title: 'Text',
      outputs: const [SocketSpec('out', 'text')],
      settings: const [
        SettingSpec(
          'value',
          SettingKind.text,
          label: 'value',
          defaultValue: '',
        ),
      ],
    ),
  )
  ..register(
    NodeType(
      typeId: 't.show',
      title: 'Show',
      inputs: const [SocketSpec('in', 'text')],
    ),
  )
  ..register(
    NodeType(
      typeId: 't.number',
      title: 'Number',
      inputs: const [SocketSpec('in', 'number')],
      outputs: const [SocketSpec('out', 'number')],
      settings: const [
        SettingSpec('n', SettingKind.number, defaultValue: 1, min: 0, max: 10),
        SettingSpec(
          'mode',
          SettingKind.choice,
          defaultValue: 'a',
          choices: ['a', 'b', 'c'],
        ),
        SettingSpec('on', SettingKind.toggle, defaultValue: false),
      ],
    ),
  );

class Setup {
  Setup(this.editor, this.c);
  final GraphEditor editor;
  final CanvasController c;

  Graph get graph => editor.graph;
  CanvasPoint pos(String id) => graph.nodes[id]!.position;
}

String add(GraphEditor e, String type, double x, double y) =>
    e.applyOne(AddNode(type, CanvasPoint(x, y))).created.single;

Future<Setup> pumpGraph(
  WidgetTester tester,
  void Function(GraphEditor e) build, {
  CanvasPrefs prefs = const CanvasPrefs(),
}) async {
  final editor = GraphEditor(Graph(), types());
  build(editor);
  final c = CanvasController(prefs: prefs, editor: editor);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: NodeCanvas(controller: c),
    ),
  );
  return Setup(editor, c);
}

/// Screen point of a canvas point (the view starts at 100%, no pan).
Offset s(double x, double y) => Offset(x, y);

Future<void> click(WidgetTester tester, Offset at) async {
  final g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
  await g.up();
  await tester.pump();
}

Future<void> drag(
  WidgetTester tester,
  Offset from,
  Offset by, {
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) async {
  final g = await tester.startGesture(from, kind: kind);
  await g.moveBy(by / 2);
  await tester.pump();
  await g.moveBy(by / 2);
  await tester.pump();
  await g.up();
  await tester.pump();
}

Future<void> withKey(
  WidgetTester tester,
  LogicalKeyboardKey key,
  Future<void> Function() body,
) async {
  await tester.sendKeyDownEvent(key);
  await body();
  await tester.sendKeyUpEvent(key);
  await tester.pump();
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

void main() {
  group('drawing', () {
    testWidgets('title, socket labels, dots and setting controls', (
      tester,
    ) async {
      await pumpGraph(tester, (e) => add(e, 't.number', 100, 100));
      expect(find.text('Number'), findsOneWidget);
      expect(find.text('in'), findsOneWidget);
      expect(find.text('out'), findsOneWidget);
      expect(find.byKey(const ValueKey('in-n1-in')), findsOneWidget);
      expect(find.byKey(const ValueKey('out-n1-out')), findsOneWidget);
      expect(find.byKey(const ValueKey('setting-n1-n')), findsOneWidget);
      expect(find.text('1'), findsOneWidget); // number value
      expect(find.text('off'), findsOneWidget); // toggle
      // The input dot is centred on the node's left edge, as the core says.
      final dot = tester.getCenter(find.byKey(const ValueKey('in-n1-in')));
      expect(dot, const Offset(100, 100 + 28 + 6 + 11));
    });

    testWidgets('a node of an unknown type still shows', (tester) async {
      final setup = await pumpGraph(tester, (e) {});
      setup.graph.nodes['x'] = const Node(
        id: 'x',
        typeId: 'gone.type',
        position: CanvasPoint(50, 50),
      );
      setup.c.attach(setup.editor);
      await tester.pump();
      expect(find.text('gone.type'), findsOneWidget);
      expect(find.textContaining('Unknown node type'), findsOneWidget);
    });
  });

  group('select', () {
    late Setup t;
    Future<void> three(WidgetTester tester) async {
      t = await pumpGraph(tester, (e) {
        add(e, 't.show', 0, 0); // n1
        add(e, 't.show', 300, 0); // n2
        add(e, 't.show', 0, 300); // n3
      });
    }

    testWidgets('click selects one; another click replaces it', (tester) async {
      await three(tester);
      await click(tester, s(100, 10));
      expect(t.c.selected, {'n1'});
      await click(tester, s(400, 10));
      expect(t.c.selected, {'n2'});
    });

    testWidgets('Ctrl+click and Shift+click add and remove', (tester) async {
      await three(tester);
      await click(tester, s(100, 10));
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        await click(tester, s(400, 10));
      });
      expect(t.c.selected, {'n1', 'n2'});
      await withKey(tester, LogicalKeyboardKey.shiftLeft, () async {
        await click(tester, s(100, 310));
        await click(tester, s(100, 10));
      });
      expect(t.c.selected, {'n2', 'n3'});
    });

    testWidgets('click on empty canvas clears; Esc clears; Ctrl+A all', (
      tester,
    ) async {
      await three(tester);
      await click(tester, s(100, 10));
      await click(tester, s(700, 500));
      expect(t.c.selected, isEmpty);
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        await press(tester, LogicalKeyboardKey.keyA);
      });
      expect(t.c.selected, {'n1', 'n2', 'n3'});
      await press(tester, LogicalKeyboardKey.escape);
      expect(t.c.selected, isEmpty);
    });

    testWidgets('panning does not clear the selection', (tester) async {
      await three(tester);
      await click(tester, s(100, 10));
      await drag(tester, s(700, 500), const Offset(-50, 0));
      expect(t.c.selected, {'n1'});
      expect(t.c.viewport.pan, const CanvasPoint(-50, 0));
    });

    testWidgets('Ctrl+drag box picks nodes it touches, shown while drawn', (
      tester,
    ) async {
      await three(tester);
      // From the empty middle up-left to just inside n1's bottom-right corner.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      final g = await tester.startGesture(
        s(280, 200),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveTo(s(210, 50));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('dihuang-selection-box')),
        findsOneWidget,
      );
      expect(t.c.selected, {'n1'}); // live while drawing
      await g.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(find.byKey(const ValueKey('dihuang-selection-box')), findsNothing);
      expect(t.c.selected, {'n1'});
      expect(t.c.viewport.pan, const CanvasPoint(0, 0)); // did not pan
    });

    testWidgets('Shift+drag box adds to the selection', (tester) async {
      await three(tester);
      await click(tester, s(400, 10));
      await withKey(tester, LogicalKeyboardKey.shiftLeft, () async {
        await drag(tester, s(250, 590), const Offset(-200, -240));
      });
      expect(t.c.selected, {'n2', 'n3'});
    });

    testWidgets('with the design-tool style a plain drag draws the box', (
      tester,
    ) async {
      t = await pumpGraph(
        tester,
        (e) => add(e, 't.show', 0, 0),
        prefs: const CanvasPrefs(dragStyle: DragStyle.select),
      );
      await drag(tester, s(300, 300), const Offset(-150, -250));
      expect(t.c.selected, {'n1'});
      expect(t.c.viewport.pan, const CanvasPoint(0, 0));
    });
  });

  group('move', () {
    testWidgets('dragging the title moves the node; one undo step', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await drag(tester, s(150, 110), const Offset(37, 51));
      expect(t.pos('n1'), const CanvasPoint(137, 151));
      expect(t.c.selected, {'n1'});
      t.editor.undo();
      expect(t.pos('n1'), const CanvasPoint(100, 100));
      expect(t.editor.canUndo, isTrue); // only the add is left
      t.editor.undo();
      expect(t.editor.canUndo, isFalse);
    });

    testWidgets('the node follows the pointer before it is dropped', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      final g = await tester.startGesture(
        s(150, 110),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('node-n1'))).dx, 140);
      expect(t.pos('n1'), const CanvasPoint(100, 100)); // not yet changed
      await g.up();
      await tester.pump();
      expect(t.pos('n1'), const CanvasPoint(140, 100));
    });

    testWidgets('dragging the body moves it too', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await drag(tester, s(200, 145), const Offset(-20, 0));
      expect(t.pos('n1'), const CanvasPoint(80, 100));
    });

    testWidgets('all selected nodes move together, as one step', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.show', 0, 0);
        add(e, 't.show', 300, 0);
      });
      await click(tester, s(700, 500)); // gives the canvas focus
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        await press(tester, LogicalKeyboardKey.keyA);
      });
      await drag(tester, s(100, 10), const Offset(10, 20));
      expect(t.pos('n1'), const CanvasPoint(10, 20));
      expect(t.pos('n2'), const CanvasPoint(310, 20));
      t.editor.undo();
      expect(t.pos('n1'), const CanvasPoint(0, 0));
      expect(t.pos('n2'), const CanvasPoint(300, 0));
    });

    testWidgets('a pressed node comes to the front', (tester) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.show', 0, 0);
        add(e, 't.show', 100, 10);
      });
      expect(t.c.order, ['n1', 'n2']);
      await click(tester, s(50, 5)); // only n1 is here
      expect(t.c.order, ['n2', 'n1']);
      // Now n1 is on top where they overlap.
      await click(tester, s(150, 20));
      expect(t.c.selected, {'n1'});
    });

    testWidgets('Shift while dragging snaps to the grid', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await drag(tester, s(150, 110), const Offset(33, 7));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(t.pos('n1'), const CanvasPoint(140, 100));
    });

    testWidgets('snap always (setting) snaps without Shift', (tester) async {
      final t = await pumpGraph(
        tester,
        (e) => add(e, 't.show', 100, 100),
        prefs: const CanvasPrefs(snapAlways: true),
      );
      await drag(tester, s(150, 110), const Offset(12, 12));
      expect(t.pos('n1'), const CanvasPoint(120, 120));
    });

    testWidgets('at 200% a drag moves half as far on the canvas', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 0, 0));
      t.c.zoomTo(2, focus: const CanvasPoint(0, 0));
      await tester.pump();
      await drag(tester, s(100, 20), const Offset(40, 60));
      expect(t.pos('n1'), const CanvasPoint(20, 30));
    });

    testWidgets('one finger on a touch screen moves a node', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await drag(
        tester,
        s(150, 110),
        const Offset(30, 30),
        kind: PointerDeviceKind.touch,
      );
      expect(t.pos('n1'), const CanvasPoint(130, 130));
      expect(t.c.viewport.pan, const CanvasPoint(0, 0));
    });

    testWidgets('arrow keys nudge a grid step, Shift ten; each undoable', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await click(tester, s(150, 110));
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(t.pos('n1'), const CanvasPoint(120, 120));
      await withKey(tester, LogicalKeyboardKey.shiftLeft, () async {
        await press(tester, LogicalKeyboardKey.arrowLeft);
      });
      expect(t.pos('n1'), const CanvasPoint(-80, 120));
      t.editor.undo();
      expect(t.pos('n1'), const CanvasPoint(120, 120));
    });

    testWidgets('arrow keys with nothing selected do nothing', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await click(tester, s(700, 500));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(t.pos('n1'), const CanvasPoint(100, 100));
    });
  });

  group('delete, collapse, undo', () {
    testWidgets('Delete removes the selection with its links; undo puts '
        'them back', (tester) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.text', 0, 0);
        add(e, 't.show', 300, 0);
        e.applyOne(
          const AddLink(SocketRef('n1', 'out'), SocketRef('n2', 'in')),
        );
      });
      await click(tester, s(100, 10));
      await press(tester, LogicalKeyboardKey.delete);
      expect(t.graph.nodes.keys, ['n2']);
      expect(t.graph.links, isEmpty);
      t.editor.undo();
      expect(t.graph.nodes.keys, containsAll(['n1', 'n2']));
      expect(t.graph.links, hasLength(1));
    });

    testWidgets('Backspace deletes too', (tester) async {
      final t = await pumpGraph(tester, (e) {
        add(e, 't.show', 0, 0);
        add(e, 't.show', 300, 0);
      });
      await click(tester, s(700, 500)); // gives the canvas focus
      await withKey(tester, LogicalKeyboardKey.controlLeft, () async {
        await press(tester, LogicalKeyboardKey.keyA);
      });
      await press(tester, LogicalKeyboardKey.backspace);
      expect(t.graph.nodes, isEmpty);
      expect(find.text('Show'), findsNothing);
    });

    testWidgets('Alt+C and the title arrow collapse and open', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.number', 100, 100));
      await click(tester, s(150, 110));
      await withKey(tester, LogicalKeyboardKey.altLeft, () async {
        await press(tester, LogicalKeyboardKey.keyC);
      });
      expect(t.graph.nodes['n1']!.collapsed, isTrue);
      expect(find.byKey(const ValueKey('setting-n1-n')), findsNothing);
      expect(
        tester.getSize(find.byKey(const ValueKey('node-n1'))),
        const Size(NodeMetrics.collapsedWidth, NodeMetrics.titleHeight),
      );
      // The arrow at the left of the title bar opens it again.
      await click(tester, s(108, 114));
      expect(t.graph.nodes['n1']!.collapsed, isFalse);
      t.editor.undo();
      expect(t.graph.nodes['n1']!.collapsed, isTrue);
    });

    testWidgets('Ctrl+Z undoes, Ctrl+Y and Ctrl+Shift+Z redo', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.show', 100, 100));
      await drag(tester, s(150, 110), const Offset(20, 0));
      Future<void> ctrl(LogicalKeyboardKey k, {bool shift = false}) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await press(tester, k);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      await ctrl(LogicalKeyboardKey.keyZ);
      expect(t.pos('n1'), const CanvasPoint(100, 100));
      await ctrl(LogicalKeyboardKey.keyY);
      expect(t.pos('n1'), const CanvasPoint(120, 100));
      await ctrl(LogicalKeyboardKey.keyZ);
      await ctrl(LogicalKeyboardKey.keyZ, shift: true);
      expect(t.pos('n1'), const CanvasPoint(120, 100));
    });
  });

  group('settings in the node body', () {
    testWidgets('number arrows step and stop at the limits', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.number', 100, 100));
      Future<void> tap(String k) async {
        await tester.tap(find.byKey(ValueKey(k)));
        await tester.pump();
      }

      await tap('number-n-more');
      expect(t.graph.nodes['n1']!.settings['n'], 2);
      await tap('number-n-less');
      await tap('number-n-less');
      await tap('number-n-less');
      expect(t.graph.nodes['n1']!.settings['n'], 0);
      t.editor.undo();
      expect(t.graph.nodes['n1']!.settings['n'], 0); // the last tap at 0
      t.editor.undo();
      expect(t.graph.nodes['n1']!.settings['n'], 1);
      // Using a control does not move the node.
      expect(t.pos('n1'), const CanvasPoint(100, 100));
    });

    testWidgets('choice arrows cycle; toggle flips', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.number', 100, 100));
      await tester.tap(find.byKey(const ValueKey('choice-mode-more')));
      await tester.pump();
      expect(t.graph.nodes['n1']!.settings['mode'], 'b');
      await tester.tap(find.byKey(const ValueKey('choice-mode-less')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('choice-mode-less')));
      await tester.pump();
      expect(t.graph.nodes['n1']!.settings['mode'], 'c');
      await tester.tap(find.byKey(const ValueKey('setting-n1-on')));
      await tester.pump();
      expect(t.graph.nodes['n1']!.settings['on'], true);
      expect(find.text('on'), findsWidgets);
    });

    Future<Finder> openField(WidgetTester tester) async {
      final row = find.byKey(const ValueKey('setting-n1-value'));
      expect(
        find.descendant(of: row, matching: find.byType(EditableText)),
        findsNothing,
      );
      await tester.tap(row);
      await tester.pump();
      await tester.pump();
      final field = find.descendant(
        of: row,
        matching: find.byType(EditableText),
      );
      expect(field, findsOneWidget);
      return field;
    }

    testWidgets('typing in a text setting is one step, sent on Enter', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.text', 100, 100));
      final field = await openField(tester);
      await tester.enterText(field, 'hello');
      expect(t.graph.nodes['n1']!.settings['value'], isNull);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(t.graph.nodes['n1']!.settings['value'], 'hello');
      expect(find.text('hello'), findsOneWidget);
      // Backspace while typing edits the text; it does not delete the node.
      expect(t.graph.nodes, hasLength(1));
      t.editor.undo();
      expect(t.graph.nodes['n1']!.settings['value'], isNull);
    });

    testWidgets('Backspace and Delete in a field do not delete the node', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.text', 100, 100));
      await openField(tester);
      await press(tester, LogicalKeyboardKey.backspace);
      await press(tester, LogicalKeyboardKey.delete);
      expect(t.graph.nodes, hasLength(1));
    });

    testWidgets('typing is sent when you click away', (tester) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.text', 100, 100));
      final field = await openField(tester);
      await tester.enterText(field, 'bye');
      await click(tester, s(700, 500));
      await tester.pump();
      expect(t.graph.nodes['n1']!.settings['value'], 'bye');
    });

    testWidgets('a number can be typed; out-of-range is clamped', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.number', 100, 100));
      final row = find.byKey(const ValueKey('setting-n1-n'));
      await tester.tap(find.descendant(of: row, matching: find.text('1')));
      await tester.pump();
      await tester.pump();
      final field = find.descendant(
        of: row,
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, '42');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(t.graph.nodes['n1']!.settings['n'], 10);
    });
  });

  group('many nodes', () {
    String ms(Stopwatch w, int frames) =>
        (w.elapsedMicroseconds / frames / 1000).toStringAsFixed(1);

    testWidgets('only nodes on screen are built; 200 nodes measured', (
      tester,
    ) async {
      final build = Stopwatch()..start();
      final t = await pumpGraph(tester, (e) {
        for (var i = 0; i < 200; i++) {
          add(e, 't.number', (i % 20) * 300.0, (i ~/ 20) * 200.0);
        }
      });
      build.stop();
      final atHundred = find.byType(NodeView).evaluate().length;
      // 800 x 600 at 100% (plus a small margin) shows a 3 x 4 corner.
      expect(atHundred, lessThan(20));

      // Fit all 200: far below 50%, so they are drawn as plain boxes in
      // one picture and no node widget is built.
      t.c.fit();
      await tester.pump();
      expect(t.c.viewport.zoom, lessThan(.5));
      expect(find.byType(NodeView), findsNothing);
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.byKey(const ValueKey('dihuang-nodes-simple')),
                  )
                  .painter!
              as NodesPainter;
      expect(painter.lastDrawn, 200);

      final pan = Stopwatch()..start();
      for (var i = 0; i < 20; i++) {
        t.c.panBy(3, 2);
        await tester.pump();
      }
      pan.stop();

      // The heaviest full-detail view: zoom just above 50% over a dense
      // patch of number nodes.
      t.c.viewport = const CanvasViewport(zoom: .51);
      await tester.pump();
      final full = find.byType(NodeView).evaluate().length;
      final dense = Stopwatch()..start();
      for (var i = 0; i < 20; i++) {
        t.c.panBy(-3, -2);
        await tester.pump();
      }
      dense.stop();

      // ignore: avoid_print
      print(
        'measure (debug test run): 200 nodes; first build '
        '${build.elapsedMilliseconds} ms with $atHundred built at 100%; '
        'pan with all 200 as boxes ${ms(pan, 20)} ms a frame; pan with '
        '$full full nodes at 51% ${ms(dense, 20)} ms a frame',
      );
      // Loose bounds so a slow CI machine passes; the printed figures are
      // the measurement.
      expect(pan.elapsedMilliseconds / 20, lessThan(100));
      expect(dense.elapsedMilliseconds / 20, lessThan(250));
    });

    testWidgets('detail zoom 0 always draws full nodes', (tester) async {
      final t = await pumpGraph(
        tester,
        (e) => add(e, 't.number', 0, 0),
        prefs: const CanvasPrefs(detailZoom: 0),
      );
      t.c.zoomTo(.1, focus: const CanvasPoint(0, 0));
      await tester.pump();
      expect(find.byType(NodeView), findsOneWidget);
    });

    testWidgets('zoomed out, a drag on a setting row moves the node', (
      tester,
    ) async {
      final t = await pumpGraph(tester, (e) => add(e, 't.number', 0, 0));
      t.c.zoomTo(.4, focus: const CanvasPoint(0, 0));
      await tester.pump();
      final row = t.c.layouts['n1']!.settings.first.rect.center;
      final at = t.c.viewport.toScreen(row);
      await drag(tester, Offset(at.x, at.y), const Offset(40, 0));
      expect(t.pos('n1'), const CanvasPoint(100, 0));
    });

    testWidgets('a note shows above the node warning setting', (tester) async {
      await pumpGraph(tester, (e) {
        for (var i = 0; i < 11; i++) {
          add(e, 't.show', i * 10.0, 0);
        }
      }, prefs: const CanvasPrefs(nodesWarning: 10));
      expect(
        find.byKey(const ValueKey('dihuang-node-warning')),
        findsOneWidget,
      );
      expect(find.textContaining('11 nodes'), findsOneWidget);
    });

    testWidgets('no note at or below the limit', (tester) async {
      await pumpGraph(tester, (e) {
        for (var i = 0; i < 10; i++) {
          add(e, 't.show', i * 10.0, 0);
        }
      }, prefs: const CanvasPrefs(nodesWarning: 10));
      expect(find.byKey(const ValueKey('dihuang-node-warning')), findsNothing);
    });
  });

  testWidgets('fit shows the whole graph', (tester) async {
    final t = await pumpGraph(tester, (e) {
      add(e, 't.show', -1000, -500);
      add(e, 't.show', 1000, 500);
    });
    await click(tester, s(700, 500));
    await press(tester, LogicalKeyboardKey.period);
    final shown = t.c.viewport.visible(800, 600);
    expect(shown.left, lessThanOrEqualTo(-1000));
    expect(shown.right, greaterThanOrEqualTo(1000 + NodeMetrics.width));
    // Fitting 2,200 px into 800 px is below 50%, so both are plain boxes.
    final painter =
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('dihuang-nodes-simple')),
                )
                .painter!
            as NodesPainter;
    expect(painter.lastDrawn, 2);
  });
}
