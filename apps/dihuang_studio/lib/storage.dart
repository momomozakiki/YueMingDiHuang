import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data' show ByteData, Endian, Uint8List;

import 'package:dihuang_core/dihuang_core.dart' show fileWithoutKeys;
import 'package:file_selector/file_selector.dart';

/// The files the studio reads once at start and writes over as things change.
enum OwnFile {
  settings,
  connections,
  servers,
  recovery,

  /// Digests of the graphs whose ticked tools the owner stands behind.
  trusted;

  String get fileName => '$name.json';

  /// The [n]th copy of an earlier file, from 1.
  String copyName(int n) => n == 1 ? '$name.old.json' : '$name.old-$n.json';
}

/// Why a file wasn't written: what it held couldn't be kept first. [message]
/// is for the owner to read.
class NotKeptException implements Exception {
  const NotKeptException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Where the studio keeps its own files (settings and the recovery copy)
/// and how it reads and writes graph files. The app uses [DiskStorage];
/// tests use [MemoryStorage].
abstract class StudioStorage {
  Future<String?> readSettings();
  Future<void> writeSettings(String text);
  Future<String?> readRecovery();
  Future<void> writeRecovery(String text);
  Future<void> deleteRecovery();
  Future<String> readFile(String path);
  Future<void> writeFile(String path, String text);

  /// The connection library: in the studio's own folder, never in a graph.
  Future<String?> readConnections();
  Future<void> writeConnections(String text);

  /// The MCP servers the person added, kept the same way.
  Future<String?> readServers();
  Future<void> writeServers(String text);

  /// The digests of the graphs whose ticks aren't asked about.
  Future<String?> readTrusted();
  Future<void> writeTrusted(String text);

  /// From now on, the next write over [file] (or its deletion) first keeps
  /// what is on disk, under a name no earlier copy has. When that can't be
  /// done, the write fails with a [NotKeptException] and the file stays as it
  /// is. With [firstOnly], a file that has a copy already gets no other.
  void keepBeforeWrite(OwnFile file, {bool firstOnly = false});

  /// The MCP token: in the studio's own folder, so an agent set up once
  /// keeps working. A new token replaces it.
  Future<String?> readMcpToken();
  Future<void> writeMcpToken(String token);

  /// The chats, one file each, in a folder of their own next to the settings.
  /// A file that can't be read comes back without text.
  Future<List<ChatFile>> readChats();
  Future<void> writeChat(String id, String text);
  Future<void> deleteChat(String id);

  /// The record of what paid calls cost, as a [UsageFile].
  Future<bool> usage(int from, String? Function(List<int> more) next);
}

/// One chat's file: its name without `.json`, and its text, or null when it
/// can't be read.
typedef ChatFile = ({String id, String? text});

/// Asks the user which file to open or where to save.
abstract class FilePicker {
  Future<String?> pickOpen();
  Future<String?> pickSave(String suggestedName);

  /// Where to save a file for a spreadsheet.
  Future<String?> pickTable(String suggestedName);

  /// A folder that a program may see.
  Future<String?> pickFolder();
}

/// Files on this computer. The studio's own files go in
/// `%LOCALAPPDATA%\YueMingDiHuang` on Windows, else `~/.yueming_dihuang`.
class DiskStorage implements StudioStorage {
  DiskStorage([Directory? folder]) : folder = folder ?? defaultFolder();

  final Directory folder;

  static Directory defaultFolder() {
    final env = Platform.environment;
    final local = env['LOCALAPPDATA'];
    if (Platform.isWindows && local != null && local.isNotEmpty) {
      return Directory('$local${Platform.pathSeparator}YueMingDiHuang');
    }
    final home = env['HOME'] ?? env['USERPROFILE'] ?? Directory.current.path;
    return Directory('$home${Platform.pathSeparator}.yueming_dihuang');
  }

  File _own(String name) =>
      File('${folder.path}${Platform.pathSeparator}$name');

  Future<String?> _read(File f) async =>
      await f.exists() ? await f.readAsString() : null;

  // The save under way for each file, so saves of one file go one at a
  // time, in the order they were asked for.
  final _saving = <String, Future<void>>{};
  int _temps = 0;

