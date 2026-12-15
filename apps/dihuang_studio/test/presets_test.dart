import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/presets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every preset file is listed and bundled', () {
    final onDisk =
        Directory('presets/connections')
            .listSync()
            .map((f) => f.path.replaceAll(r'\', '/'))
            .where((p) => p.endsWith('.json'))
            .toList()
          ..sort();
    expect(onDisk, [...connectionPresetFiles]..sort());
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final file in connectionPresetFiles) {
      expect(pubspec, contains('- $file'));
    }
  });

  test('the presets load with no problems and hold no key', () async {
    final (presets, problems) = await loadConnectionPresets(rootBundle);
    expect(problems, isEmpty);
    expect(presets.map((c) => c.id), ['deepseek', 'ollama', 'sglang']);
    final byId = {for (final c in presets) c.id: c};

    final deepseek = byId['deepseek']!;
    expect(deepseek.hosted, isTrue);
    expect(deepseek.baseUrl, 'https://api.deepseek.com');
    expect(deepseek.credentialRef, 'DEEPSEEK_API_KEY');
    expect(deepseek.maxLabel, DataLabel.public);
    expect(deepseek.models.path, '/models');

    for (final local in [byId['ollama']!, byId['sglang']!]) {
      expect(local.hosted, isFalse);
      expect(local.credentialRef, isNull);
      expect(local.maxLabel, DataLabel.secret);
      expect(local.check(localAnyHost: false), isEmpty);
    }
    expect(byId['ollama']!.baseUrl, 'http://127.0.0.1:11434');
    expect(byId['ollama']!.models.path, '/api/tags');
    expect(byId['sglang']!.baseUrl, 'http://127.0.0.1:30000');
    expect(byId['sglang']!.models.path, '/v1/models');

    for (final file in connectionPresetFiles) {
      final raw = jsonDecode(File(file).readAsStringSync()) as Map;
      expect(raw.keys, isNot(contains('api_key')));
      expect(raw['model'], '', reason: 'the model is picked after Test');
    }
  });

  test('a broken preset is left out, not fatal', () async {
    final bundle = _OneBroken();
    final (presets, problems) = await loadConnectionPresets(bundle);
    expect(presets.map((c) => c.id), ['ollama', 'sglang']);
    expect(problems.single.code, 'bad_preset');
  });
}

class _OneBroken extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key.endsWith('deepseek.json')) {
      return ByteData.sublistView(utf8.encode('{nope'));
    }
    return rootBundle.load(key);
  }
}
