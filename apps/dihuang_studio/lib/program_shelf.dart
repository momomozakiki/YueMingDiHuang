import 'dart:async';
import 'dart:io';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// How to start a program: Node.js, what it is given, and all that it may see
/// of this PC's environment.
class ProgramStart {
  const ProgramStart(this.command, this.args, this.environment, this.folder);
  final String command;
  final List<String> args;
  final Map<String, String> environment;

  /// The folder it is started in.
  final String folder;
}

/// Runs a command to its end, for [ProgramShelf]; tests use a fake.
typedef RunCommand = Future<ProcessResult> Function(
  String command,
  List<String> args,
  Map<String, String> environment,
  String? folder,
  Duration longest,
);

/// The programs that serve tools on this PC, each in a folder of its own at
/// one version. They come from npm once, when the owner asks, by a list of
/// exact files with their fingerprints that is part of this app.
class ProgramShelf {
  ProgramShelf(
    this.folder, {
    this.run = _run,
    Map<String, String>? environment,
    AssetBundle? bundle,
  }) : environment = environment ?? Platform.environment,
       _bundle = bundle ?? rootBundle;

  /// Where the programs are kept.
  final Directory folder;
  final RunCommand run;
  final Map<String, String> environment;
  final AssetBundle _bundle;

  static final _sep = Platform.pathSeparator;

  /// What a program may see of the environment: what Windows and Node.js need
  /// to work, and no more, as keys can be in there.
  static const _seen = {
    'PATH',
    'SYSTEMROOT',
    'WINDIR',
    'TEMP',
    'TMP',
    'TMPDIR',
    'HOME',
    'USERPROFILE',
    'LOCALAPPDATA',
    'APPDATA',
    'LANG',
  };

  /// What getting it from npm may need besides.
  static const _forNpm = {
    'HTTP_PROXY',
    'HTTPS_PROXY',
    'NO_PROXY',
    'NODE_EXTRA_CA_CERTS',
  };

  Map<String, String> _some(Set<String> names) => {
    for (final MapEntry(:key, :value) in environment.entries)
      if (names.contains(key.toUpperCase())) key: value,
  };

  Directory _home(String program, ProgramSpec spec) =>
      Directory('${folder.path}$_sep$program-${spec.version}');

  File _entry(String program, ProgramSpec spec) =>
      File([_home(program, spec).path, ...spec.entry.split('/')].join(_sep));

  /// True once the program is here.
  bool has(String program, ProgramSpec spec) =>
      _entry(program, spec).existsSync();

  /// Why [s] can't be started now, or null: what can be seen without starting
  /// anything.
  String? problem(ToolServer s, ProgramSpec? spec) {
    if (spec == null) return 'This app doesn\'t know the program of ${s.name}.';
    if (s.folders.isEmpty) {
      return '${s.name} has no folder yet. Add one on the Connections page.';
    }
    if (!has(s.program!, spec)) {
      return '${s.name} isn\'t set up yet. Press Download on the Connections '
          'page.';
    }
    for (final f in s.folders) {
      if (folderProblem(f) case final why?) return '${s.name}: $why';
      if (!Directory(f).existsSync()) {
        // Without its name, as agents may read this.
        return 'A folder of ${s.name} isn\'t there any more. Look at them on '
            'the Connections page.';
      }
    }
    return null;
  }

  /// Why [picked] may not be given to a program, or null. This app's own
  /// folder holds its settings and the key for agents, so nothing around or
  /// inside it may be.
  String? folderProblem(String picked) {
    if (ToolServer.folderProblem(picked) case final why?) return why;
    final own = _plain(folder.parent.path), it = _plain(picked);
    return own == it || own.startsWith('$it$_sep') || it.startsWith('$own$_sep')
        ? 'This app keeps its own files in there. Pick another folder, such as '
              'one with your documents.'
        : null;
  }

  /// [path] with links followed, so two names of one folder look alike.
  static String _plain(String path) {
    var p = path;
    try {
      p = Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      p = Directory(path).absolute.path;
    }
    while (p.length > 1 && (p.endsWith('/') || p.endsWith(_sep))) {
      p = p.substring(0, p.length - 1);
    }
    return Platform.isWindows ? p.toLowerCase() : p;
  }

  /// Finds Node.js, at least version [atLeast]: its whole path, or why not.
  Future<(String?, String?)> findNode(int atLeast) async {
    final name = Platform.isWindows ? 'node.exe' : 'node';
    final path = environment.entries
        .where((e) => e.key.toUpperCase() == 'PATH')
        .firstOrNull
        ?.value;
    String? older;
    for (final dir in (path ?? '').split(Platform.isWindows ? ';' : ':')) {
      final d = dir.replaceAll('"', '').trim();
      // A place given from "here" could be anywhere.
      if (d.isEmpty || !Directory(d).isAbsolute) continue;
      final f = File('$d$_sep$name');
      if (!f.existsSync()) continue;
      try {
        final r = await run(
          f.path,
          const ['--version'],
          _some(_seen),
          null,
          const Duration(seconds: 15),
        );
        final v = RegExp(r'^v(\d+)\.\d+\.\d+').firstMatch('${r.stdout}'.trim());
        if (v == null) continue;
        if (int.parse(v[1]!) >= atLeast) return (f.path, null);
        older ??= v[0];
      } on Object {
        // Another one may work.
      }
    }
    return (
      null,
      older == null
          ? 'Node.js isn\'t on this PC. Install version $atLeast or later from '
                'nodejs.org, then start this app again.'
          : 'Node.js here is $older, and this needs version $atLeast or later. '
                'Get it from nodejs.org, then start this app again.',
    );
  }

