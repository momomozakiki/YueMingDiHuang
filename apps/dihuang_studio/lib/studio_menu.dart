import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'main.dart';

/// The studio's version, as in pubspec.yaml (a test checks they match).
const studioVersion = '0.8.0';

/// One keyboard shortcut, for the menus and Help > Keyboard shortcuts.
typedef StudioShortcut = ({String keys, String action});

/// Every shortcut the studio and its canvas know. Menus show the same keys.
const studioShortcuts = <String, List<StudioShortcut>>{
  'File': [
    (keys: 'Ctrl+N', action: 'New graph'),
    (keys: 'Ctrl+O', action: 'Open'),
    (keys: 'Ctrl+S', action: 'Save'),
    (keys: 'Ctrl+Shift+S', action: 'Save as'),
  ],
  'Edit': [
    (keys: 'Ctrl+Z', action: 'Undo'),
    (keys: 'Ctrl+Y or Ctrl+Shift+Z', action: 'Redo'),
    (keys: 'Ctrl+X / Ctrl+C / Ctrl+V', action: 'Cut, copy, paste nodes'),
    (keys: 'Ctrl+Shift+V', action: 'Paste and keep incoming links'),
    (keys: 'Ctrl+D', action: 'Duplicate'),
    (keys: 'Delete', action: 'Delete the selection'),
    (keys: 'Ctrl+A', action: 'Select all'),
    (keys: 'Ctrl+G', action: 'Group the selection'),
    (keys: 'Ctrl+Shift+G', action: 'Make a subgraph'),
    (keys: 'Alt+C', action: 'Collapse or expand nodes'),
    (keys: 'Arrow keys', action: 'Nudge nodes (Shift: 10 at a time)'),
  ],
  'View': [
    (keys: '+ / -', action: 'Zoom in or out'),
    (keys: '0', action: 'Actual size'),
    (keys: '.', action: 'Fit the graph'),
    (keys: 'Space + drag', action: 'Pan'),
    (keys: 'Esc', action: 'Clear the selection, or leave a subgraph'),
  ],
  'Chat': [
    (keys: 'Ctrl+N', action: 'New chat'),
    (keys: 'F2', action: 'Rename the chat'),
    (keys: 'Enter', action: 'Send the message'),
    (keys: 'Shift+Enter', action: 'New line'),
  ],
  'Run': [(keys: 'Ctrl+Enter', action: 'Run the graph')],
  'Tools': [
    (keys: 'Ctrl+,', action: 'Settings'),
    (keys: 'Ctrl+F', action: 'Search settings, on the Settings page'),
    (keys: 'Up / Down', action: 'Next or previous Settings section'),
  ],
};

/// The studio's menu bar: File, Edit, View, Run, Tools and Help, like
/// desktop apps. Each item shows its shortcut; the shortcuts themselves
/// are handled by the studio and the canvas, so they work with the menus
/// closed.
class StudioMenuBar extends StatelessWidget {
  const StudioMenuBar({super.key, required this.studio});

