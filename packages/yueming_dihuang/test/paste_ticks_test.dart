// Ticks in copied nodes: only text copied here may bring them along by itself.
import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'canvas_tools_test.dart' show FakeClipboard, ctrl, settle;
import 'support.dart' show click;

GraphEditor boxGraph() => GraphEditor(Graph(), coreNodeTypes())
  ..applyOne(
    AddNode(
      mcpBoxNodeTypeId,
      const CanvasPoint(100, 100),
      settings: {
        'server': 'docs',
        'tools': {'look': 'x' * 64},
      },
    ),
  );

List<int> ticks(CanvasController c) => [
  for (final n in c.editor!.graph.nodesInOrder)
    pickedTools(n.settings['tools']).length,
];

void main() {
  final outside = copyNodesText(boxGraph().graph, ['n1']);

  test('text from elsewhere is pasted with nothing ticked', () {
    final c = CanvasController(editor: boxGraph());
    expect(c.paste(outside), hasLength(1));
    expect(ticks(c), [1, 0]);
    c.undo();
    c.redo();
    expect(ticks(c), [1, 0]);
  });

  test('a copy made here and a duplicate keep their ticks', () {
    final c = CanvasController(editor: boxGraph())..select(['n1']);
    final first = c.copySelection();
    c.paste(first);
    c.select(['n1']);
    c.duplicate();
    expect(ticks(c), [1, 1, 1]);
    c.copySelection();
    // One made before the last one, in another graph now.
    c.attach(GraphEditor(Graph(), coreNodeTypes()));
    c.paste(first);
    expect(ticks(c), [1]);
  });

  test('the host is asked, and its answer counts only for the graph it was '
      'asked about', () async {
    final asked = <List<TickedTool>>[];
    var answer = Completer<bool>();
    final c = CanvasController(editor: boxGraph())
      ..askTicks = (ticks) {
        asked.add(ticks);
        return answer.future;
      };
    for (final keep in [true, false]) {
      final pasting = c.pasteAsking(outside);
      expect(ticks(c), hasLength(keep ? 1 : 2), reason: 'nothing yet');
      expect(await c.pasteAsking(outside), isNull, reason: 'one at a time');
      answer.complete(keep);
      expect(await pasting, hasLength(1));
      answer = Completer();
    }
    expect(ticks(c), [1, 1, 0]);
    expect(asked, hasLength(2));
    expect(
      (asked.first.single.server, asked.first.single.tool),
      ('docs', 'look'),
    );

    final other = GraphEditor(Graph(), coreNodeTypes());
    final late = c.pasteAsking(outside);
    c.attach(other);
    answer.complete(true);
    expect(await late, isNull);
    expect(other.graph.nodes, isEmpty);
    c.askTicks = null;
    expect(await c.pasteAsking(outside), hasLength(1));
    expect(ticks(c).last, 0);
  });

  testWidgets('Ctrl+V clears ticks from elsewhere too', (tester) async {
    final clip = FakeClipboard()..install(tester);
    clip.text = outside;
    final c = CanvasController(editor: boxGraph());
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: NodeCanvas(controller: c, showMinimap: false),
      ),
    );
    await click(tester, const Offset(600, 450));
    await ctrl(tester, LogicalKeyboardKey.keyV);
    await settle(tester);
    expect(ticks(c), [1, 0]);
  });
}