  /// npm's own program, which comes with Node.js.
  static String? _npm(String node) {
    var real = node;
    try {
      real = File(node).resolveSymbolicLinksSync();
    } on FileSystemException {
      // As it is.
    }
    const npm = ['node_modules', 'npm', 'bin', 'npm-cli.js'];
    for (final n in {node, real}) {
      final dir = File(n).parent.path;
      for (final at in [
        [dir, ...npm],
        [dir, '..', 'lib', ...npm],
      ]) {
        final f = File(at.join(_sep));
        if (f.existsSync()) return f.path;
      }
    }
    return null;
  }

  /// Gets the program from npm, exactly the files that this app lists. Runs
  /// none of it. Gives back why not, or null once it is here.
  Future<String?> download(String program, ProgramSpec spec) async {
    final (node, why) = await findNode(spec.nodeAtLeast);
    if (node == null) return why;
    final npm = _npm(node);
    if (npm == null) {
      return 'npm, which comes with Node.js, wasn\'t found next to it. Install '
          'Node.js again from nodejs.org.';
    }
    final home = _home(program, spec);
    final part = Directory('${home.path}.part');
    try {
      if (part.existsSync()) await part.delete(recursive: true);
      await part.create(recursive: true);
      for (final f in const ['package.json', 'package-lock.json']) {
        await File('${part.path}$_sep$f').writeAsString(
          await _bundle.loadString('presets/programs/$program/$f'),
        );
      }
      final r = await run(
        node,
        [
          npm,
          'ci',
          '--ignore-scripts',
          '--no-audit',
          '--no-fund',
          '--no-update-notifier',
          '--cache',
          '${part.path}$_sep.cache',
        ],
        _some({..._seen, ..._forNpm}),
        part.path,
        const Duration(minutes: 5),
      );
      if (r.exitCode != 0) {
        // npm's own words can hold a proxy's password, so only its code is
        // shown.
        final code = RegExp(r'npm error code (E[A-Z0-9_]{2,30})')
            .firstMatch('${r.stderr}')?[1];
        return 'npm couldn\'t get it${code == null ? '' : ' ($code)'}. Check '
            'the internet connection, then try again.';
      }
      final cache = Directory('${part.path}$_sep.cache');
      if (cache.existsSync()) await cache.delete(recursive: true);
      final entry = File([part.path, ...spec.entry.split('/')].join(_sep));
      if (!entry.existsSync()) {
        return 'What npm gave isn\'t what this app expects, so it isn\'t used.';
      }
      if (home.existsSync()) await home.delete(recursive: true);
      // Windows may still be looking new files over for viruses.
      for (var i = 0; ; i++) {
        try {
          await part.rename(home.path);
          return null;
        } on FileSystemException {
          if (i == 4) rethrow;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    } on TimeoutException {
      return 'npm took over 5 minutes and was stopped. Try again later.';
    } on FileSystemException {
      return 'The files couldn\'t be written. Check that the disk isn\'t full, '
          'then try again.';
    } on Object {
      return 'The download didn\'t work. Try again.';
    } finally {
      try {
        if (part.existsSync()) await part.delete(recursive: true);
      } on FileSystemException {
        // It is cleared before the next try.
      }
    }
  }

  /// How to start [s] now. Throws a [ServerProblem].
  Future<ProgramStart> startOf(ToolServer s, ProgramSpec? spec) async {
    if (problem(s, spec) case final why?) throw ServerProblem('not_ready', why);
    final (node, why) = await findNode(spec!.nodeAtLeast);
    if (node == null) throw ServerProblem('no_node', why!);
    final entry = _entry(s.program!, spec);
    return ProgramStart(
      node,
      [entry.path, ...spec.argsFor(s)],
      _some(_seen),
      _home(s.program!, spec).path,
    );
  }

  /// No window opens for it on Windows, and nothing goes through a shell,
  /// where a folder's name could be read as a command.
  static Future<ProcessResult> _run(
    String command,
    List<String> args,
    Map<String, String> environment,
    String? folder,
    Duration longest,
  ) async {
    final p = await Process.start(
      command,
      args,
      environment: environment,
      includeParentEnvironment: false,
      workingDirectory: folder,
    );
    unawaited(p.stdin.close().catchError((_) {}));
    final out = p.stdout.transform(systemEncoding.decoder).join();
    final err = p.stderr.transform(systemEncoding.decoder).join();
    final code = await p.exitCode.timeout(
      longest,
      onTimeout: () {
        p.kill(ProcessSignal.sigkill);
        throw TimeoutException('too long', longest);
      },
    );
    return ProcessResult(p.pid, code, await out, await err);
  }
}