  /// Writes next to the file first, then swaps it in, so a crash while
  /// writing never leaves half a file. Saves of the same file wait for the
  /// one before, so the last one asked for is the one kept; each uses its
  /// own temp file.
  Future<void> _write(File f, String text) =>
      _inTurn(f, () => _writeNow(f, text));

  /// Does [act] on [f] once everything asked for before it is done, whether
  /// or not that worked.
  Future<void> _inTurn(File f, Future<void> Function() act) {
    final key = f.absolute.path;
    final before = _saving[key] ?? Future<void>.value();
    final save = before.then((_) => act(), onError: (_) => act());
    _saving[key] = save;
    // Forget it once done; a failure is reported to the caller of [save].
    save.then<void>(
      (_) => _forget(key, save),
      onError: (Object _) => _forget(key, save),
    );
    return save;
  }

  void _forget(String key, Future<void> save) {
    if (identical(_saving[key], save)) _saving.remove(key);
  }

  /// Windows may refuse for a moment, while a virus scanner or a backup looks
  /// at the file.
  Future<void> _swapIn(File temp, String path) async {
    for (var i = 1; ; i++) {
      try {
        await temp.rename(path);
        return;
      } on FileSystemException {
        if (i == 5) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 50 * i));
      }
    }
  }

  /// [text] is a text, or the bytes of one.
  Future<void> _writeNow(File f, Object text) async {
    await f.parent.create(recursive: true);
    final temp = File('${f.path}.${pid}_${_temps++}.writing');
    try {
      if (text is String) {
        await temp.writeAsString(text, flush: true);
      } else {
        await temp.writeAsBytes(text as List<int>, flush: true);
      }
      await _swapIn(temp, f.path);
    } on Object {
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
  }

  /// The files to keep before the next write, and whether only the first copy
  /// counts.
  final _toKeep = <OwnFile, bool>{};

  /// More copies than this would fill the folder without anyone seeing it.
  static const maxCopies = 10;

  @override
  void keepBeforeWrite(OwnFile file, {bool firstOnly = false}) =>
      _toKeep[file] = firstOnly;

  Future<void> _writeOwn(OwnFile file, String text) {
    final f = _own(file.fileName);
    return _inTurn(f, () async {
      await _keep(file);
      await _writeNow(f, text);
    });
  }

  /// Copies [file] as it is on disk when [keepBeforeWrite] asked for it. Byte
  /// for byte, as it may not even be text, except that a key in it isn't
  /// copied.
  Future<void> _keep(OwnFile file) async {
    final firstOnly = _toKeep[file];
    if (firstOnly == null) return;
    try {
      final now = _own(file.fileName);
      if (await now.exists()) {
        await _copy(file, copyWithoutKeys(await now.readAsBytes()), firstOnly);
      }
    } on FileSystemException {
      throw NotKeptException(
        '${file.fileName} couldn\'t be copied first, so it is left as it is.',
      );
    }
    _toKeep.remove(file);
  }

  Future<void> _copy(OwnFile file, Uint8List bytes, bool firstOnly) async {
    for (var n = 1; n <= maxCopies; n++) {
      final copy = _own(file.copyName(n));
      if (!await copy.exists()) return _writeNow(copy, bytes);
      if (firstOnly) return;
      if (_same(await copy.readAsBytes(), bytes)) return;
    }
    throw NotKeptException(
      'There are $maxCopies old copies of ${file.fileName} already, so it is '
      'left as it is. Move or delete the ones named ${file.copyName(1)}, '
      '${file.copyName(2)} and so on.',
    );
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Future<String?> readSettings() => _read(_own('settings.json'));
  @override
  Future<void> writeSettings(String text) => _writeOwn(OwnFile.settings, text);
  @override
  Future<String?> readRecovery() => _read(_own('recovery.json'));
  @override
  Future<void> writeRecovery(String text) => _writeOwn(OwnFile.recovery, text);
  @override
  Future<void> deleteRecovery() {
    final f = _own('recovery.json');
    return _inTurn(f, () async {
      await _keep(OwnFile.recovery);
      if (await f.exists()) await f.delete();
    });
  }

  @override
  Future<String?> readConnections() => _read(_own('connections.json'));
  @override
  Future<void> writeConnections(String text) =>
      _writeOwn(OwnFile.connections, text);

  @override
  Future<String?> readServers() => _read(_own('servers.json'));
  @override
  Future<void> writeServers(String text) => _writeOwn(OwnFile.servers, text);

  @override
  Future<String?> readTrusted() => _read(_own('trusted.json'));
  @override
  Future<void> writeTrusted(String text) => _writeOwn(OwnFile.trusted, text);

  @override
  Future<String?> readMcpToken() async =>
      (await _read(_own('mcp_token.txt')))?.trim();
  @override
  Future<void> writeMcpToken(String token) =>
      _write(_own('mcp_token.txt'), token);

  File _chat(String id) => _own('chats${Platform.pathSeparator}$id.json');

  @override
  Future<List<ChatFile>> readChats() async {
    final folder = Directory(_own('chats').path);
    if (!await folder.exists()) return const [];
    final out = <ChatFile>[];
    await for (final f in folder.list(followLinks: false)) {
      if (f is! File || !f.path.toLowerCase().endsWith('.json')) continue;
      final name = f.uri.pathSegments.last;
      String? text;
      try {
        text = await f.readAsString();
      } on Exception {
        text = null; // Not text, or not ours to read: reported by the app.
      }
      out.add((id: name.substring(0, name.length - 5), text: text));
    }
    return out;
  }

  @override
  Future<void> writeChat(String id, String text) => _write(_chat(id), text);

  @override
  Future<void> deleteChat(String id) {
    final f = _chat(id);
    return _inTurn(f, () async {
      if (await f.exists()) await f.delete();
    });
  }

  @override
  Future<bool> usage(int from, String? Function(List<int> more) next) async {
    await folder.create(recursive: true);
    // Locked from reading to writing, so another copy of the app (the same
    // user signed in twice, say) waits and then sees what this one added.
    final f = await _own('usage.jsonl').open(mode: FileMode.append);
    try {
      await f.lock(FileLock.blockingExclusive);
      final length = await f.length();
      if (from > length) return false;
      await f.setPosition(from);
      final add = next(await f.read(length - from));
      if (add == null) return true;
      await f.setPosition(length);
      try {
        await f.writeFrom(utf8.encode(add));
        await f.flush();
      } on Object {
        await f.truncate(length);
        rethrow;
      }
      return true;
    } finally {
      await f.close();
    }
  }

  @override
  Future<String> readFile(String path) => File(path).readAsString();
  @override
  Future<void> writeFile(String path, String text) => _write(File(path), text);
}

/// [bytes] as they are, or as text with the keys taken out when they hold
/// any: a copy of a file must not become a second place for a key.
Uint8List copyWithoutKeys(Uint8List bytes) {
  final text = _asText(bytes);
  final clean = fileWithoutKeys(text);
  return clean == text ? bytes : utf8.encode(clean);
}

/// Text in UTF-16, as Notepad can save it, or else in UTF-8.
String _asText(Uint8List bytes) {
  final order = switch (bytes) {
    [0xff, 0xfe, ...] => Endian.little,
    [0xfe, 0xff, ...] => Endian.big,
    // Without the mark at its start, each plain letter still has a zero.
    [_, 0, ...] => Endian.little,
    [0, _, ...] => Endian.big,
    _ => null,
  };
  if (order == null) return utf8.decode(bytes, allowMalformed: true);
  final data = ByteData.sublistView(bytes);
  return String.fromCharCodes([
    for (var i = 0; i + 1 < bytes.length; i += 2) data.getUint16(i, order),
  ]);
}

/// The system's open and save dialogs.
class SystemFilePicker implements FilePicker {
  const SystemFilePicker();

  static const _graphs = XTypeGroup(
    label: 'YueMingDiHuang graphs',
    extensions: ['json'],
  );

  @override
  Future<String?> pickOpen() async =>
      (await openFile(acceptedTypeGroups: const [_graphs]))?.path;

  @override
  Future<String?> pickSave(String suggestedName) async {
    final at = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: const [_graphs],
    );
    if (at == null) return null;
    final p = at.path;
    return p.toLowerCase().endsWith('.json') ? p : '$p.json';
  }

  @override
  Future<String?> pickFolder() =>
      getDirectoryPath(confirmButtonText: 'Use this folder');

  @override
  Future<String?> pickTable(String suggestedName) async {
    final at = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Spreadsheet (CSV)', extensions: ['csv']),
      ],
    );
    if (at == null) return null;
    final p = at.path;
    return p.toLowerCase().endsWith('.csv') ? p : '$p.csv';
  }
}

