import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'support.dart';

const options = [
  ConnectionOption('cloud', 'Cloud service', detail: 'model-a · https://x'),
  ConnectionOption('local', 'Local engine', detail: 'model-b · http://y'),
];

Future<(Setup, List<int>)> pumpPicker(
  WidgetTester tester, {
  List<ConnectionOption> connections = options,
  String? value,
}) async {
  final editor = GraphEditor(Graph(), types()..register(connectionNodeType()));
  add(editor, connectionNodeTypeId, 100, 100);
  if (value != null) {
    editor.applyOne(SetSetting('n1', 'connection', value));
  }
  final c = CanvasController(editor: editor)..connectionOptions = connections;
  final managed = <int>[];
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: NodeCanvas(
        controller: c,
        showMinimap: false,
        onManageConnections: () => managed.add(1),
      ),
    ),
  );
  return (Setup(editor, c), managed);
}

Finder shown(String text) => find.descendant(
  of: find.byKey(const ValueKey('setting-n1-connection')),
  matching: find.text(text),
);

Object? value(Setup t) => t.graph.nodes['n1']!.settings['connection'];

Future<void> tapKey(WidgetTester tester, String key) async {
  await click(tester, tester.getCenter(find.byKey(ValueKey(key))));
}

void main() {
  testWidgets('shows none, a name, or the id as missing', (tester) async {
    var (t, _) = await pumpPicker(tester);
    expect(shown('none'), findsOneWidget);
    (t, _) = await pumpPicker(tester, value: 'local');
    expect(shown('Local engine'), findsOneWidget);
    (t, _) = await pumpPicker(tester, value: 'gone');
    expect(shown('missing: gone'), findsOneWidget);
    expect(value(t), 'gone', reason: 'the graph keeps the id as it was');
  });

  testWidgets('the arrows swap the connection in one click, undoably', (
    tester,
  ) async {
    final (t, _) = await pumpPicker(tester, value: 'cloud');
    await tapKey(tester, 'connection-connection-more');
    expect(value(t), 'local');
    expect(shown('Local engine'), findsOneWidget);
    await tapKey(tester, 'connection-connection-more');
    expect(value(t), 'cloud', reason: 'it wraps round');
    await tapKey(tester, 'connection-connection-less');
    expect(value(t), 'local');
    t.c.undo();
    await tester.pump();
    expect(value(t), 'cloud');
  });

  testWidgets('a click on the name opens the list; a pick sets it', (
    tester,
  ) async {
    final (t, _) = await pumpPicker(tester, value: 'cloud');
    await tapKey(tester, 'connection-connection-open');
    final picker = find.byKey(const ValueKey('dihuang-connection-picker'));
    expect(picker, findsOneWidget);
    expect(
      find.descendant(of: picker, matching: find.text('model-a · https://x')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('picker-cloud')),
        matching: find.text('✓'),
      ),
      findsOneWidget,
    );
    // The list opens just under the setting row.
    final row = tester.getRect(
      find.byKey(const ValueKey('setting-n1-connection')),
    );
    expect(tester.getTopLeft(picker).dy, closeTo(row.bottom, 4));

    await tapKey(tester, 'picker-local');
    expect(value(t), 'local');
    expect(picker, findsNothing);
    expect(t.editor.undoLabel, 'Change connection');
  });

  testWidgets('Escape or a click outside closes the list unchanged', (
    tester,
  ) async {
    final (t, _) = await pumpPicker(tester, value: 'cloud');
    final picker = find.byKey(const ValueKey('dihuang-connection-picker'));
    await tapKey(tester, 'connection-connection-open');
    await press(tester, LogicalKeyboardKey.escape);
    expect(picker, findsNothing);
    await tapKey(tester, 'connection-connection-open');
    await click(tester, const Offset(700, 500));
    expect(picker, findsNothing);
    expect(value(t), 'cloud');
  });

  testWidgets('with no connections it says where to add one', (tester) async {
    final (t, managed) = await pumpPicker(tester, connections: const []);
    await tapKey(tester, 'connection-connection-more');
    expect(value(t), isNull, reason: 'nothing to step to');
    await tapKey(tester, 'connection-connection-open');
    expect(find.byKey(const ValueKey('picker-empty')), findsOneWidget);
    await tapKey(tester, 'picker-manage');
    expect(managed, [1]);
    expect(
      find.byKey(const ValueKey('dihuang-connection-picker')),
      findsNothing,
    );
  });

  testWidgets('new connections reach nodes already on the canvas', (
    tester,
  ) async {
    final (t, _) = await pumpPicker(
      tester,
      connections: const [],
      value: 'local',
    );
    expect(shown('missing: local'), findsOneWidget);
    t.c.connectionOptions = options;
    await tester.pump();
    expect(shown('Local engine'), findsOneWidget);
  });
}
