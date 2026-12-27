import 'dart:math' as math;

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart'
    show ActivityRows, ActivityStyle, ActivityTranscript;

import 'chat_box.dart';
import 'chat_desk.dart';
import 'chat_text.dart';
import 'late_button.dart';
import 'saving_box.dart';
import 'tool_ask_dialog.dart' show ToolAskText, toolAskTitle, toolAskYes;
import 'tool_warning.dart';

/// The chat screen: the chats on the left, the open one in the middle, and
/// its model, tools, tokens and settings on the right. The right side can be
/// folded away, and gives its place to the transcript of a reply's tools.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.desk,
    required this.profiles,
    required this.reports,
    required this.onManageConnections,
  });

  final ChatDesk desk;

  /// What each kind of server takes, by [Connection.engine].
  final Map<String, EngineProfile> profiles;

  /// The last test of each connection, by id, for the models it listed.
  final Map<String, ConnectionReport> reports;
  final VoidCallback onManageConnections;

  @override
  State<ChatScreen> createState() => ChatScreenState();
}

class ChatScreenState extends State<ChatScreen> {
  final _find = TextEditingController();
  final _say = TextEditingController();
  final _sayFocus = FocusNode();
  final _boxes = <SavingBoxState>{};
  final _boxKeys = <String, GlobalKey<ChatBoxState>>{};

  /// The reply whose transcript is open: its chat, and its place among the
  /// messages. A reply that is coming in has the place it will get.
  (String, int)? _transcript;

  /// The servers whose tools are shown on the right.
  final _openServers = <String>{};

  /// The chat [_say] holds the draft of.
  String? _saying;
  bool _shown = true;

  ChatDesk get _desk => widget.desk;
  SettingsStore get _settings => _desk.settings;
  bool get _side => _settings.value('chat.side') == true;

