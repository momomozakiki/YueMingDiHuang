import 'dart:async';
import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/key_store.dart';
import 'package:dihuang_studio/main.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'menu.dart';

late MemoryStorage disk;
late MemoryKeyVault vault;
late FakeFilePicker picker;
late List<Connection> tested;
late Map<String, String> env;

/// What the next tests of a connection find, by id.
late Map<String, ConnectionReport> finds;

/// Made-up keys, built at run time so the secret scan never sees one.
final fakeKey = ['sk', 'fakeSTUDIO0123456789abcdef'].join('-');
final otherKey = ['sk', 'otherSTUDIO9876543210abcd'].join('-');

const twoModels = ConnectionReport(
  models: ModelListResult.ok(['small-model', 'big-model']),
);

/// Answers Test without a network.
Future<ConnectionReport> fakeTester(Connection c, ConnectionLimits l) async {
  tested.add(c);
  return finds[c.id] ?? twoModels;
}

Future<DihuangStudioState> studio(
  WidgetTester tester, {
  Size size = const Size(1280, 1000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    DihuangStudio(
      key: UniqueKey(),
      storage: disk,
      picker: picker,
      vault: vault,
      tester: fakeTester,
      readEnvironment: (name) => env[name],
      mcpPort: 0,
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<DihuangStudioState>(find.byType(DihuangStudio));
}

Finder byKey(String key) => find.byKey(ValueKey(key));

Future<void> tapKey(WidgetTester tester, String key) async {
  if (byKey(key).evaluate().isNotEmpty) {
    await tester.ensureVisible(byKey(key));
  }
  await tester.tap(byKey(key));
  await tester.pumpAndSettle();
}

/// Types in one box of the page and leaves it with Enter.
Future<void> type(WidgetTester tester, String box, String text) async {
  await tester.ensureVisible(byKey('field-$box'));
  await tester.enterText(byKey('field-$box'), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

String? boxProblem(WidgetTester tester, String box) =>
    tester.widget<TextField>(byKey('field-$box')).decoration!.errorText;

Future<void> addFromPreset(WidgetTester tester, String id) async {
  await tapKey(tester, 'connections-add');
  await tapKey(tester, 'add-$id');
}

Future<void> pasteKey(WidgetTester tester, String id, String key) async {
  if (byKey('key-text-$id').evaluate().isEmpty) {
    await tapKey(tester, 'key-add-$id');
  }
  await tester.enterText(byKey('key-text-$id'), key);
  await tapKey(tester, 'key-save-$id');
}

String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(byKey(key)).data!;

String resultText(WidgetTester tester, String id) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(of: byKey('result-$id'), matching: find.byType(Text)),
  ))
    t.data!,
].join('\n');

Map<String, Object?> savedLibrary() =>
    jsonDecode(disk.connections!) as Map<String, Object?>;

List<String> savedIds() => [
  for (final c in savedLibrary()['connections'] as List) (c as Map)['id'],
];

/// Every text the studio has written to disk.
String everythingOnDisk() => [
  disk.settings,
  disk.recovery,
  disk.connections,
  disk.oldConnections,
  ...disk.files.values,
].join('\n');

void main() {
  setUp(() {
    // Each test starts the app afresh, so its assets are read afresh.
    rootBundle.clear();
    disk = MemoryStorage();
    vault = MemoryKeyVault();
    picker = FakeFilePicker();
    tested = [];
    finds = {};
    env = {};
  });

  testWidgets('add from presets; the library is saved in the studio folder '
      'and comes back at the next start', (tester) async {
    final s = await studio(tester);
    expect(s.presets.map((p) => p.id), ['deepseek', 'ollama', 'sglang']);
    await tapMenu(tester, 'studio-connections');
    expect(byKey('connections-empty'), findsOneWidget);

    await addFromPreset(tester, 'deepseek');
    expect(
      byKey('key-text-deepseek'),
      findsOneWidget,
      reason: 'ready to paste',
    );
    await addFromPreset(tester, 'ollama');
    await addFromPreset(tester, 'ollama');
    expect(byKey('connection-deepseek'), findsOneWidget);
    expect(byKey('connection-ollama-2'), findsOneWidget);
    expect(find.text('Ollama on this PC 2'), findsWidgets);
    expect(textOf(tester, 'state-deepseek'), 'Needs a key');
    expect(textOf(tester, 'state-ollama'), 'Not tested');
    expect(savedIds(), ['deepseek', 'ollama', 'ollama-2']);
    expect(disk.files, isEmpty, reason: 'no graph file was written');

    // The canvas offers them at once.
    expect(s.canvas.connectionOptions.map((o) => o.id), [
      'deepseek',
      'ollama',
      'ollama-2',
    ]);

    // Next start, from the same folder.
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
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'ollama');
    await tapKey(tester, 'test-ollama');
    expect(tested.map((c) => c.id), ['ollama']);
    expect(resultText(tester, 'ollama'), contains('2 models found'));
    expect(textOf(tester, 'state-ollama'), 'Pick a model');
    await tapKey(tester, 'pick-ollama-big-model');
    expect(textOf(tester, 'state-ollama'), 'Ready');
    final saved = (savedLibrary()['connections'] as List).first as Map;
    expect(saved['model'], 'big-model');

    finds['ollama'] = ConnectionReport.failed(
      'not_running',
      'Nothing answered at http://127.0.0.1:11434. Is the engine running?',
    );
    await tapKey(tester, 'test-ollama');
    expect(resultText(tester, 'ollama'), contains('Is the engine running?'));
    expect(textOf(tester, 'state-ollama'), 'Not running');
  });

  testWidgets('a paid service: balance, sizes and thinking levels', (
    tester,
  ) async {
    await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    await pasteKey(tester, 'deepseek', fakeKey);
    const facts = {
      'flash': ModelFacts(
        context: 1048576,
        longestReply: 393216,
        thinking: ['low', 'high', 'max'],
      ),
    };
    finds['deepseek'] = const ConnectionReport(
      models: ModelListResult.ok(['flash', 'pro'], facts: facts),
      balance: AccountBalance({'USD': '8.40'}, enough: true),
      usedKey: true,
    );
    await tapKey(tester, 'test-deepseek');
    await tapKey(tester, 'pick-deepseek-flash');
    final text = resultText(tester, 'deepseek');
    expect(text, contains('api.deepseek.com answers'));
    expect(text, contains('The key is accepted'));
    expect(text, contains(r'Account balance: US$8.40'));
    expect(
      text,
      contains('flash reads up to 1,048,576 tokens and writes up to 393,216'),
    );
    expect(text, contains('Thinking levels: low, high, max'));
    expect(textOf(tester, 'state-deepseek'), 'Ready');

    finds['deepseek'] = const ConnectionReport(
      models: ModelListResult.ok(['flash']),
      balance: AccountBalance({'USD': '0.00'}, enough: false),
      usedKey: true,
    );
    await tapKey(tester, 'test-deepseek');
    expect(resultText(tester, 'deepseek'), contains('too low to send'));
    expect(textOf(tester, 'state-deepseek'), 'No balance left');
  });

  testWidgets('a pasted key goes to the key store only, and is never shown '
      'or written again', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    expect(
      tester.widget<TextField>(byKey('key-text-deepseek')).obscureText,
      isTrue,
    );
    await pasteKey(tester, 'deepseek', 'short');
    expect(textOf(tester, 'key-help-deepseek'), contains('8 to 512'));
    await pasteKey(tester, 'deepseek', 'two words here');
    expect(textOf(tester, 'key-help-deepseek'), contains('no spaces'));
    expect(vault.values, isEmpty);

    await pasteKey(tester, 'deepseek', '  $fakeKey ');
    expect(byKey('key-text-deepseek'), findsNothing);
    expect(textOf(tester, 'key-state-deepseek'), contains('saved'));
    expect(textOf(tester, 'state-deepseek'), 'Not tested');
    expect(vault.values.values.single, contains(fakeKey));
    expect(await s.keys.keyFor(s.connections.byId('deepseek')!), fakeKey);
    expect(everythingOnDisk(), isNot(contains(fakeKey)));
    expect(find.textContaining(fakeKey), findsNothing);
    // Opening the box again starts empty.
    await tapKey(tester, 'key-add-deepseek');
    expect(
      tester.widget<TextField>(byKey('key-text-deepseek')).controller!.text,
      '',
    );

    // It is there after a restart, and a second key takes its place.
    final again = await studio(tester);
    expect(
      again.keys.stateOf(again.connections.byId('deepseek')!),
      KeyState.saved,
    );
    await tapMenu(tester, 'studio-connections');
    await pasteKey(tester, 'deepseek', otherKey);
    expect(vault.values.values.single, isNot(contains(fakeKey)));
    await tapKey(tester, 'key-remove-deepseek');
    expect(vault.values, isEmpty);
    expect(textOf(tester, 'key-state-deepseek'), 'No key yet');
  });

  testWidgets('a new address asks for the key again, and the old address '
      'gets its key back', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    await pasteKey(tester, 'deepseek', fakeKey);
    await type(tester, 'address', 'https://api.example.com');
    var c = s.connections.byId('deepseek')!;
    expect(c.baseUrl, 'https://api.example.com');
    expect(await s.keys.keyFor(c), isNull, reason: 'not for this address');
    expect(textOf(tester, 'state-deepseek'), 'Needs its key again');
    expect(textOf(tester, 'key-state-deepseek'), 'The address changed');
    expect(
      textOf(tester, 'key-help-deepseek'),
      contains('https://api.deepseek.com and is never sent anywhere else'),
    );

    await type(tester, 'address', 'https://api.deepseek.com');
    c = s.connections.byId('deepseek')!;
    expect(await s.keys.keyFor(c), fakeKey);
    expect(textOf(tester, 'state-deepseek'), 'Not tested');
  });

  testWidgets('a key store that fails: said plainly, and nothing is lost', (
    tester,
  ) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    vault.broken = true;
    await pasteKey(tester, 'deepseek', fakeKey);
    expect(textOf(tester, 'key-help-deepseek'), contains('is not saved'));
    vault.broken = false;
    await pasteKey(tester, 'deepseek', fakeKey);

    vault.broken = true;
    await tapKey(tester, 'delete-deepseek');
    await tapKey(tester, 'delete-confirm');
    expect(
      s.connections.byId('deepseek'),
      isNotNull,
      reason: 'a key is never left behind without its connection',
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));

    final again = await studio(tester);
    final c = again.connections.byId('deepseek')!;
    expect(again.keys.stateOf(c), KeyState.unreadable);
    expect(again.keys.problem(c), contains('couldn\'t be read'));
  });

  testWidgets('the page stays open while a key is being saved', (tester) async {
    final slow = _SlowVault();
    vault = slow;
    await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    await tester.enterText(byKey('key-text-deepseek'), fakeKey);
    await tester.tap(byKey('key-save-deepseek'));
    await tester.pump();
    await tester.pageBack();
    await tester.pump(const Duration(seconds: 1));
    expect(byKey('connection-deepseek'), findsOneWidget);
    slow.go.complete();
    await tester.pumpAndSettle();
    expect(slow.values, hasLength(1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(byKey('connection-deepseek'), findsNothing);
  });

  testWidgets('Off blocks the test and a run, and is kept', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'ollama');
    await tapKey(tester, 'test-ollama');
    await tapKey(tester, 'pick-ollama-big-model');
    await tapKey(tester, 'on-ollama');
    expect(textOf(tester, 'state-ollama'), 'Off');
    expect(tester.widget<FilledButton>(byKey('test-ollama')).onPressed, isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    s.doc.editor.apply([const SetSetting('n2', 'connection', 'ollama')]);
    await tester.pumpAndSettle();
    final r = await s.run();
    expect(r!.outcome, RunOutcome.cantRun);
    expect(r.problems.map((p) => p.code), contains('off'));
    final again = await studio(tester);
    expect(again.connections.byId('ollama')!.enabled, isFalse);
  });

  testWidgets('boxes check what is typed, and save when they are left', (
    tester,
  ) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'sglang');

    await type(tester, 'address', 'http://192.168.1.20:30000');
    expect(boxProblem(tester, 'address'), contains('must be on this machine'));
    expect(s.connections.byId('sglang')!.baseUrl, 'http://127.0.0.1:30000');
    await type(tester, 'address', 'http://127.0.0.1:30001');
    expect(boxProblem(tester, 'address'), isNull);

    await type(tester, 'name', fakeKey);
    expect(boxProblem(tester, 'name'), contains('looks like a key'));
    await type(tester, 'name', '');
    expect(boxProblem(tester, 'name'), 'Type a name.');
    // Typed, then the page is left without Enter: still saved.
    await tester.enterText(byKey('field-name'), 'SGLang in WSL');
    await tester.pageBack();
    await tester.pumpAndSettle();
    final c = s.connections.byId('sglang')!;
    expect([c.name, c.baseUrl], ['SGLang in WSL', 'http://127.0.0.1:30001']);
    expect(everythingOnDisk(), isNot(contains(fakeKey)));
  });

  testWidgets('a key from an environment variable still works', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    await tapKey(tester, 'key-cancel-deepseek');
    await tapKey(tester, 'advanced-deepseek');
    await type(tester, 'env', fakeKey);
    expect(boxProblem(tester, 'env'), contains('not the key itself'));
    expect(boxProblem(tester, 'env'), isNot(contains(fakeKey)));
    await type(tester, 'env', 'DEEPSEEK_API_KEY');
    expect(s.connections.byId('deepseek')!.credentialRef, 'DEEPSEEK_API_KEY');
    expect(textOf(tester, 'key-state-deepseek'), 'DEEPSEEK_API_KEY is not set');
    env['DEEPSEEK_API_KEY'] = fakeKey;
    await tapKey(tester, 'test-deepseek');
    expect(textOf(tester, 'key-state-deepseek'), 'From DEEPSEEK_API_KEY');

    // A pasted key takes over from the variable.
    await pasteKey(tester, 'deepseek', otherKey);
    final c = s.connections.byId('deepseek')!;
    expect([c.credentialRef, c.usesStoredKey], [null, true]);
    expect(await s.keys.keyFor(c), otherKey);
  });

  testWidgets('add another service by its address', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await tapKey(tester, 'connections-add');
    await tapKey(tester, 'add-other');
    await tester.enterText(byKey('other-name'), 'My service');
    await tester.enterText(byKey('other-address'), 'http://api.example.com');
    await tapKey(tester, 'other-add');
    expect(textOf(tester, 'other-problem'), contains('https://'));
    expect(s.connections.isEmpty, isTrue);
    await tester.enterText(
      byKey('other-address'),
      'https://api.example.com/api/v1',
    );
    await tapKey(tester, 'other-add');
    final c = s.connections.all.single;
    expect(
      [c.id, c.name, c.baseUrl, c.chatPath, c.models.path],
      [
        'my-service',
        'My service',
        'https://api.example.com',
        '/api/v1/chat/completions',
        '/api/v1/models',
      ],
    );
    expect(byKey('key-text-my-service'), findsOneWidget);
    await tapKey(tester, 'key-cancel-my-service');
    await tapKey(tester, 'advanced-my-service');
    await type(tester, 'chat', 'nonsense');
    expect(boxProblem(tester, 'chat'), contains('/v1/models'));
    await type(tester, 'chat', '/v2/chat');
    expect(s.connections.all.single.chatPath, '/v2/chat');
  });

  testWidgets('model settings: starts, ranges, warnings, and saved with the '
      'connection', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    await tapKey(tester, 'key-cancel-deepseek');
    Map<String, Object> now() => s.connections.byId('deepseek')!.modelSettings;
    expect(now(), {'longest_reply': 4096});

    await type(tester, 'longest_reply', '393217');
    expect(boxProblem(tester, 'longest_reply'), 'Must be 1 to 393,216.');
    expect(now(), {
      'longest_reply': 4096,
    }, reason: 'a wrong value is not saved');
    await type(tester, 'longest_reply', '8,192');
    await type(tester, 'temperature', '0.7');
    expect(now(), {'longest_reply': 8192, 'temperature': 0.7});
    expect(find.text('No effect while thinking.'), findsOneWidget);

    Future<void> choose(String box, String label) async {
      final drop = find.byWidgetPredicate(
        (w) =>
            w is DropdownButtonFormField && '${w.key}'.contains("'set-$box-"),
      );
      await tester.ensureVisible(drop);
      await tester.tap(drop);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose('thinking', 'Off');
    expect(now()['thinking'], 'off');
    expect(find.text('No effect while thinking.'), findsNothing);
    await choose('thinking', "Server's default (high)");
    expect(now(), isNot(contains('thinking')));

    await tester.enterText(byKey('field-stop'), 'END\n two words ');
    await tapKey(tester, 'connection-deepseek');
    expect(now()['stop'], ['END', ' two words ']);
    await type(tester, 'temperature', '');
    expect(now(), isNot(contains('temperature')), reason: 'empty is not sent');

    // Under More, for a server on this PC.
    await addFromPreset(tester, 'ollama');
    expect(s.connections.byId('ollama')!.modelSettings, {
      'context': 16384,
      'longest_reply': 4096,
      'keep_loaded': '30m',
    });
    await tapKey(tester, 'more-ollama');
    await type(tester, 'top_k', '40');
    await choose('runs_on', 'Processor only');
    await choose('keep_loaded', 'Until you unload it');

    final again = await studio(tester);
    expect(again.connections.byId('ollama')!.modelSettings, {
      'context': 16384,
      'longest_reply': 4096,
      'top_k': 40,
      'runs_on': 'processor',
      'keep_loaded': 'never',
    });
  });

  testWidgets('a value from a file edited by hand shows what is wrong', (
    tester,
  ) async {
    disk.connections =
        '{"format":"yueming_dihuang.connections","version":1,"connections":'
        '[{"id":"o","name":"Ollama","engine":"ollama","hosted":false,'
        '"base_url":"http://127.0.0.1:11434","model":"m","models":{"path":'
        '"/api/tags","list":"models","id":"name"},"model_settings":'
        '{"context":100,"keep_loaded":"a week"}}]}';
    await studio(tester);
    await tapMenu(tester, 'studio-connections');
    expect(boxProblem(tester, 'context'), 'Must be 512 to 262,144.');
    expect(find.text('Pick one of these.'), findsOneWidget);
    await type(tester, 'context', '8192');
    expect(boxProblem(tester, 'context'), isNull);
  });

  testWidgets('privacy: how private, and what to do past that', (tester) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'ollama');
    await tester.ensureVisible(byKey('exceed-ollama'));
    await tester.tap(find.text('Private'));
    await tester.tap(find.text('Leave that part out'));
    await tester.pumpAndSettle();
    final c = s.connections.byId('ollama')!;
    expect([c.maxLabel, c.onExceed], [DataLabel.private, OnExceed.redact]);
  });

  testWidgets('a local engine given a public address shows as a service, with '
      'a limit and no secret text', (tester) async {
    final s = await studio(tester);
    s.settings.change('connections.local_any_host', true, author: Author.owner);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'ollama');
    expect(byKey('no-cost-ollama'), findsOneWidget);
    expect(find.text('Secret'), findsOneWidget);
    await type(tester, 'address', 'https://llm.example.com');
    expect(byKey('no-cost-ollama'), findsNothing);
    expect(find.text('Data leaves this PC'), findsOneWidget);
    expect(find.text('Secret'), findsNothing);
    expect(s.connections.byId('ollama')!.maxLabel, DataLabel.public);
  });

  testWidgets('Delete says what uses it, asks first, and takes the key too', (
    tester,
  ) async {
    final s = await studio(tester);
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    await pasteKey(tester, 'deepseek', fakeKey);
    s.doc.editor.apply([const SetSetting('n2', 'connection', 'deepseek')]);
    await tapKey(tester, 'connection-deepseek');
    expect(textOf(tester, 'users-deepseek'), 'Untitled on the canvas (1 node)');
    await tapKey(tester, 'delete-deepseek');
    expect(textOf(tester, 'delete-text'), contains('Untitled on the canvas'));
    expect(textOf(tester, 'delete-text'), contains('saved key is deleted too'));
    await tapKey(tester, 'delete-cancel');
    expect(s.connections.byId('deepseek'), isNotNull);
    await tapKey(tester, 'delete-deepseek');
    await tapKey(tester, 'delete-confirm');
    expect(s.connections.isEmpty, isTrue);
    expect(vault.values, isEmpty);
    expect(savedIds(), isEmpty);
    // The same id made again has no key.
    await addFromPreset(tester, 'deepseek');
    expect(textOf(tester, 'state-deepseek'), 'Needs a key');
  });

  testWidgets('the file from before is copied once, before the first change', (
    tester,
  ) async {
    const old =
        '{"format":"yueming_dihuang.connections","version":1,"connections":'
        '[{"id":"deepseek","name":"DeepSeek","engine":"deepseek","hosted":true,'
        '"base_url":"https://api.deepseek.com","model":"deepseek-flash",'
        '"credential_ref":"DEEPSEEK_API_KEY","models":{"path":"/models",'
        '"list":"data","id":"id"},"chat_path":"/chat/completions",'
        '"send_thinking_back":true}]}';
    disk.connections = old;
    env['DEEPSEEK_API_KEY'] = fakeKey;
    final s = await studio(tester);
    expect(disk.connections, old, reason: 'opening it writes nothing');
    expect(disk.oldConnections, isNull);
    expect(s.connections.byId('deepseek')!.credentialRef, 'DEEPSEEK_API_KEY');
    await tapMenu(tester, 'studio-connections');
    expect(textOf(tester, 'state-deepseek'), 'Not tested');
    await type(tester, 'name', 'My DeepSeek');
    await type(tester, 'name', 'DeepSeek two');
    expect(disk.oldConnections, old);
    expect(disk.connections, contains('DeepSeek two'));
  });

  testWidgets('the page fits the smallest window', (tester) async {
    await studio(tester, size: const Size(960, 600));
    await tapMenu(tester, 'studio-connections');
    await addFromPreset(tester, 'deepseek');
    await pasteKey(tester, 'deepseek', fakeKey);
    await tapKey(tester, 'advanced-deepseek');
    await tapKey(tester, 'connections-add');
    await tapKey(tester, 'add-other');
    expect(tester.takeException(), isNull);
  });

  testWidgets('on the canvas, one click swaps DeepSeek for Ollama, and the '
      'graph keeps only the id', (tester) async {
    final s = await studio(tester);
    for (final p in s.presets.take(2)) {
      s.connections.add(p, localAnyHost: false);
    }
    expect(s.types[connectionNodeTypeId], isNotNull);
    // The starter graph's Connection node.
    s.doc.editor.apply([const SetSetting('n2', 'connection', 'deepseek')]);
    await tester.pumpAndSettle();
    Finder shown(String t) => find.descendant(
      of: find.byKey(const ValueKey('setting-n2-connection')),
      matching: find.text(t),
    );
    expect(shown('DeepSeek'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('connection-connection-more')));
    await tester.pumpAndSettle();
    expect(shown('Ollama on this PC'), findsOneWidget);
    expect(s.doc.editor.graph.nodes['n2']!.settings['connection'], 'ollama');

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
    await tapMenu(tester, 'studio-open');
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
    // The entry that was left out is in the copy, but its key isn't.
    expect(disk.oldConnections, contains('"leaky"'));
    expect(disk.oldConnections, isNot(contains(fakeKey)));
  });
}

/// A store that takes its time to write.
class _SlowVault extends MemoryKeyVault {
  final go = Completer<void>();

  @override
  Future<void> write(String name, String value) async {
    await go.future;
    await super.write(name, value);
  }
}
