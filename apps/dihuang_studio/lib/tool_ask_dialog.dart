import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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
    final t = Theme.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => _answer(false),
      },
      child: _dialog(a, t),
    );
  }

  Widget _dialog(ToolAsk a, ThemeData t) {
    return AlertDialog(
      key: const ValueKey('tool-ask'),
      title: Text('Use ${a.tool.name} on ${a.server.name}?'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ToolAskText(a, who: 'Node ${a.agent}'),
              const SizedBox(height: 12),
              const Text(
                'Your yes is for this once. After a no, an agent goes on '
                'without the tool.',
              ),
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
        FilledButton(
          key: const ValueKey('tool-ask-yes'),
          onPressed: () => _answer(true),
          child: const Text('Send once'),
        ),
      ],
    );
  }
}

/// Why a use of a tool is asked about, and exactly what would be sent.
class ToolAskText extends StatelessWidget {
  const ToolAskText(this.ask, {super.key, required this.who});
  final ToolAsk ask;

  /// Who wants to send it.
  final String who;

  @override
  Widget build(BuildContext context) {
    final a = ask;
    final t = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (a.reasons.contains(ToolAskReason.changesThings))
          const Text(
            '• The server doesn\'t say that it only reads, so it '
            'may change something.',
          ),
        if (a.reasons.contains(ToolAskReason.mayLeakPrivate))
          Text(
            '• Some of what was read so far is private, and this '
            'goes to ${a.server.isBuiltIn ? 'the internet' : a.server.uri?.host ?? a.server.address}.',
          ),
        const SizedBox(height: 12),
        Text('$who wants to send this:', style: t.textTheme.bodySmall),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxHeight: 260),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: t.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              a.argsText,
              key: const ValueKey('tool-ask-args'),
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontFamilyFallback: ['monospace'],
                fontSize: 13,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
