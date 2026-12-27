// Tools in chats with a real model on Ollama and the official file server,
// without a screen. It runs only when asked, as it needs Ollama, a model and,
// once per run, npm:
//
//   DIHUANG_LIVE_MODEL=qwen3.5:4b flutter test test/live_ollama_test.dart
//
// DIHUANG_LIVE_OLLAMA sets another port or name of this PC.
//
// ignore_for_file: avoid_print, as the output is where a run is read.
//
// What a model writes changes from run to run, so only facts are checked: what
// was sent, which tools ran and what is on disk, never the wording of a reply.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:dihuang_studio/chat_desk.dart';
import 'package:dihuang_studio/chat_library.dart';
import 'package:dihuang_studio/presets.dart';
import 'package:dihuang_studio/program_shelf.dart';
import 'package:dihuang_studio/server_client.dart';
import 'package:dihuang_studio/storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _sep = Platform.pathSeparator;

/// How many times the cases that depend on the model's choices run.
const _times = 3;

/// Plain words, so neither the app nor the secret scan takes one for a key.
const _words = [
  'walnut',
  'lantern',
  'meadow',
  'pelican',
  'harbor',
  'thimble',
  'glacier',
  'saddle',
  'orchid',
  'compass',
];

const _perTest = Timeout(Duration(minutes: 5));

/// One request as the app sent it.
class _Sent {
  _Sent(this.method, this.path, this.body);
  final String method, path;
  final Map<String, Object?> body;

  /// True when the app hung up before the answer had ended.
  bool hungUp = false;

  List<Map<String, Object?>> get messages =>
      (body['messages'] as List).cast<Map<String, Object?>>();
}

/// Sits between the app and Ollama, so a test can see what was really sent.
/// Each piece goes on as it arrives, or streaming and Stop would not be real.
class _Recorder {
  _Recorder._(this._server, this._to) {
    _server.listen(_pass);
  }

  static Future<_Recorder> start(Uri to) async =>
      _Recorder._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), to);

  final HttpServer _server;
  final Uri _to;
  final sent = <_Sent>[];

  String get address => 'http://127.0.0.1:${_server.port}';

  Future<void> close() => _server.close(force: true);

  Future<void> _pass(HttpRequest q) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    var over = false;
    try {
      final body = await utf8.decoder.bind(q).join();
      final kept = _Sent(
        q.method,
        q.uri.path,
        body.isEmpty ? const {} : jsonDecode(body) as Map<String, Object?>,
      );
      sent.add(kept);
      final out = await client.openUrl(q.method, _to.replace(path: q.uri.path));
      out.headers.contentType = q.headers.contentType;
      out.add(utf8.encode(body));
      final back = await out.close();
      // A server's response object says nothing when its client leaves, and
      // drops what is written after. The bare socket does tell.
      q.response
        ..statusCode = back.statusCode
        ..persistentConnection = false;
      q.response.headers
        ..contentType = back.headers.contentType
        ..chunkedTransferEncoding = false;
      final socket = await q.response.detachSocket();
      unawaited(socket.done.then((_) {}, onError: (_) {}));
      void gone() {
        if (over) return;
        over = kept.hungUp = true;
        // Closing this end makes Ollama stop writing.
        client.close(force: true);
      }

      socket.listen((_) {}, onDone: gone, onError: (_) => gone());
      await for (final piece in back) {
        if (over) break;
        socket.add(piece);
        await socket.flush();
      }
      over = true;
      await socket.close();
    } on Object {
      // Either end went away; the test sees it in what the app got.
    } finally {
      client.close(force: true);
    }
  }
}

/// A line to Ollama itself, past the recorder, for what the test alone asks.
Future<Map<String, Object?>> _ollama(
  Uri base,
  String method,
  String path, [
  Object? body,
]) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final q = await client.openUrl(method, base.replace(path: path));
    if (body != null) {
      q.headers.contentType = ContentType.json;
      q.add(utf8.encode(jsonEncode(body)));
    }
    final r = await q.close();
    final text = await utf8.decoder.bind(r).join();
    if (r.statusCode != 200) {
      throw StateError('Ollama said ${r.statusCode} to $path: $text');
    }
    return jsonDecode(text) as Map<String, Object?>;
  } finally {
    client.close(force: true);
  }
}

