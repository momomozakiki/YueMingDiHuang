import 'dart:async';
import 'dart:math';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/foundation.dart';

import 'storage.dart';

/// The person's chats, each kept in a file of its own. A chat is written as
/// soon as it changes; one with nothing in it yet is only in memory.
class ChatLibrary extends ChangeNotifier {
  ChatLibrary(this._storage, {DateTime Function()? clock, Random? random})
    : clock = clock ?? DateTime.now,
      _random = random ?? Random();

  final StudioStorage _storage;
  final DateTime Function() clock;
  final Random _random;

  final _chats = <String, SavedChat>{};
  final _saves = <Future<void>>{};

  /// The chats that are in a file now, or on their way to one.
  final _kept = <String>{};

  /// Ids of files that are there but can't be opened, so no new chat takes
  /// the place of one.
  final _taken = <String>{};

  /// Every chat, the one used last first.
  List<SavedChat> get all => _chats.values.toList()
    ..sort((a, b) {
      final byTime = b.updated.compareTo(a.updated);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });

  SavedChat? byId(String id) => _chats[id];

  /// The files that couldn't be opened at start, a line each. They are left
  /// where they are.
  List<String> problems = const [];

  /// Each chat that isn't on disk as it is now: its save is under way, or
  /// didn't work.
  final _unsaved = <String, SavedChat>{};

  /// The chats whose last save didn't work.
  final _failed = <String>{};

  /// The chats being written or deleted now, so none is tried again meanwhile.
  final _busy = <String>{};

  /// The deleted chats whose file is still there, by id.
  final _undeleted = <String, String>{};

  /// The names of the chats that aren't on disk as they are now.
  List<String> get unsaved => [for (final c in _unsaved.values) c.name];

  /// Which chats couldn't be saved or deleted, or null when there are none.
  String? get saveProblem {
    String list(Iterable<String> names) => names.map((n) => '"$n"').join(', ');
    final unsaved = [for (final id in _failed) ?_unsaved[id]?.name];
    return switch ((unsaved.length, _undeleted.length)) {
      (0, 0) => null,
      (0, 1) => 'The file of ${list(_undeleted.values)} couldn\'t be deleted.',
      (0, _) => 'The files of ${list(_undeleted.values)} couldn\'t be deleted.',
      (1, _) =>
        '${list(unsaved)} couldn\'t be saved. It is still here while the app '
            'is open.',
      _ =>
        '${list(unsaved)} couldn\'t be saved. They are still here while the '
            'app is open.',
    };
  }

  /// The chat deleted last, until [undoRemove] or [forgetRemoved].
  SavedChat? removed;

  Future<void> load() async {
    final wrong = <String>[];
    List<ChatFile> files;
    try {
      files = await _storage.readChats();
    } on Exception {
      files = const [];
      wrong.add('The folder with your chats can\'t be read.');
    }
    for (final f in files) {
      final text = f.text;
      try {
        if (text == null) {
          throw const ChatFormatException('bad_format', 'It can\'t be read.');
        }
        _chats[f.id] = SavedChat.fromText(f.id, text);
        _kept.add(f.id);
      } on ChatFormatException catch (e) {
        _taken.add(f.id);
        wrong.add('${f.id}.json: ${e.message}');
      } on Object {
        // One odd file must not keep the other chats from opening.
        _taken.add(f.id);
        wrong.add('${f.id}.json: It can\'t be read.');
      }
    }
    problems = wrong..sort();
    notifyListeners();
  }

  /// A new chat, or the empty one that is already there. Nobody is told: who
  /// asks shows it.
  SavedChat create({String connection = '', String model = ''}) {
    final now = clock();
    for (final c in _chats.values) {
      // Brought to the top of the list, as a new one would be.
      if (_blank(c)) return _chats[c.id] = c.copyWith(updated: now);
    }
    final chat = SavedChat(
      id: _freeId(now),
      created: now,
      connection: connection,
      model: model,
    );
    _chats[chat.id] = chat;
    return chat;
  }

  /// A chat that holds nothing a person would miss.
  static bool _blank(SavedChat c) =>
      c.isEmpty && !c.named && c.instructions.isEmpty && c.tools.isEmpty;

