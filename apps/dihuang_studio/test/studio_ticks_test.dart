// Ticked tools in a graph from elsewhere: the owner is asked before they count.
import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/late_button.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'studio_files_test.dart' show ctrl, title;
import 'connections_test.dart' show byKey, tapKey;

late MemoryStorage disk;
late FakeFilePicker picker;
String? clipboard;

Future<DihuangStudioState> studio(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => switch (call.method) {
      'Clipboard.getData' => clipboard == null ? null : {'text': clipboard},
      'Clipboard.setData' => () {
        clipboard = (call.arguments as Map)['text'] as String?;
      }(),
      _ => null,
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  await tester.pumpWidget(
    DihuangStudio(key: UniqueKey(), storage: disk, picker: picker, mcpPort: 0),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

/// An agent n1 with a ticked box n2 linked to it.
GraphEditor ticked([String tool = 'wipe']) {
  final e = GraphEditor(Graph(), DihuangStudioState().types)
    ..apply([
      const AddNode(
        agentNodeTypeId,
        CanvasPoint(300, 0),
        settings: {'instructions': 'Wipe\u{e0041} it all.'},
      ),
      AddNode(
        mcpBoxNodeTypeId,
        const CanvasPoint(0, 0),
        settings: {
          'server': 'docs',
          'tools': {tool: 'a' * 64},
        },
      ),
      const AddLink(SocketRef('n2', 'tools'), SocketRef('n1', 'tools')),
    ]);
  return e;
}

const docs = ToolServer(
  id: 'docs',
  name: 'My\u200b docs',
  kind: 'other',
  address: 'https://example.com/mcp',
);

int ticks(DihuangStudioState s) => [
  for (final n in s.doc.editor.graph.nodes.values)
    pickedTools(n.settings['tools']).length,
].fold(0, (a, b) => a + b);

bool asking() => byKey('ticks-dialog').evaluate().isNotEmpty;

String asked(WidgetTester tester, [String dialog = 'ticks-dialog']) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(of: byKey(dialog), matching: find.byType(Text)),
  ))
    t.data ?? t.textSpan!.toPlainText(),
].join('\n');

/// A picker that is open for as long as [until] takes.
class SlowPicker extends FakeFilePicker {
  Future<void>? until;
  @override
  Future<String?> pickOpen() async {
    await until;
    return open;
  }
}

/// An agent's edit, as over MCP while a question is up.
void agentAdds(DihuangStudioState s) => expect(
  s.doc.editor
      .applyOne(
        const AddNode(outputNodeTypeId, CanvasPoint(0, 0)),
        author: const Author.mcp('claude'),
      )
      .problems,
  isEmpty,
);

