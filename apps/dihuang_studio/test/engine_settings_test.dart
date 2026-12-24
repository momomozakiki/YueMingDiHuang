// The model settings of every kind of server, from the presets the app ships:
// both ends of each range, every "no effect" warning, and the exact request.
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/presets.dart';
import 'package:flutter_test/flutter_test.dart';

EngineProfile profile(String engine) {
  final (p, why) = EngineProfile.fromJson(
    jsonDecode(File('presets/engines/$engine.json').readAsStringSync()),
  );
  return p ?? (throw StateError('$engine: $why'));
}

Connection preset(
  String engine, {
  String model = 'm',
  Map<String, Object> settings = const {},
}) {
  if (engine == otherEngine) {
    return otherService(
      id: 'o',
      name: 'Other',
      address: 'https://api.example.com/v1',
    ).$1!.copyWith(model: model, modelSettings: settings);
  }
  final (c, _) = Connection.fromJson(
    jsonDecode(File('presets/connections/$engine.json').readAsStringSync()),
  );
  return c!.copyWith(model: model, modelSettings: settings);
}

const hi = ChatRequest(messages: [ChatMessage('user', 'Hi')], maxTokens: 77);

Map<String, Object?> body(
  String engine,
  Map<String, Object> settings, {
  ChatRequest request = hi,
}) => (jsonDecode(
  jsonEncode(
    chatBody(preset(engine, settings: settings), request, profile(engine)),
  ),
) as Map).cast();

/// The parts of every request in the OpenAI style.
const openAi = {
  'model': 'm',
  'messages': [
    {'role': 'user', 'content': 'Hi'},
  ],
  'stream': true,
  'stream_options': {'include_usage': true},
};

const plain = {
  'model': 'm',
  'messages': [
    {'role': 'user', 'content': 'Hi'},
  ],
  'stream': true,
};

/// Each number setting: smallest, largest, and where it goes.
const ranges = {
  'deepseek': {
    'longest_reply': (1, 393216, 'max_tokens'),
    'temperature': (0, 2, 'temperature'),
    'top_p': (0.01, 1, 'top_p'),
  },
  'ollama': {
    'context': (512, 262144, 'options.num_ctx'),
    'longest_reply': (16, 1048576, 'options.num_predict'),
    'temperature': (0, 2, 'options.temperature'),
    'top_p': (0, 1, 'options.top_p'),
    'top_k': (0, 1000, 'options.top_k'),
    'min_p': (0, 1, 'options.min_p'),
    'repeat_penalty': (0, 2, 'options.repeat_penalty'),
    'presence_penalty': (-2, 2, 'options.presence_penalty'),
    'frequency_penalty': (-2, 2, 'options.frequency_penalty'),
    'look_back': (-1, 4096, 'options.repeat_last_n'),
    'seed': (0, 2147483647, 'options.seed'),
    'processor_threads': (1, 256, 'options.num_thread'),
  },
  'sglang': {
    'longest_reply': (16, 1048576, 'max_tokens'),
    'temperature': (0, 2, 'temperature'),
    'top_p': (0, 1, 'top_p'),
    'top_k': (0, 1000, 'top_k'),
    'min_p': (0, 1, 'min_p'),
    'repeat_penalty': (0, 2, 'repetition_penalty'),
    'presence_penalty': (-2, 2, 'presence_penalty'),
    'frequency_penalty': (-2, 2, 'frequency_penalty'),
    'seed': (0, 2147483647, 'seed'),
  },
  'other': {
    'longest_reply': (1, 393216, 'max_tokens'),
    'temperature': (0, 2, 'temperature'),
    'top_p': (0, 1, 'top_p'),
  },
};

Object? at(Map<String, Object?> body, String path) {
  Object? v = body;
  for (final p in path.split('.')) {
    v = (v as Map?)?[p];
  }
  return v;
}

