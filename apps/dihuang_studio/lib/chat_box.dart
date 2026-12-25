import 'dart:async';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// One chat in the list on the left. A click opens it. A double-click, the
/// pencil or F2 renames it in its place: Enter or a click elsewhere saves the
/// new name, Esc leaves the old one.
class ChatBox extends StatefulWidget {
  const ChatBox({
    super.key,
    required this.chat,
    required this.on,
    required this.live,
    this.asks = false,
    required this.model,
    required this.when,
    required this.onOpen,
    required this.onRename,
    required this.onRenameDone,
    required this.onUndo,
    required this.onKeep,
  });

  final SavedChat chat;

  /// Whether it is the open chat, and whether a reply is coming in.
  final bool on, live;

  /// Whether that reply waits for a yes or a no.
  final bool asks;

  /// The connection it uses, and when it was last used.
  final String model, when;
  final VoidCallback onOpen;
  final void Function(String name) onRename;

  /// Called when a rename ended with the keyboard.
  final VoidCallback onRenameDone;

  /// Takes back the name an agent gave it, or keeps it.
  final VoidCallback onUndo, onKeep;

  @override
  State<ChatBox> createState() => ChatBoxState();
}

class ChatBoxState extends State<ChatBox> {
  final _text = TextEditingController();
  final _typing = FocusNode();
  bool _naming = false, _over = false;
  String _before = '';

  /// Runs while a second click would make a double-click. The first one opens
  /// the chat at once, without waiting for it.
  Timer? _clicked;

  @override
  void initState() {
    super.initState();
    _typing.addListener(() {
      if (!_typing.hasFocus) finishRename();
    });
  }

  @override
  void dispose() {
    _clicked?.cancel();
    _text.dispose();
    _typing.dispose();
    super.dispose();
  }

  void rename() {
    if (_naming) return;
    _before = widget.chat.name;
    _text.value = TextEditingValue(
      text: _before,
      selection: TextSelection(baseOffset: 0, extentOffset: _before.length),
    );
    setState(() => _naming = true);
    _typing.requestFocus();
  }

  /// Ends the rename and saves the name typed. One with a problem isn't
  /// saved.
  void finishRename() {
    if (!_naming) return;
    setState(() => _naming = false);
    final t = _text.text;
    if (cleanChatName(t) == _before || chatNameProblem(t) != null) return;
    widget.onRename(t);
  }

  void _entered() {
    // With a problem the box stays, and says so.
    if (chatNameProblem(_text.text) != null) return;
    finishRename();
    widget.onRenameDone();
  }

  void _cancel() {
    // Esc that ends a word being composed, as in Chinese, belongs to it.
    if (_text.value.isComposingRangeValid) return;
    setState(() => _naming = false);
    widget.onRenameDone();
  }

  void _click() {
    if (_clicked?.isActive ?? false) {
      _clicked!.cancel();
      return rename();
    }
    _clicked = Timer(kDoubleTapTimeout, () {});
    widget.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final scheme = t.colorScheme;
    final c = widget.chat, on = widget.on;
    final sub = TextStyle(
      fontSize: 13,
      color: on ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: Material(
        color: on ? scheme.secondaryContainer : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: on ? scheme.secondaryContainer : scheme.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          selected: on,
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.f2): rename},
            child: InkWell(
              key: ValueKey('chat-${c.id}'),
              onTap: _naming ? null : _click,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_naming)
                      _field(t)
                    else
                      SizedBox(
                        height: 26,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.textTheme.titleSmall,
                              ),
                            ),
                            if (on || _over)
                              _small(
                                'chat-pencil-${c.id}',
                                'Rename (F2)',
                                Icons.edit_outlined,
                                rename,
                              ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.model,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sub,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            widget.asks
                                ? 'Waiting for you'
                                : widget.live
                                ? 'Answering'
                                : widget.when,
                            style: widget.live
                                ? sub.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  )
                                : sub,
                          ),
                        ],
                      ),
                    ),
                    if (c.agentRename case final r?) _renamed(r, sub),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(ThemeData t) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
    child: Padding(
      padding: const EdgeInsets.only(right: 4, bottom: 6),
      child: TextField(
        key: const ValueKey('chat-rename'),
        controller: _text,
        focusNode: _typing,
        style: t.textTheme.titleSmall,
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 8,
          ),
          border: const OutlineInputBorder(),
          errorText: chatNameProblem(_text.text),
          errorMaxLines: 2,
        ),
        onChanged: (_) => setState(() {}),
        // Kept here, so that the box isn't left when there is a problem.
        onEditingComplete: _entered,
      ),
    ),
  );

  /// Which agent gave the chat its name, with Undo and Keep.
  Widget _renamed(AgentRename r, TextStyle style) => Row(
    key: ValueKey('chat-renamed-${widget.chat.id}'),
    children: [
      Expanded(
        child: Text(
          'Renamed by ${agentLabel(r.by)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontStyle: FontStyle.italic),
        ),
      ),
      _small(
        'chat-rename-undo-${widget.chat.id}',
        'Undo: back to "${widget.chat.renameUndone().name}"',
        Icons.undo,
        widget.onUndo,
      ),
      _small(
        'chat-rename-keep-${widget.chat.id}',
        'Keep the new name',
        Icons.check,
        widget.onKeep,
      ),
    ],
  );

  Widget _small(String key, String tip, IconData icon, VoidCallback onTap) =>
      IconButton(
        key: ValueKey(key),
        tooltip: tip,
        onPressed: onTap,
        iconSize: 16,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 26, height: 26),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Icon(icon),
      );
}

/// An agent by name, for the person to read.
String agentLabel(Author a) => switch (a) {
  Author(kind: AuthorKind.builder, :final name) => 'builder $name',
  Author(name: '') => 'an agent',
  Author(:final name) => name,
};
