import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'support.dart';

/// The run marks, the failure note and the Output node's text area.
void main() {
  Future<Setup> pumpRun(WidgetTester tester) async {
    final reg = NodeTypeRegistry();
    for (final t in agentNodeTypes()) {
      reg.register(t);
    }
    final editor = GraphEditor(Graph(), reg);
    add(editor, promptNodeTypeId, 0, 0); // n1
    add(editor, agentNodeTypeId, 300, 0); // n2
    add(editor, outputNodeTypeId, 600, 0); // n3
    final c = CanvasController(editor: editor);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: NodeCanvas(controller: c, showMinimap: false),
      ),
    );
    return Setup(editor, c);
  }

  String resultText(WidgetTester tester) => tester
      .widget<RichText>(
        find.descendant(
          of: find.byKey(const ValueKey('result-text-n3')),
          matching: find.byType(RichText),
        ),
      )
      .text
      .toPlainText();

  testWidgets('Output shows a hint before the first run', (tester) async {
    await pumpRun(tester);
    expect(find.byKey(const ValueKey('result-n3')), findsOneWidget);
    expect(resultText(tester), 'Run the graph to see the reply here.');
    expect(find.byKey(const ValueKey('copy-n3')), findsNothing);
    // No marks before a run.
    expect(find.byKey(const ValueKey('run-n2-running')), findsNothing);
  });

  testWidgets('streamed text and thinking show as they come', (tester) async {
    final t = await pumpRun(tester);
    t.c.setRunState('n2', const NodeRunState(NodeRunStatus.running));
    t.c.setRunState(
      'n3',
      const NodeRunState(NodeRunStatus.running, thinking: 'Hmm, a greeting.'),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('run-n2-running')), findsOneWidget);
    expect(resultText(tester), contains('Hmm, a greeting.'));

    t.c.setRunState(
      'n3',
      const NodeRunState(
        NodeRunStatus.running,
        thinking: 'Hmm, a greeting.',
        text: 'Hello there',
      ),
    );
    await tester.pump();
    expect(resultText(tester), contains('Hello there'));

    t.c.setRunState(
      'n3',
      const NodeRunState(
        NodeRunStatus.done,
        thinking: 'Hmm, a greeting.',
        text: 'Hello there, friend!',
      ),
    );
    t.c.setRunState('n2', const NodeRunState(NodeRunStatus.done));
    await tester.pump();
    expect(find.byKey(const ValueKey('run-n2-done')), findsOneWidget);
    expect(find.byKey(const ValueKey('run-n3-done')), findsOneWidget);
    // Thinking first and dimmer (italic), then the reply.
    final rich = tester.widget<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('result-text-n3')),
        matching: find.byType(RichText),
      ),
    );
    final spans = <TextSpan>[];
    rich.text.visitChildren((s) {
      if (s is TextSpan && (s.text ?? '').isNotEmpty) spans.add(s);
      return true;
    });
    expect(spans.first.text, startsWith('Hmm'));
    expect(spans.first.style?.fontStyle, FontStyle.italic);
    expect(spans.last.text, 'Hello there, friend!');
    expect(spans.last.style?.fontStyle, isNot(FontStyle.italic));
  });

  testWidgets('Copy puts the reply, not the thinking, on the clipboard', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    final t = await pumpRun(tester);
    t.c.setRunState(
      'n3',
      const NodeRunState(NodeRunStatus.done, thinking: 'x', text: 'The reply'),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('copy-n3')));
    await tester.pump();
    expect(copied, 'The reply');
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('a failure shows why: on the node and in Output', (tester) async {
    final t = await pumpRun(tester);
    t.c.setRunState(
      'n2',
      const NodeRunState(NodeRunStatus.failed, message: 'The key was refused.'),
    );
    t.c.setRunState(
      'n3',
      const NodeRunState(NodeRunStatus.failed, message: 'The key was refused.'),
    );
    t.c.setRunState('n1', const NodeRunState(NodeRunStatus.done));
    await tester.pump();
    expect(find.byKey(const ValueKey('run-n2-failed')), findsOneWidget);
    final note = find.byKey(const ValueKey('run-note-n2'));
    expect(note, findsOneWidget);
    expect(
      find.descendant(of: note, matching: find.text('The key was refused.')),
      findsOneWidget,
    );
    // The note sits under the node's box, not over its body.
    final node = tester.getRect(find.byKey(const ValueKey('node-n2')));
    expect(tester.getRect(note).top, greaterThan(node.bottom));
    expect(resultText(tester), contains('The key was refused.'));
    // A node that finished has no note.
    expect(find.byKey(const ValueKey('run-note-n1')), findsNothing);
  });

  testWidgets('clearing run states takes the marks away', (tester) async {
    final t = await pumpRun(tester);
    t.c.setRunState('n2', const NodeRunState(NodeRunStatus.stopped));
    await tester.pump();
    expect(find.byKey(const ValueKey('run-n2-stopped')), findsOneWidget);
    t.c.clearRunStates();
    await tester.pump();
    expect(find.byKey(const ValueKey('run-n2-stopped')), findsNothing);
  });

  testWidgets('a drag in the text area does not move the node', (tester) async {
    final t = await pumpRun(tester);
    final area = t.c.layouts['n3']!.result!.center;
    final before = t.pos('n3');
    await drag(tester, Offset(area.x, area.y), const Offset(60, 40));
    expect(t.pos('n3'), before);
    // The title still moves it.
    final title = t.c.layouts['n3']!.title.center;
    await drag(tester, Offset(title.x, title.y), const Offset(60, 0));
    expect(t.pos('n3'), CanvasPoint(before.x + 60, before.y));
  });

  testWidgets('a long reply scrolls and follows the end', (tester) async {
    final t = await pumpRun(tester);
    final long = List.generate(60, (i) => 'line $i').join('\n');
    t.c.setRunState('n3', const NodeRunState(NodeRunStatus.running));
    await tester.pump();
    t.c.setRunState('n3', NodeRunState(NodeRunStatus.running, text: long));
    await tester.pump();
    await tester.pump();
    final scroll = tester.widget<SingleChildScrollView>(
      find.descendant(
        of: find.byKey(const ValueKey('result-n3')),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    final p = scroll.controller!.position;
    expect(p.maxScrollExtent, greaterThan(0));
    expect(p.pixels, p.maxScrollExtent);
  });
}