/// Everything in memory, for tests.
class MemoryStorage implements StudioStorage {
  String? settings, recovery, connections, mcpToken;
  String? servers, trusted;

  /// The files that can't be read now, as when another program has them open.
  /// They can't be copied either.
  final unreadable = <OwnFile>{};

  /// The copies kept of each file, the first one first.
  final copies = <OwnFile, List<String>>{};
  String? get oldConnections => copies[OwnFile.connections]?.first;
  String? get oldServers => copies[OwnFile.servers]?.first;

  final _toKeep = <OwnFile, bool>{};

  @override
  void keepBeforeWrite(OwnFile file, {bool firstOnly = false}) =>
      _toKeep[file] = firstOnly;

  String? _readOwn(OwnFile file, String? text) => unreadable.contains(file)
      ? throw FileSystemException('Can\'t read', file.fileName)
      : text;

  void _keep(OwnFile file, String? now) {
    final firstOnly = _toKeep[file];
    if (firstOnly == null) return;
    if (unreadable.contains(file)) {
      throw NotKeptException('${file.fileName} couldn\'t be copied first.');
    }
    _toKeep.remove(file);
    if (now == null || firstOnly && copies.containsKey(file)) return;
    copies.putIfAbsent(file, () => []).add(fileWithoutKeys(now));
  }

