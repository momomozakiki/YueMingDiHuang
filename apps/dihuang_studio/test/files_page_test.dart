import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart' hide Link;
import 'package:dihuang_studio/key_store.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/program_shelf.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'connections_test.dart' show addFromPreset, byKey, tapKey, textOf;

void main() {
  late Directory temp;
  late MemoryStorage disk;
  late FakeFilePicker picker;
  String? downloadSays;
  var downloads = 0;
  late ServerReport found;

  setUp(() {
    rootBundle.clear();
    temp = Directory.systemTemp.createTempSync('dihuang');
    disk = MemoryStorage();
    picker = FakeFilePicker();
    downloadSays = null;
    downloads = 0;
    found = ServerReport.ok(
      tools: [
        for (final n in ['read_text_file', 'list_directory'])
          KnownTool(name: n, readOnly: true, digest: 'a' * 64),
      ],
    );
  });
  tearDown(() => temp.deleteSync(recursive: true));

  Future<DihuangStudioState> studio(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      DihuangStudio(
        storage: disk,
        vault: MemoryKeyVault(),
        picker: picker,
        mcpPort: 0,
        serverTester: (_, _) async => found,
        shelf: _FakeShelf(
          Directory('${temp.path}${Platform.pathSeparator}app/programs'),
          () {
            downloads++;
            return downloadSays;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final s = tester.state<DihuangStudioState>(find.byType(DihuangStudio));
    s.openConnections().ignore();
    await tester.pumpAndSettle();
    return s;
  }

  String folder(String name) => (Directory(
    '${temp.path}${Platform.pathSeparator}$name',
  )..createSync()).path;

  testWidgets('add Files, pick a folder, get the program, test it', (
    tester,
  ) async {
    final s = await studio(tester);
    await addFromPreset(tester, 'server-files');
    ToolServer files() => s.servers.byId('files')!;
    expect(textOf(tester, 'server-state-files'), 'Not set up');
    expect(find.text('Stays on this PC'), findsOneWidget);
    expect(byKey('key-state-files'), findsNothing, reason: 'it takes no key');
    expect(byKey('no-folder-files'), findsOneWidget);
    expect(s.serverAccess.problem(files()), contains('no folder yet'));

    final notes = picker.folder = folder('Notes & more');
    await tapKey(tester, 'folder-add-files');
    await tapKey(tester, 'folder-add-files');
    expect(files().folders, [notes], reason: 'the same one counts once');
    expect(s.serverAccess.problem(files()), contains('Press Download'));

    downloadSays = 'Node.js isn\'t on this PC.';
    await tapKey(tester, 'program-get-files');
    expect(textOf(tester, 'program-problem-files'), downloadSays);
    downloadSays = null;
    await tapKey(tester, 'program-get-files');
    expect(downloads, 2);
    expect(byKey('program-problem-files'), findsNothing);
    expect(byKey('program-get-files'), findsNothing);
    expect(textOf(tester, 'program-files'), contains('2.5.0'));
    expect(textOf(tester, 'server-state-files'), 'Not tested');
    expect(s.serverAccess.problem(files()), isNull);

    await tapKey(tester, 'test-files');
    expect(textOf(tester, 'server-state-files'), 'Ready');
    expect(find.text('The program starts and answers'), findsOneWidget);
    // Two folders are another thing to test.
    picker.folder = folder('Work');
    await tapKey(tester, 'folder-add-files');
    expect(textOf(tester, 'server-state-files'), 'Not tested');
    await tapKey(tester, 'folder-remove-0');
    expect(files().folders, [picker.folder]);
    await tapKey(tester, 'folder-remove-0');
    expect(textOf(tester, 'server-state-files'), 'Needs a folder');
    expect(disk.servers, isNot(contains('address')));
  });

  testWidgets('a whole drive and the app\'s own folder are refused', (
    tester,
  ) async {
    final s = await studio(tester);
    await addFromPreset(tester, 'server-files');
    for (final (path, says) in [
      (Platform.isWindows ? r'C:\' : '/', 'not a whole drive'),
      (temp.path, 'keeps its own files'),
    ]) {
      picker.folder = path;
      await tapKey(tester, 'folder-add-files');
      expect(find.textContaining(says), findsOneWidget);
      ScaffoldMessenger.of(tester.element(byKey('folder-add-files')))
          .clearSnackBars();
      await tester.pumpAndSettle();
    }
    picker.folder = null;
    await tapKey(tester, 'folder-add-files');
    expect(s.servers.byId('files')!.folders, isEmpty);
  });
}

class _FakeShelf extends ProgramShelf {
  _FakeShelf(super.folder, this.says);
  final String? Function() says;
  bool _here = false;

  @override
  bool has(String program, ProgramSpec spec) => _here;
  @override
  Future<String?> download(String program, ProgramSpec spec) async {
    final why = says();
    if (why == null) _here = true;
    return why;
  }
}
