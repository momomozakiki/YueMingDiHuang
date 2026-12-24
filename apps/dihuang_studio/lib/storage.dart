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

  /// The MCP token: in the studio's own folder, so an agent set up once
  /// keeps working. A new token replaces it.
  Future<String?> readMcpToken();
  Future<void> writeMcpToken(String token);
}

/// Asks the user which file to open or where to save.
abstract class FilePicker {
  Future<String?> pickOpen();
  Future<String?> pickSave(String suggestedName);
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
  Future<void> _write(File f, String text) {
    final key = f.absolute.path;
    final before = _saving[key] ?? Future<void>.value();
    final save = before.then(
      (_) => _writeNow(f, text),
      onError: (_) {
        return _writeNow(f, text);
      },
    );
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
  Future<String?> readMcpToken() async =>
      (await _read(_own('mcp_token.txt')))?.trim();
  @override
  Future<void> writeMcpToken(String token) =>
      _write(_own('mcp_token.txt'), token);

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
}

/// Everything in memory, for tests.
class MemoryStorage implements StudioStorage {
  String? settings, recovery, connections, oldConnections, mcpToken;
  final files = <String, String>{};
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
  Future<String?> readMcpToken() async => mcpToken;
  @override
  Future<void> writeMcpToken(String token) async => mcpToken = token;
  @override
  Future<String> readFile(String path) async =>
      files[path] ?? (throw FileSystemException('No such file', path));
  @override
  Future<void> writeFile(String path, String text) async => files[path] = text;
}

/// Answers the dialogs with set paths, for tests.
class FakeFilePicker implements FilePicker {
  String? open, save;
  String? lastSuggested;

  @override
  Future<String?> pickOpen() async => open;
  @override
  Future<String?> pickSave(String suggestedName) async {
    lastSuggested = suggestedName;
    return save;
  }
}
