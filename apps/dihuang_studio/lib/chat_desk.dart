import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/foundation.dart';

import 'chat_library.dart';

/// A reply that is still coming in. It tells its own listeners of each new
/// piece, so the rest of the screen isn't drawn again for one.
class LiveReply extends ChangeNotifier {
  LiveReply(this.leftOut, this._asked) {
    stop.whenStopped.then((_) => answer(false));
  }

  /// Told when a question comes or goes, as the list of chats shows it too.
  final VoidCallback _asked;

  final stop = StopSignal();

  /// How many of the chat's oldest messages weren't sent for it.
  final int leftOut;

  /// All that has arrived so far, and what the server is doing.
  String text = '', thinking = '', message = '';

  /// The tools used for it so far, in order.
  List<ToolStep> steps = const [];

  /// The use of a tool that waits for the owner's yes, or null.
  ToolAsk? get ask => _ask;
  ToolAsk? _ask;
  Completer<bool>? _answer;

  /// Answers [ask]. The yes is for this once.
  void answer(bool yes) {
    final waiting = _answer;
    if (waiting == null) return;
    _ask = _answer = null;
    waiting.complete(yes);
    if (_gone) return;
    notifyListeners();
    _asked();
  }

  Future<bool> _question(ToolAsk ask, StopSignal? _) {
    if (_gone || stop.stopped) return Future.value(false);
    _ask = ask;
    final waiting = _answer = Completer();
    notifyListeners();
    _asked();
    return waiting.future;
  }