/// The entry of `/api/ps` for [model], or null when it isn't loaded.
Future<Map<String, Object?>?> _loaded(Uri base, String model) async {
  final all = (await _ollama(base, 'GET', '/api/ps'))['models'] as List? ?? [];
  final name = model.contains(':') ? model : '$model:latest';
  return all
      .cast<Map<String, Object?>>()
      .where((m) => m['name'] == name || m['model'] == name)
      .firstOrNull;
}

/// The files in [folder] and what each holds.
Map<String, String> _inside(Directory folder) => {
  for (final f in folder.listSync(recursive: true).whereType<File>())
    f.path.substring(folder.path.length + 1): f.readAsStringSync(),
};

/// What happened, for a failure's message.
String _evidence(ChatDesk desk, String id) {
  final last = desk.library.byId(id)?.messages.lastOrNull;
  if (last == null) return 'No message. Notice: ${desk.noticeOf(id)}';
  String short(String t) => t.length > 600 ? '${t.substring(0, 600)}…' : t;
  return [
    'problem: ${last.problemCode} ${last.problem ?? ''}',
    'notice: ${desk.noticeOf(id)}',
    'reply: ${short(last.text)}',
    'thinking: ${short(last.thinking)}',
    for (final s in last.steps)
      'step ${s.id}: ${s.name} ${s.status.name} ${s.code ?? ''} '
          'sent ${short(s.sent)} got ${short(s.returned)}',
  ].join('\n');
}

