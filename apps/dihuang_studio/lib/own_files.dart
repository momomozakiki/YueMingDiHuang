import 'dart:async';

import 'storage.dart';

/// Reads the studio's own files at start and writes them as things change, so
/// that no file is written over before it was read, nor before what couldn't
/// be read of it is kept.
class OwnFiles {
  OwnFiles(this._storage, {required this.write, required this.failed});

  final StudioStorage _storage;

  /// Writes what a file should hold now.
  final Future<void> Function(OwnFile file) write;

  /// Told once when a file can't be written, until a write works again.
  final void Function(OwnFile file, Object error) failed;

  final _ready = <OwnFile>{}, _early = <OwnFile>{}, _failing = <OwnFile>{};
  final _saves = <Future<void>>{};
  OwnFile? _loading;

  /// Whether [file] was read, or couldn't be.
  bool isReady(OwnFile file) => _ready.contains(file);

  /// Reads [file] with [read] and hands its text to [use], which returns
  /// whether all of it could be used. False when the file couldn't be read at
  /// all. It never throws, so one bad file doesn't keep the next from loading.
  Future<bool> load(
    OwnFile file,
    Future<String?> Function() read,
    bool Function(String text) use,
  ) async {
    var readable = true, whole = false;
    try {
      final text = await read();
      _loading = file;
      whole = text == null || use(text);
    } on Object {
      readable = false;
    } finally {
      _loading = null;
    }
    if (!whole) _storage.keepBeforeWrite(file);
    _ready.add(file);
    if (_early.remove(file)) save(file);
    return readable;
  }

  /// Writes [file], or does so once it was read. What [load] itself changes
  /// isn't written.
  void save(OwnFile file) {
    if (_loading == file) return;
    if (!isReady(file)) {
      _early.add(file);
      return;
    }
    late final Future<void> all;
    all = write(file)
        .then<void>(
          (_) => _failing.remove(file),
          onError: (Object e) {
            if (_failing.add(file)) failed(file, e);
          },
        )
        .whenComplete(() => _saves.remove(all));
    _saves.add(all);
  }

  /// Done once every write asked for so far is over.
  Future<void> flush() async {
    await Future.wait(_saves.toList());
  }
}
