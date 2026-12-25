import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'exact_text.dart';
import 'late_button.dart';
import 'site_question.dart';

/// Asks the owner about one use of a tool, and shows exactly what would be
/// sent. It goes away by itself when the run stops.
class ToolAskDialog extends StatefulWidget {
  const ToolAskDialog({
    super.key,
    required this.ask,
    required this.stop,
    required this.onStop,
  });

  final ToolAsk ask;
  final StopSignal? stop;

  /// Stops the run.
  final VoidCallback onStop;

  @override
  State<ToolAskDialog> createState() => _ToolAskDialogState();
}

class _ToolAskDialogState extends State<ToolAskDialog> {
  bool _answered = false;

  @override
  void initState() {
    super.initState();
    widget.stop?.whenStopped.then((_) => _answer(false));
  }

  void _answer(bool yes) {
    if (_answered || !mounted) return;
    _answered = true;
    final route = ModalRoute.of(context)!;
    if (route.isCurrent) {
      Navigator.pop(context, yes);
    } else {
      // Another one is open over it.
      Navigator.of(context).removeRoute(route, yes);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.ask;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => _answer(false),
      },
      child: _dialog(a),
    );
  }

  Widget _dialog(ToolAsk a) {
    return AlertDialog(
      key: const ValueKey('tool-ask'),
      title: Text(toolAskTitle(a)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ToolAskText(a, who: 'Node ${shownName(a.agent)}'),
              // A question about a site says itself what the yes is good for.
              if (a.site == null) ...[
                const SizedBox(height: 12),
                const Text(
                  'Your yes is for this once. After a no, an agent goes on '
                  'without the tool.',
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('tool-ask-stop'),
          onPressed: () {
            _answer(false);
            widget.onStop();
          },
          child: const Text('Stop the run'),
        ),
        // Enter must not send by itself, so No has the focus.
        TextButton(
          key: const ValueKey('tool-ask-no'),
          autofocus: true,
          onPressed: () => _answer(false),
          child: const Text('No'),
        ),
        LateButton(
          key: const ValueKey('tool-ask-yes'),
          onPressed: () => _answer(true),
          child: Text(toolAskYes(a)),
        ),
      ],
    );
  }
}

/// The title of the question [a], and the word on its yes. The dialog and the
/// chat ask the same.
String toolAskTitle(ToolAsk a) => switch (a.site) {
  final site? => siteTitle(site),
  null =>
    'Use ${shownName(a.tool.name, max: 128)} on '
        '${shownName(a.server.name)}?',
};
String toolAskYes(ToolAsk a) => a.site == null ? 'Send once' : 'Yes';

/// Why a use of a tool is asked about, and exactly what would be sent or done.
class ToolAskText extends StatelessWidget {
  const ToolAskText(
    this.ask, {
    super.key,
    required this.who,
    this.span = 'run',
    this.reasonsLast = false,
  });
  final ToolAsk ask;

  /// Puts why it asks under what would be sent, next to the buttons.
  final bool reasonsLast;

  /// Who wants to send it, for a person to read.
  final String who;

  /// What a yes to a website can last for: a run, or a reply in a chat.
  final String span;

  @override
  Widget build(BuildContext context) {
    final a = ask;
    final t = Theme.of(context);
    if (a.site case final site?) {
      return SiteQuestion(facts: site, who: who, span: span);
    }
    final reasons = [
      if (a.reasons.contains(ToolAskReason.changesThings))
        const Text(
          '• The server doesn\'t say that it only reads, so it '
          'may change something.',
        ),
      if (a.reasons.contains(ToolAskReason.mayLeakPrivate))
        Text(
          '• Some of what was read so far is private, and this '
          'goes to ${a.server.isBuiltIn ? 'the internet' : shownName(a.server.uri?.host ?? a.server.address, max: 200)}.',
        ),
    ];
    const gap = SizedBox(height: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!reasonsLast) ...[...reasons, gap],
        Text('$who wants to send this:', style: t.textTheme.bodySmall),
        const SizedBox(height: 4),
        ExactText(a.argsText, name: 'tool-ask-args'),
        if (reasonsLast) ...[gap, ...reasons],
      ],
    );
  }
}
