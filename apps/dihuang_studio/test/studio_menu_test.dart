import 'dart:io';

import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/settings_page.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:dihuang_studio/studio_menu.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show CheckboxMenuButton, MenuItemButton;
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'menu.dart';

int quits = 0;

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    DihuangStudio(storage: MemoryStorage(), onQuit: () => quits++),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

MenuItemButton item(WidgetTester tester, String key) =>
    tester.widget<MenuItemButton>(find.byKey(ValueKey(key)));

bool enabled(WidgetTester tester, String key) =>
    item(tester, key).onPressed != null;

/// Closes the open menu by a tap on empty canvas-free space: the title.
Future<void> closeMenus(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('studio-title')));
  await tester.pumpAndSettle();
}

/// The keys an activator stands for, comparable across instances.
String keysOf(MenuSerializableShortcut? s) => switch (s) {
  SingleActivator a =>
    '${a.control ? 'Ctrl+' : ''}${a.shift ? 'Shift+' : ''}'
        '${a.alt ? 'Alt+' : ''}${a.trigger.keyLabel}',
  CharacterActivator c => c.character,
  _ => '$s',
};

void main() {
  setUp(() => quits = 0);

  testWidgets('the menu bar has File, Edit, View, Run, Tools and Help, and '
      'every item is in its menu', (tester) async {
    await studio(tester);
    for (final m in ['file', 'edit', 'view', 'run', 'tools', 'help']) {
      expect(find.byKey(ValueKey('menu-$m')), findsOneWidget);
    }
    for (final menu in menuOf.values.toSet()) {
      await openMenu(tester, menu);
      for (final e in menuOf.entries.where((e) => e.value == menu)) {
        expect(find.byKey(ValueKey(e.key)), findsWidgets, reason: e.key);
      }
      await closeMenus(tester);
    }
    // The old top-bar buttons are in the menus now; the ones used most stay.
    expect(find.byKey(const ValueKey('studio-run')), findsOneWidget);
    expect(find.byKey(const ValueKey('studio-title')), findsOneWidget);
  });

  testWidgets('menu items show their shortcuts', (tester) async {
    await studio(tester);
    SingleActivator ctrl(LogicalKeyboardKey k, {bool shift = false}) =>
        SingleActivator(k, control: true, shift: shift);
    final want = <String, (String, MenuSerializableShortcut)>{
      'studio-new': ('file', ctrl(LogicalKeyboardKey.keyN)),
      'studio-open': ('file', ctrl(LogicalKeyboardKey.keyO)),
      'studio-save': ('file', ctrl(LogicalKeyboardKey.keyS)),
      'studio-save-as': ('file', ctrl(LogicalKeyboardKey.keyS, shift: true)),
      'studio-undo': ('edit', ctrl(LogicalKeyboardKey.keyZ)),
      'studio-redo': ('edit', ctrl(LogicalKeyboardKey.keyY)),
      'studio-copy': ('edit', ctrl(LogicalKeyboardKey.keyC)),
      'studio-paste': ('edit', ctrl(LogicalKeyboardKey.keyV)),
      'studio-select-all': ('edit', ctrl(LogicalKeyboardKey.keyA)),
      'studio-make-subgraph': (
        'edit',
        ctrl(LogicalKeyboardKey.keyG, shift: true),
      ),
      'studio-fit': ('view', const CharacterActivator('.')),
      'studio-menu-run': ('run', ctrl(LogicalKeyboardKey.enter)),
      'studio-settings': ('tools', ctrl(LogicalKeyboardKey.comma)),
    };
    for (final e in want.entries) {
      await openMenu(tester, e.value.$1);
      final got = item(tester, e.key).shortcut;
      expect(keysOf(got), keysOf(e.value.$2), reason: e.key);
      await closeMenus(tester);
    }
  });

  testWidgets('Edit: Select all, Delete, Undo, Redo, Copy and Paste act on '
      'the canvas', (tester) async {
    String? clip;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clip = (call.arguments as Map)['text'] as String?;
        }
        if (call.method == 'Clipboard.getData') {
          return clip == null ? null : {'text': clip};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final s = await studio(tester);
    final nodes = s.here.graph.nodes.length;
    expect(nodes, greaterThan(0));
    await openMenu(tester, 'edit');
    expect(enabled(tester, 'studio-undo'), isFalse);
    expect(enabled(tester, 'studio-delete'), isFalse);
    await closeMenus(tester);

    await tapMenu(tester, 'studio-select-all');
    expect(s.canvas.selected, hasLength(nodes));
    await tapMenu(tester, 'studio-copy');
    expect(clip, s.canvas.lastCopy, reason: 'on the system clipboard');
    await tapMenu(tester, 'studio-delete');
    expect(s.here.graph.nodes, isEmpty);
    await tapMenu(tester, 'studio-undo');
    expect(s.here.graph.nodes, hasLength(nodes));
    await tapMenu(tester, 'studio-redo');
    expect(s.here.graph.nodes, isEmpty);
    await tapMenu(tester, 'studio-paste');
    expect(s.here.graph.nodes, hasLength(nodes));
    expect(s.canvas.selected, hasLength(nodes), reason: 'the pasted nodes');
  });

  testWidgets('View: zoom, the Nodes panel, the Dashboard and the minimap', (
    tester,
  ) async {
    final s = await studio(tester);
    final zoom = s.canvas.viewport.zoom;
    await tapMenu(tester, 'studio-zoom-in');
    expect(s.canvas.viewport.zoom, greaterThan(zoom));
    await tapMenu(tester, 'studio-zoom-reset');
    expect(s.canvas.viewport.zoom, 1);

    expect(find.byType(NodeLibrary), findsOneWidget);
    await openMenu(tester, 'view');
    expect(
      tester
          .widget<CheckboxMenuButton>(
            find.byKey(const ValueKey('studio-view-nodes')).first,
          )
          .value,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('studio-view-nodes')).first);
    await tester.pumpAndSettle();
    expect(find.byType(NodeLibrary), findsNothing);

    await tapMenu(tester, 'studio-view-dashboard');
    expect(s.showDashboard, isTrue);
    expect(find.byType(DashboardPanel), findsOneWidget);

    expect(find.byKey(const ValueKey('dihuang-minimap')), findsOneWidget);
    await tapMenu(tester, 'studio-view-minimap');
    expect(s.settings.value('canvas.minimap'), isFalse);
    expect(find.byKey(const ValueKey('dihuang-minimap')), findsNothing);
    // The change is the owner's, in the settings log like any other.
    expect(s.settings.log.last.key, 'canvas.minimap');

    await openMenu(tester, 'view');
    expect(enabled(tester, 'studio-leave-subgraph'), isFalse);
  });

  testWidgets('Run: Run is on and Stop off while idle; Build needs a '
      'Builder; MCP needs the server on', (tester) async {
    await studio(tester);
    await openMenu(tester, 'run');
    expect(enabled(tester, 'studio-menu-run'), isTrue);
    expect(enabled(tester, 'studio-menu-stop'), isFalse);
    expect(enabled(tester, 'studio-menu-build'), isFalse);
    expect(enabled(tester, 'studio-menu-build-stop'), isFalse);
    await closeMenus(tester);
    await openMenu(tester, 'tools');
    expect(enabled(tester, 'studio-menu-mcp'), isFalse);
  });

  testWidgets('Tools > Settings and Ctrl+, open Settings, which opens on the '
      'section shown last', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-settings');
    expect(find.byType(SettingsPage), findsOneWidget);
    await tapKey(tester, 'settings-nav-runs');
    expect(s.settingsSection, 'runs');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('settings-section-title')))
          .data,
      'Runs',
    );
    // Its Connections section leads to the Connections page.
    await tapKey(tester, 'settings-nav-connections');
    await tapKey(tester, 'settings-manage-connections');
    expect(find.byKey(const ValueKey('connections-empty')), findsOneWidget);
  });

  testWidgets('File > Exit quits at once with nothing unsaved, and asks '
      'first when there is', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-exit');
    expect(quits, 1);

    await tapMenu(tester, 'studio-select-all');
    await tapMenu(tester, 'studio-delete');
    expect(s.doc.dirty, isTrue);
    await tapMenu(tester, 'studio-exit');
    expect(find.byKey(const ValueKey('ask-cancel')), findsOneWidget);
    await tapKey(tester, 'ask-cancel');
    expect(quits, 1);
    await tapMenu(tester, 'studio-exit');
    await tapKey(tester, 'ask-drop');
    expect(quits, 2);
  });

  testWidgets('Help: the shortcuts list and About with the version', (
    tester,
  ) async {
    await studio(tester);
    await tapMenu(tester, 'studio-shortcuts');
    expect(find.byKey(const ValueKey('shortcuts-dialog')), findsOneWidget);
    expect(find.text('Make a subgraph'), findsOneWidget);
    await tapKey(tester, 'shortcuts-close');
    await tapMenu(tester, 'studio-about');
    expect(find.text(studioVersion), findsOneWidget);
  });

  test('the version in About matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version: (\S+?)(\+\d+)?$',
      multiLine: true,
    ).firstMatch(pubspec)!.group(1);
    expect(studioVersion, version);
  });

  testWidgets('the bar fits the smallest window, 960 by 600', (tester) async {
    await studio(tester, size: const Size(960, 600));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('menu-help')), findsOneWidget);
    expect(find.byKey(const ValueKey('studio-run')), findsOneWidget);
  });
}
