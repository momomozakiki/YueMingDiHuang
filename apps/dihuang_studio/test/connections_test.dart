import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

late MemoryStorage disk;
late FakeFilePicker picker;
late List<String> tested;

/// A made-up key, built at run time so the secret scan never sees one.
final fakeKey = ['sk', 'fakeSTUDIO0123456789abcdef'].join('-');

/// Answers Test without a network: the local engines list two models,
/// anything that needs a key says it is missing.
Future<ModelListResult> fakeLister(Connection c, ConnectionLimits l) async {
  tested.add(c.id);
  if (c.credentialRef != null) {
    return ModelListResult.failed(
      'key_missing',
      'No key found. Set the environment variable ${c.credentialRef} to your '
          'key, then restart the app.',
    );
  }
  return const ModelListResult.ok(['small-model', 'big-model']);
}

Future<DihuangStudioState> studio(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    DihuangStudio(storage: disk, picker: picker, lister: fakeLister),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> addFromPreset(WidgetTester tester, String id) async {
  await tapKey(tester, 'connections-add');
  await tapKey(tester, 'add-$id');
}

Map<String, Object?> savedLibrary() =>
    jsonDecode(disk.connections!) as Map<String, Object?>;

List<String> savedIds() => [
  for (final c in savedLibrary()['connections'] as List) (c as Map)['id'],
];

void main() {
  setUp(() {
    // Each test starts the app afresh, so its assets are read afresh.
    rootBundle.clear();
    disk = MemoryStorage();
    picker = FakeFilePicker();
    tested = [];
  });

  testWidgets('add from presets; the library is saved in the studio folder '
      'and comes back at the next start', (tester) async {
    final s = await studio(tester);
    expect(s.presets.map((p) => p.id), ['deepseek', 'ollama', 'sglang']);
    await tapKey(tester, 'studio-connections');
    expect(find.byKey(const ValueKey('connections-empty')), findsOneWidget);

    await addFromPreset(tester, 'deepseek');
    await addFromPreset(tester, 'ollama');
    await addFromPreset(tester, 'ollama');
    expect(find.byKey(const ValueKey('connection-deepseek')), findsOneWidget);
    expect(find.byKey(const ValueKey('connection-ollama-2')), findsOneWidget);
    expect(find.text('Ollama on this PC 2'), findsOneWidget);
    expect(
      find.text('Key from the environment variable DEEPSEEK_API_KEY'),
      findsOneWidget,
    );
    expect(savedIds(), ['deepseek', 'ollama', 'ollama-2']);
    expect(disk.connections, isNot(contains('api_key')));
    expect(disk.files, isEmpty, reason: 'no graph file was written');

    // The canvas offers them at once.
    expect(s.canvas.connectionOptions.map((o) => o.id), [
      'deepseek',
      'ollama',
      'ollama-2',
    ]);

    // Next start, from the same folder.
    await tester.pumpWidget(const SizedBox());
    final again = await studio(tester);
    expect(again.connections.all.map((c) => c.id), [
      'deepseek',
      'ollama',
      'ollama-2',
    ]);
    expect(again.canvas.connectionOptions, hasLength(3));
  });

  testWidgets('Test lists the models and a tap picks one; a failure says '
      'what to do', (tester) async {
    await studio(tester);
    await tapKey(tester, 'studio-connections');
    await addFromPreset(tester, 'ollama');
    await addFromPreset(tester, 'deepseek');
    expect(
      find.text('No model picked yet: press Test, then pick one.'),
      findsNWidgets(2),
    );

    await tapKey(tester, 'test-ollama');
    expect(tested, ['ollama']);
    expect(find.text('It works. 2 models: pick one.'), findsOneWidget);
    await tapKey(tester, 'pick-ollama-big-model');
    expect(find.text('Model: big-model'), findsOneWidget);
    final saved = (savedLibrary()['connections'] as List).first as Map;
    expect(saved['model'], 'big-model');

    await tapKey(tester, 'test-deepseek');
    final problem = tester.widget<Text>(
      find.byKey(const ValueKey('result-deepseek')),
    );
    expect(problem.data, contains('DEEPSEEK_API_KEY'));
  });

  testWidgets('Edit checks the address and key name before saving', (
    tester,
  ) async {
    final s = await studio(tester);
    await tapKey(tester, 'studio-connections');
    await addFromPreset(tester, 'sglang');

    await tapKey(tester, 'edit-sglang');
    await tester.enterText(
      find.byKey(const ValueKey('field-address')),
      'http://192.168.1.20:30000',
    );
    await tapKey(tester, 'edit-save');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('edit-problem'))).data,
      contains('must be on this machine'),
    );

    await tester.enterText(
      find.byKey(const ValueKey('field-address')),
      'http://127.0.0.1:30001',
    );
    await tester.enterText(find.byKey(const ValueKey('field-key')), fakeKey);
    await tapKey(tester, 'edit-save');
    final keyProblem = tester
        .widget<Text>(find.byKey(const ValueKey('edit-problem')))
        .data!;
    expect(keyProblem, contains('not the key itself'));
    expect(keyProblem, isNot(contains(fakeKey)));

    await tester.enterText(find.byKey(const ValueKey('field-key')), '');
    await tester.enterText(
      find.byKey(const ValueKey('field-name')),
      'SGLang in WSL',
    );
    await tapKey(tester, 'edit-save');
    expect(find.byKey(const ValueKey('edit-problem')), findsNothing);
    final c = s.connections.byId('sglang')!;
    expect(
      [c.name, c.baseUrl, c.credentialRef],
      ['SGLang in WSL', 'http://127.0.0.1:30001', null],
    );
    expect(disk.connections, isNot(contains(fakeKey)));
  });

  testWidgets('Delete asks first', (tester) async {
    final s = await studio(tester);
    await tapKey(tester, 'studio-connections');
    await addFromPreset(tester, 'ollama');
    await tapKey(tester, 'delete-ollama');
    await tapKey(tester, 'delete-cancel');
    expect(s.connections.byId('ollama'), isNotNull);
    await tapKey(tester, 'delete-ollama');
    await tapKey(tester, 'delete-confirm');
    expect(s.connections.isEmpty, isTrue);
    expect(savedIds(), isEmpty);
  });

  testWidgets('on the canvas, one click swaps DeepSeek for Ollama, and the '
      'graph keeps only the id', (tester) async {
    final s = await studio(tester);
    for (final p in s.presets.take(2)) {
      s.connections.add(p, localAnyHost: false);
    }
    expect(s.types[connectionNodeTypeId], isNotNull);
    s.doc.editor.apply([
      const AddNode(connectionNodeTypeId, CanvasPoint(700, 120)),
      const SetSetting('n4', 'connection', 'deepseek'),
    ]);
    await tester.pumpAndSettle();
    Finder shown(String t) => find.descendant(
      of: find.byKey(const ValueKey('setting-n4-connection')),
      matching: find.text(t),
    );
    expect(shown('DeepSeek'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('connection-connection-more')));
    await tester.pumpAndSettle();
    expect(shown('Ollama on this PC'), findsOneWidget);
    expect(s.doc.editor.graph.nodes['n4']!.settings['connection'], 'ollama');

    final text = s.doc.text();
    expect(text, contains('"connection": "ollama"'));
    expect(text, isNot(contains('127.0.0.1')));
    expect(text, isNot(contains('DEEPSEEK_API_KEY')));

    // The picker's "Manage connections" opens the page.
    await tester.tap(find.byKey(const ValueKey('connection-connection-open')));
    await tester.pumpAndSettle();
    await tapKey(tester, 'picker-manage');
    expect(find.text('Connections'), findsWidgets);
    expect(find.byKey(const ValueKey('connection-ollama')), findsOneWidget);
  });

  testWidgets('a graph whose connection is missing still opens, and says '
      'so', (tester) async {
    final types = NodeTypeRegistry()..register(connectionNodeType());
    final e = GraphEditor(Graph(), types)
      ..apply([
        const AddNode(connectionNodeTypeId, CanvasPoint(0, 0)),
        const SetSetting('n1', 'connection', 'my-old-server'),
      ]);
    disk.files['/g/old.json'] = graphToText(e.graph);
    picker.open = '/g/old.json';
    final s = await studio(tester);
    await tapKey(tester, 'studio-open');
    expect(find.text('Opened with 1 problem'), findsOneWidget);
    expect(find.textContaining('"my-old-server"'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(s.doc.editor.graph.nodes, hasLength(1));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('setting-n1-connection')),
        matching: find.text('missing: my-old-server'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a connections file with a key in it: that connection is left '
      'out, said at start, and the key is not saved again', (tester) async {
    final ollama = {
      'id': 'ollama',
      'name': 'Ollama',
      'engine': 'ollama',
      'hosted': false,
      'base_url': 'http://127.0.0.1:11434',
      'models': {'path': '/api/tags', 'list': 'models', 'id': 'name'},
    };
    disk.connections = jsonEncode({
      'format': 'yueming_dihuang.connections',
      'version': 1,
      'connections': [
        ollama,
        {...ollama, 'id': 'leaky', 'api_key': fakeKey},
      ],
    });
    final s = await studio(tester);
    expect(find.text('Some of your connections could not be read'), findsOne);
    expect(find.textContaining(fakeKey), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(s.connections.all.map((c) => c.id), ['ollama']);
    s.connections.remove('ollama');
    expect(disk.connections, isNot(contains(fakeKey)));
  });
}
