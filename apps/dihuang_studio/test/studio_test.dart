import 'package:dihuang_studio/main.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

/// Text inside a node on the canvas (the library lists the same titles).
Finder onCanvas(String text) =>
    find.descendant(of: find.byType(NodeView), matching: find.text(text));

void main() {
  testWidgets('the studio opens on the canvas, which pans and zooms', (
    tester,
  ) async {
    await tester.pumpWidget(const DihuangStudio());
    expect(find.byType(NodeCanvas), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    final c = tester.widget<NodeCanvas>(find.byType(NodeCanvas)).controller;
    final g = await tester.startGesture(
      const Offset(500, 520),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(40, 30));
    await g.up();
    await tester.pump();
    expect(c.viewport.pan.x, 40);
    expect(c.viewport.pan.y, 30);

    final wheel = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(wheel.hover(const Offset(500, 520)));
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, -100)));
    await tester.pump();
    expect(find.text('110%'), findsOneWidget);
  });

  testWidgets('the starter graph asks an agent; its nodes can be moved', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const DihuangStudio());
    expect(find.byType(NodeView), findsNWidgets(4));
    expect(onCanvas('Prompt'), findsOneWidget);
    expect(onCanvas('Connection'), findsOneWidget);
    expect(onCanvas('Agent'), findsOneWidget);
    expect(onCanvas('Output'), findsOneWidget);
    expect(find.text('Say hello in five words.'), findsOneWidget);

    final c = tester.widget<NodeCanvas>(find.byType(NodeCanvas)).controller;
    expect(c.editor!.graph.links, hasLength(3));
    // Nothing to undo: the starter graph is where the history begins.
    expect(c.editor!.canUndo, isFalse);
    final show = c.layouts.keys.last;
    final before = c.layouts[show]!.bounds;
    // Drag the Output node by its title bar.
    // The canvas starts right of the node library.
    final origin = tester.getTopLeft(find.byType(NodeCanvas));
    final g = await tester.startGesture(
      origin + Offset(before.left + 60, before.top + 10),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(50, 20));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(c.layouts[show]!.bounds.left, before.left + 50);
    expect(c.layouts[show]!.bounds.top, before.top + 20);
    expect(c.isSelected(show), isTrue);
  });

  testWidgets('the node library adds a node; the button hides it', (
    tester,
  ) async {
    await tester.pumpWidget(const DihuangStudio());
    expect(find.byType(NodeLibrary), findsOneWidget);
    expect(
      find.text('Text you type, such as a question, to send to an agent.'),
      findsOneWidget,
    );
    // The stage 1 demo nodes are no longer offered.
    expect(find.byKey(const ValueKey('library-item-demo.show')), findsNothing);
    final c = tester.widget<NodeCanvas>(find.byType(NodeCanvas)).controller;
    await tester.tap(find.byKey(const ValueKey('library-item-core.output')));
    await tester.pump();
    expect(c.editor!.graph.nodes, hasLength(5));
    expect(c.selected, hasLength(1));
    expect(find.byKey(const ValueKey('dihuang-minimap')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dihuang-library-toggle')));
    await tester.pump();
    expect(find.byType(NodeLibrary), findsNothing);
    expect(find.text('Nodes'), findsOneWidget);
  });
}
