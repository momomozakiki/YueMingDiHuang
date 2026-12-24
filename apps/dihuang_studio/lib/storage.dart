import 'dart:convert' show utf8;
import 'dart:io';

import 'package:file_selector/file_selector.dart';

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

  /// Keeps [text], the connections file as an earlier version wrote it, next
  /// to the new one. A copy that is already there stays as it is.
  Future<void> keepOldConnections(String text);

  /// The MCP servers the person added, kept the same way.
  Future<String?> readServers();
  Future<void> writeServers(String text);
  Future<void> keepOldServers(String text);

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

  Future<void> _writeNow(File f, String text) async {
    await f.parent.create(recursive: true);
    final temp = File('${f.path}.${pid}_${_temps++}.writing');
    try {
      await temp.writeAsString(text, flush: true);
      await temp.rename(f.path);
    } on Object {
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
  }

  @override
  Future<String?> readSettings() => _read(_own('settings.json'));
  @override
  Future<void> writeSettings(String text) =>
      _write(_own('settings.json'), text);
  @override
  Future<String?> readRecovery() => _read(_own('recovery.json'));
  @override
  Future<void> writeRecovery(String text) =>
      _write(_own('recovery.json'), text);
  @override
  Future<void> deleteRecovery() async {
    final f = _own('recovery.json');
    if (await f.exists()) await f.delete();
  }

  @override
  Future<String?> readConnections() => _read(_own('connections.json'));
  @override
  Future<void> writeConnections(String text) =>
      _write(_own('connections.json'), text);
  @override
  Future<void> keepOldConnections(String text) async {
    final copy = _own('connections.old.json');
    if (!await copy.exists()) await _write(copy, text);
  }

  @override
  Future<String?> readServers() => _read(_own('servers.json'));
  @override
  Future<void> writeServers(String text) => _write(_own('servers.json'), text);
  @override
  Future<void> keepOldServers(String text) async {
    final copy = _own('servers.old.json');
    if (!await copy.exists()) await _write(copy, text);
  }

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
    // Locked from reading to writing, so a second window of the app waits and
    // then sees what this one added.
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
  String? settings, recovery, connections, oldConnections, mcpToken;
  String? servers, oldServers;
  final files = <String, String>{};

  /// The chats by id; null stands for a file that can't be read.
  final chats = <String, String?>{};

  /// The usage record.
  String usageText = '';
  int recoveryWrites = 0;

  @override
  Future<String?> readSettings() async => settings;
  @override
  Future<void> writeSettings(String text) async => settings = text;
  @override
  Future<String?> readRecovery() async => recovery;
  @override
  Future<void> writeRecovery(String text) async {
    recovery = text;
    recoveryWrites++;
  }

  @override
  Future<void> deleteRecovery() async => recovery = null;
  @override
  Future<String?> readConnections() async => connections;
  @override
  Future<void> writeConnections(String text) async => connections = text;
  @override
  Future<void> keepOldConnections(String text) async => oldConnections ??= text;
  @override
  Future<String?> readServers() async => servers;
  @override
  Future<void> writeServers(String text) async => servers = text;
  @override
  Future<void> keepOldServers(String text) async => oldServers ??= text;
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