void main() {
  for (final MapEntry(key: engine, value: table) in ranges.entries) {
    group(engine, () {
      final p = profile(engine);

      test('every number setting is in the table', () {
        expect({
          for (final s in p.settings)
            if (s.kind == ModelSettingKind.whole ||
                s.kind == ModelSettingKind.number)
              s.id,
        }, table.keys.toSet());
      });

      test('both ends of each range are taken and sent, and past them is '
          'refused', () {
        for (final MapEntry(key: id, value: (min, max, path))
            in table.entries) {
          final s = p.setting(id)!;
          for (final end in [min, max]) {
            final (v, why) = s.read('$end');
            expect([v, why], [end, null], reason: '$id $end');
            // The longest reply arrives as the request's own limit.
            final sent = chatBody(
              preset(engine, settings: {id: v!}),
              ChatRequest(
                messages: hi.messages,
                maxTokens: longestReplyOf(
                  preset(engine, settings: {id: v}),
                  77,
                ),
              ),
              p,
            );
            expect(at(sent, path), end, reason: '$id $end');
          }
          final step = s.kind == ModelSettingKind.whole ? 1 : 0.001;
          for (final past in [min - step, max + step]) {
            expect(s.read('$past').$2, startsWith('Must be'), reason: id);
            final c = preset(engine, settings: {id: past});
            expect(p.problem(c), contains(s.label));
          }
          expect(s.read('').$1, isNull, reason: 'empty leaves it out');
          expect(s.read('abc').$2, 'Type a number.');
          if (s.kind == ModelSettingKind.whole) {
            expect(s.read('${min + 1}.5').$2, 'Type a whole number.');
          }
        }
      });

      test('stop words: how many, and how long', () {
        final s = p.setting('stop')!;
        final (count, each) = engine == 'ollama' || engine == 'sglang'
            ? (8, 64)
            : (16, 512);
        String many(int n, int long) => List.filled(n, 'x' * long).join('\n');
        expect(s.read(many(count, each)).$2, isNull);
        expect(s.read(many(count + 1, 1)).$2, contains('At most $count'));
        expect(s.read(many(1, each + 1)).$2, contains('at most $each'));
        expect(s.read('a\n\nb').$2, 'No empty lines.');
        // A letter of three bytes counts as three where bytes count.
        expect(s.read('字' * (each ~/ 2)).$2, s.bytes ? isNotNull : isNull);
        final sent = body(engine, {
          'stop': ['END', ' two words '],
        });
        expect(at(sent, s.at), ['END', ' two words ']);
      });

      test('a new connection starts with values that can be sent', () {
        final c = preset(engine, settings: p.starts);
        expect(p.problem(c), isNull);
        expect(p.starts['longest_reply'], 4096);
        for (final s in p.settings) {
          expect(p.noEffectOf(c, s.id), isNull, reason: s.id);
        }
        // Saved and read back the same.
        final (again, problems) = Connection.fromJson(
          jsonDecode(jsonEncode(c.toJson())),
        );
        expect(problems, isEmpty);
        expect(again, c);
      });
    });
  }

  test('nothing set: only the longest reply goes along', () {
    expect(body('deepseek', {}), {...openAi, 'max_tokens': 77});
    expect(body('sglang', {}), {...openAi, 'max_tokens': 77});
    expect(body('other', {}), {...openAi, 'max_tokens': 77});
    expect(body('ollama', {}), {
      ...plain,
      'options': {'num_predict': 77},
    });
  });

  test('DeepSeek: the exact request for each thinking level', () {
    Object? of(String thinking) => body('deepseek', {'thinking': thinking});
    expect(of('off'), {
      ...openAi,
      'max_tokens': 77,
      'thinking': {'type': 'disabled'},
    });
    for (final level in ['low', 'high', 'max']) {
      expect(of(level), {
        ...openAi,
        'max_tokens': 77,
        'thinking': {'type': 'enabled'},
        'reasoning_effort': level,
      });
    }
  });

  test('Ollama: the exact request with every setting', () {
    expect(
      body('ollama', {
        'thinking': 'off',
        'context': 16384,
        'temperature': 0.7,
        'keep_loaded': 'never',
        'too_long': 'stop',
        'top_p': 0.9,
        'top_k': 40,
        'min_p': 0.05,
        'repeat_penalty': 1.1,
        'presence_penalty': 0.5,
        'frequency_penalty': -0.5,
        'look_back': 64,
        'reply_room': 'drop',
        'seed': 7,
        'stop': ['END'],
        'runs_on': 'graphics',
        'processor_threads': 8,
      }),
      {
        ...plain,
        'think': false,
        'keep_alive': -1,
        'truncate': false,
        'shift': true,
        'options': {
          'num_predict': 77,
          'num_ctx': 16384,
          'temperature': 0.7,
          'top_p': 0.9,
          'top_k': 40,
          'min_p': 0.05,
          'repeat_penalty': 1.1,
          'presence_penalty': 0.5,
          'frequency_penalty': -0.5,
          'repeat_last_n': 64,
          'seed': 7,
          'stop': ['END'],
          'num_gpu': 999,
          'num_thread': 8,
        },
      },
    );
    for (final (id, value, path, sent) in [
      ('thinking', 'on', 'think', true),
      ('keep_loaded', '1m', 'keep_alive', '1m'),
      ('keep_loaded', '5m', 'keep_alive', '5m'),
      ('keep_loaded', '15m', 'keep_alive', '15m'),
      ('keep_loaded', '30m', 'keep_alive', '30m'),
      ('keep_loaded', '1h', 'keep_alive', '1h'),
      ('reply_room', 'stop', 'shift', false),
      ('runs_on', 'processor', 'options.num_gpu', 0),
    ]) {
      expect(at(body('ollama', {id: value}), path), sent, reason: value);
    }
  });

  test('SGLang: the exact request with every setting', () {
    expect(
      body('sglang', {
        'thinking': 'on',
        'temperature': 0.7,
        'top_p': 0.9,
        'top_k': 40,
        'min_p': 0.05,
        'repeat_penalty': 1.1,
        'presence_penalty': 0.5,
        'frequency_penalty': -0.5,
        'seed': 7,
        'stop': ['END'],
      }),
      {
        ...openAi,
        'max_tokens': 77,
        'chat_template_kwargs': {'enable_thinking': true},
        'temperature': 0.7,
        'top_p': 0.9,
        'top_k': 40,
        'min_p': 0.05,
        'repetition_penalty': 1.1,
        'presence_penalty': 0.5,
        'frequency_penalty': -0.5,
        'seed': 7,
        'stop': ['END'],
      },
    );
    expect(body('sglang', {'thinking': 'off'})['chat_template_kwargs'], {
      'enable_thinking': false,
    });
  });

  test('every choice is known by name, and no other value is taken', () {
    for (final engine in ranges.keys) {
      for (final s in profile(engine).settings) {
        if (s.kind != ModelSettingKind.choice) continue;
        expect(s.options.first.value, '', reason: 'the server\'s own first');
        expect(s.problem('nonsense'), isNotNull);
      }
    }
  });

  test('DeepSeek: each warning for a setting that does nothing', () {
    final p = profile('deepseek');
    String? why(String model, String? thinking, String id) => p.noEffectOf(
      preset(
        'deepseek',
        model: model,
        settings: {'temperature': 1, 'top_p': 0.9, 'thinking': ?thinking},
      ),
      id,
    );
    const flash = 'deepseek-flash', pro = 'deepseek-v4-pro';
    for (final model in [flash, pro]) {
      for (final on in [null, 'low', 'high', 'max']) {
        expect(why(model, on, 'temperature'), 'No effect while thinking.');
      }
      expect(why(model, 'off', 'temperature'), isNull);
    }
    expect(why(flash, 'off', 'top_p'), contains('thinking off'));
    expect(why(flash, 'high', 'top_p'), isNull);
    expect(why(flash, null, 'top_p'), isNull);
    expect(why(pro, null, 'top_p'), contains('while thinking'));
    expect(why(pro, 'max', 'top_p'), contains('while thinking'));
    expect(why(pro, 'off', 'top_p'), isNull);
    // A setting left empty needs no warning.
    expect(p.noEffectOf(preset('deepseek', model: flash), 'temperature'), null);
  });

  test('tools in use: each server gets the shape it takes', () {
    const request = ChatRequest(
      messages: [
        ChatMessage('user', 'Weather?'),
        ChatMessage.assistant(
          '',
          thinking: 'I need the tool.',
          toolCalls: [ChatToolCall('call_9', 'weather', '{"city":"Ipoh"}')],
        ),
        ChatMessage.tool('call_9', 'Rain'),
      ],
      maxTokens: 77,
      tools: [
        ChatTool('weather', 'The weather', {'type': 'object'}),
      ],
    );
    final ollama = body('ollama', {}, request: request);
    expect((ollama['messages'] as List).skip(1), [
      {
        'role': 'assistant',
        'content': '',
        'thinking': 'I need the tool.',
        'tool_calls': [
          {
            'function': {
              'name': 'weather',
              'arguments': {'city': 'Ipoh'},
            },
          },
        ],
      },
      {'role': 'tool', 'content': 'Rain', 'tool_name': 'weather'},
    ]);
    final deepseek = body('deepseek', {}, request: request);
    expect((deepseek['messages'] as List)[1], {
      'role': 'assistant',
      'content': '',
      'reasoning_content': 'I need the tool.',
      'tool_calls': [
        {
          'id': 'call_9',
          'type': 'function',
          'function': {'name': 'weather', 'arguments': '{"city":"Ipoh"}'},
        },
      ],
    });
    expect(ollama['tools'], deepseek['tools']);
  });
}