  void _used(List<ToolStep> now) {
    steps = now;
    // What was said before a tool stands on its step from here on.
    text = '';
    if (!_gone) notifyListeners();
  }

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  void _show(NodeRunState s) {
    if (_gone) return;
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
    this.servers,
    this.wait = realRetryWait,
    this.keepEvery = const Duration(seconds: 5),
  }) {
    library.addListener(_changed);
    connections.addListener(_changed);
    spend?.addListener(_changed);
    servers?.library.addListener(_changed);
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

  /// The MCP servers whose tools a chat may be given. Its own question isn't
  /// used: a chat asks in the chat.
  final ServerAccess? servers;
  final RetryWait wait;

  /// How often a reply on its way is written to disk.
  final Duration keepEvery;

  final _live = <String, LiveReply>{};
  final _work = <Future<void>>{};
  final _asking = <String>{};
  final _notices = <String, String>{};

  /// The chats and services whose cost the owner said yes to, while the app is
  /// open, with the most calls a message could take then; for the setting that
  /// asks on the first message only.
  final _costYes = <String, int>{};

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

  /// Ticks a tool of [server] for this chat, or takes the tick away. Only the
  /// owner does this; no tool for agents can.
  void setTool(String id, String server, KnownTool tool, {required bool on}) =>
      _put(id, (c) {
        final picks = {...?c.tools[server]};
        on ? picks[tool.name] = tool.digest : picks.remove(tool.name);
        return c.copyWith(
          tools: {
            for (final e in c.tools.entries)
              if (e.key != server) e.key: e.value,
            if (picks.isNotEmpty) server: picks,
          },
        );
      });

  /// What [toolProblems] found last, and what it was found from.
  (List<Object?>, Map<String, List<String>>)? _checked;

  /// Why the ticked tools of [c] can't be used: every reason, by server id.
  /// Finding out can read the disk, so the answer is kept until the chat, its
  /// model or a server changes, or a message is sent.
  Map<String, List<String>> toolProblems(SavedChat c) {
    final from = _checkedFrom(c);
    final known = _checked;
    if (known != null && listEquals(known.$1, from)) return known.$2;
    final found = _checkTools(c).$2;
    _checked = (from, found);
    return found;
  }

  List<Object?> _checkedFrom(SavedChat c) => [
    c.id,
    c.model,
    connections.byId(c.connection),
    for (final MapEntry(key: id, value: picks) in c.tools.entries) ...[
      id,
      servers?.library.byId(id),
      ...picks.keys,
      ...picks.values,
    ],
  ];

  /// Has the tools looked at afresh the next time.
  void forgetToolProblems() => _checked = null;

  /// The same, and tells the screen: something changed that no list tells of,
  /// such as a program that was downloaded.
  void recheckTools() {
    forgetToolProblems();
    _changed();
  }

  /// All that decides where a message of [c] goes and what it may use. Not the
  /// tools a server lists: another chat can refresh those at any time, and
  /// [_checkTools] looks at the ticked ones.
  String _sendsWith(SavedChat c) => jsonEncode([
    c.connection,
    c.model,
    c.modelSettings,
    c.tools,
    connections.byId(c.connection)?.toJson(),
    for (final id in c.tools.keys)
      {...?servers?.library.byId(id)?.toJson()}..remove('tools'),
  ]);

  /// The servers of [c] with their ticked tools, and why others can't be used.
  /// The warning on the screen and the refusal to send both come from here, so
  /// they can't disagree.
  (List<McpBox>, Map<String, List<String>>) _checkTools(SavedChat c) {
    final boxes = <McpBox>[];
    final problems = <String, List<String>>{};
    final model = connectionOf(c);
    for (final MapEntry(key: id, value: picks) in c.tools.entries) {
      final server = servers?.library.byId(id);
      if (server == null) {
        problems[id] = const [
          'This chat has tools of a server that is gone. Untick them on the '
              'right.',
        ];
        continue;
      }
      final (box, wrong) = readMcpBox(server.name, {
        'server': id,
        'tools': picks,
      }, servers);
      final why = [
        ...wrong,
        if (model != null && tooPrivateFor(server, model))
          'What ${server.name} reads counts as ${server.label.name}, and '
              '${model.name} only takes ${model.maxLabel.name} text. Pick '
              'another model, untick its tools, or change one of the two '
              'labels on the Connections page.',
      ];
      if (why.isEmpty) {
        boxes.add(box!);
      } else {
        // Names in them are the server's, so nothing in them stays unseen.
        problems[id] = [for (final w in why) showUnseen(w, oneLine: true)];
      }
    }
    return (boxes, problems);
  }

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

  /// True when [tryAgain] has something to ask for. Not when a tool may have
  /// changed something for the reply: it could be done twice.
  bool canTryAgain(SavedChat c) {
    if (_live.containsKey(c.id) || c.messages.isEmpty) return false;
    final last = c.messages.last;
    return !last.isReply ||
        last.failed && last.problemCode != roundsUsed && !last.mayHaveChanged;
  }

  /// The [SavedMessage.problemCode] of a reply that was still using tools when
  /// its rounds ran out.
  static const roundsUsed = 'rounds_used';

  /// True when a reply ended early and what its tools gave is still there to
  /// go on from.
  bool canGoOn(SavedChat c) {
    if (_live.containsKey(c.id)) return false;
    final last = c.messages.lastOrNull;
    return last != null && last.failed && last.steps.isNotEmpty;
  }

  /// Lets the model go on from where a reply ended early.
  Future<bool> goOn(String id) => _ask(
    id,
    (c) => c.copyWith(
      messages: [
        ...c.messages,
        SavedMessage.user('Go on from where you stopped.', at: library.clock()),
      ],
    ),
  );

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
      // Every try looks at the disk again, so the warning can't stay behind.
      forgetToolProblems();
      final asSent = _sendsWith(before);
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
      final (boxes, noTools) = _checkTools(before);
      _checked = (_checkedFrom(before), noTools);
      if (noTools.isNotEmpty) {
        final all = [for (final why in noTools.values) ...why];
        final rest = all.length - 1;
        return _refuse(
          id,
          rest == 0
              ? all.first
              : '${all.first} (and $rest more, under Tools on the right)',
        );
      }
      final longest = longestReplyOf(c, limits.maxOutputTokens);
      final context = contextSizeOf(c, says: contextOf?.call(c));
      ChatToSend toSend(SavedChat chat) => chatToSend(
        boxes.isEmpty
            ? chat
            : chat.copyWith(
                instructions: [
                  chat.instructions.trim(),
                  toolRules,
                ].where((t) => t.isNotEmpty).join('\n\n'),
              ),
        limit: settings.value('chat.send_tokens') as int,
        context: context,
        longestReply: longest,
        tools: boxes.isNotEmpty,
      );
      final first = toSend(change(before));
      if (first.tooLong) {
        return _refuse(
          id,
          'This is longer than ${c.model} can read at once, so it wasn\'t '
          'sent. Send a shorter part.',
        );
      }
      final tooPrivate = gateLabels(c, first.messages, first.labels).blocked;
      if (tooPrivate != null) return _refuse(id, tooPrivate);
      final noMoney = await spend?.refusal(
        c,
        ChatRequest(messages: first.messages, maxTokens: longest),
      );
      if (noMoney != null) return _refuse(id, noMoney);
      final paid = '$id ${c.id} ${c.baseUrl.trim()}';
      // Read once, so a yes covers just as many calls as it was asked for.
      final toolLimits = ToolLimits.of(settings);
      final calls = boxes.isEmpty ? 1 : toolLimits.rounds;
      // A yes doesn't cover a message that can take more calls.
      final asked =
          settings.value('chat.cost_ask') == 'first_message' &&
          calls <= (_costYes[paid] ?? 0);
      final asks = [
        for (final a in approvals.needed(
          [c],
          limits,
          servers: [for (final b in boxes) b.server],
        ))
          if (a.reasons.difference({if (asked) AskReason.costsMoney})
              case final left when left.isNotEmpty)
            ApprovalAsk(a.who, left, calls: a.connection == null ? 1 : calls),
      ];
      if (asks.isNotEmpty && !await approve(asks)) {
        return _refuse(id, 'Cancelled. Nothing was sent.');
      }
      // What was checked and asked about may have changed in the meantime.
      final now = library.byId(id);
      if (now == null || _closed) return false;
      forgetToolProblems();
      if (_sendsWith(now) != asSent || _checkTools(now).$2.isNotEmpty) {
        return _refuse(
          id,
          'The model or its tools changed before this went out, so nothing '
          'was sent. Send it again.',
        );
      }
      if (asks.isNotEmpty) {
        approvals.grant(asks);
        if (asks.any((a) => a.reasons.contains(AskReason.costsMoney))) {
          _costYes[paid] = math.max(calls, _costYes[paid] ?? 0);
        }
      }
      final next = change(now).copyWith(updated: library.clock());
      final out = toSend(next);
      _notices.remove(id);
      sent?.call();
      final live = _live[id] = LiveReply(out.leftOut, _changed);
      library.put(next);
      late final Future<void> work;
      work = _reply(
        id,
        c,
        live,
        out,
        longest,
        limits,
        boxes,
        toolLimits,
        context,
        _memoryOf(next.messages),
      ).whenComplete(() => _work.remove(work));
      _work.add(work);
      return true;
    } finally {
      _asking.remove(id);
    }
  }

  /// What a reply starts out knowing for the rules on websites: that tools
  /// gave text to the [messages] of its chat. Later messages can carry on what
  /// a tool said, so it counts also when it isn't sent along any more.
  static RunMemory _memoryOf(Iterable<SavedMessage> messages) {
    final memory = RunMemory();
    for (final m in messages) {
      for (final s in m.steps) {
        if (s.server.isEmpty || s.status == StepStatus.notRun) continue;
        // A step keeps the server's name and not its site, so this is never
        // the name of a site: it counts as from elsewhere, which asks more.
        memory.heard('earlier ${s.server}', s.label);
      }
    }
    return memory;
  }

  Future<void> _reply(
    String id,
    Connection c,
    LiveReply live,
    ChatToSend out,
    int longest,
    RunLimits limits,
    List<McpBox> boxes,
    ToolLimits tools,
    int? context,
    RunMemory memory,
  ) async {
    SavedMessage reply(
      ChatResult r, {
      DataLabel? label,
      ReplyCounts earlier = ReplyCounts.none,
    }) {
      final steps = [for (final s in live.steps) s.settled()];
      final keep = settings.value('chat.keep_tool_text') == true;
      return SavedMessage.reply(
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
        steps: keep ? steps : [for (final s in steps) s.withoutContents()],
        // Without a word on it, it is as private as all that went into it.
        label:
            label ??
            [
              ...out.labels,
              for (final s in steps) s.label,
            ].fold<DataLabel>(DataLabel.public, higherLabel),
        earlier: earlier,
      );
    }

    SavedChat with_(SavedChat chat, SavedMessage m) =>
        chat.copyWith(messages: [...chat.messages, m]);

    /// Writes the reply as it is now, in case the app stops here.
    Future<void> keepNow() async {
      final chat = library.byId(id);
      if (chat == null ||
          (live.text.isEmpty && live.thinking.isEmpty && live.steps.isEmpty)) {
        return;
      }
      await library.keepCopy(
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
    }

    final keep = Timer.periodic(keepEvery, (_) => unawaited(keepNow()));
    ToolBelt? belt;
    ToolLoopResult? ran;
    ChatResult r;
    try {
      if (boxes.isNotEmpty) {
        live._show(
          const NodeRunState(
            NodeRunStatus.running,
            message: 'Connecting to its tools…',
          ),
        );
        belt = await ToolBelt.open(
          servers!,
          boxes,
          limits: tools,
          agent: id,
          run: memory,
          tell: (_, _) {},
          stop: live.stop,
          ask: live._question,
          onStep: (step) {
            live._used(belt!.steps);
            // On disk before the tool is used, so a crash can't hide it.
            return step.status == StepStatus.running ? keepNow() : null;
          },
        );
      }
      final int? room = context == null
          ? null
          : context - math.min<int>(longest, context ~/ 2);
      ran = await toolLoop(
        connection: c,
        messages: out.messages,
        labels: out.labels,
        tools: belt?.tools ?? const [],
        maxRounds: belt == null ? 1 : tools.rounds,
        carryOut:
            (
              call,
              args, {
              required round,
              required cutOff,
              required known,
              required note,
            }) async => await belt?.call(
              call,
              args,
              cutOff: cutOff,
              known: known,
              round: round,
              note: note,
            ),
        limits: limits,
        readEnvironment: readEnvironment,
        stop: live.stop,
        wait: wait,
        chat: spend?.guard(chat, () => UsagePlace.chat(id)) ?? chat,
        tell: live._show,
        room: belt == null ? null : room,
      );
      final round = ran.rounds;
      r = _resultOf(
        ran,
        usedTools: belt != null,
        rounds: tools.rounds,
        // What was said before a tool is on its step, if there is one yet.
        said: live.steps.any((s) => s.round == round)
            ? ''
            : ran.reply?.content ?? '',
      );
    } on ServerProblem catch (e) {
      r = ChatResult.failed(e.code, e.message);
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
    final done = reply(
      r,
      label: ran?.sent,
      earlier: ran == null ? ReplyCounts.none : _earlier(ran.counts),
    );
    _live.remove(id);
    _put(id, (chat) => with_(chat, done).copyWith(updated: library.clock()));
    if (ran != null && ran.redacted > 0) {
      _notices[id] =
          'Sent with ${ran.redacted} part(s) left out, as ${c.name} only takes '
          '${c.maxLabel.name} text.';
    }
    if (!_closed) notifyListeners();
    live.dispose();
    await belt?.close(NodeRunStatus.done);
  }

  /// How a run of rounds ended, as the one reply that the person sees. [said]
  /// is what was on show and stands nowhere else, when it ended early.
  static ChatResult _resultOf(
    ToolLoopResult ran, {
    required bool usedTools,
    required int rounds,
    required String said,
  }) {
    final last = ran.reply;
    ChatResult failed(String code, String message) => ChatResult.failed(
      code,
      message,
      content: said,
      thinking: ran.thinking,
      counts: last?.counts,
    );
    switch (ran.outcome) {
      case ToolLoopOutcome.halted when usedTools:
      case ToolLoopOutcome.stopped when last == null || last.ok:
        return failed('stopped', 'Stopped.');
      case ToolLoopOutcome.roundsUsed when usedTools:
        return failed(
          roundsUsed,
          'It used all $rounds of its rounds and was still using tools. You '
          'can let it go on, or raise "Rounds" under Tools in Settings.',
        );
      case ToolLoopOutcome.failed when last == null || last.ok:
        return failed('too_private', ran.message);
      default:
        if (last!.code != null) {
          return ran.rounds < 2
              ? last
              : ChatResult.failed(
                  last.code,
                  last.message,
                  content: last.content,
                  thinking: ran.thinking,
                  counts: last.counts,
                );
        }
        // Without tools a model can still ask for one; its words are the
        // answer then.
        return ran.rounds < 2
            ? last
            : ChatResult.ok(
                content: last.content,
                thinking: ran.thinking,
                finishReason: last.finishReason,
                counts: ReplyCounts(
                  input: last.counts.input,
                  cached: last.counts.cached,
                  output: last.counts.output,
                  thinking: last.counts.thinking,
                  firstWord: ran.counts.first.firstWord,
                  took: _sum([
                    for (final n in ran.counts) n.took,
                  ], (a, b) => a + b),
                  speed: last.counts.speed,
                ),
              );
    }
  }

  /// The tokens of every round but the last. A count that a server left out
  /// makes its sum unknown.
  static ReplyCounts _earlier(List<ReplyCounts> all) {
    if (all.length < 2) return ReplyCounts.none;
    final before = all.sublist(0, all.length - 1);
    int? sum(int? Function(ReplyCounts n) of) =>
        _sum<int>([for (final n in before) of(n)], (a, b) => a + b);
    return ReplyCounts(
      input: sum((n) => n.input),
      cached: sum((n) => n.cached),
      output: sum((n) => n.output),
      thinking: sum((n) => n.thinking),
    );
  }

  static T? _sum<T extends Object>(List<T?> all, T Function(T a, T b) add) =>
      all.contains(null) ? null : all.cast<T>().reduce(add);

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
    servers?.library.removeListener(_changed);
    for (final l in _live.values) {
      l.stop.stop();
    }
    super.dispose();
  }
}
