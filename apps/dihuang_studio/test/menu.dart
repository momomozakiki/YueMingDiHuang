import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The menu that holds each menu bar item.
const menuOf = {
  'studio-new': 'file',
  'studio-new-chat': 'file',
  'studio-open': 'file',
  'studio-save': 'file',
  'studio-save-as': 'file',
  'studio-exit': 'file',
  'studio-undo': 'edit',
  'studio-redo': 'edit',
  'studio-cut': 'edit',
  'studio-copy': 'edit',
  'studio-paste': 'edit',
  'studio-duplicate': 'edit',
  'studio-delete': 'edit',
  'studio-select-all': 'edit',
  'studio-group': 'edit',
  'studio-make-subgraph': 'edit',
  'studio-collapse': 'edit',
  'studio-view-canvas': 'view',
  'studio-view-chat': 'view',
  'studio-zoom-in': 'view',
  'studio-zoom-out': 'view',
  'studio-zoom-reset': 'view',
  'studio-fit': 'view',
  'studio-view-nodes': 'view',
  'studio-view-dashboard': 'view',
  'studio-view-minimap': 'view',
  'studio-leave-subgraph': 'view',
  'studio-menu-run': 'run',
  'studio-menu-stop': 'run',
  'studio-menu-build': 'run',
  'studio-menu-build-stop': 'run',
  'studio-connections': 'tools',
  'studio-menu-mcp': 'tools',
  'studio-settings': 'tools',
  'studio-shortcuts': 'help',
  'studio-about': 'help',
};

/// Opens the item's menu on the menu bar, then presses the item.
Future<void> tapMenu(WidgetTester tester, String item) async {
  await openMenu(tester, menuOf[item]!);
  // A check box item passes its key to the button inside it: tap the outer.
  await tester.tap(find.byKey(ValueKey(item)).first);
  await tester.pumpAndSettle();
}

Future<void> openMenu(WidgetTester tester, String menu) async {
  await tester.tap(find.byKey(ValueKey('menu-$menu')));
  await tester.pumpAndSettle();
}