  String _freeId(DateTime now) {
    String two(int n) => '$n'.padLeft(2, '0');
    final day = '${now.year}${two(now.month)}${two(now.day)}';
    final time = '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    while (true) {
      final end = _random.nextInt(1 << 20).toRadixString(36).padLeft(4, '0');
      final id = '$day-$time-$end';
      if (!_chats.containsKey(id) && !_taken.contains(id)) return id;
    }
  }

  /// Puts [chat] in place of the one with its id and saves it. A chat that
  /// was deleted meanwhile stays deleted, but its Undo brings this one back.
  void put(SavedChat chat) {
    if (removed?.id == chat.id) {
      removed = chat;
      return;
    }
    if (!_chats.containsKey(chat.id)) return;
    _chats[chat.id] = chat;
    if (!_blank(chat) || _kept.contains(chat.id)) _save(chat);
    notifyListeners();
  }

  /// Writes [chat] to its file without showing it: a reply on its way, so
  /// that it isn't lost if the app stops now. Done once it is on disk, or
  /// didn't get there: [saveProblem] says so.
  Future<void> keepCopy(SavedChat chat) async {
    if (!_chats.containsKey(chat.id)) return;
    _save(chat);
    await _lastSave[chat.id];
  }

  /// The newest save of each chat.
  final _lastSave = <String, Future<void>>{};

  void _save(SavedChat chat) {
    _write(chat);
    _retry();
  }

  void _write(SavedChat chat) {
    final id = chat.id;
    _kept.add(id);
    _busy.add(id);
    _unsaved[id] = chat;
    _lastSave[id] = _track(_storage.writeChat(id, chat.toText()), (saved) {
      // A newer save, or deleting the chat, has the say.
      if (!identical(_unsaved[id], chat)) return;
      _busy.remove(id);
      if (saved) {
        _unsaved.remove(id);
        _failed.remove(id);
      } else {
        _failed.add(id);
      }
    });
  }

  void _delete(String id, String name) {
    _busy.add(id);
    _track(_storage.deleteChat(id), (deleted) {
      if (_chats.containsKey(id)) return; // Brought back meanwhile.
      _busy.remove(id);
      deleted ? _undeleted.remove(id) : _undeleted[id] = name;
    });
  }

  /// Tries again what didn't work before.
  void _retry() {
    for (final id in _failed.toList()) {
      final chat = _unsaved[id];
      if (chat != null && !_busy.contains(id)) _write(chat);
    }
    for (final MapEntry(key: id, value: name) in _undeleted.entries.toList()) {
      if (!_busy.contains(id)) _delete(id, name);
    }
  }

  /// Waits for [work], then lets [done] note whether it worked.
  Future<void> _track(Future<void> work, void Function(bool worked) done) {
    void after(bool worked) {
      final before = saveProblem;
      done(worked);
      if (saveProblem != before && !_gone) notifyListeners();
    }

    late final Future<void> all;
    all = work
        .then<void>((_) => after(true), onError: (Object _) => after(false))
        .whenComplete(() => _saves.remove(all));
    _saves.add(all);
    return all;
  }

  /// Deletes a chat and its file. [undoRemove] brings it back.
  void remove(String id) {
    final chat = _chats.remove(id);
    if (chat == null) return;
    removed = _blank(chat) ? null : chat;
    _unsaved.remove(id);
    _failed.remove(id);
    if (_kept.remove(id)) {
      _delete(id, chat.name);
    }
    notifyListeners();
  }

  /// Brings back the chat deleted last, with its file.
  SavedChat? undoRemove() {
    final chat = removed;
    if (chat == null) return null;
    removed = null;
    _chats[chat.id] = chat;
    _undeleted.remove(chat.id);
    _save(chat);
    notifyListeners();
    return chat;
  }

  void forgetRemoved() {
    if (removed == null) return;
    removed = null;
    notifyListeners();
  }

  /// Done once everything asked for so far is on disk, or didn't get there
  /// after a few more tries: [unsaved] says which chats.
  Future<void> flush() async {
    for (var tries = 1; ; tries++) {
      while (_saves.isNotEmpty) {
        await Future.wait(_saves.toList());
      }
      if (_failed.isEmpty && _undeleted.isEmpty || tries == 3) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      _retry();
    }
  }

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}
