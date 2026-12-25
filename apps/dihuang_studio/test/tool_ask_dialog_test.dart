import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/tool_ask_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('names and arguments show what can\'t be seen in them', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ToolAskDialog(
          ask: const ToolAsk(
            server: ToolServer(
              id: 'a',
              name: 'Docs\n\u{e0041}',
              kind: 'other',
              address: 'https://example.com/mcp',
            ),
            tool: KnownTool(name: 'look\u3164', readOnly: false, digest: ''),
            args: {'q': 'hi\u{e0042}'},
            reasons: {ToolAskReason.changesThings},
            agent: 'n1\u200b',
          ),
          stop: null,
          onStop: () {},
        ),
      ),
    );
    expect(
      find.text(r'Use look\u3164 on Docs\u000a\u{e0041}?'),
      findsOneWidget,
    );
    expect(find.textContaining(r'hi\u{e0042}'), findsOneWidget);
    expect(find.textContaining(r'Node n1\u200b wants'), findsOneWidget);
  });
}
