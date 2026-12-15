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
      const Offset(300, 300),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(40, 30));
    await g.up();
    await tester.pump();
    expect(c.viewport.pan.x, 40);
    expect(c.viewport.pan.y, 30);

    final wheel = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(wheel.hover(const Offset(300, 300)));
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, -100)));
    await tester.pump();
    expect(find.text('110%'), findsOneWidget);
  });
}