  final files = <String, String>{};

  /// The chats by id; null stands for a file that can't be read.
  final chats = <String, String?>{};

  /// The usage record.
  String usageText = '';
  int recoveryWrites = 0;

  @override
  Future<String?> readSettings() async => _readOwn(OwnFile.settings, settings);
  @override
  Future<void> writeSettings(String text) async {
    _keep(OwnFile.settings, settings);
    settings = text;
  }

  @override
  Future<String?> readRecovery() async => _readOwn(OwnFile.recovery, recovery);
  @override
  Future<void> writeRecovery(String text) async {
    _keep(OwnFile.recovery, recovery);
    recovery = text;
    recoveryWrites++;
  }

  @override
  Future<void> deleteRecovery() async {
    _keep(OwnFile.recovery, recovery);
    recovery = null;
  }

  @override
  Future<String?> readConnections() async =>
      _readOwn(OwnFile.connections, connections);
  @override
  Future<void> writeConnections(String text) async {
    _keep(OwnFile.connections, connections);
    connections = text;
  }

  @override
  Future<String?> readServers() async => _readOwn(OwnFile.servers, servers);
  @override
  Future<void> writeServers(String text) async {
    _keep(OwnFile.servers, servers);
    servers = text;
  }

  @override
  Future<String?> readTrusted() async => _readOwn(OwnFile.trusted, trusted);
  @override
  Future<void> writeTrusted(String text) async {
    _keep(OwnFile.trusted, trusted);
    trusted = text;
  }

  @override
  Future<String?> readMcpToken() async => mcpToken;
  @override
  Future<void> writeMcpToken(String token) async => mcpToken = token;
  @override
  Future<List<ChatFile>> readChats() async => [
    for (final e in chats.entries) (id: e.key, text: e.value),
  ];
  @override
  Future<void> writeChat(String id, String text) async => chats[id] = text;
  @override
  Future<void> deleteChat(String id) async => chats.remove(id);
  @override
  Future<bool> usage(int from, String? Function(List<int> more) next) async {
    final bytes = utf8.encode(usageText);
    if (from > bytes.length) return false;
    usageText += next(bytes.sublist(from)) ?? '';
    return true;
  }

  @override
  Future<String> readFile(String path) async =>
      files[path] ?? (throw FileSystemException('No such file', path));
  @override
  Future<void> writeFile(String path, String text) async => files[path] = text;
}

/// Answers the dialogs with set paths, for tests.
class FakeFilePicker implements FilePicker {
  String? open, save, folder;
  String? lastSuggested;

  @override
  Future<String?> pickOpen() async => open;
  @override
  Future<String?> pickSave(String suggestedName) async {
    lastSuggested = suggestedName;
    return save;
  }

  @override
  Future<String?> pickTable(String suggestedName) => pickSave(suggestedName);
  @override
  Future<String?> pickFolder() async => folder;
}
