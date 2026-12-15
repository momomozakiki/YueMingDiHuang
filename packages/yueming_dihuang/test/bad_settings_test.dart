import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'support.dart';

// Audit BUG-2: a graph file whose node settings have the wrong kind of value
// opens with problems listed (as the loader promises), but drawing the node
// then broke the canvas.
void main() {
  Map<String, Object?> file(
    Map<String, Object?> numberSettings,
    Map<String, Object?> textSettings,
  ) => {
    'format': graphFormatName,
    'version': graphFormatVersion,
    'id': 'gbadset0001',
    'next': {'node': 3, 'link': 1},
    'nodes': [
      {
        'id': 'n1',
        'type': 't.number',
        'typeVersion': 1,
        'pos': [0, 0],
        'settings': numberSettings,
      },
      {
        'id': 'n2',
        'type': 't.text',
        'typeVersion': 1,
        'pos': [0, 300],
        'settings': textSettings,
      },
    ],
    'links': <Object?>[],
  };

  Future<CanvasController> open(
    WidgetTester tester,
    Map<String, Object?> json,
  ) async {
    final loaded = graphFromJson(json, types());
    expect(loaded.problems, isNotEmpty);
    final c = CanvasController(
      prefs: const CanvasPrefs(),
      editor: GraphEditor(loaded.graph, types()),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: NodeCanvas(controller: c),
      ),
    );
    return c;
  }

  testWidgets('wrong kinds of values draw without breaking the canvas', (
    tester,
  ) async {
    await open(
      tester,
      file({'n': 'five', 'mode': 7, 'on': 'yes'}, {'value': 42}),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Number'), findsOneWidget);
    expect(find.text('Text'), findsOneWidget);
  });

  testWidgets('a wrong number shows as empty and the arrows set a good one', (
    tester,
  ) async {
    final c = await open(tester, file({'n': 'five'}, const {}));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('number-n-more')).first);
    await tester.pump();
    expect(c.editor!.graph.nodes['n1']!.settings['n'], isA<num>());
  });
}