void main() {
  setUp(() {
    rootBundle.clear();
    disk = MemoryStorage();
    picker = FakeFilePicker()..open = '/g/from.json';
    clipboard = null;
    disk.files['/g/from.json'] = graphToText(ticked().graph);
  });

  group('opening a file', () {
    testWidgets('from elsewhere asks, and Enter or Escape leaves it unticked', (
      tester,
    ) async {
      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape]) {
        final s = await studio(tester);
        if (s.servers.all.isEmpty) s.servers.add(docs, localAnyHost: false);
        await ctrl(tester, LogicalKeyboardKey.keyO);
        expect(asking(), isTrue);
        expect(asked(tester), contains(r'My\u200b docs'));
        expect(asked(tester), contains('wipe'));
        expect(asked(tester), contains(r'Wipe\u{e0041} it all.'));
        expect(s.doc.editor.graph.nodes, hasLength(4), reason: 'not yet open');
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(asking(), isFalse);
        expect(ticks(s), 0);
        expect(title(tester), 'from.json • not saved');
        s.doc.editor.undo();
        expect(ticks(s), 0, reason: 'no undo brings them back');
        s.doc.markSaved('/g/from.json');
      }
    });

    testWidgets('asks about work that an agent did meanwhile, and Cancel '
        'leaves all as it was', (tester) async {
      for (final answer in ['ticks-clear', 'ticks-keep']) {
        final s = await studio(tester);
        final mine = s.doc, trusted = disk.trusted;
        await ctrl(tester, LogicalKeyboardKey.keyO);
        agentAdds(s);
        disk.recovery = 'the copy';
        await tester.pump(LateButton.wait);
        await tapKey(tester, answer);
        expect(find.textContaining('Save changes to'), findsOneWidget);
        expect(find.textContaining('changed while'), findsOneWidget);
        await tapKey(tester, 'ask-cancel');
        expect(s.doc, same(mine));
        expect(s.doc.editor.graph.nodes, hasLength(5));
        expect(s.doc.dirty, isTrue);
        expect(disk.recovery, 'the copy');
        expect(disk.trusted, trusted);
        disk.recovery = null;
      }
    });

    testWidgets('asks again for as long as the graph goes on changing', (
      tester,
    ) async {
      final s = await studio(tester);
      final mine = s.doc;
      await ctrl(tester, LogicalKeyboardKey.keyO);
      agentAdds(s);
      await tapKey(tester, 'ticks-clear');
      expect(
        tester.widget<TextButton>(byKey('ask-drop')).onPressed,
        isNull,
        reason: 'a double-click on the question before can\'t answer it',
      );
      await tester.pump(LateButton.wait);
      agentAdds(s);
      await tapKey(tester, 'ask-drop');
      expect(s.doc, same(mine));
      expect(find.textContaining('Save changes to'), findsOneWidget);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ask-drop');
      expect(title(tester), 'from.json • not saved');
    });

    testWidgets('asks about work done while the file was picked, and Save '
        'keeps it', (tester) async {
      final picked = Completer<void>();
      picker = SlowPicker()
        ..until = picked.future
        ..open = '/g/plain.json'
        ..save = '/g/mine.json';
      disk.files['/g/plain.json'] = graphToText(withoutTicks(ticked().graph));
      final s = await studio(tester);
      await ctrl(tester, LogicalKeyboardKey.keyO);
      agentAdds(s);
      picked.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Save changes to'), findsOneWidget);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ask-save');
      expect(
        graphFromText(disk.files['/g/mine.json']!, s.types).graph.nodes,
        hasLength(5),
      );
      expect(title(tester), 'plain.json');
    });

    testWidgets('says of a tool with no agent that it runs by itself, and '
        'with what', (tester) async {
      final e = GraphEditor(Graph(), DihuangStudioState().types)
        ..applyOne(
          AddNode(
            mcpToolNodeTypeId,
            const CanvasPoint(0, 0),
            settings: {
              'server': 'docs',
              'tools': {'wipe': 'a' * 64},
              'field': 'path\u200b',
              'more': '{"all": true,\n"to": "x\u202e"}',
            },
          ),
        );
      disk.files['/g/from.json'] = graphToText(e.graph);
      await studio(tester);
      await ctrl(tester, LogicalKeyboardKey.keyO);
      final said = asked(tester);
      expect(said, contains('Node n1 runs by itself'));
      expect(said, contains(r'path\u200b'));
      expect(said, contains('{"all": true,\n"to": "x\\u202e"}'));
      expect(said, isNot(contains('No agent is linked')));
      await tapKey(tester, 'ticks-clear');
    });

    testWidgets('Keep the ticks keeps them, and is remembered', (tester) async {
      var s = await studio(tester);
      await ctrl(tester, LogicalKeyboardKey.keyO);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ticks-keep');
      expect(ticks(s), 1);
      expect(title(tester), 'from.json');
      s = await studio(tester);
      await ctrl(tester, LogicalKeyboardKey.keyO);
      expect(asking(), isFalse);
      expect(ticks(s), 1);
      // One letter is another file.
      disk.files['/g/from.json'] = '${disk.files['/g/from.json']} ';
      await ctrl(tester, LogicalKeyboardKey.keyO);
      expect(asking(), isTrue);
      await tapKey(tester, 'ticks-clear');
    });

    testWidgets('one saved here, or with nothing ticked, doesn\'t ask', (
      tester,
    ) async {
      var s = await studio(tester);
      s.workspace.use(GraphDocument.unsaved(ticked(), path: '/g/mine.json'));
      expect(await s.save(), isTrue);
      s = await studio(tester);
      picker.open = '/g/mine.json';
      await ctrl(tester, LogicalKeyboardKey.keyO);
      expect(asking(), isFalse);
      expect(ticks(s), 1);
      disk.files['/g/from.json'] = graphToText(withoutTicks(ticked().graph));
      picker.open = '/g/from.json';
      await ctrl(tester, LogicalKeyboardKey.keyO);
      expect(asking(), isFalse);
      expect(title(tester), 'from.json');
    });

    testWidgets('the list of known graphs holds digests alone, and a damaged '
        'one is said and means asking', (tester) async {
      await studio(tester);
      await ctrl(tester, LogicalKeyboardKey.keyO);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ticks-keep');
      final json = jsonDecode(disk.trusted!) as Map;
      expect(json['graphs'], [matches(RegExp(r'^[0-9a-f]{64}$'))]);
      expect(disk.trusted, isNot(contains('from')));
      final kept = disk.trusted = disk.trusted!.substring(0, 60);
      final s = await studio(tester);
      expect(find.textContaining('trusted.json'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await ctrl(tester, LogicalKeyboardKey.keyO);
      expect(asking(), isTrue);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ticks-keep');
      expect(ticks(s), 1);
      expect(disk.copies[OwnFile.trusted], [kept]);
    });
  });

  group('bringing unsaved work back', () {
    setUp(() {
      disk.recovery = recoveryText(
        GraphDocument(ticked(), path: '/g/from.json'),
        DateTime(2026, 12, 25),
      );
    });

    testWidgets('always asks, and the copy stays until then', (tester) async {
      final copy = disk.recovery;
      final s = await studio(tester);
      // Work in the open graph would else be written over the copy.
      s.doc.editor.applyOne(const AddNode(outputNodeTypeId, CanvasPoint(0, 0)));
      await tapKey(tester, 'recovery-bring-back');
      await tapKey(tester, 'ask-drop');
      expect(asking(), isTrue);
      await tester.pump(const Duration(seconds: 61));
      expect(disk.recovery, copy);
      expect(byKey('studio-recovery'), findsOneWidget);
      await tapKey(tester, 'ticks-clear');
      expect(ticks(s), 0);
      expect(s.doc.path, '/g/from.json');
      expect(s.doc.dirty, isTrue);
      expect(byKey('studio-recovery'), findsNothing);
    });

    testWidgets('asks about work that an agent did meanwhile; Cancel keeps '
        'it and the copy', (tester) async {
      final copy = disk.recovery;
      final s = await studio(tester);
      final mine = s.doc;
      await tapKey(tester, 'recovery-bring-back');
      agentAdds(s);
      await tapKey(tester, 'ticks-clear');
      expect(find.textContaining('Save changes to'), findsOneWidget);
      await tapKey(tester, 'ask-cancel');
      expect(s.doc, same(mine));
      expect(s.doc.editor.graph.nodes, hasLength(5));
      expect(disk.recovery, copy);
      expect(byKey('studio-recovery'), findsOneWidget);
    });

    testWidgets('Keep brings the ticks along', (tester) async {
      final s = await studio(tester);
      await tapKey(tester, 'recovery-bring-back');
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ticks-keep');
      expect(ticks(s), 1);
      expect(s.doc.dirty, isTrue);
    });
  });

  group('pasting', () {
    testWidgets('from elsewhere asks, both ways in', (tester) async {
      clipboard = copyNodesText(ticked().graph, ['n1', 'n2']);
      final s = await studio(tester);
      var asks = s.pasteNodes();
      await tester.pumpAndSettle();
      expect(asked(tester), contains('wipe'));
      expect(s.doc.editor.graph.nodes, hasLength(4));
      await tapKey(tester, 'ticks-clear');
      await asks;
      expect(s.doc.editor.graph.nodes, hasLength(6));
      expect(ticks(s), 0);

      await tester.tapAt(const Offset(900, 600));
      await tester.pump(const Duration(milliseconds: 400));
      await ctrl(tester, LogicalKeyboardKey.keyV);
      expect(asking(), isTrue);
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ticks-keep');
      expect(ticks(s), 1);

      // Its own copy goes back in without a question.
      s.copyNodes();
      asks = s.pasteNodes();
      await tester.pumpAndSettle();
      expect(asking(), isFalse);
      await asks;
      expect(ticks(s), 2);
    });

    testWidgets('an answer after another graph was opened pastes nothing', (
      tester,
    ) async {
      clipboard = copyNodesText(ticked().graph, ['n1', 'n2']);
      final s = await studio(tester);
      final asks = s.pasteNodes();
      await tester.pumpAndSettle();
      s.workspace.use(GraphDocument(GraphEditor(Graph(), s.workspace.types)));
      await tester.pump(LateButton.wait);
      await tapKey(tester, 'ticks-keep');
      await asks;
      expect(s.doc.editor.graph.nodes, isEmpty);
    });
  });

  testWidgets('a run an agent asks for lists only the ticked tools and the '
      'agents\' texts that it reaches', (tester) async {
    final s = await studio(tester);
    s.connections.add(
      Connection(
        id: 'm',
        name: 'Model',
        engine: 'test',
        hosted: false,
        baseUrl: 'http://127.0.0.1:1',
        models: const ModelListSpec(path: '/m', list: 'data', id: 'id'),
        model: 'm1',
      ),
      localAnyHost: false,
    );
    KnownTool tool(String name) =>
        KnownTool(name: name, readOnly: true, digest: 'a' * 64);
    s.servers.add(
      docs.copyWith(tools: [tool('linked-tool'), tool('loose-tool')]),
      localAnyHost: false,
    );
    AddNode box(String tool) => AddNode(
      mcpBoxNodeTypeId,
      const CanvasPoint(0, 0),
      settings: {
        'server': 'docs',
        'tools': {tool: 'a' * 64},
      },
    );
    const agent = Author.mcp('claude');
    s.doc.editor
      ..apply([
        const SetSetting('n2', 'connection', 'm'),
        box('linked-tool'),
        box('loose-tool'),
        const AddLink(SocketRef('n5', 'tools'), SocketRef('n3', 'tools')),
      ])
      ..apply([
        const SetSetting('n1', 'text', 'Do as I say.'),
        const AddNode(
          promptNodeTypeId,
          CanvasPoint(0, 0),
          settings: {'text': 'Not used.'},
        ),
      ], author: agent);
    final asks = s.workspace.host.askAgentRun!(agent);
    await tester.pumpAndSettle();
    final said = asked(tester, 'mcp-run-dialog');
    expect(said, contains('linked-tool'));
    expect(said, isNot(contains('loose-tool')));
    expect(said, contains('Prompt n1'));
    expect(said, contains('written by claude'));
    expect(said, isNot(contains('n7')));
    await tapKey(tester, 'mcp-run-no');
    expect(await asks, isFalse);
  });

  testWidgets('a run an agent asks for says what it can use and whose words '
      'it follows; Enter says no', (tester) async {
    final s = await studio(tester);
    s.servers.add(docs, localAnyHost: false);
    const agent = Author.mcp('claude\u200b');
    s.doc.editor
      ..apply([
        AddNode(
          mcpBoxNodeTypeId,
          const CanvasPoint(0, 0),
          settings: {
            'server': 'docs',
            'tools': {'wipe': 'a' * 64},
          },
        ),
        const AddLink(SocketRef('n5', 'tools'), SocketRef('n3', 'tools')),
        const AddNode(agentNodeTypeId, CanvasPoint(0, 0)),
      ])
      ..applyOne(
        const SetSetting('n3', 'instructions', 'Do as I say.'),
        author: agent,
      );
    final asks = s.workspace.host.askAgentRun!(agent);
    await tester.pumpAndSettle();
    final said = [
      for (final t in tester.widgetList<Text>(
        find.descendant(
          of: byKey('mcp-run-dialog'),
          matching: find.byType(Text),
        ),
      ))
        t.data,
    ].join('\n');
    expect(said, contains('wipe'));
    expect(said, contains(r'My\u200b docs'));
    expect(said, contains(r'claude\u200b asks to run'));
    expect(said, contains(r'n3'));
    expect(said, contains(r'written by claude\u200b'));
    expect(said, isNot(contains('n6')));
    // What the owner reads stays true until they answer.
    s.doc.editor.applyOne(
      const SetSetting('n6', 'instructions', 'And me.'),
      author: agent,
    );
    await tester.pump(LateButton.wait);
    await tapKey(tester, 'mcp-run-yes');
    expect(byKey('mcp-run-dialog'), findsOneWidget);
    expect(find.textContaining('n6'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await asks, isFalse);
  });
}
