// The figures of a reply (tokens, first word, speed) as each kind of server
// sends them, with and without each one, and which problems surely cost
// nothing.
import 'dart:async';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'chat_test.dart' as openai;
import 'model_setting_test.dart' as lines;

void main() {
  /// A reply in two pieces from a server in the OpenAI style, with [usage].
  Future<ReplyCounts> of(
    Map<String, Object?>? usage, {
    bool thinks = false,
    bool cut = false,
  }) async {
    final server = await openai.ChatServer.start(
      (r, _) => openai.sse(
        r,
        [
          openai.chunk(
            content: thinks ? null : 'Hel',
            reasoningContent: thinks ? 'Hm' : null,
          ),
          openai.chunk(content: 'lo'),
          if (!cut) openai.chunk(finish: 'stop'),
          openai.chunk(noChoices: true, usage: usage),
          if (!cut) openai.done,
        ],
        before: (i) => Future.delayed(Duration(milliseconds: i == 1 ? 60 : 0)),
      ),
    );
    addTearDown(server.stop);
    final r = await streamChat(openai.conn(server.url), openai.request);
    expect(r.ok, !cut, reason: '$r');
    return r.counts;
  }

  (int?, int?, int?, int?) tokens(ReplyCounts c) =>
      (c.input, c.cached, c.output, c.thinking);

  test('DeepSeek: cache in the details and beside them', () async {
    final both = await of({
      'prompt_tokens': 100,
      'completion_tokens': 30,
      'total_tokens': 130,
      'prompt_tokens_details': {
        'cached_tokens': 64,
        'prompt_cache_hit_tokens': 64,
        'prompt_cache_miss_tokens': 36,
      },
      'completion_tokens_details': {'reasoning_tokens': 12},
    }, thinks: true);
    expect(tokens(both), (100, 64, 30, 12));
    final beside = await of({
      'prompt_tokens': 100,
      'completion_tokens': 30,
      'prompt_cache_hit_tokens': 0,
      'prompt_cache_miss_tokens': 100,
    });
    expect(tokens(beside), (100, 0, 30, null), reason: 'a real 0 stays 0');
  });

  test('SGLang: thinking beside the counts, cache only when it says', () async {
    final c = await of({
      'prompt_tokens': 21,
      'completion_tokens': 9,
      'reasoning_tokens': 4,
      'prompt_tokens_details': null,
    }, thinks: true);
    expect(tokens(c), (21, null, 9, 4));
    final cached = await of({
      'prompt_tokens': 21,
      'completion_tokens': 9,
      'reasoning_tokens': 0,
      'prompt_tokens_details': {'cached_tokens': 16},
    }, thinks: true);
    expect(tokens(cached), (
      21,
      16,
      9,
      null,
    ), reason: 'text was thought, so 0 means that nobody counted');
  });

  test('no counts, and counts that can\'t be true', () async {
    final none = await of(null);
    expect(tokens(none), (null, null, null, null));
    expect(none.speed, isNull);
    expect(none.firstWord, isNotNull);
    final wrong = await of({
      'prompt_tokens': 10,
      'completion_tokens': -3,
      'prompt_tokens_details': {'cached_tokens': 11},
      'completion_tokens_details': 'none',
    });
    expect(tokens(wrong), (10, null, null, null));
  });

  test(
    'first word, whole reply and speed come from the app\'s clock',
    () async {
      final c = await of({'prompt_tokens': 5, 'completion_tokens': 30});
      expect(c.took! - c.firstWord!, greaterThan(Duration(milliseconds: 50)));
      final writing = (c.took! - c.firstWord!).inMicroseconds / 1e6;
      expect(c.speed, closeTo(30 / writing, 30 / writing * .05));
    },
  );

  test('a reply that broke off keeps the counts that came', () async {
    final c = await of({'prompt_tokens': 5, 'completion_tokens': 2}, cut: true);
    expect(tokens(c), (5, null, 2, null));
  });

  test('a whole reply at once has no first word and no speed', () async {
    final server = await openai.ChatServer.start(
      (r, _) => openai.jsonAnswer(r, 200, {
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'Hi'},
            'finish_reason': 'stop',
          },
        ],
        'usage': {'prompt_tokens': 3, 'completion_tokens': 40},
      }),
    );
    addTearDown(server.stop);
    final r = await streamChat(openai.conn(server.url), openai.request);
    expect((r.inputTokens, r.outputTokens), (3, 40));
    expect((r.counts.firstWord, r.counts.speed), (null, null));
    expect(r.counts.took, isNotNull);
  });

  test('Ollama: its own cache count and writing time', () async {
    Future<ReplyCounts> of(Map<String, Object?> last) async {
      final (server, _) = await lines.linesServer([
        for (final t in ['Hel', 'lo'])
          {
            'message': {'role': 'assistant', 'content': t},
            'done': false,
          },
        {'done': true, 'done_reason': 'stop', ...last},
      ]);
      final r = await streamChat(
        lines.conn(server.url),
        lines.hi,
        profile: lines.profile,
      );
      return r.counts;
    }

    final all = await of({
      'prompt_eval_count': 40,
      'prompt_eval_cached_count': 24,
      'eval_count': 90,
      'eval_duration': 2000000000,
    });
    expect(tokens(all), (40, 24, 90, null));
    expect(all.speed, 45);
    final old = await of({'prompt_eval_count': 40, 'eval_count': 90});
    expect(tokens(old), (40, null, 90, null));
  });

  group('what surely cost nothing', () {
    Future<ChatResult> ask(
      FutureOr<void> Function(HttpRequest r, int n) handle, {
      StopSignal? stop,
    }) async {
      final server = await openai.ChatServer.start(handle);
      addTearDown(server.stop);
      return streamChat(openai.conn(server.url), openai.request, stop: stop);
    }

    test('a refused request, by its status', () async {
      for (final (status, free) in [
        (400, true),
        (401, true),
        (402, true),
        (429, true),
        (500, false),
        (503, false),
      ]) {
        final r = await ask((r, _) => openai.jsonAnswer(r, status, {}));
        expect(r.notCharged, free, reason: '$status');
      }
    });

    test('a request that never left', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final url = 'http://127.0.0.1:${server.port}';
      await server.close();
      final nobody = await streamChat(openai.conn(url), openai.request);
      expect((nobody.code, nobody.notCharged), ('not_running', true));
      final off = await streamChat(
        openai.conn(url).copyWith(enabled: false),
        openai.request,
      );
      expect((off.code, off.notCharged), ('off', true));
      final stopped = await streamChat(
        openai.conn(url),
        openai.request,
        stop: StopSignal()..stop(),
      );
      expect((stopped.code, stopped.notCharged), ('stopped', true));
    });

    test('a reply that was stopped or broke off may have cost', () async {
      final stop = StopSignal();
      final stopped = await ask((r, _) async {
        await openai.sse(
          r,
          [openai.chunk(content: 'Hel'), openai.chunk(content: 'lo')],
          before: (i) async {
            if (i == 1) {
              await Future<void>.delayed(const Duration(milliseconds: 30));
              stop.stop();
            }
          },
        );
      }, stop: stop);
      expect((stopped.code, stopped.notCharged), ('stopped', false));
      final cut = await ask(
        (r, _) => openai.sse(r, [openai.chunk(content: 'Hel')]),
      );
      expect((cut.code, cut.notCharged), ('cut_off', false));
    });
  });
}
