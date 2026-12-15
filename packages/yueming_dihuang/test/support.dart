import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

/// Shared node types and helpers for the canvas widget tests.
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
  )
  ..register(
    NodeType(
      typeId: 't.log',
      title: 'Log',
      category: 'Tools',
      description: 'Passes anything through and writes it to the log.',
      inputs: const [SocketSpec('in', anySocketType)],
      outputs: const [SocketSpec('out', anySocketType)],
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
  bool minimap = false,
}) async {
  final editor = GraphEditor(Graph(), types());
  build(editor);
  final c = CanvasController(prefs: prefs, editor: editor);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: NodeCanvas(controller: c, showMinimap: minimap),
    ),
  );
  return Setup(editor, c);
}

/// Screen point of a canvas point (the view starts at 100%, no pan).
Offset s(double x, double y) => Offset(x, y);

/// One click. Time then runs past the double-click time, so the next
/// click is a click of its own.
Future<void> click(WidgetTester tester, Offset at) async {
  final g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
  await g.up();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Two clicks within the double-click time.
Future<void> doubleClick(WidgetTester tester, Offset at) async {
  for (var i = 0; i < 2; i++) {
    final g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump();
}

/// A right-click with the mouse.
Future<void> rightClick(WidgetTester tester, Offset at) async {
  final g = await tester.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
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
