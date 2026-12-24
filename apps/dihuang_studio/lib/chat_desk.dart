import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/foundation.dart';

import 'chat_library.dart';

/// A reply that is still coming in. It tells its own listeners of each new
/// piece, so the rest of the screen isn't drawn again for one.
class LiveReply extends ChangeNotifier {
  LiveReply(this.leftOut);

  final stop = StopSignal();

  /// How many of the chat's oldest messages weren't sent for it.
  final int leftOut;

  /// All that has arrived so far, and what the server is doing.
  String text = '', thinking = '', message = '';

  void _show(NodeRunState s) {
    text = s.text;
    thinking = s.thinking;
    message = s.message;
    notifyListeners();
  }
}

/// The chat screen's work: which chat is open, sending a message, the reply
/// as it comes in, Stop and Try again. It uses the same call, the same
/// questions before a paid message and the same limits as a run on the
/// canvas. Replies in several chats can come in at the same time.
class ChatDesk extends ChangeNotifier {
  ChatDesk({
    required this.library,
    required this.connections,
    required this.settings,
    required this.approvals,
    required this.approve,
    required this.chat,
    this.readEnvironment,
    this.keyProblem,
    this.contextOf,
    this.spend,
    this.wait = realRetryWait,
    this.keepEvery = const Duration(seconds: 5),
  }) {
    library.addListener(_changed);
    connections.addListener(_changed);
    spend?.addListener(_changed);
  }

  final ChatLibrary library;
  final ConnectionLibrary connections;
  final SettingsStore settings;

  /// What the owner said yes to; shared with the canvas.
  final RunApprovals approvals;
  final Approve approve;
  final ChatCall chat;
  final ReadEnvironment? readEnvironment;

  /// Why a connection's key can't be used now, or null.
  final StoredKeyCheck? keyProblem;

  /// How many tokens the picked model of a connection holds, if known.
  final int? Function(Connection c)? contextOf;

  /// Keeps what paid messages cost under the limit of their service.
  final SpendGuard? spend;
  final RetryWait wait;

  /// How often a reply on its way is written to disk.
  final Duration keepEvery;

  final _live = <String, LiveReply>{};
  final _work = <Future<void>>{};
  final _asking = <String>{};
  final _notices = <String, String>{};

  /// The chats and services whose cost the owner said yes to, while the app is
  /// open; for the setting that asks on the first message only.
  final _costYes = <String>{};

  /// What is typed but not sent yet, by chat.
  final drafts = <String, String>{};

  String? _open;

  /// The open chat. There is always one, if only an empty one.
  SavedChat get current {
    final there = library.byId(_open ?? '') ?? library.all.firstOrNull;
    final c = there ?? _new();
    _open = c.id;
    return c;
  }

  LiveReply? liveOf(String id) => _live[id];
  bool get answering => _live.isNotEmpty;

  /// Why the last message of a chat wasn't sent, or null.
  String? noticeOf(String id) => _notices[id];

  void _changed() {
    if (!_closed) notifyListeners();
  }

  // ---- the list ---------------------------------------------------------------

  void open(String id) {
    if (library.byId(id) == null) return;
    _open = id;
    library.forgetRemoved();
    notifyListeners();
  }

  /// Opens a new chat with the model of the one that was open.
  void create() {
    final before = library.byId(_open ?? '');
    library.forgetRemoved();
    _open = _new(before).id;
    notifyListeners();
  }

  SavedChat _new([SavedChat? like]) {
    if (like != null && connections.byId(like.connection) != null) {
      return library.create(connection: like.connection, model: like.model);
    }
    final all = connections.all;
    final first =
        all.where((c) => c.enabled && c.model.isNotEmpty).firstOrNull ??
        all.firstOrNull;
    return library.create(connection: first?.id ?? '');
  }

  /// Deletes a chat, and stops the reply it is waiting for. [undoRemove]
  /// brings it back.
  void remove(String id) {
    final place = library.all.indexWhere((c) => c.id == id);
    if (place < 0) return;
    _live[id]?.stop.stop();
    _notices.remove(id);
    library.remove(id);
    if (_open == id) {
      final left = library.all;
      _open = left.isEmpty
          ? _new().id
          : left[place < left.length ? place : left.length - 1].id;
    }
    notifyListeners();
  }

  void undoRemove() {
    final back = library.undoRemove();
    if (back == null) return;
    _open = back.id;
    notifyListeners();
  }

  // ---- the open chat's settings -------------------------------------------------

  void _put(String id, SavedChat Function(SavedChat c) change) {
    final c = library.byId(id) ?? _removed(id);
    if (c != null) library.put(change(c));
  }

  SavedChat? _removed(String id) =>
      library.removed?.id == id ? library.removed : null;

