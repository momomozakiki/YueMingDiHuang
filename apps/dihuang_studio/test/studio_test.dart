import 'package:dihuang_studio/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the studio opens on the canvas placeholder', (tester) async {
    await tester.pumpWidget(const DihuangStudio());
    expect(find.textContaining('Canvas comes in stage 1b'), findsOneWidget);
  });
}
