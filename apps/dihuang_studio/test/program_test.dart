// Servers that run as a program on this PC: getting one, starting it, and
// being sure that it ends.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart' hide Link;
import 'package:dihuang_studio/presets.dart';
import 'package:dihuang_studio/program_shelf.dart';
import 'package:dihuang_studio/server_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final sep = Platform.pathSeparator;

/// Dart itself, which stands in for Node.js.
final dart = [
  Platform.environment['FLUTTER_ROOT']!,
  'bin',
  'cache',
  'dart-sdk',
  'bin',
  Platform.isWindows ? 'dart.exe' : 'dart',
].join(sep);

bool alive(int pid) => Platform.isWindows
    ? '${Process.runSync('tasklist', ['/FI', 'PID eq $pid']).stdout}'.contains(
        '$pid',
      )
    : Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('dihuang'));
  tearDown(() async {
    await ServerSession.closePrograms();
    temp.deleteSync(recursive: true);
  });

  final server = ToolServer(
    id: 'files',
    name: 'Files',
    kind: 'files',
    address: '',
    program: 'files',
    folders: [Platform.isWindows ? r'C:\Notes & more' : '/notes & more'],
  );

  group('a line to a program', () {
    ProgramStart start(String how, [List<String> more = const []]) =>
        ProgramStart(
          dart,
          [
            '${Directory.current.path}${sep}test${sep}pretend_program.dart',
            how,
            ...more,
          ],
          {
            for (final MapEntry(:key, :value) in Platform.environment.entries)
              if (const {
                'PATH',
                'HOME',
                'SYSTEMROOT',
                'USERPROFILE',
                'LOCALAPPDATA',
                'APPDATA',
                'TEMP',
                'TMP',
              }.contains(key.toUpperCase()))
                key: value,
          },
          Directory.current.path,
        );

    Future<ServerSession> open(
      String how, {
      int seconds = 30,
      List<String> more = const [],
    }) => ServerSession.open(
      server,
      program: start(how, more),
      limits: ConnectionLimits(seconds: seconds),
    );

    Future<String> why(Future<Object?> f) async {
      try {
        return 'worked: ${await f}';
      } on ServerProblem catch (e) {
        return e.code;
      }
    }

    const time = Duration(seconds: 20);

    test('lists its tools, uses one, and ends when it is closed', () async {
      final s = await open('works', more: ['--read-only', r'a "b" & c %PATH%']);
      expect(s.title, 'Pretend files 1');
      expect(s.tools.map((t) => t.name), isNot(contains('write')));
      final a = await s.call('read', {}, time: time);
      expect(a.text, startsWith('read is done'));
      final pid = int.parse(a.text.split(' ').last);
      expect(alive(pid), isTrue);
      // What it is given arrives as it is: no shell reads it.
      expect(jsonDecode((await s.call('arguments', {}, time: time)).text), [
        'works',
        '--read-only',
        r'a "b" & c %PATH%',
      ]);
      await s.close();
      expect(alive(pid), isFalse);
    });

    test('closing the app closes every program', () async {
      final pids = <int>[];
      for (var i = 0; i < 2; i++) {
        final s = await open('works');
        final a = await s.call('read', {}, time: time);
        pids.add(int.parse(a.text.split(' ').last));
      }
      expect(pids.every(alive), isTrue);
      await ServerSession.closePrograms();
      expect(pids.any(alive), isFalse);
    });

    test('a crash is said, and it isn\'t started again by itself', () async {
      final s = await open('works');
      final watch = Stopwatch()..start();
      expect(await why(s.call('crash', {}, time: time)), 'program_stopped');
      expect(await why(s.call('read', {}, time: time)), 'program_stopped');
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('one that never answers, sends too much, or is stopped', () async {
      final s = await open('works');
      expect(
        await why(s.call('hang', {}, time: const Duration(milliseconds: 300))),
        'timed_out',
      );
      final stop = StopSignal();
      Timer(const Duration(milliseconds: 100), stop.stop);
      expect(await why(s.call('hang', {}, time: time, stop: stop)), 'stopped');
      expect(await why(s.call('flood', {}, time: time)), 'too_big');
    });

    test('one that can\'t start', () async {
      expect(await why(open('dies-at-once')), 'program_stopped');
      expect(await why(open('silent', seconds: 2)), 'timed_out');
      expect(
        await why(
          ServerSession.open(
            server,
            program: ProgramStart(
              '${temp.path}${sep}none',
              const [],
              const {},
              temp.path,
            ),
          ),
        ),
        'not_running',
      );
      expect(await why(ServerSession.open(server)), 'not_ready');
    });
  });

  group('getting it', () {
    late List<(String, List<String>, Map<String, String>, String?)> ran;
    late ProgramSpec spec;
    var version = 'v24.1.0';
    ProcessResult Function(Directory at)? npm;

    ProgramShelf shelf() {
      final bin = Directory('${temp.path}${sep}node')..createSync();
      File('${bin.path}$sep${Platform.isWindows ? 'node.exe' : 'node'}')
          .writeAsStringSync('');
      final cli = File(
        [bin.path, 'node_modules', 'npm', 'bin', 'npm-cli.js'].join(sep),
      )..createSync(recursive: true);
      return ProgramShelf(
        Directory('${temp.path}${sep}app${sep}programs'),
        environment: {
          'PATH': ['.', bin.path].join(Platform.isWindows ? ';' : ':'),
          'HOME': temp.path,
          'DEEPSEEK_API_KEY': 'not-for-a-program',
          'HTTPS_PROXY': 'http://proxy',
        },
        run: (command, args, environment, folder, longest) async {
          ran.add((command, args, environment, folder));
          if (args.first == '--version') {
            return ProcessResult(1, 0, version, '');
          }
          expect(args.first, cli.path);
          return npm!(Directory(folder!));
        },
      );
    }

    ProcessResult works(Directory at) {
      File([at.path, ...spec.entry.split('/')].join(sep))
        ..createSync(recursive: true)
        ..writeAsStringSync('// here');
      Directory('${at.path}$sep.cache').createSync();
      return ProcessResult(1, 0, '', '');
    }

    setUp(() async {
      ran = [];
      version = 'v24.1.0';
      npm = works;
      final preset = (await loadServerPresets(rootBundle))['files']!;
      spec = preset.program!;
      expect(preset.server.check(), isEmpty);
    });

    test('exactly the listed files, with no script and no key', () async {
      final s = shelf();
      expect(s.has('files', spec), isFalse);
      Map? lock;
      npm = (at) {
        lock = jsonDecode(
          File('${at.path}${sep}package-lock.json').readAsStringSync(),
        ) as Map;
        return works(at);
      };
      expect(await s.download('files', spec), isNull);
      expect(s.has('files', spec), isTrue);
      final (_, args, environment, _) = ran.last;
      expect(args.sublist(1, 3), ['ci', '--ignore-scripts']);
      expect(environment.keys, isNot(contains('DEEPSEEK_API_KEY')));
      expect(environment['HTTPS_PROXY'], 'http://proxy');
      final packages = (lock!['packages'] as Map).entries.where(
        (e) => e.key != '',
      );
      expect(packages, hasLength(13));
      for (final MapEntry(:key, :value) in packages) {
        expect(
          (value as Map)['integrity'],
          startsWith('sha512-'),
          reason: '$key',
        );
        expect(value['resolved'], startsWith('https://registry.npmjs.org/'));
        expect(value['hasInstallScript'], isNull);
      }
      expect(
        (lock!['packages'] as Map)['node_modules/@modelcontextprotocol/'
            'server-filesystem']['version'],
        spec.version,
      );
      expect(
        Directory('${temp.path}${sep}app${sep}programs').listSync(),
        hasLength(1),
        reason: 'nothing half-made is left',
      );
    });

    test('says what is wrong, and leaves nothing half-made', () async {
      final s = shelf();
      npm = (_) => ProcessResult(
        1,
        1,
        '',
        'npm error code ENOTFOUND\nnpm error http://me:secret@proxy',
      );
      final why = await s.download('files', spec);
      expect(why, contains('(ENOTFOUND)'));
      expect(why, isNot(contains('secret')));
      npm = (_) => ProcessResult(1, 0, '', '');
      expect(await s.download('files', spec), contains('isn\'t what'));
      npm = (_) => throw TimeoutException('');
      expect(await s.download('files', spec), contains('over 5 minutes'));
      version = 'v22.3.0';
      expect(await s.download('files', spec), contains('is v22.3.0'));
      version = 'hello';
      expect(await s.download('files', spec), contains('isn\'t on this PC'));
      expect(s.has('files', spec), isFalse);
      expect(
        Directory('${temp.path}${sep}app${sep}programs').listSync(),
        isEmpty,
      );
    });

    test('starts with its folders, its switches and little else', () async {
      final s = shelf();
      await s.download('files', spec);
      final docs = Directory('${temp.path}${sep}My docs & more')..createSync();
      final files = ToolServer(
        id: 'files',
        name: 'Files',
        kind: 'files',
        address: '',
        program: 'files',
        folders: [docs.path],
      );
      final p = await s.startOf(files, spec);
      expect(p.args.sublist(1), [
        '--confine-roots',
        '--read-only',
        '--',
        docs.path,
      ]);
      expect(p.environment.keys, unorderedEquals(['PATH', 'HOME']));
      final writes = await s.startOf(files.copyWith(readOnly: false), spec);
      expect(writes.args, isNot(contains('--read-only')));

      String? why(List<String> folders) =>
          s.problem(files.copyWith(folders: folders), spec);
      expect(why([docs.path]), isNull);
      expect(why([]), contains('no folder yet'));
      expect(why(['${temp.path}${sep}gone']), contains('isn\'t there'));
      for (final own in [
        temp.path,
        '${temp.path}${sep}app',
        '${temp.path}${sep}app$sep',
        '${temp.path}${sep}app${sep}programs',
      ]) {
        expect(why([own]), contains('keeps its own files'), reason: own);
      }
      if (!Platform.isWindows) {
        final link = Link('${temp.path}/sly')..createSync('${temp.path}/app');
        expect(why([link.path]), contains('keeps its own files'));
      }
    });
  });

  test('a whole drive, a way out or half a path is no folder', () {
    for (final bad in [
      '/',
      r'C:\',
      'C:',
      r'C:/',
      'notes',
      r'C:\a\..\b',
      '/a/../b',
      '/a\nb',
      '',
    ]) {
      expect(ToolServer.folderProblem(bad), isNotNull, reason: bad);
    }
    for (final good in [
      r'C:\Users\Me\Notes',
      '/home/me/notes',
      r'\\nas\docs',
      '/a..b/c',
    ]) {
      expect(ToolServer.folderProblem(good), isNull, reason: good);
    }
  });

  test('a file names a program and never says what to run', () {
    final json = server.toJson();
    expect(json.containsKey('address'), isFalse);
    expect(ToolServer.fromJson(json).$1, server);
    expect(
      ToolServer.fromJson({...json, 'command': 'calc.exe'}).$2.single.code,
      'unknown_field',
    );
    expect(
      ToolServer.fromJson({...json, 'address': 'https://x.example'}).$1,
      isNull,
    );
    expect(server.hosted, isFalse);
  });
}