  /// Names a chat, for the person or for an agent, and gives back why it
  /// couldn't, or null. An empty name takes the one from its first message
  /// again.
  String? rename(String id, String name, {Author by = Author.owner}) {
    final problem = chatNameProblem(name);
    if (problem == null) _put(id, (c) => c.renamed(name, by: by));
    return problem;
  }

  /// The chats that have a name an agent gave them, which the person has
  /// neither kept nor undone.
  List<SavedChat> get renamedByAgents => [
    for (final c in library.all)
      if (c.agentRename != null) c,
  ];

  void undoRename(String id) => _put(id, (c) => c.renameUndone());
  void keepRename(String id) => _put(id, (c) => c.renameKept());

  /// The chat tools for agents. MCP brings them to those outside the app; one
  /// inside it calls them here.
  late final tools = ChatTools(
    chats: () => library.all,
    rename: (id, title, by) => rename(id, title, by: by),
    allowed: () => settings.value('chat.agent_access') == true,
  );

  void setInstructions(String id, String text) =>
      _put(id, (c) => c.copyWith(instructions: text.trim()));

  /// Picks the model for the next reply. [model] is empty for the one picked
  /// on the Connections page. Settings that belong to another kind of server
  /// are dropped.
  void pick(String id, String connection, String model) {
    _notices.remove(id);
    _put(id, (c) {
      final before = connections.byId(c.connection)?.engine;
      final same = before == connections.byId(connection)?.engine;
      return c.copyWith(
        connection: connection,
        model: model,
        modelSettings: same ? null : const {},
      );
    });
  }

  /// Sets one model setting for this chat only; null follows the connection
  /// again.
  void setModelSetting(String id, String setting, Object? value) => _put(
    id,
    (c) => c.copyWith(
      modelSettings: {
        for (final e in c.modelSettings.entries)
          if (e.key != setting) e.key: e.value,
        setting: ?value,
      },
    ),
  );

  /// The connection a chat uses, with the chat's own model and settings; null
  /// when it was deleted or never picked.
  Connection? connectionOf(SavedChat c) {
    final found = connections.byId(c.connection);
    return found == null ? null : c.use(found);
  }

  // ---- sending ------------------------------------------------------------------

  /// Sends [text] in chat [id]. True when it went into the chat; else
  /// [noticeOf] says why not, nothing was sent, and the text stays typed.
  Future<bool> send(String id, String text) async {
    final t = text.trim();
    if (t.isEmpty) return false;
    if (holdsKey(t)) {
      return _refuse(
        id,
        'This holds what looks like a key, so it wasn\'t sent. Take the key '
        'out first. Keys belong on the Connections page.',
      );
    }
    return _ask(
      id,
      (c) => c.copyWith(
        name: c.named || c.messages.isNotEmpty ? null : nameFromMessage(t),
        messages: [
          ...c.messages,
          SavedMessage.user(t, at: library.clock()),
        ],
      ),
      sent: () => drafts.remove(id),
    );
  }

  /// Asks again for the last reply: one that failed or was stopped is put
  /// aside first.
  Future<bool> tryAgain(String id) => _ask(id, _withoutFailed);

  static SavedChat _withoutFailed(SavedChat c) {
    final last = c.messages.lastOrNull;
    return last == null || !last.failed
        ? c
        : c.copyWith(messages: c.messages.sublist(0, c.messages.length - 1));
  }

  /// True when [tryAgain] has something to ask for.
  bool canTryAgain(SavedChat c) {
    if (_live.containsKey(c.id) || c.messages.isEmpty) return false;
    final last = c.messages.last;
    return !last.isReply || last.failed;
  }

  bool _refuse(String id, String why) {
    _notices[id] = why;
    notifyListeners();
    return false;
  }

