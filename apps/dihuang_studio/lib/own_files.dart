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

  final _ready = <OwnFile>{}, _early = <OwnFile>{};

  /// Why the last write of a file didn't work.
  final _failing = <OwnFile, Object>{};

  /// The files that aren't on disk as they should be now, each with the number
  /// of its last write.
  final _unsaved = <OwnFile, int>{};
  int _writes = 0;
  final _saves = <Future<void>>{};
  OwnFile? _loading;

  /// Whether [file] was read, or couldn't be.
  bool isReady(OwnFile file) => _ready.contains(file);

  /// The files whose last change isn't on disk, and why when that is known.
  /// The recovery copy isn't one: it is only a copy.
  Map<OwnFile, Object?> get unsaved => {
    for (final f in OwnFile.values)
      if (f != OwnFile.recovery &&
          (_unsaved.containsKey(f) || _early.contains(f)))
        f: _failing[f],
  };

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
    final number = _unsaved[file] = ++_writes;
    late final Future<void> all;
    all = write(file)
        .then<void>(
          (_) {
            _failing.remove(file);
            if (_unsaved[file] == number) _unsaved.remove(file);
          },
          onError: (Object e) {
            final first = !_failing.containsKey(file);
            _failing[file] = e;
            if (first) failed(file, e);
          },
        )
        .whenComplete(() => _saves.remove(all));
    _saves.add(all);
  }

  /// Done once everything is on disk, or didn't get there after a few more
  /// tries: [unsaved] says which files.
  Future<void> flush() async {
    for (var tries = 1; ; tries++) {
      while (_saves.isNotEmpty) {
        await Future.wait(_saves.toList());
      }
      final again = unsaved.keys.where(isReady).toList();
      if (again.isEmpty || tries == 3) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      again.forEach(save);
    }
  }
}