  final DihuangStudioState studio;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio.canvas,
    builder: (context, _) => MenuBar(
      key: const ValueKey('studio-menu-bar'),
      style: const MenuStyle(
        elevation: WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(Colors.transparent),
        padding: WidgetStatePropertyAll(EdgeInsets.zero),
      ),
      children: [
        _menu('file', 'File', _file()),
        _menu('edit', 'Edit', _onCanvas(_edit())),
        _menu('view', 'View', _view()),
        _menu('run', 'Run', _run()),
        _menu('tools', 'Tools', _tools()),
        _menu('help', 'Help', _help(context)),
      ],
    ),
  );

  Widget _menu(String id, String label, List<Widget> items) => SubmenuButton(
    key: ValueKey('menu-$id'),
    menuChildren: items,
    child: Text(label),
  );

  static Widget _item(
    String key,
    String label,
    VoidCallback? onPressed, {
    MenuSerializableShortcut? shortcut,
    IconData? icon,
  }) => MenuItemButton(
    key: ValueKey(key),
    onPressed: onPressed,
    shortcut: shortcut,
    leadingIcon: Icon(icon, size: 18),
    child: Text(label),
  );

  static const _ctrl = _Keys.ctrl;

  /// Items that work on the graph: grey while Chat is shown.
  List<Widget> _onCanvas(List<Widget> items) => !studio.onChat
      ? items
      : [
          for (final w in items)
            switch (w) {
              MenuItemButton() => MenuItemButton(
                key: w.key,
                shortcut: w.shortcut,
                leadingIcon: w.leadingIcon,
                child: w.child,
              ),
              CheckboxMenuButton() => CheckboxMenuButton(
                key: w.key,
                value: w.value,
                onChanged: null,
                child: w.child,
              ),
              _ => w,
            },
        ];

  List<Widget> _file() => [
    _item(
      'studio-new-chat',
      'New chat',
      studio.newChat,
      shortcut: studio.onChat ? _ctrl(LogicalKeyboardKey.keyN) : null,
      icon: Icons.add_comment_outlined,
    ),
    _item(
      'studio-new',
      studio.onChat ? 'New graph' : 'New',
      studio.newGraph,
      shortcut: studio.onChat ? null : _ctrl(LogicalKeyboardKey.keyN),
      icon: Icons.note_add_outlined,
    ),
    _item(
      'studio-open',
      'Open...',
      studio.open,
      shortcut: _ctrl(LogicalKeyboardKey.keyO),
      icon: Icons.folder_open_outlined,
    ),
    const Divider(height: 1),
    _item(
      'studio-save',
      'Save',
      studio.save,
      shortcut: _ctrl(LogicalKeyboardKey.keyS),
      icon: Icons.save_outlined,
    ),
    _item(
      'studio-save-as',
      'Save as...',
      () => studio.save(askWhere: true),
      shortcut: _ctrl(LogicalKeyboardKey.keyS, shift: true),
    ),
    const Divider(height: 1),
    _item(
      'studio-exit',
      'Exit',
      studio.exitApp,
      shortcut: const SingleActivator(LogicalKeyboardKey.f4, alt: true),
    ),
  ];

  List<Widget> _edit() {
    final c = studio.canvas;
    final here = studio.here;
    final some = c.selected.isNotEmpty;
    return [
      _item(
        'studio-undo',
        'Undo',
        here.canUndo ? c.undo : null,
        shortcut: _ctrl(LogicalKeyboardKey.keyZ),
        icon: Icons.undo,
      ),
      _item(
        'studio-redo',
        'Redo',
        here.canRedo ? c.redo : null,
        shortcut: _ctrl(LogicalKeyboardKey.keyY),
        icon: Icons.redo,
      ),
      const Divider(height: 1),
      _item(
        'studio-cut',
        'Cut',
        some ? () => studio.copyNodes(cut: true) : null,
        shortcut: _ctrl(LogicalKeyboardKey.keyX),
        icon: Icons.content_cut,
      ),
      _item(
        'studio-copy',
        'Copy',
        some ? studio.copyNodes : null,
        shortcut: _ctrl(LogicalKeyboardKey.keyC),
        icon: Icons.content_copy,
      ),
      _item(
        'studio-paste',
        'Paste',
        studio.pasteNodes,
        shortcut: _ctrl(LogicalKeyboardKey.keyV),
        icon: Icons.content_paste,
      ),
      _item(
        'studio-duplicate',
        'Duplicate',
        some ? c.duplicate : null,
        shortcut: _ctrl(LogicalKeyboardKey.keyD),
      ),
      _item(
        'studio-delete',
        'Delete',
        c.hasSelection ? c.deleteSelection : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.delete),
        icon: Icons.delete_outline,
      ),
      const Divider(height: 1),
      _item(
        'studio-select-all',
        'Select all',
        c.selectAll,
        shortcut: _ctrl(LogicalKeyboardKey.keyA),
        icon: Icons.select_all,
      ),
      const Divider(height: 1),
      _item(
        'studio-group',
        'Group',
        some ? c.groupSelection : null,
        shortcut: _ctrl(LogicalKeyboardKey.keyG),
      ),
      _item(
        'studio-make-subgraph',
        'Make subgraph',
        some ? c.makeSubgraph : null,
        shortcut: _ctrl(LogicalKeyboardKey.keyG, shift: true),
        icon: Icons.account_tree_outlined,
      ),
      _item(
        'studio-collapse',
        'Collapse or expand',
        some ? () => c.toggleCollapsed(c.selected) : null,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyC, alt: true),
      ),
    ];
  }

  List<Widget> _view() {
    final c = studio.canvas;
    final w = studio.workspace;
    final minimap = studio.settings.value('canvas.minimap') == true;
    return [
      RadioMenuButton<bool>(
        key: const ValueKey('studio-view-canvas'),
        value: false,
        groupValue: studio.onChat,
        onChanged: (_) => studio.showCanvas(),
        child: const Text('Canvas'),
      ),
      RadioMenuButton<bool>(
        key: const ValueKey('studio-view-chat'),
        value: true,
        groupValue: studio.onChat,
        onChanged: (_) => studio.showChat(),
        child: const Text('Chat'),
      ),
      const Divider(height: 1),
      ..._onCanvas(_viewOfGraph(c, w, minimap: minimap)),
    ];
  }

  List<Widget> _viewOfGraph(
    CanvasController c,
    WorkspaceController w, {
    required bool minimap,
  }) => [
    _item(
      'studio-zoom-in',
      'Zoom in',
      () => c.zoomSteps(1),
      shortcut: const CharacterActivator('+'),
      icon: Icons.zoom_in,
    ),
    _item(
      'studio-zoom-out',
      'Zoom out',
      () => c.zoomSteps(-1),
      shortcut: const CharacterActivator('-'),
      icon: Icons.zoom_out,
    ),
    _item(
      'studio-zoom-reset',
      'Actual size',
      c.resetZoom,
      shortcut: const CharacterActivator('0'),
    ),
    _item(
      'studio-fit',
      'Fit the graph',
      c.fit,
      shortcut: const CharacterActivator('.'),
      icon: Icons.fit_screen_outlined,
    ),
    const Divider(height: 1),
    CheckboxMenuButton(
      key: const ValueKey('studio-view-nodes'),
      value: w.library,
      onChanged: (_) => w.toggleLibrary(),
      child: const Text('Nodes panel'),
    ),
    CheckboxMenuButton(
      key: const ValueKey('studio-view-dashboard'),
      value: w.showDashboard,
      onChanged: (_) => w.toggleDashboard(),
      child: const Text('Dashboard'),
    ),
    CheckboxMenuButton(
      key: const ValueKey('studio-view-minimap'),
      value: minimap,
      onChanged: (_) => studio.settings.change(
        'canvas.minimap',
        !minimap,
        author: Author.owner,
      ),
      child: const Text('Minimap'),
    ),
    const Divider(height: 1),
    _item(
      'studio-leave-subgraph',
      'Back out of subgraph',
      studio.path.isEmpty ? null : studio.leaveSubgraph,
      shortcut: const SingleActivator(LogicalKeyboardKey.escape),
      icon: Icons.arrow_upward,
    ),
  ];

  List<Widget> _run() {
    final building = studio.building != null;
    final builder = studio.workspace.hasBuilder ? studio.builderToUse() : null;
    return [
      _item(
        'studio-menu-run',
        'Run',
        studio.running || studio.onChat ? null : studio.run,
        shortcut: _ctrl(LogicalKeyboardKey.enter),
        icon: Icons.play_arrow,
      ),
      _item(
        'studio-menu-stop',
        'Stop',
        studio.running ? studio.stopRun : null,
        icon: Icons.stop,
      ),
      const Divider(height: 1),
      _item(
        'studio-menu-build',
        'Build',
        !building && builder != null && !studio.onChat
            ? studio.runBuilder
            : null,
        icon: Icons.construction,
      ),
      _item(
        'studio-menu-build-stop',
        'Stop build',
        building ? studio.stopBuild : null,
      ),
    ];
  }

  List<Widget> _tools() => [
    _item(
      'studio-connections',
      'Connections...',
      studio.openConnections,
      icon: Icons.cable,
    ),
    _item(
      'studio-menu-mcp',
      'Connect an agent (MCP)...',
      studio.mcpOn ? studio.openMcp : null,
      icon: Icons.hub_outlined,
    ),
    const Divider(height: 1),
    _item(
      'studio-settings',
      'Settings...',
      studio.openSettings,
      shortcut: _ctrl(LogicalKeyboardKey.comma),
      icon: Icons.settings_outlined,
    ),
  ];

  List<Widget> _help(BuildContext context) => [
    _item(
      'studio-shortcuts',
      'Keyboard shortcuts',
      studio.showShortcuts,
      icon: Icons.keyboard_outlined,
    ),
    _item(
      'studio-about',
      'About YueMingDiHuang Studio',
      studio.showAbout,
      icon: Icons.info_outline,
    ),
  ];
}

abstract final class _Keys {
  static SingleActivator ctrl(LogicalKeyboardKey key, {bool shift = false}) =>
      SingleActivator(key, control: true, shift: shift);
}

/// Help > Keyboard shortcuts.
class ShortcutsDialog extends StatelessWidget {
  const ShortcutsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return AlertDialog(
      key: const ValueKey('shortcuts-dialog'),
      title: const Text('Keyboard shortcuts'),
      content: SizedBox(
        width: 520,
        height: 440,
        child: ListView(
          children: [
            for (final e in studioShortcuts.entries) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Text(e.key, style: t.textTheme.titleSmall),
              ),
              for (final s in e.value)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(child: Text(s.action)),
                      Text(
                        s.keys,
                        style: t.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('shortcuts-close'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
