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

  /// Why the last save or delete didn't work, or null when it did.
  String? saveProblem;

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
      c.isEmpty && !c.named && c.instructions.isEmpty;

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
  /// that it isn't lost if the app stops now.
  void keepCopy(SavedChat chat) {
    if (_chats.containsKey(chat.id)) _save(chat);
  }

  void _save(SavedChat chat) {
    _kept.add(chat.id);
    _track(
      _storage.writeChat(chat.id, chat.toText()),
      '"${chat.name}" couldn\'t be saved. It is still here while the app is '
      'open.',
    );
  }

  void _track(Future<void> work, String wrong) {
    late final Future<void> all;
    all = work
        .then<void>((_) => _worked(null), onError: (Object _) => _worked(wrong))
        .whenComplete(() => _saves.remove(all));
    _saves.add(all);
  }

  void _worked(String? problem) {
    if (problem == saveProblem) return;
    saveProblem = problem;
    if (!_gone) notifyListeners();
  }

  /// Deletes a chat and its file. [undoRemove] brings it back.
  void remove(String id) {
    final chat = _chats.remove(id);
    if (chat == null) return;
    removed = _blank(chat) ? null : chat;
    if (_kept.remove(id)) {
      _track(
        _storage.deleteChat(id),
        'The file of "${chat.name}" couldn\'t be deleted.',
      );
    }
    notifyListeners();
  }

  /// Brings back the chat deleted last, with its file.
  SavedChat? undoRemove() {
    final chat = removed;
    if (chat == null) return null;
    removed = null;
    _chats[chat.id] = chat;
    _save(chat);
    notifyListeners();
    return chat;
  }

  void forgetRemoved() {
    if (removed == null) return;
    removed = null;
    notifyListeners();
  }

  /// Done once everything asked for so far is on disk.
  Future<void> flush() async {
    while (_saves.isNotEmpty) {
      await Future.wait(_saves.toList());
    }
  }

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}
