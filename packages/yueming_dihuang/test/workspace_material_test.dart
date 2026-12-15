// YuemingSGLang's app is built with Flutter's own material library, which
// is a different copy from package:material_ui. The canvas uses neither,
// so it sits in either app; this proves it in the first kind.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as host_ui;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

import 'workspace_test.dart' show FakeHost, notesGraph, byKey;

import 'package:dihuang_core/dihuang_core.dart';

void main() {
  testWidgets('the canvas runs inside a flutter/material app with a chat '
      'page beside it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = FakeHost();
    final w = WorkspaceController(fake.host());
    addTearDown(w.dispose);
    w.use(GraphDocument(notesGraph(w)));
    await tester.pumpWidget(
      host_ui.MaterialApp(
        home: host_ui.Scaffold(
          body: Row(
            children: [
              const SizedBox(width: 200, child: Text('Chat page')),
              Expanded(child: DihuangWorkspace(controller: w)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(byKey('dihuang-run'));
    await tester.pumpAndSettle();
    expect(w.lastRun!.outcome, RunOutcome.done, reason: w.lastRun!.message);
    expect(byKey('run-n4-done'), findsOneWidget);
  });
}