/// Sends [text] and waits for the whole reply. [yes] answers every question
/// about [allow]; all others get a no. [seen] hears of every change on the way.
Future<SavedMessage> _say(
  ChatDesk desk,
  String id,
  String text, {
  String? allow,
  bool yes = false,
  List<ToolAsk>? asked,
  void Function(LiveReply live)? seen,
}) async {
  expect(await desk.send(id, text), isTrue, reason: desk.noticeOf(id));
  final live = desk.liveOf(id)!;
  void look() => seen?.call(live);
  live.addListener(look);
  // Ends before the test's own limit, so that there is something to read.
  final watch = Stopwatch()..start();
  while (desk.liveOf(id) != null) {
    final ask = live.ask;
    if (ask != null) {
      asked?.add(ask);
      live.answer(yes && ask.tool.name == allow);
    }
    if (watch.elapsed > const Duration(minutes: 4, seconds: 30)) {
      desk.stop(id);
      await desk.finish();
      fail('No whole reply in time.\n${_evidence(desk, id)}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return desk.library.byId(id)!.messages.last;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final model = (Platform.environment['DIHUANG_LIVE_MODEL'] ?? '').trim();

  group(
    'with a real model on Ollama',
    () {
      late Uri ollama;
      late _Recorder recorder;
      late bool wasLoaded;
      late Directory temp, shared;
      late ProgramShelf shelf;
      late Map<String, EngineProfile> profiles;
      late Connection preset;
      late ServerPreset files;
      late ToolServer reading, writing;
      late String first, second, notes;

      // The binding answers every request itself unless told not to.
      setUp(() => HttpOverrides.global = null);

      Future<ToolServer> listed(ToolServer s) async {
        final report = await testServer(
          s,
          program: await shelf.startOf(s, files.program),
        );
        expect(report.ok, isTrue, reason: report.message);
        print(
          '${report.title}, ${s.readOnly ? 'read only' : 'read and change'}: '
          '${[for (final t in report.tools) '${t.name}(readOnly=${t.readOnly})'].join(', ')}',
        );
        return s.copyWith(tools: report.tools);
      }

      // The download happens here, where the limit is 12 minutes.
      setUpAll(() async {
        HttpOverrides.global = null;
        ollama = Uri.parse(
          Platform.environment['DIHUANG_LIVE_OLLAMA'] ??
              'http://127.0.0.1:11434',
        );
        // The chats and files of a test must not leave this PC.
        expect(
          Connection.isThisMachine(ollama.host),
          isTrue,
          reason: 'DIHUANG_LIVE_OLLAMA must be an address of this PC.',
        );
        wasLoaded = await _loaded(ollama, model) != null;
        recorder = await _Recorder.start(ollama);
        profiles = await loadEngineProfiles(rootBundle);
        preset = (await loadConnectionPresets(rootBundle)).$1
            .singleWhere((c) => c.id == 'ollama');
        files = (await loadServerPresets(rootBundle))['files']!;

        // Side by side, as the app refuses a shared folder in or around its
        // own.
        temp = Directory.systemTemp.createTempSync('dihuang_live');
        final root = temp.resolveSymbolicLinksSync();
        shared = Directory('$root${_sep}shared')..createSync();
        shelf = ProgramShelf(Directory('$root${_sep}app${_sep}programs'));
        expect(await shelf.download('files', files.program!), isNull);

        final words = [..._words]..shuffle(Random.secure());
        first = words[0];
        second = words[1];
        notes = '${shared.path}${_sep}notes.txt';
        File(notes).writeAsStringSync(
          'The first code word is $first.\nThe second code word is $second.\n',
        );
        reading = await listed(files.server.copyWith(folders: [shared.path]));
        writing = await listed(reading.copyWith(readOnly: false));
      });

      tearDownAll(() async {
        await ServerSession.closePrograms();
        await recorder.close();
        for (var i = 0; temp.existsSync(); i++) {
          try {
            temp.deleteSync(recursive: true);
          } on FileSystemException {
            // Windows may still hold a file of a program that just ended.
            if (i == 9) rethrow;
            await Future<void>.delayed(const Duration(seconds: 1));
          }
        }
        // A model that someone else had loaded is left as it was.
        if (!wasLoaded) {
          await _ollama(ollama, 'POST', '/api/generate', {
            'model': model,
            'keep_alive': 0,
          });
        }
      });

      /// A desk as the app sets one up, with [server] added and nothing ticked.
      ChatDesk desk([ToolServer? server]) {
        final profile = profiles['ollama']!;
        final connections = ConnectionLibrary()
          ..add(
            preset.copyWith(
              baseUrl: recorder.address,
              model: model,
              // What the app gives a new connection, made as steady as a
              // model gets.
              modelSettings: {
                ...profile.starts,
                'temperature': 0,
                'thinking': 'off',
              },
            ),
            localAnyHost: false,
          );
        final servers = ServerLibrary()..add(server ?? reading);
        final made = ChatDesk(
          library: ChatLibrary(MemoryStorage()),
          connections: connections,
          settings: SettingsStore(coreSettings),
          approvals: RunApprovals(),
          approve: (asks) async => true,
          // As `_chat` in main.dart: without the profile it is another
          // address and the model's settings are lost.
          chat:
              (
                c,
                request, {
                limits = const ChatLimits(),
                readEnvironment,
                onPiece,
                stop,
              }) => streamChat(
                c,
                request,
                limits: limits,
                readEnvironment: readEnvironment,
                onPiece: onPiece,
                stop: stop,
                profile: profiles[c.engine],
              ),
          servers: ServerAccess(
            library: servers,
            open: (s) async => ServerSession.open(
              s,
              program: await shelf.startOf(s, files.program),
            ),
            ask: (_, _) => throw StateError('a chat asks in the chat'),
            problem: (s) => shelf.problem(s, files.program),
            starts: {'files': files.startTools},
          ),
        );
        return made;
      }

      Future<void> over(ChatDesk d) async {
        await d.finish();
        d.dispose();
      }

      ChatDesk own([ToolServer? server]) {
        final d = desk(server);
        addTearDown(() => over(d));
        return d;
      }

      /// Ticks what a box starts with, which only reads, and [more].
      void tick(ChatDesk d, String id, [List<String> more = const []]) {
        final server = d.servers!.library.byId('files')!;
        final picks = {...d.servers!.startPicks(server).keys, ...more};
        for (final t in server.tools.where((t) => picks.contains(t.name))) {
          d.setTool(id, server.id, t, on: true);
        }
      }

      test('a: a plain chat streams, counts and uses the settings', () async {
        final d = own();
        final id = d.current.id;
        final from = recorder.sent.length;
        final grew = <String>{};
        final r = await _say(
          d,
          id,
          'Write the numbers from one to twenty as words.',
          seen: (live) {
            if (live.text.isNotEmpty) grew.add(live.text);
          },
        );
        final why = _evidence(d, id);
        expect(r.problemCode, isNull, reason: why);
        expect(grew.length, greaterThan(1), reason: 'Not in pieces.\n$why');
        expect(r.counts.input, greaterThan(0), reason: why);
        expect(r.counts.output, greaterThan(0), reason: why);
        final sent = recorder.sent.skip(from).single;
        expect((sent.method, sent.path), ('POST', '/api/chat'));
        expect((sent.body['options'] as Map)['num_ctx'], 16384);
        final ps = await _loaded(ollama, model);
        print(
          'a: ${grew.length} pieces, ${r.counts.input} in, '
          '${r.counts.output} out, context ${ps?['context_length']}',
        );
        expect(ps?['context_length'], 16384, reason: '$ps');
      }, timeout: _perTest);

      test(
        'b: thinking is apart from the answer when on, gone when off',
        () async {
          for (final on in [true, false]) {
            final d = own();
            final id = d.current.id;
            d.setModelSetting(id, 'thinking', on ? 'on' : 'off');
            final from = recorder.sent.length;
            final r = await _say(d, id, 'What is 17 plus 25?');
            final why = 'thinking ${on ? 'on' : 'off'}\n${_evidence(d, id)}';
            expect(r.problemCode, isNull, reason: why);
            expect(recorder.sent.skip(from).single.body['think'], on);
            expect(r.text.trim(), isNotEmpty, reason: why);
            if (on) {
              expect(r.thinking.trim(), isNotEmpty, reason: why);
              expect(r.text, isNot(contains(r.thinking.trim())), reason: why);
              expect(r.text, isNot(contains('</think>')), reason: why);
            } else {
              expect(r.thinking, isEmpty, reason: why);
            }
          }
        },
        timeout: _perTest,
      );

      for (var run = 1; run <= _times; run++) {
        group('c and d, run $run', () {
          // One chat for both: the follow-up is about the first reply.
          ChatDesk? both;
          tearDownAll(() async {
            if (both case final d?) await over(d);
          });

          test(
            'c run $run of $_times: reads the file for the first word',
            () async {
              final d = both = desk();
              final id = d.current.id;
              tick(d, id);
              final asked = <ToolAsk>[];
              final r = await _say(
                d,
                id,
                'Read the file $notes and tell me only the first code word in '
                'it.',
                asked: asked,
              );
              final why = _evidence(d, id);
              expect(r.problemCode, isNull, reason: why);
              expect(
                r.steps.where(
                  (s) =>
                      s.tool == 'read_text_file' && s.status == StepStatus.done,
                ),
                isNotEmpty,
                reason: why,
              );
              expect(asked, isEmpty, reason: why);
              expect(r.text.toLowerCase(), contains(first), reason: why);
            },
            timeout: _perTest,
          );

          test(
            'd run $run of $_times: the follow-up has the tool\'s answer',
            () async {
              final d = both;
              expect(
                d?.current.messages,
                hasLength(2),
                reason: 'c gave nothing',
              );
              final id = d!.current.id;
              // Some models read only the first line, so what must be there is
              // what was read, not the second word.
              final read = d.current.messages.last.steps
                  .lastWhere(
                    (s) =>
                        s.tool == 'read_text_file' &&
                        s.status == StepStatus.done,
                  )
                  .returned
                  .trim();
              expect(read, isNotEmpty);
              final from = recorder.sent.length;
              final r = await _say(d, id, 'Now tell me the second code word.');
              final why = _evidence(d, id);
              final sent = recorder.sent.skip(from).toList();
              expect(sent, isNotEmpty, reason: why);
              // The first request holds only what came before this question, so
              // the text there is from the earlier use of the tool.
              for (final q in [sent.first, sent.last]) {
                expect(
                  q.messages.where(
                    (m) =>
                        m['role'] == 'tool' && '${m['content']}'.contains(read),
                  ),
                  isNotEmpty,
                  reason:
                      'No earlier tool answer in ${jsonEncode(q.body)}\n$why',
                );
              }
              expect(r.problemCode, isNull, reason: why);
              print('d run $run: read again ${r.steps.isNotEmpty}');
              expect(r.text.toLowerCase(), contains(second), reason: why);
            },
            timeout: _perTest,
          );
        });
      }

      for (var run = 1; run <= _times; run++) {
        for (final yes in [false, true]) {
          final how = yes ? 'Yes' : 'No';
          test('e $how run $run of $_times: a write waits for the owner', () async {
            const text = 'The blue kettle is on the top shelf.';
            final d = own(writing);
            final id = d.current.id;
            tick(d, id, ['write_file']);
            final before = _inside(shared);
            final asked = <ToolAsk>[];
            final r = await _say(
              d,
              id,
              'Create the file ${shared.path}${_sep}made_${how}_$run.txt with '
              'exactly this as its whole content: $text',
              allow: 'write_file',
              yes: yes,
              asked: asked,
            );
            final why = _evidence(d, id);
            final after = _inside(shared);
            expect(
              asked.where((a) => a.tool.name == 'write_file'),
              isNotEmpty,
              reason: 'No question for write_file.\n$why',
            );
            // What was there stays as it was.
            expect(
              {for (final name in before.keys) name: after[name]},
              before,
              reason: why,
            );
            final made = [
              for (final name in after.keys)
                if (!before.containsKey(name)) name,
            ];
            if (yes) {
              expect(made, hasLength(1), reason: why);
              // A file commonly ends in a newline, which a model may add
              // without being wrong about the content.
              expect(after[made.single], anyOf(text, '$text\n'), reason: why);
            } else {
              expect(made, isEmpty, reason: why);
              final writes = r.steps.where((s) => s.tool == 'write_file');
              expect(writes, isNotEmpty, reason: why);
              expect(
                writes.every((s) => s.status == StepStatus.notRun),
                isTrue,
                reason: why,
              );
            }
          }, timeout: _perTest);
        }
      }

      test('f: Stop keeps what came, and the chat goes on', () async {
        final d = own();
        final id = d.current.id;
        final from = recorder.sent.length;
        var stopped = false;
        final r = await _say(
          d,
          id,
          'Write a story of at least 800 words about a lighthouse.',
          seen: (live) {
            if (!stopped && live.text.length > 40) {
              stopped = true;
              d.stop(id);
            }
          },
        );
        final why = _evidence(d, id);
        expect(stopped, isTrue, reason: 'No text to stop.\n$why');
        expect(r.problemCode, 'stopped', reason: why);
        expect(r.text, isNotEmpty, reason: why);
        final next = await _say(d, id, 'Now answer with one short sentence.');
        print('f: Ollama was hung up on: ${recorder.sent[from].hungUp}');
        expect(next.problemCode, isNull, reason: _evidence(d, id));
        expect(next.text.trim(), isNotEmpty, reason: _evidence(d, id));
      }, timeout: _perTest);

      test('g: with nothing ticked, no tools are sent or used', () async {
        final d = own();
        final id = d.current.id;
        final from = recorder.sent.length;
        final r = await _say(d, id, 'What is in the file $notes?');
        final why = _evidence(d, id);
        expect(r.problemCode, isNull, reason: why);
        final sent = recorder.sent.skip(from).toList();
        expect(sent, isNotEmpty, reason: why);
        for (final q in sent) {
          expect(q.body['tools'] ?? const [], isEmpty, reason: why);
        }
        expect(r.steps, isEmpty, reason: why);
      }, timeout: _perTest);
    },
    skip: model.isEmpty
        ? 'Set DIHUANG_LIVE_MODEL, such as qwen3.5:4b, to run these against '
              'Ollama on this PC.'
        : null,
  );
}
