import 'dart:convert';
import 'dart:ui' show AppExitResponse;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/demo.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/settings_page.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'menu.dart';

late MemoryStorage disk;
late FakeFilePicker picker;

Future<DihuangStudioState> studio(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(DihuangStudio(storage: disk, picker: picker));
  await tester.pump();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

String title(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('studio-title'))).data!;

Future<void> ctrl(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

final settingsList = find
    .descendant(
      of: find.byKey(const ValueKey('settings-list')),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void addNode(DihuangStudioState s) =>
    s.doc.editor.applyOne(const AddNode('demo.show', CanvasPoint(600, 400)));

/// A graph file with one Text node at (10, 20).
String oneNodeFile() {
  final e = GraphEditor(Graph(), demoTypes())
    ..applyOne(const AddNode('demo.text', CanvasPoint(10, 20)));
  return graphToText(e.graph);
}

void main() {
  setUp(() {
    disk = MemoryStorage();
    picker = FakeFilePicker();
  });

  group('save and open', () {
    testWidgets('a change marks it not saved; Ctrl+S asks where once, then '
        'saves in place', (tester) async {
      final s = await studio(tester);
      expect(title(tester), 'Untitled');
      addNode(s);
      await tester.pump();
      expect(title(tester), 'Untitled • not saved');

      picker.save = r'C:\graphs\first.json';
      await ctrl(tester, LogicalKeyboardKey.keyS);
      expect(picker.lastSuggested, 'Untitled.json');
      expect(title(tester), 'first.json');
      final saved = graphFromText(
        disk.files[r'C:\graphs\first.json']!,
        s.types,
      );
      expect(saved.graph.nodes, hasLength(5));

      picker.lastSuggested = null;
      s.doc.editor.undo();
      await tester.pump();
      expect(title(tester), 'first.json • not saved');
      await ctrl(tester, LogicalKeyboardKey.keyS);
      expect(picker.lastSuggested, isNull);
      expect(title(tester), 'first.json');
      expect(
        graphFromText(
          disk.files[r'C:\graphs\first.json']!,
          s.types,
        ).graph.nodes,
        hasLength(4),
      );
    });

    testWidgets('a cancelled save dialog changes nothing; Save as asks '
        'again', (tester) async {
      final s = await studio(tester);
      addNode(s);
      await tester.pump();
      await tapMenu(tester, 'studio-save');
      expect(disk.files, isEmpty);
      expect(title(tester), 'Untitled • not saved');
      picker.save = '/g/a.json';
      await tapMenu(tester, 'studio-save');
      picker.save = '/g/b.json';
      await ctrl(tester, LogicalKeyboardKey.keyS, shift: true);
      expect(picker.lastSuggested, 'a.json');
      expect(disk.files.keys, ['/g/a.json', '/g/b.json']);
      expect(title(tester), 'b.json');
    });

    testWidgets('Ctrl+O opens a file in place of the graph', (tester) async {
      final s = await studio(tester);
      disk.files['/g/one.json'] = oneNodeFile();
      picker.open = '/g/one.json';
      await ctrl(tester, LogicalKeyboardKey.keyO);
      expect(title(tester), 'one.json');
      expect(s.doc.editor.graph.nodes, hasLength(1));
      expect(s.canvas.editor, same(s.doc.editor));
      expect(find.byType(NodeView), findsOneWidget);
      // A fresh undo history.
      expect(s.doc.editor.canUndo, isFalse);
    });

    testWidgets('with unsaved changes it asks first: Cancel keeps them, '
        'Don\'t save drops them, Save saves first', (tester) async {
      final s = await studio(tester);
      disk.files['/g/one.json'] = oneNodeFile();
      picker.open = '/g/one.json';
      addNode(s);
      await tester.pump();

      await tapMenu(tester, 'studio-open');
      expect(find.text('Save changes to Untitled?'), findsOneWidget);
      await tapKey(tester, 'ask-cancel');
      expect(s.doc.editor.graph.nodes, hasLength(5));

      await tapMenu(tester, 'studio-open');
      await tapKey(tester, 'ask-drop');
      expect(title(tester), 'one.json');

      s.doc.editor.applyOne(const AddNode('demo.show', CanvasPoint(0, 300)));
      await tester.pump();
      await tapMenu(tester, 'studio-new');
      await tapKey(tester, 'ask-save');
      expect(
        graphFromText(disk.files['/g/one.json']!, s.types).graph.nodes,
        hasLength(2),
      );
      expect(title(tester), 'Untitled');
      // New starts on the starter graph again, with nothing to undo.
      expect(s.doc.editor.graph.nodes, hasLength(4));
      expect(s.doc.editor.canUndo, isFalse);
    });

    testWidgets('a file that is not a graph says why and keeps the graph', (
      tester,
    ) async {
      final s = await studio(tester);
      disk.files['/g/bad.json'] = '{"hello": 1}';
      picker.open = '/g/bad.json';
      await tapMenu(tester, 'studio-open');
      expect(find.text('Couldn\'t open bad.json'), findsOneWidget);
      expect(find.textContaining('not a'), findsOneWidget);
      expect(s.doc.editor.graph.nodes, hasLength(4));
    });

    testWidgets('a file with problems opens and lists them', (tester) async {
      final s = await studio(tester);
      final json = jsonDecode(oneNodeFile()) as Map<String, Object?>;
      json['links'] = [
        {
          'id': 'l9',
          'from': ['n1', 'text'],
          'to': ['gone', 'text'],
        },
      ];
      disk.files['/g/odd.json'] = jsonEncode(json);
      picker.open = '/g/odd.json';
      await tapMenu(tester, 'studio-open');
      expect(find.text('Opened with 1 problem'), findsOneWidget);
      expect(s.doc.editor.graph.nodes, hasLength(1));
      expect(s.doc.editor.graph.links, isEmpty);
    });
  });

  group('closing the app', () {
    testWidgets('with unsaved changes it asks; Cancel keeps the app open, '
        'Don\'t save closes and drops the recovery copy', (tester) async {
      final s = await studio(tester);
      final clean = await tester.binding.handleRequestAppExit();
      expect(clean, AppExitResponse.exit);

      addNode(s);
      await tester.pump(const Duration(seconds: 31));
      expect(disk.recovery, isNotNull);
      var answer = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      await tapKey(tester, 'ask-cancel');
      expect(await answer, AppExitResponse.cancel);
      expect(disk.recovery, isNotNull);

      answer = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      await tapKey(tester, 'ask-drop');
      expect(await answer, AppExitResponse.exit);
      expect(disk.recovery, isNull);
    });
  });

  group('recovery copy', () {
    testWidgets('written 30 s after a change, gone after saving', (
      tester,
    ) async {
      final s = await studio(tester);
      addNode(s);
      await tester.pump(const Duration(seconds: 29));
      expect(disk.recovery, isNull);
      await tester.pump(const Duration(seconds: 2));
      final r = readRecovery(disk.recovery, s.types)!;
      expect(r.load.graph.nodes, hasLength(5));
      expect(r.path, isNull);
      picker.save = '/g/a.json';
      await ctrl(tester, LogicalKeyboardKey.keyS);
      expect(disk.recovery, isNull);
    });

    testWidgets('the settings change the wait or turn it off', (tester) async {
      final s = await studio(tester);
      s.settings.change('files.autosave_seconds', 5, author: Author.owner);
      addNode(s);
      await tester.pump(const Duration(seconds: 6));
      expect(disk.recoveryWrites, 1);
      s.settings.change('files.autosave', false, author: Author.owner);
      addNode(s);
      await tester.pump(const Duration(seconds: 60));
      expect(disk.recoveryWrites, 1);
    });

    testWidgets('found at start: Bring it back opens it unsaved', (
      tester,
    ) async {
      final e = GraphEditor(Graph(), demoTypes())
        ..applyOne(const AddNode('demo.number', CanvasPoint(0, 0)));
      disk.recovery = recoveryText(
        GraphDocument(e, path: r'C:\g\work.json'),
        DateTime(2026, 12, 15, 9, 5),
      );
      final s = await studio(tester);
      expect(find.byKey(const ValueKey('studio-recovery')), findsOneWidget);
      expect(
        find.textContaining('work.json from 2026-12-15 09:05'),
        findsOneWidget,
      );
      await tapKey(tester, 'recovery-bring-back');
      expect(find.byKey(const ValueKey('studio-recovery')), findsNothing);
      expect(s.doc.editor.graph.nodes.values.single.typeId, 'demo.number');
      expect(title(tester), 'work.json • not saved');
      // Saving goes to the file it belonged to, without asking.
      await ctrl(tester, LogicalKeyboardKey.keyS);
      expect(disk.files.keys, [r'C:\g\work.json']);
    });

    testWidgets('Discard deletes it', (tester) async {
      disk.recovery = recoveryText(
        GraphDocument(GraphEditor(Graph(), demoTypes())),
        DateTime(2026, 12, 15),
      );
      final s = await studio(tester);
      await tapKey(tester, 'recovery-discard');
      expect(disk.recovery, isNull);
      expect(s.doc.editor.graph.nodes, hasLength(4));
    });
  });

  group('settings', () {
    testWidgets('saved settings load at start and reach the canvas', (
      tester,
    ) async {
      final saved = SettingsStore(coreSettings)
        ..change('canvas.grid_spacing', 40, author: Author.owner);
      disk.settings = jsonEncode(saved.stateToJson());
      final s = await studio(tester);
      expect(s.canvas.prefs.gridSpacing, 40);
      expect(s.settings.log, hasLength(1));
    });

    testWidgets('every setting is in one side-menu section; a typed value '
        'applies, is saved and logged; a value out of limits is refused; '
        'Reset', (tester) async {
      final s = await studio(tester);
      await tapMenu(tester, 'studio-settings');
      for (final d in coreSettings) {
        final section = sectionFor(d.key);
        expect(
          find.byKey(ValueKey('settings-nav-${section.id}')),
          findsOneWidget,
          reason: d.key,
        );
        await tapKey(tester, 'settings-nav-${section.id}');
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('setting-${d.key}')),
          100,
          scrollable: settingsList,
        );
      }
      await tapKey(tester, 'settings-nav-canvas');
      final field = find.descendant(
        of: find.byKey(const ValueKey('value-canvas.grid_spacing')),
        matching: find.byType(EditableText),
      );
      await tester.scrollUntilVisible(field, 100, scrollable: settingsList);
      await tester.enterText(field, '30');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(s.settings.value('canvas.grid_spacing'), 30);
      expect(s.canvas.prefs.gridSpacing, 30);
      expect((jsonDecode(disk.settings!) as Map)['values'], {
        'canvas.grid_spacing': 30,
      });
      await tester.enterText(field, '3');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('error-canvas.grid_spacing')),
        findsOneWidget,
      );
      expect(s.settings.value('canvas.grid_spacing'), 30);

      await tester.ensureVisible(
        find.byKey(const ValueKey('reset-canvas.grid_spacing')),
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'reset-canvas.grid_spacing');
      expect(s.settings.value('canvas.grid_spacing'), 20);

      await tapKey(tester, 'settings-nav-log');
      expect(find.text('Grid spacing: 20 to 30'), findsOneWidget);
      expect(find.text('Grid spacing: reset to 20'), findsOneWidget);
    });

    testWidgets('turning the minimap off hides it on the canvas', (
      tester,
    ) async {
      final s = await studio(tester);
      expect(find.byKey(const ValueKey('dihuang-minimap')), findsOneWidget);
      await tapMenu(tester, 'studio-settings');
      await tapKey(tester, 'settings-nav-canvas');
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('value-canvas.minimap')),
        100,
        scrollable: settingsList,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('value-canvas.minimap')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('value-canvas.minimap')));
      await tester.pumpAndSettle();
      expect(s.canvas.prefs.minimap, isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dihuang-minimap')), findsNothing);
    });

    testWidgets('an agent\'s looser safety value waits on the page for '
        'Approve or Reject', (tester) async {
      final store = SettingsStore([
        const SettingDef.number(
          'builder.max_agents',
          group: SettingGroup.safety,
          defaultValue: 10,
          min: 1,
          max: 100,
          description: 'Agent nodes a builder may add in one build.',
        ),
      ]);
      const agent = Author.mcp('claude-desktop');
      store.propose('builder.max_agents', 20, author: agent, reason: 'test');
      store.propose('builder.max_agents', 30, author: agent);
      await tester.pumpWidget(
        MaterialAppForTest(child: SettingsPage(store: store)),
      );
      // Open approvals come first, whatever section was shown last.
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('settings-section-title')))
            .data,
        'Approvals',
      );
      expect(
        find.byKey(const ValueKey('settings-nav-waiting')),
        findsOneWidget,
      );
      expect(
        find.text('MCP claude-desktop asks to set Max agents to 20 (now 10)'),
        findsOneWidget,
      );
      await tapKey(tester, 'approve-1');
      expect(store.value('builder.max_agents'), 20);
      await tapKey(tester, 'reject-2');
      expect(store.value('builder.max_agents'), 20);
      expect(find.byKey(const ValueKey('approvals-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-nav-waiting')), findsNothing);
      await tapKey(tester, 'settings-nav-builder');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('setting-builder.max_agents')),
          matching: find.text('Safety'),
        ),
        findsOneWidget,
      );
      await tapKey(tester, 'settings-nav-log');
      expect(find.text('Max agents: approved 20'), findsOneWidget);
      expect(find.text('Max agents: rejected 30'), findsOneWidget);
    });
  });
}

/// A bare app around a page.
class MaterialAppForTest extends StatelessWidget {
  const MaterialAppForTest({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => MaterialApp(home: child);
}
