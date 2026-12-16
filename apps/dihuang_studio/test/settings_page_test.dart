import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/settings_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp, TextButton;

/// The Settings page alone, with every setting the studio has.
Future<SettingsStore> page(
  WidgetTester tester, {
  SettingsStore? store,
  String? initial,
  ValueChanged<String>? onSection,
  VoidCallback? onConnections,
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final s = store ?? SettingsStore(coreSettings);
  await tester.pumpWidget(
    MaterialApp(
      home: SettingsPage(
        store: s,
        initialSection: initial,
        onSectionChanged: onSection,
        onManageConnections: onConnections,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return s;
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

String sectionTitle(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('settings-section-title')))
    .data!;

Finder setting(String key) => find.byKey(ValueKey('setting-$key'));

Future<void> search(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey('settings-search')), text);
  await tester.pumpAndSettle();
}

void main() {
  test('every studio setting has a named section, never "Other"', () {
    for (final d in coreSettings) {
      expect(sectionFor(d.key).group, isNot('Other'), reason: d.key);
    }
    expect(sectionFor('canvas.grid_spacing').title, 'Canvas');
    expect(settingSection('mcp.port'), 'Agent access (MCP)');
    expect(sectionFor('settings.log_entries'), logSection);
    // A setting a later stage adds still shows, in a section of its own.
    expect(sectionFor('voice.speed').title, 'Voice');
    expect(sectionFor('voice.speed').group, 'Other');
  });

  testWidgets('the side menu lists the sections in groups; a tap shows '
      "only that section's settings", (tester) async {
    await page(tester);
    for (final group in ['Workspace', 'Agents', 'Review']) {
      expect(find.text(group), findsOneWidget);
    }
    for (final s in settingsSections) {
      expect(find.byKey(ValueKey('settings-nav-${s.id}')), findsOneWidget);
    }
    // It opens on the first section.
    expect(sectionTitle(tester), 'Canvas');
    expect(setting('canvas.grid_spacing'), findsOneWidget);
    expect(setting('runs.retries'), findsNothing);

    await tapKey(tester, 'settings-nav-runs');
    expect(sectionTitle(tester), 'Runs');
    expect(setting('runs.retries'), findsOneWidget);
    expect(setting('canvas.grid_spacing'), findsNothing);

    await tapKey(tester, 'settings-nav-mcp');
    expect(sectionTitle(tester), 'Agent access (MCP)');
    expect(setting('mcp.enabled'), findsOneWidget);
  });

  testWidgets('sections with no settings are left out; Approvals and Change '
      'log are always there', (tester) async {
    await page(
      tester,
      store: SettingsStore([
        const SettingDef.number(
          'runs.retries',
          group: SettingGroup.ordinary,
          defaultValue: 1,
          min: 0,
          max: 5,
        ),
        const SettingDef.toggle(
          'voice.on',
          group: SettingGroup.ordinary,
          defaultValue: false,
        ),
      ]),
    );
    expect(find.byKey(const ValueKey('settings-nav-canvas')), findsNothing);
    expect(find.byKey(const ValueKey('settings-nav-runs')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-nav-other-voice')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-nav-approvals')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-nav-log')), findsOneWidget);
    await tapKey(tester, 'settings-nav-other-voice');
    expect(setting('voice.on'), findsOneWidget);
  });

  testWidgets('search finds settings in every section by name, key or '
      'description; a tap on a section clears it', (tester) async {
    await page(tester);
    await search(tester, 'seconds');
    // Runs, Connections and Files each hold a setting about seconds.
    expect(setting('runs.call_seconds'), findsOneWidget);
    expect(setting('connections.test_seconds'), findsOneWidget);
    expect(setting('files.autosave_seconds'), findsOneWidget);
    expect(setting('canvas.grid_spacing'), findsNothing);
    expect(find.text('Results for "seconds"'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-nav-count-runs')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-nav-count-canvas')),
      findsNothing,
    );

    // By key, and every word must match.
    await search(tester, 'canvas.drag');
    expect(setting('canvas.drag_style'), findsOneWidget);
    await search(tester, 'zoom wheel');
    expect(setting('canvas.zoom_step'), findsOneWidget);
    expect(setting('canvas.zoom_min'), findsNothing);

    await search(tester, 'no such thing');
    expect(find.byKey(const ValueKey('settings-no-results')), findsOneWidget);

    await search(tester, 'retries');
    await tapKey(tester, 'settings-nav-builder');
    expect(sectionTitle(tester), 'Builder');
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(const ValueKey('settings-search')),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      isEmpty,
    );
  });

  testWidgets('Ctrl+F goes to the search box and Esc clears it', (
    tester,
  ) async {
    await page(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final box = find.descendant(
      of: find.byKey(const ValueKey('settings-search')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(box).focusNode.hasFocus, isTrue);
    await tester.enterText(box, 'minimap');
    await tester.pumpAndSettle();
    expect(setting('canvas.minimap'), findsOneWidget);
    expect(setting('canvas.zoom_min'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(box).controller.text, isEmpty);
    expect(setting('canvas.zoom_min'), findsOneWidget);
  });

  testWidgets('the Changed and Safety filters', (tester) async {
    final s = SettingsStore(coreSettings)
      ..change('canvas.grid_spacing', 40, author: Author.owner)
      ..change('runs.retries', 0, author: Author.owner);
    await page(tester, store: s);
    await tapKey(tester, 'settings-filter-changed');
    expect(setting('canvas.grid_spacing'), findsOneWidget);
    expect(setting('runs.retries'), findsOneWidget);
    expect(setting('canvas.zoom_min'), findsNothing);
    await tapKey(tester, 'settings-filter-changed');

    await tapKey(tester, 'settings-filter-safety');
    // In page order: section by section.
    int at(SettingDef d) => settingsSections.indexOf(sectionFor(d.key));
    final safety =
        coreSettings.where((d) => d.group == SettingGroup.safety).toList()
          ..sort((a, b) => at(a).compareTo(at(b)));
    expect(safety, isNotEmpty);
    for (final d in safety) {
      await tester.scrollUntilVisible(
        setting(d.key),
        100,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('settings-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    expect(setting('canvas.grid_spacing'), findsNothing);
  });

  testWidgets('a changed setting is marked; Reset section asks, then puts '
      'back every changed setting in the section only', (tester) async {
    final s = SettingsStore(coreSettings)
      ..change('canvas.grid_spacing', 40, author: Author.owner)
      ..change('canvas.minimap', false, author: Author.owner)
      ..change('runs.retries', 0, author: Author.owner);
    await page(tester, store: s);
    expect(
      find.descendant(
        of: setting('canvas.grid_spacing'),
        matching: find.text('Changed'),
      ),
      findsOneWidget,
    );
    await tapKey(tester, 'settings-reset-section');
    expect(find.text('Reset Canvas?'), findsOneWidget);
    await tapKey(tester, 'reset-section-cancel');
    expect(s.value('canvas.grid_spacing'), 40);

    await tapKey(tester, 'settings-reset-section');
    await tapKey(tester, 'reset-section-confirm');
    expect(s.isDefault('canvas.grid_spacing'), isTrue);
    expect(s.isDefault('canvas.minimap'), isTrue);
    expect(s.value('runs.retries'), 0, reason: 'another section');
    expect(s.log.where((c) => c.kind == SettingChangeKind.reset), hasLength(2));
    // Nothing left to reset here.
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey('settings-reset-section')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('the arrow keys move through the side menu', (tester) async {
    await page(tester);
    await tester.tap(find.byKey(const ValueKey('settings-nav-canvas')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(sectionTitle(tester), 'Editing');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(sectionTitle(tester), 'Files');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(sectionTitle(tester), 'Editing');
  });

  testWidgets('it opens on the section shown last, and says when another '
      'is opened', (tester) async {
    final shown = <String>[];
    await page(tester, initial: 'builder', onSection: shown.add);
    expect(sectionTitle(tester), 'Builder');
    await tapKey(tester, 'settings-nav-dashboard');
    expect(shown, ['dashboard']);
    // A section that no longer exists falls back to the first.
    await tester.pumpWidget(const SizedBox());
    await page(tester, store: SettingsStore(coreSettings), initial: 'gone');
    expect(sectionTitle(tester), 'Canvas');
  });

  testWidgets('an open request shows a banner on other sections and opens '
      'Approvals', (tester) async {
    final s = SettingsStore(coreSettings);
    s.propose(
      'connections.local_any_host',
      true,
      author: const Author.mcp('claude-code'),
    );
    await page(tester, store: s, initial: 'canvas');
    expect(sectionTitle(tester), 'Approvals');
    expect(find.byKey(const ValueKey('settings-waiting-banner')), findsNothing);
    await tapKey(tester, 'settings-nav-canvas');
    expect(
      find.byKey(const ValueKey('settings-waiting-banner')),
      findsOneWidget,
    );
    await tapKey(tester, 'settings-waiting-open');
    expect(sectionTitle(tester), 'Approvals');
    await tapKey(tester, 'reject-1');
    expect(s.value('connections.local_any_host'), isFalse);
  });

  testWidgets('Connections has a button to the Connections page', (
    tester,
  ) async {
    var opened = 0;
    await page(tester, onConnections: () => opened++);
    expect(
      find.byKey(const ValueKey('settings-manage-connections')),
      findsNothing,
    );
    await tapKey(tester, 'settings-nav-connections');
    await tapKey(tester, 'settings-manage-connections');
    expect(opened, 1);
  });

  testWidgets('the change log has the log setting and every change, '
      'newest first', (tester) async {
    final s = SettingsStore(coreSettings)
      ..change('canvas.grid_spacing', 40, author: Author.owner)
      ..change('runs.retries', 0, author: const Author.mcp('claude-code'));
    await page(tester, store: s, initial: 'log');
    expect(setting('settings.log_entries'), findsOneWidget);
    final first = tester.getTopLeft(find.byKey(const ValueKey('log-2')));
    final second = tester.getTopLeft(find.byKey(const ValueKey('log-1')));
    expect(first.dy, lessThan(second.dy));
    expect(find.text('Retries: 2 to 0'), findsOneWidget);
  });

  testWidgets('in a narrow window the side menu becomes a drop-down', (
    tester,
  ) async {
    await page(tester, size: const Size(640, 700));
    expect(find.byKey(const ValueKey('settings-nav')), findsNothing);
    expect(find.byKey(const ValueKey('settings-section-menu')), findsOneWidget);
    await tapKey(tester, 'settings-section-menu');
    await tester.tap(find.text('Runs').last);
    await tester.pumpAndSettle();
    expect(sectionTitle(tester), 'Runs');
    expect(setting('runs.retries'), findsOneWidget);
    await search(tester, 'minimap');
    expect(setting('canvas.minimap'), findsOneWidget);
  });
}
