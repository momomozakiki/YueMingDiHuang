import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

void main() {
  testWidgets('the placeholder shows the graph format it will read', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: CanvasPlaceholder(),
      ),
    );
    expect(find.textContaining('yueming_dihuang.graph v1'), findsOneWidget);
  });
}
