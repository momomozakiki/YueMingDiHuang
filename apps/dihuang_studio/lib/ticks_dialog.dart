import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

import 'late_button.dart';

/// The name of the agent or Builder [a] for a question. An outside agent
/// makes up its own, so nothing in it may stay unseen.
String agentName(Author a) {
  final name = a.signed.name;
  if (a.kind == AuthorKind.builder) return 'Builder $name';
  return name.isEmpty ? 'an agent' : name;
}

/// The owner's name for the server with an id, or null for none of theirs.
typedef ServerName = String? Function(String id);

/// Ticked tools for the owner to read: one line for each server and the node
/// that has them.
class TickedToolsList extends StatelessWidget {
  const TickedToolsList({
    super.key,
    required this.ticks,
    required this.serverName,
  });

  final List<TickedTool> ticks;
  final ServerName serverName;

  /// More lines than this are only counted.
  static const _most = 50;

  @override
  Widget build(BuildContext context) {
    final boxes = <(String, String), List<TickedTool>>{};
    for (final t in ticks) {
      (boxes[(t.node, t.server)] ??= []).add(t);
    }
    final rest = boxes.values.skip(_most).expand((b) => b).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final MapEntry(key: (node, id), value: tools)
            in boxes.entries.take(_most))
          Text(
            '• ${_server(id)}: '
            '${[for (final t in tools) shownName(t.tool, max: 128)].join(', ')}'
            ' (node ${shownName(node)})',
          ),
        if (rest > 0) Text('• And $rest more ticked tools.'),
      ],
    );
  }

  String _server(String id) {
    final name = serverName(id);
    if (name != null) return shownName(name);
    return id.isEmpty
        ? 'No server picked'
        : '"${shownName(id)}", which isn\'t one of your servers';
  }
}

/// Asks whether a graph from elsewhere may keep its ticked tools; true keeps
/// them. Closing it in any other way leaves them unticked.
class TicksDialog extends StatelessWidget {
  const TicksDialog({
    super.key,
    required this.what,
    required this.why,
    required this.ticks,
    required this.serverName,
  });

  /// What has the ticks, such as a file's name, and why it is asked about.
  final String what, why;
  final List<TickedTool> ticks;
  final ServerName serverName;

  /// More agents, or more of one's instructions, than anyone would read. What
  /// is left out is said.
  static const _agentsMost = 20, _textMost = 4000;

  @override
  Widget build(BuildContext context) {
    final agents = {
      for (final t in ticks)
        if (t.alone == null) ...t.agents,
    };
    final alone = {for (final t in ticks) t.node: ?t.alone}.entries;
    final rest = agents.length - _agentsMost;
    return AlertDialog(
      key: const ValueKey('ticks-dialog'),
      title: Text('Keep the ticked tools in $what?'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$why A ticked tool can be used as soon as the graph runs. Keep '
                'the ticks only if you trust who made them. You can tick tools '
                'again at any time.',
              ),
              const SizedBox(height: 12),
              const Text('Ticked:'),
              TickedToolsList(ticks: ticks, serverName: serverName),
              const SizedBox(height: 12),
              for (final MapEntry(key: node, value: settings) in alone.take(
                _agentsMost,
              ))
                _byItself(context, node, settings),
              if (alone.length > _agentsMost)
                Text(
                  'And ${alone.length - _agentsMost} more that run by '
                  'themselves, not shown here.',
                ),
              if (ticks.any((t) => t.alone == null))
                Text(
                  agents.isEmpty
                      ? 'No agent is linked to them yet.'
                      : 'The agents that could use them are told:',
                ),
              for (final a in agents.take(_agentsMost)) _agent(context, a),
              if (rest > 0) Text('And $rest more agents, not shown here.'),
            ],
          ),
        ),
      ),
      actions: [
        // Enter must not keep them by itself, so this one has the focus.
        TextButton(
          key: const ValueKey('ticks-clear'),
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Leave them unticked'),
        ),
        LateButton(
          key: const ValueKey('ticks-keep'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Keep the ticks'),
        ),
      ],
    );
  }

  Widget _byItself(
    BuildContext context,
    String node,
    ({String field, String more}) settings,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Node ${shownName(node)} runs by itself as soon as the graph runs, '
          'with no agent.',
        ),
        if (settings.field.isNotEmpty)
          _text(context, 'The text goes into the field', settings.field),
        if (settings.more.isNotEmpty)
          _text(context, 'The tool is also given', settings.more),
      ],
    ),
  );

  Widget _agent(BuildContext context, AgentText a) {
    final by = a.by;
    return _text(
      context,
      'Agent ${shownName(a.node)}'
      '${by == null ? '' : ', written by ${agentName(by)}'}',
      a.instructions,
      empty: '(no instructions)',
    );
  }

  Widget _text(
    BuildContext context,
    String about,
    String text, {
    String empty = '',
  }) {
    final all = text.runes;
    final more = all.length - _textMost;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(about, style: Theme.of(context).textTheme.bodySmall),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              all.isEmpty
                  ? empty
                  : showUnseen(String.fromCharCodes(all.take(_textMost))),
            ),
          ),
          if (more > 0) Text('And $more more characters, not shown here.'),
        ],
      ),
    );
  }
}

/// Asks whether the agent [author] may run the graph; true runs it.
class AgentRunDialog extends StatelessWidget {
  const AgentRunDialog({
    super.key,
    required this.author,
    required this.ticks,
    required this.written,
    required this.serverName,
    this.again = false,
  });

  final Author author;

  /// The ticked tools that the run can use.
  final List<TickedTool> ticks;

  /// The texts that the run uses and an agent wrote.
  final List<WrittenText> written;
  final ServerName serverName;

  /// It was asked before, about a graph that has changed since.
  final bool again;

  static const _most = 50;

  @override
  Widget build(BuildContext context) {
    final name = agentName(author);
    const gap = SizedBox(height: 12);
    return AlertDialog(
      key: const ValueKey('mcp-run-dialog'),
      title: const Text('Run this graph?'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (again) ...[
                const Text(
                  'The graph changed while you were asked, so nothing ran yet. '
                  'This is how it is now.',
                ),
                gap,
              ],
              Text(
                '${name == 'an agent' ? 'An agent' : name} asks to run the graph open now. If it uses a paid service or '
                'sends text off this PC, you will be asked about that too.',
              ),
              if (ticks.isNotEmpty) ...[
                gap,
                const Text('The run can use these ticked tools:'),
                TickedToolsList(ticks: ticks, serverName: serverName),
              ],
              if (written.isNotEmpty) ...[
                gap,
                const Text('You didn\'t write these texts that it uses:'),
                for (final t in written.take(_most))
                  Text(
                    '• ${shownName(t.type)} ${shownName(t.node)}, '
                    '${shownName(t.setting)}, written by ${agentName(t.by)}',
                  ),
                if (written.length > _most)
                  Text('• And ${written.length - _most} more texts.'),
              ],
            ],
          ),
        ),
      ),
      actions: [
        // Enter must not run it by itself, so No has the focus.
        TextButton(
          key: const ValueKey('mcp-run-no'),
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text("Don't run"),
        ),
        LateButton(
          key: const ValueKey('mcp-run-yes'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Run'),
        ),
      ],
    );
  }
}
