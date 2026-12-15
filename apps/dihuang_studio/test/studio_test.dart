import 'package:dihuang_studio/main.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

void main() {
  testWidgets('the studio opens on the canvas, which pans and zooms', (
    tester,
  ) async {
    await tester.pumpWidget(const DihuangStudio());
    expect(find.byType(NodeCanvas), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    final c = tester.widget<NodeCanvas>(find.byType(NodeCanvas)).controller;
    final g = await tester.startGesture(
      const Offset(700, 500),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(40, 30));
    await g.up();
    await tester.pump();
    expect(c.viewport.pan.x, 40);
    expect(c.viewport.pan.y, 30);

    final wheel = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(wheel.hover(const Offset(700, 500)));
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, -100)));
    await tester.pump();
    expect(find.text('110%'), findsOneWidget);
  });

  testWidgets('the demo graph shows three nodes that can be moved', (
    tester,
  ) async {
    await tester.pumpWidget(const DihuangStudio());
    expect(find.byType(NodeView), findsNWidgets(3));
    expect(find.text('Text'), findsOneWidget);
    expect(find.text('Number'), findsOneWidget);
    expect(find.text('Show'), findsOneWidget);

    final c = tester.widget<NodeCanvas>(find.byType(NodeCanvas)).controller;
    expect(c.editor!.graph.links, hasLength(2));
    final show = c.layouts.keys.last;
    final before = c.layouts[show]!.bounds;
    // Drag the Show node by its title bar.
    final g = await tester.startGesture(
      Offset(before.left + 60, before.top + 10),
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
}