  @override
  void initState() {
    super.initState();
    _desk.addListener(_changed);
    _settings.addListener(_changed);
    _say.addListener(_typed);
    _draft();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Back from another page, a key or a program may have been added there.
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && !_shown) _desk.forgetToolProblems();
    _shown = shown;
  }

  @override
  void dispose() {
    _desk.removeListener(_changed);
    _settings.removeListener(_changed);
    _find.dispose();
    _say.dispose();
    _sayFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(_draft);
  }

  /// Puts the open chat's draft in the message box.
  void _draft() {
    final id = _desk.current.id;
    if (id == _saying) return;
    _saying = null;
    _say.text = _desk.drafts[id] ?? '';
    _saying = id;
  }

  void _typed() {
    final id = _saying;
    if (id != null) _desk.drafts[id] = _say.text;
  }

  /// Saves what is typed in the boxes, before they go or a message is sent.
  void saveBoxes() {
    for (final b in _boxes.toList()) {
      b.save();
    }
    for (final k in _boxKeys.values) {
      k.currentState?.finishRename();
    }
  }

  /// Renames the open chat on its box in the list, or in its heading when a
  /// search has taken the box away.
  void renameOpen() {
    final id = _desk.current.id;
    final box = _boxKeys[id]?.currentState;
    box != null
        ? box.rename()
        : _boxes.where((b) => b.widget.name == 'chat-name').firstOrNull?.edit();
  }

  void focusMessage() => _sayFocus.requestFocus();

  void newChat() {
    saveBoxes();
    _find.clear();
    _desk.create();
    focusMessage();
  }

  void _open(String id) {
    saveBoxes();
    _desk.open(id);
    focusMessage();
  }

  Future<void> _send() async {
    saveBoxes();
    final id = _desk.current.id;
    if (_desk.liveOf(id) != null) return;
    final sent = await _desk.send(id, _say.text);
    if (sent && mounted && _saying == id) _say.clear();
  }

  TextStyle get _muted => TextStyle(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    fontSize: 13,
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chat = _desk.current;
    return Material(
      key: const ValueKey('chat-screen'),
      color: scheme.surface,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.f2): renameOpen},
        child: LayoutBuilder(
          builder: (context, box) => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 272,
                child: ColoredBox(
                  color: scheme.surfaceContainerLow,
                  child: _left(chat),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: _middle(chat)),
              if (_transcriptOf(chat) case final shown?) ...[
                const VerticalDivider(width: 1),
                SizedBox(
                  key: const ValueKey('chat-transcript'),
                  // Wider than the side it replaces, as far as there is room.
                  width: (box.maxWidth * 0.34).clamp(312, 460),
                  child: ColoredBox(
                    color: scheme.surfaceContainerLow,
                    child: shown,
                  ),
                ),
              ] else if (_side) ...[
                const VerticalDivider(width: 1),
                SizedBox(
                  width: 312,
                  child: ColoredBox(
                    color: scheme.surfaceContainerLow,
                    child: _right(chat),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// The transcript that is open, or null when there is none for this chat.
  Widget? _transcriptOf(SavedChat chat) {
    final at = _transcript;
    if (at == null || at.$1 != chat.id) return null;
    final live = at.$2 == chat.messages.length ? _desk.liveOf(chat.id) : null;
    Widget view(List<ToolStep> steps) => ActivityTranscript(
      key: ValueKey('chat-transcript-${chat.id}-${at.$2}'),
      steps: steps,
      live: live != null,
      style: chatActivityStyle(context),
      onClose: () => setState(() => _transcript = null),
    );
    final m = chat.messages.elementAtOrNull(at.$2);
    if (live == null && (m == null || m.steps.isEmpty)) return null;
    // The same widgets for a reply on its way and a finished one, so what is
    // open in it stays open when the reply ends.
    return ListenableBuilder(
      listenable: Listenable.merge([live]),
      builder: (_, _) => view(live?.steps ?? m!.steps),
    );
  }

  void _openTranscript(String chat, int at) => setState(
    () => _transcript = _transcript == (chat, at) ? null : (chat, at),
  );

  // ---- left: the chats ----------------------------------------------------------

  Widget _left(SavedChat open) {
    final q = _find.text.trim().toLowerCase();
    final found = [
      for (final c in _desk.library.all)
        if (q.isEmpty || _holds(c, q)) c,
    ];
    final renamed = _desk.renamedByAgents;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: FilledButton.icon(
            key: const ValueKey('chat-new'),
            onPressed: newChat,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('New chat'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextField(
            key: const ValueKey('chat-find'),
            controller: _find,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search chats',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              prefixIcon: const Icon(Icons.search, size: 18),
              prefixIconConstraints: const BoxConstraints.tightFor(
                width: 38,
                height: 38,
              ),
              suffixIconConstraints: const BoxConstraints.tightFor(
                width: 38,
                height: 38,
              ),
              suffixIcon: q.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('chat-find-clear'),
                      tooltip: 'Clear',
                      iconSize: 16,
                      onPressed: () => setState(_find.clear),
                      icon: const Icon(Icons.close),
                    ),
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (renamed.length > 1) _renamedMany(renamed),
        Expanded(
          child: found.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('No chat has those words.', style: _muted),
                )
              : ListView.builder(
                  key: const ValueKey('chat-list'),
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  itemCount: found.length,
                  // Keeps a box, and what is typed in it, when it moves.
                  findChildIndexCallback: (key) {
                    final i = found.indexWhere(
                      (c) => key == ValueKey('chat-row-${c.id}'),
                    );
                    return i < 0 ? null : i;
                  },
                  itemBuilder: (_, i) =>
                      _box(found[i], on: found[i].id == open.id),
                ),
        ),
      ],
    );
  }

  static bool _holds(SavedChat c, String q) =>
      c.name.toLowerCase().contains(q) ||
      c.messages.any((m) => m.text.toLowerCase().contains(q));

  Widget _box(SavedChat c, {required bool on}) => Padding(
    key: ValueKey('chat-row-${c.id}'),
    padding: const EdgeInsets.only(bottom: 6),
    child: ChatBox(
      key: _boxKeys.putIfAbsent(c.id, GlobalKey<ChatBoxState>.new),
      chat: c,
      on: on,
      live: _desk.liveOf(c.id) != null,
      asks: _desk.liveOf(c.id)?.ask != null,
      model: _desk.connections.byId(c.connection)?.name ?? 'No model picked',
      when: _when(c.updated),
      onOpen: () => _open(c.id),
      onRename: (name) => _desk.rename(c.id, name),
      onRenameDone: focusMessage,
      onUndo: () => _desk.undoRename(c.id),
      onKeep: () => _desk.keepRename(c.id),
    ),
  );

  /// Said once more above the list when agents renamed several chats, to undo
  /// or keep them all.
  Widget _renamedMany(List<SavedChat> all) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 4, 6),
    child: Row(
      key: const ValueKey('chat-renamed-many'),
      children: [
        Expanded(child: Text('${all.length} chats renamed', style: _muted)),
        for (final (key, label, act) in [
          ('chat-undo-all', 'Undo all', _desk.undoRename),
          ('chat-keep-all', 'Keep all', _desk.keepRename),
        ])
          TextButton(
            key: ValueKey(key),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(0, 32),
            ),
            onPressed: () {
              for (final c in all) {
                act(c.id);
              }
            },
            child: Text(label),
          ),
      ],
    ),
  );

  /// The time today, else Yesterday, the day of the week, or the date.
  String _when(DateTime at) {
    final now = _desk.library.clock();
    final l = MaterialLocalizations.of(context);
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(at.year, at.month, at.day)).inHours;
    // Hours, rounded, so a day with a clock change still counts as one.
    return switch ((days / 24).round()) {
      <= 0 => l.formatTimeOfDay(
        TimeOfDay.fromDateTime(at),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      ),
      1 => 'Yesterday',
      < 7 => const [
        'Mon',
        'Tue',
        'Wed',
        'Thu',
        'Fri',
        'Sat',
        'Sun',
      ][at.weekday - 1],
      _ =>
        at.year == now.year ? l.formatShortMonthDay(at) : l.formatShortDate(at),
    };
  }

  // ---- middle: the open chat ----------------------------------------------------

  Widget _middle(SavedChat chat) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
        child: Row(
          children: [
            Expanded(
              child: SavingBox(
                key: ValueKey('chat-name-${chat.id}'),
                boxes: _boxes,
                name: 'chat-name',
                label: 'Chat name',
                hint: 'Chat name',
                title: true,
                value: chat.name,
                problem: chatNameProblem,
                onSave: (t) => _desk.rename(chat.id, t),
              ),
            ),
            IconButton(
              key: const ValueKey('chat-delete'),
              tooltip: 'Delete this chat',
              onPressed: () => _desk.remove(chat.id),
              icon: const Icon(Icons.delete_outline, size: 20),
            ),
            IconButton(
              key: const ValueKey('chat-side'),
              tooltip: _side ? 'Hide the right side' : 'Show the right side',
              onPressed: () {
                saveBoxes();
                _settings.change('chat.side', !_side, author: Author.owner);
              },
              icon: const Icon(Icons.view_sidebar_outlined, size: 20),
            ),
          ],
        ),
      ),
      const Divider(height: 1),
      Expanded(
        child: chat.isEmpty && _desk.liveOf(chat.id) == null
            ? _empty(chat)
            : _Messages(
                key: ValueKey('chat-messages-${chat.id}'),
                chat: chat,
                desk: _desk,
                transcript: _transcript?.$1 == chat.id ? _transcript!.$2 : null,
                onTranscript: (i) => _openTranscript(chat.id, i),
              ),
      ),
      _foot(chat),
    ],
  );

  Widget _empty(SavedChat chat) {
    final t = Theme.of(context);
    final none = _desk.connections.isEmpty;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            key: const ValueKey('chat-empty'),
            children: [
              Text(
                none ? 'Add a model first' : 'New chat',
                style: t.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                none
                    ? 'A chat needs a model: DeepSeek, or one that runs on '
                          'this PC.'
                    : 'Type below to start. The chat is kept on this PC.',
                textAlign: TextAlign.center,
                style: t.textTheme.bodyMedium?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
              if (none) ...[
                const SizedBox(height: 16),
                FilledButton(
                  key: const ValueKey('chat-add-connection'),
                  onPressed: widget.onManageConnections,
                  child: const Text('Open Connections'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// What needs a word, then the message box.
  Widget _foot(SavedChat chat) {
    final t = Theme.of(context);
    final scheme = t.colorScheme;
    final notice = _desk.noticeOf(chat.id);
    final removed = _desk.library.removed;
    final save = _desk.library.saveProblem;
    final live = _desk.liveOf(chat.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (save != null)
                _strip(
                  'chat-save-problem',
                  save,
                  icon: Icons.error_outline,
                  bad: true,
                ),
              if (notice == null)
                if (_nearLimit(chat) case final near?)
                  _strip('chat-near-limit', near, icon: Icons.info_outline),
              if (notice != null)
                _strip(
                  'chat-notice',
                  notice,
                  icon: Icons.info_outline,
                  bad: true,
                ),
              if (removed != null)
                _strip(
                  'chat-removed',
                  'Deleted "${removed.name}"',
                  action: TextButton(
                    key: const ValueKey('chat-undo'),
                    onPressed: _desk.undoRemove,
                    child: const Text('Undo'),
                  ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  border: Border.all(color: scheme.outline),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onKeyEvent: _key,
                          child: TextField(
                            key: const ValueKey('chat-message'),
                            controller: _say,
                            focusNode: _sayFocus,
                            minLines: 1,
                            maxLines: 8,
                            keyboardType: TextInputType.multiline,
                            style: const TextStyle(fontSize: 15),
                            decoration: const InputDecoration(
                              hintText: 'Ask anything',
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                vertical: 12,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (live != null)
                        IconButton.filled(
                          key: const ValueKey('chat-stop'),
                          tooltip: 'Stop',
                          onPressed: () => _desk.stop(chat.id),
                          icon: const Icon(Icons.stop, size: 20),
                        )
                      else
                        IconButton.filled(
                          key: const ValueKey('chat-send'),
                          tooltip: 'Send (Enter)',
                          onPressed: _send,
                          icon: const Icon(Icons.send, size: 18),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _strip(
    String key,
    String text, {
    IconData? icon,
    bool bad = false,
    Widget? action,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        key: ValueKey(key),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            action == null ? 8 : 0,
            4,
            action == null ? 8 : 0,
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: bad ? scheme.error : null),
                const SizedBox(width: 8),
              ],
              Expanded(child: Text(text)),
              ?action,
            ],
          ),
        ),
      ),
    );
  }

  /// Enter sends and Shift+Enter starts a new line. While a word is still
  /// being composed, as in Chinese, Enter belongs to that word.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    final enter =
        e.logicalKey == LogicalKeyboardKey.enter ||
        e.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!enter || e is KeyUpEvent) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
    if (_say.value.isComposingRangeValid) return KeyEventResult.ignored;
    if (e is KeyDownEvent) _send();
    return KeyEventResult.handled;
  }

  // ---- right: this chat ---------------------------------------------------------

  Widget _right(SavedChat chat) {
    final found = _desk.connections.byId(chat.connection);
    final c = _desk.connectionOf(chat);
    final p = found == null ? null : widget.profiles[found.engine];
    return SingleChildScrollView(
      key: ValueKey('chat-side-${chat.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _section('This chat', [
            _model(chat, found, c),
            if (c != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    RunApprovals.leavesPc(c) ? Icons.public : Icons.computer,
                    size: 16,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      RunApprovals.leavesPc(c)
                          ? 'Data leaves this PC'
                          : 'Stays on this PC',
                      key: const ValueKey('chat-where'),
                      style: _muted,
                    ),
                  ),
                ],
              ),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('chat-connections'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () {
                  saveBoxes();
                  widget.onManageConnections();
                },
                child: const Text('Manage connections'),
              ),
            ),
          ]),
          _section('Tools', _tools(chat)),
          _section('Tokens', _tokens(chat, c)),
          _section('Cost', _cost(chat, c, p)),
          _section('Last reply', _lastReply(chat)),
          _section('How it answers', [
            SavingBox(
              key: ValueKey('chat-instructions-${chat.id}'),
              boxes: _boxes,
              name: 'chat-instructions',
              label: 'Instructions',
              hint: 'How this chat should answer',
              lines: true,
              value: chat.instructions,
              problem: (t) => holdsKey(t)
                  ? 'This holds what looks like a key. Keys belong on the '
                        'Connections page.'
                  : null,
              onSave: (t) => _desk.setInstructions(chat.id, t),
            ),
            if (found != null && p != null)
              for (final id in const [longestReplyId, 'temperature'])
                if (p.setting(id) case final s?) ...[
                  const SizedBox(height: 16),
                  _setting(chat, found, c!, p, s),
                ],
          ]),
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> parts) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: _muted.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 10),
          ...parts,
        ],
      ),
    ),
  );

  /// Every model that can be picked: for each connection the one picked for
  /// it, and the others that its last test listed.
  Widget _model(SavedChat chat, Connection? found, Connection? now) {
    final picks = <({String connection, String model})>[
      for (final c in _desk.connections.all)
        if (c.enabled || c.id == chat.connection)
          for (final m in {
            c.model,
            if (c.id == chat.connection) chat.model,
            ...?widget.reports[c.id]?.models.models,
          })
            if (m.isNotEmpty) (connection: c.id, model: m),
    ];
    final at = now == null
        ? null
        : (connection: chat.connection, model: now.model);
    return DropdownButtonFormField<({String connection, String model})>(
      // A new key when the choice changes from outside, so it shows it.
      key: ValueKey('chat-model-${chat.id}-${at?.connection}-${at?.model}'),
      initialValue: picks.contains(at) ? at : null,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Model',
        border: const OutlineInputBorder(),
        errorText: found == null && chat.connection.isNotEmpty
            ? 'Its connection is gone. Pick another.'
            : found != null && !found.enabled
            ? 'This connection is switched off.'
            : null,
      ),
      hint: Text(picks.isEmpty ? 'No model yet' : 'Pick a model'),
      items: [
        for (final p in picks)
          DropdownMenuItem(
            key: ValueKey('chat-pick-${p.connection}-${p.model}'),
            value: p,
            child: Text(
              '${_desk.connections.byId(p.connection)!.name}: ${p.model}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (p) {
        if (p == null) return;
        saveBoxes();
        // The connection's own pick is left empty, so the chat follows it.
        final own = _desk.connections.byId(p.connection)?.model == p.model;
        _desk.pick(chat.id, p.connection, own ? '' : p.model);
      },
    );
  }

  Widget _toolWarning(String server, List<String> why) =>
      ToolWarning(why, key: ValueKey('chat-server-problem-$server'));

  /// The tools of each server, to tick for this chat.
  List<Widget> _tools(SavedChat chat) {
    final library = _desk.servers?.library;
    final servers = [
      for (final s in library?.all ?? const <ToolServer>[])
        if (s.enabled || chat.tools.containsKey(s.id)) s,
    ];
    final gone = [
      for (final id in chat.tools.keys)
        if (library?.byId(id) == null) id,
    ];
    final problems = _desk.toolProblems(chat);
    return [
      if (servers.isEmpty && gone.isEmpty)
        Text(
          'No servers yet. Add one on the Connections page to give this chat '
          'tools.',
          key: const ValueKey('chat-no-tools'),
          style: _muted,
        ),
      for (final s in servers) ..._serverTools(chat, s, problems[s.id]),
      for (final id in gone) ...[
        if (problems[id] case final why?) _toolWarning(id, why),
        for (final name in chat.tools[id]!.keys.toList())
          _tick(
            chat,
            id,
            KnownTool(name: name, readOnly: true, digest: ''),
            on: true,
            about: 'Its server is gone',
          ),
      ],
    ];
  }

  List<Widget> _serverTools(
    SavedChat chat,
    ToolServer s,
    List<String>? problem,
  ) {
    final picks = chat.tools[s.id] ?? const <String, String>{};
    final open = _openServers.contains(s.id);
    final known = {for (final t in s.tools) t.name};
    return [
      Semantics(
        expanded: open,
        child: InkWell(
          key: ValueKey('chat-server-${s.id}'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => setState(
            () => open ? _openServers.remove(s.id) : _openServers.add(s.id),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Icon(
                  s.hosted ? Icons.public : Icons.computer,
                  size: 16,
                  color: _muted.color,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    shownName(s.name),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  !s.enabled
                      ? 'off'
                      : picks.isEmpty
                      ? 'none'
                      : '${picks.length} of ${s.tools.length}',
                  key: ValueKey('chat-server-count-${s.id}'),
                  style: _muted,
                ),
                Icon(open ? Icons.expand_more : Icons.chevron_right, size: 18),
              ],
            ),
          ),
        ),
      ),
      if (problem != null) _toolWarning(s.id, problem),
      if (open) ...[
        if (s.tools.isEmpty)
          Text(
            'Test it on the Connections page to see its tools.',
            style: _muted,
          ),
        for (final t in s.tools)
          _tick(
            chat,
            s.id,
            t,
            on: picks[t.name] == t.digest,
            // What isn't allowed now can still be unticked.
            can: !s.readOnly || t.readOnly || picks.containsKey(t.name),
            about: picks.containsKey(t.name) && picks[t.name] != t.digest
                ? 'Changed since you ticked it'
                : t.readOnly
                ? 'Reads only'
                : s.readOnly
                ? 'The server is set to read only'
                : 'May change things, asks each time',
          ),
        for (final name in picks.keys.toList())
          if (!known.contains(name))
            _tick(
              chat,
              s.id,
              KnownTool(name: name, readOnly: true, digest: ''),
              on: true,
              about: 'The server no longer has it',
            ),
      ],
    ];
  }

  /// One tool to tick. The side's colour lies over the Material of the screen,
  /// so the tile gets one of its own to draw on.
  Widget _tick(
    SavedChat chat,
    String server,
    KnownTool t, {
    required bool on,
    required String about,
    bool can = true,
  }) => Material(
    type: MaterialType.transparency,
    child: CheckboxListTile(
      key: ValueKey('chat-tool-$server-${t.name}'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: on,
      title: Text(shownName(t.name, max: 128), overflow: TextOverflow.ellipsis),
      subtitle: Text(about),
      onChanged: can
          ? (now) => _desk.setTool(chat.id, server, t, on: now == true)
          : null,
    ),
  );

  List<Widget> _tokens(SavedChat chat, Connection? c) {
    final all = [
      for (final m in chat.messages)
        if (m.isReply &&
            (!m.failed || m.text.isNotEmpty || m.counts.input != null)) ...[
          if (m.earlier.input != null || m.earlier.output != null) m.earlier,
          m.counts,
        ],
    ];
    if (all.isEmpty) return [Text('Nothing sent yet.', style: _muted)];
    return [
      _figure('Sent', 'chat-tokens-sent', all.map((m) => m.input)),
      _figure(
        'from cache',
        'chat-tokens-cached',
        all.map((m) => m.cached),
        part: true,
      ),
      _figure('Written', 'chat-tokens-written', all.map((m) => m.output)),
      _figure(
        'thinking',
        'chat-tokens-thinking',
        all.map((m) => m.thinking),
        part: true,
      ),
      ...?_context(all.last, c),
    ];
  }

  /// How full the model is, as the last reply left it. Shown only when both
  /// that and the most the model holds are known.
  List<Widget>? _context(ReplyCounts last, Connection? c) {
    final most = c == null
        ? null
        : contextSizeOf(c, says: _desk.contextOf?.call(c));
    final (sent, written) = (last.input, last.output);
    if (most == null || sent == null || written == null) return null;
    final used = sent + written - (last.thinking ?? 0);
    return [
      const SizedBox(height: 8),
      _line(
        'In context now',
        'chat-context',
        '${ModelSetting.show(used)} of ${ModelSetting.show(most)}',
      ),
      LinearProgressIndicator(
        key: const ValueKey('chat-context-bar'),
        value: math.min(1, used / most),
        semanticsLabel: 'How full the model is',
      ),
    ];
  }

  /// What this chat cost, and how its service stands against its limit.
  List<Widget> _cost(SavedChat chat, Connection? c, EngineProfile? p) {
    final spend = _desk.spend;
    final sum = UsageSum(spend?.callsOfChat(chat.id) ?? const []);
    final paid = spend != null && c != null && SpendGuard.costs(c);
    final state = paid ? spend.stateOf(c, p) : null;
    final limit = state?.limit;
    final scheme = Theme.of(context).colorScheme;
    return [
      if (sum.calls > 0 || paid)
        _line('This chat', 'chat-cost', showMoney(sum.counted)),
      if (sum.held > 0)
        _line(
          'not known yet, counted at the most',
          'chat-cost-held',
          showMoney(sum.held),
          part: true,
        ),
      if (sum.likely != sum.counted)
        _line(
          'likely on the bill',
          'chat-cost-likely',
          showMoney(sum.likely),
          part: true,
        ),
      if (!paid)
        Text(
          'No cost. You run this model yourself.',
          key: const ValueKey('chat-no-cost'),
          style: _muted,
        )
      else ...[
        _line(
          '${c.name} limit',
          'chat-limit',
          limit == null
              ? 'none set yet'
              : '${showMoney(state!.counted)} of ${showMoney(limit)}',
        ),
        if (limit != null)
          LinearProgressIndicator(
            key: const ValueKey('chat-limit-bar'),
            value: state!.share,
            color: state.near ? scheme.error : null,
            semanticsLabel: 'How much of the limit is used',
          ),
        if (SpendGuard.pricesOf(c, p)?.offPeak.isNotEmpty ?? false) ...[
          const SizedBox(height: 8),
          Text(
            'Counted at the peak price, so the bill can be lower.',
            style: _muted,
          ),
        ],
      ],
    ];
  }

  /// A word once most of the limit is used, or null.
  String? _nearLimit(SavedChat chat) {
    final spend = _desk.spend;
    final c = _desk.connectionOf(chat);
    if (spend == null || c == null || !SpendGuard.costs(c)) return null;
    final s = spend.stateOf(c, widget.profiles[c.engine]);
    if (!s.near) return null;
    return s.counted >= s.limit!
        ? 'Your ${showMoney(s.limit!)} limit for ${c.name} is reached, so paid '
              'messages stop. You can raise it on the Connections page.'
        : '${(s.share * 100).floor()}% of your ${showMoney(s.limit!)} limit '
              'for ${c.name} is used.';
  }

  List<Widget> _lastReply(SavedChat chat) {
    final last = chat.messages.where((m) => m.isReply).lastOrNull?.counts;
    if (last == null) return [Text('Nothing yet.', style: _muted)];
    String time(Duration? d) => d == null
        ? _notSaid
        : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
    return [
      _line('First word', 'chat-first-word', time(last.firstWord)),
      _line('Whole reply', 'chat-took', time(last.took)),
      _line('Speed', 'chat-speed', switch (last.speed) {
        null => _notSaid,
        final s when s < 10 => '${s.toStringAsFixed(1)} tokens a second',
        final s => '${ModelSetting.show(s.round())} tokens a second',
      }),
    ];
  }

  static const _notSaid = 'not reported';

  /// The sum of what the server counted. A count it left out is never shown
  /// as 0.
  Widget _figure(
    String label,
    String key,
    Iterable<int?> counts, {
    bool part = false,
  }) {
    final said = counts.nonNulls;
    final sum = ModelSetting.show(said.fold(0, (a, b) => a + b));
    return _line(
      label,
      key,
      said.isEmpty
          ? _notSaid
          : said.length < counts.length
          ? '$sum or more'
          : sum,
      part: part,
    );
  }

  /// A figure with its name; [part] of the one above it stands further in.
  Widget _line(String label, String key, String value, {bool part = false}) =>
      Padding(
        padding: EdgeInsets.only(left: part ? 12 : 0, bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(label, style: _muted)),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(
                value,
                key: ValueKey(key),
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontWeight: part ? FontWeight.w400 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );

  /// One model setting for this chat only. Empty follows the connection.
  Widget _setting(
    SavedChat chat,
    Connection found,
    Connection now,
    EngineProfile p,
    ModelSetting s,
  ) {
    final from = found.modelSettings[s.id];
    final app = s.id == longestReplyId
        ? _settings.value('runs.max_output_tokens')
        : null;
    final own = chat.modelSettings[s.id];
    final useless = p.noEffectOf(now, s.id);
    final help = useless != null && own != null
        ? useless
        : from != null || app != null
        ? 'Empty uses ${_plain(from ?? app!)}, as set for ${found.name}'
        : 'Empty uses the model\'s own';
    return SavingBox(
      key: ValueKey('chat-set-${s.id}-${chat.id}'),
      boxes: _boxes,
      name: 'chat-${s.id}',
      label: s.label,
      value: own == null ? '' : ModelSetting.write(own),
      warns: useless != null && own != null,
      help: help,
      problem: (t) => s.read(t).$2,
      onSave: (t) => _desk.setModelSetting(chat.id, s.id, s.read(t).$1),
    );
  }

  static String _plain(Object v) => v is num ? ModelSetting.show(v) : '$v';
}

/// The colours of the activity line and the transcript in a chat.
ActivityStyle chatActivityStyle(BuildContext context) {
  final s = Theme.of(context).colorScheme;
  return ActivityStyle(
    background: s.surfaceContainerLow,
    field: s.surfaceContainerHighest,
    border: s.outlineVariant,
    text: s.onSurface,
    muted: s.onSurfaceVariant,
    accent: s.primary,
    working: const Color(0xFF8DBDEB),
    done: const Color(0xFF7FC48A),
    problem: s.error,
  );
}

/// The messages of one chat. It opens at the newest one and stays there
/// while a reply comes in, unless the person has scrolled up.
class _Messages extends StatefulWidget {
  const _Messages({
    super.key,
    required this.chat,
    required this.desk,
    required this.transcript,
    required this.onTranscript,
  });

  /// The message whose transcript is open, and how to open or close one.
  final int? transcript;
  final void Function(int i) onTranscript;
  final SavedChat chat;
  final ChatDesk desk;

  @override
  State<_Messages> createState() => _MessagesState();
}

class _MessagesState extends State<_Messages> {
  final _scroll = ScrollController();
  LiveReply? _live;
  bool _atEnd = true;

  /// Which rows of a reply the person opened or closed, by its place among the
  /// messages. A reply keeps its place when it ends, and its rows stay so.
  final _chosen = <int, Map<String, bool>>{};

  @override
  void initState() {
    super.initState();
    _follow();
    _toEnd();
  }

  @override
  void didUpdateWidget(_Messages old) {
    super.didUpdateWidget(old);
    _follow();
    final said = widget.chat.messages;
    // One's own new message is always shown.
    if (said.length > old.chat.messages.length && !said.last.isReply) {
      _atEnd = true;
    }
    if (_atEnd) _toEnd();
  }

  @override
  void dispose() {
    _live?.removeListener(_more);
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    final now = widget.desk.liveOf(widget.chat.id);
    if (identical(now, _live)) return;
    _live?.removeListener(_more);
    _live = now?..addListener(_more);
    // A new reply can take the place of one that was asked for again.
    if (now != null) _chosen.remove(widget.chat.messages.length);
  }

  /// The tools of the reply at [i], a row for each.
  Widget _rows(
    BuildContext context,
    int i,
    List<ToolStep> steps, {
    required Key summary,
    bool stopped = false,
    bool outOfRounds = false,
  }) {
    final chosen = _chosen.putIfAbsent(i, () => {});
    return ActivityRows(
      key: ValueKey('chat-steps-$i'),
      steps: steps,
      style: chatActivityStyle(context),
      choices: chosen,
      onChoose: (key, open) => setState(() => chosen[key] = open),
      noteBuilder: (_, note) => ChatText(showUnseen(note)),
      summaryKey: summary,
      transcriptOpen: widget.transcript == i,
      onTranscript: () => widget.onTranscript(i),
      stopped: stopped,
      outOfRounds: outOfRounds,
    );
  }

  void _more() {
    if (_atEnd) _toEnd();
  }

  /// Goes to the end once the new text is laid out. A long list only knows
  /// how long it is when its end is on screen, so it looks again.
  void _toEnd([int again = 8]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_atEnd) return;
      final p = _scroll.position;
      if (p.pixels >= p.maxScrollExtent) return;
      _scroll.jumpTo(p.maxScrollExtent);
      if (again > 0) {
        _toEnd(again - 1);
        WidgetsBinding.instance.scheduleFrame();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final said = widget.chat.messages;
    final live = widget.desk.liveOf(widget.chat.id);
    final leftOut =
        live?.leftOut ?? said.where((m) => m.isReply).lastOrNull?.leftOut ?? 0;
    final again = widget.desk.canTryAgain(widget.chat);
    final more = widget.desk.canGoOn(widget.chat);
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) {
        // Only the outer list counts, not code that scrolls sideways.
        if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
          _atEnd = n.metrics.extentAfter < 40;
        }
        return false;
      },
      child: SelectionArea(
        child: Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            itemCount: said.length + (live == null ? 0 : 1),
            itemBuilder: (context, i) => Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (leftOut > 0 && i == leftOut) _cut(context),
                      if (i == said.length)
                        _LiveBubble(
                          live!,
                          rows: (context) => _rows(
                            context,
                            i,
                            live.steps,
                            summary: const ValueKey('chat-activity-live'),
                          ),
                        )
                      else if (said[i].isReply)
                        _reply(
                          context,
                          said[i],
                          i,
                          again: again && i == said.length - 1,
                          more: more && i == said.length - 1,
                        )
                      else
                        _mine(
                          context,
                          said[i],
                          again: again && i == said.length - 1,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cut(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('chat-left-out'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          const Expanded(child: Divider()),
          Flexible(
            flex: 6,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'The chat is too long to send whole, so messages above this '
                'line aren\'t sent any more.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }

  Widget _mine(BuildContext context, SavedMessage m, {required bool again}) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(14),
                  topRight: Radius.circular(14),
                  bottomLeft: Radius.circular(14),
                  bottomRight: Radius.circular(4),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Text(
                  m.text,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.4,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (again)
          _problem(context, 'This has no reply yet.', bad: false, again: true),
      ],
    );
  }

  Widget _reply(
    BuildContext context,
    SavedMessage m,
    int i, {
    required bool again,
    required bool more,
  }) {
    final t = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (m.thinking.trim().isNotEmpty) _Thinking(m.thinking),
        if (m.steps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _rows(
              context,
              i,
              m.steps,
              summary: ValueKey('chat-activity-$i'),
              stopped: m.problemCode == 'stopped',
              outOfRounds: m.problemCode == ChatDesk.roundsUsed,
            ),
          ),
        if (m.text.trim().isNotEmpty) ChatText(m.text),
        if (m.failed)
          _problem(
            context,
            m.problem ?? 'This reply didn\'t finish.',
            bad:
                m.problemCode != 'stopped' &&
                m.problemCode != ChatDesk.roundsUsed,
            again: again,
            more: more,
          )
        else if (m.finishReason == 'length')
          _problem(
            context,
            'It stopped at the longest reply allowed. You can raise '
            '"Longest reply" on the right.',
            bad: false,
          )
        else if (m.text.trim().isEmpty)
          _problem(context, 'The model sent no text.', bad: false),
        const SizedBox(height: 6),
        Row(
          children: [
            if (m.text.trim().isNotEmpty) ...[
              // Its picture lines up with the text above it.
              Transform.translate(
                offset: const Offset(-6, 0),
                child: CopyButton(m.text, what: 'reply'),
              ),
            ],
            Expanded(
              child: Text(
                m.model,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodySmall?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _problem(
    BuildContext context,
    String text, {
    required bool bad,
    bool again = false,
    bool more = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('chat-problem'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(
            bad ? Icons.error_outline : Icons.info_outline,
            size: 18,
            color: bad ? scheme.error : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13.5,
                color: bad ? scheme.error : scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (again)
            TextButton(
              key: const ValueKey('chat-again'),
              onPressed: () => widget.desk.tryAgain(widget.chat.id),
              child: const Text('Try again'),
            ),
          if (more)
            TextButton(
              key: const ValueKey('chat-go-on'),
              onPressed: () => widget.desk.goOn(widget.chat.id),
              child: const Text('Continue'),
            ),
        ],
      ),
    );
  }
}

/// A reply as it comes in.
class _LiveBubble extends StatefulWidget {
  const _LiveBubble(this.live, {required this.rows});
  final LiveReply live;
  final WidgetBuilder rows;

  @override
  State<_LiveBubble> createState() => _LiveBubbleState();
}

class _LiveBubbleState extends State<_LiveBubble> {
  LiveReply get live => widget.live;

  /// The rows as drawn last, and the steps they show. Text comes in many times
  /// a second, and the rows stay as they are for it.
  Widget? _rows;
  List<ToolStep>? _drawn;

  @override
  void didUpdateWidget(_LiveBubble old) {
    super.didUpdateWidget(old);
    _rows = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rows = null;
  }

  Widget _rowsNow() {
    if (_rows == null || !identical(_drawn, live.steps)) {
      _drawn = live.steps;
      _rows = widget.rows(context);
    }
    return _rows!;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: live,
    builder: (context, _) {
      final scheme = Theme.of(context).colorScheme;
      final thinks = live.text.isEmpty && live.thinking.isNotEmpty;
      return Column(
        key: const ValueKey('chat-live'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (live.thinking.trim().isNotEmpty) _Thinking(live.thinking),
          if (live.steps.isNotEmpty) _rowsNow(),
          if (live.ask case final ask?)
            _ToolQuestion(
              // One question, one widget: the yes of the next one waits
              // its own second.
              key: ObjectKey(ask),
              ask,
              // A second click can come before the next question is drawn,
              // and must not answer that one.
              (yes) {
                if (identical(live.ask, ask)) live.answer(yes);
              },
            ),
          if (live.text.trim().isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: live.steps.isEmpty ? 0 : 10),
              child: ChatText(live.text),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    live.ask != null
                        ? 'Waiting for your answer'
                        : thinks
                        ? 'Thinking…'
                        : live.message,
                    key: const ValueKey('chat-live-status'),
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// Asks for one use of a tool, in the chat it belongs to.
class _ToolQuestion extends StatelessWidget {
  const _ToolQuestion(this.ask, this.onAnswer, {super.key});
  final ToolAsk ask;
  final void Function(bool yes) onAnswer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('chat-tool-ask'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border.all(color: scheme.primary),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A chat shows its end first. In a small window the start of this can
          // be out of sight, so what the yes is for stands right above it.
          ToolAskText(ask, who: 'The model', span: 'reply', reasonsLast: true),
          const SizedBox(height: 10),
          Text(
            toolAskTitle(ask),
            key: const ValueKey('chat-tool-title'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              LateButton(
                key: const ValueKey('chat-tool-yes'),
                onPressed: () => onAnswer(true),
                child: Text(toolAskYes(ask)),
              ),
              OutlinedButton(
                key: const ValueKey('chat-tool-no'),
                onPressed: () => onAnswer(false),
                child: const Text('No'),
              ),
            ],
          ),
          // A question about a site says itself what the yes is good for.
          if (ask.site == null) ...[
            const SizedBox(height: 8),
            Text(
              'Your yes is for this once. After a no, the model goes on '
              'without the tool.',
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// The model's thinking, folded until it is asked for.
class _Thinking extends StatefulWidget {
  const _Thinking(this.text);
  final String text;

  @override
  State<_Thinking> createState() => _ThinkingState();
}

class _ThinkingState extends State<_Thinking> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 14, color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          expanded: _open,
          child: InkWell(
            key: const ValueKey('chat-thinking'),
            borderRadius: BorderRadius.circular(6),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lightbulb_outline,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text('Thinking', style: style),
                  Icon(
                    _open ? Icons.expand_more : Icons.chevron_right,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          Container(
            margin: const EdgeInsets.fromLTRB(11, 0, 0, 10),
            padding: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Text(widget.text.trim(), style: style),
          ),
      ],
    );
  }
}