  /// Checks everything before a message leaves, asks the owner where that is
  /// due, then makes the change to the chat and starts the reply.
  Future<bool> _ask(
    String id,
    SavedChat Function(SavedChat c) change, {
    void Function()? sent,
  }) async {
    if (_closed || _live.containsKey(id) || !_asking.add(id)) return false;
    try {
      final before = library.byId(id);
      if (before == null) return false;
      final found = connections.byId(before.connection);
      if (found == null) {
        return _refuse(
          id,
          before.connection.isEmpty
              ? 'Pick a model first.'
              : 'The connection this chat used is gone. Pick another model.',
        );
      }
      final limits = RunLimits.of(settings);
      final c = before.use(found);
      if (!c.enabled) return _refuse(id, offMessage(c));
      final wrong = c.check(localAnyHost: limits.localAnyHost);
      if (wrong.isNotEmpty) return _refuse(id, wrong.first.message);
      if (c.model.trim().isEmpty) {
        return _refuse(
          id,
          '${c.name} has no model picked. Pick one on the Connections page.',
        );
      }
      final noKey = keyProblem?.call(c);
      if (noKey != null) return _refuse(id, noKey);
      final longest = longestReplyOf(c, limits.maxOutputTokens);
      ChatToSend toSend(SavedChat chat) => chatToSend(
        chat,
        limit: settings.value('chat.send_tokens') as int,
        context: contextSizeOf(c, says: contextOf?.call(c)),
        longestReply: longest,
      );
      if (toSend(change(before)).tooLong) {
        return _refuse(
          id,
          'This is longer than ${c.model} can read at once, so it wasn\'t '
          'sent. Send a shorter part.',
        );
      }
      final noMoney = await spend?.refusal(
        c,
        ChatRequest(
          messages: toSend(change(before)).messages,
          maxTokens: longest,
        ),
      );
      if (noMoney != null) return _refuse(id, noMoney);
      final paid = '$id ${c.id} ${c.baseUrl.trim()}';
      final asked =
          settings.value('chat.cost_ask') == 'first_message' &&
          _costYes.contains(paid);
      final asks = [
        for (final a in approvals.needed([c], limits))
          if (a.reasons.difference({if (asked) AskReason.costsMoney})
              case final left when left.isNotEmpty)
            ApprovalAsk(a.connection, left),
      ];
      if (asks.isNotEmpty) {
        if (!await approve(asks)) {
          return _refuse(id, 'Cancelled. Nothing was sent.');
        }
        approvals.grant(asks);
        if (asks.any((a) => a.reasons.contains(AskReason.costsMoney))) {
          _costYes.add(paid);
        }
      }
      // The chat as it is now: it may have changed while the owner was asked.
      final now = library.byId(id);
      if (now == null || _closed) return false;
      final next = change(now).copyWith(updated: library.clock());
      final out = toSend(next);
      _notices.remove(id);
      sent?.call();
      final live = _live[id] = LiveReply(out.leftOut);
      library.put(next);
      late final Future<void> work;
      work = _reply(
        id,
        c,
        live,
        out,
        longest,
        limits,
      ).whenComplete(() => _work.remove(work));
      _work.add(work);
      return true;
    } finally {
      _asking.remove(id);
    }
  }

  Future<void> _reply(
    String id,
    Connection c,
    LiveReply live,
    ChatToSend out,
    int longest,
    RunLimits limits,
  ) async {
    SavedMessage reply(ChatResult r) => SavedMessage.reply(
      withoutKeys(r.content),
      at: library.clock(),
      thinking: withoutKeys(r.thinking),
      connection: withoutKeys(c.name),
      model: withoutKeys(c.model),
      finishReason: r.finishReason,
      counts: r.counts,
      problemCode: r.code,
      problem: r.code == null ? null : withoutKeys(r.message ?? ''),
      leftOut: live.leftOut,
    );
    SavedChat with_(SavedChat chat, SavedMessage m) =>
        chat.copyWith(messages: [...chat.messages, m]);

    final keep = Timer.periodic(keepEvery, (_) {
      final chat = library.byId(id);
      if (chat == null || (live.text.isEmpty && live.thinking.isEmpty)) return;
      library.keepCopy(
        with_(
          chat,
          reply(
            ChatResult.failed(
              'cut_off',
              'The app closed before this reply was finished.',
              content: live.text,
              thinking: live.thinking,
            ),
          ),
        ),
      );
    });
    ChatResult r;
    try {
      r = await chatWithRetries(
        c,
        ChatRequest(messages: out.messages, maxTokens: longest),
        limits,
        readEnvironment,
        live.stop,
        wait,
        spend?.guard(chat, () => UsagePlace.chat(id)) ?? chat,
        live._show,
      );
    } on Object {
      // Never the details: they may hold what was sent.
      r = ChatResult.failed(
        'broke',
        'Something went wrong in the app, so the reply ended here.',
        content: live.text,
        thinking: live.thinking,
      );
    } finally {
      keep.cancel();
    }
    _live.remove(id);
    _put(
      id,
      (chat) => with_(chat, reply(r)).copyWith(updated: library.clock()),
    );
    if (!_closed) notifyListeners();
    live.dispose();
  }

  void stop(String id) => _live[id]?.stop.stop();

  /// Stops every reply and waits until all of it is on disk, before the app
  /// closes.
  Future<void> finish() async {
    for (final l in _live.values) {
      l.stop.stop();
    }
    await Future.wait(_work.toList());
    await library.flush();
  }

  bool _closed = false;

  @override
  void dispose() {
    _closed = true;
    library.removeListener(_changed);
    connections.removeListener(_changed);
    spend?.removeListener(_changed);
    for (final l in _live.values) {
      l.stop.stop();
    }
    super.dispose();
  }
}
