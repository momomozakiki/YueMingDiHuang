// An example host: an app with its own chat page that adds the canvas as
// a second page, the way YuemingSGLang will. Like YuemingSGLang, it is
// built with Flutter's own material library (deprecated from Flutter 3.47
// in favour of package:material_ui, which is a separate copy). The canvas
// uses neither, so it works with both.
// ignore_for_file: deprecated_member_use
import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/material.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

void main() => runApp(ExampleHost(host: HostServices()));

/// What the host app already has, standing in for YuemingSGLang's own: a
/// settings store, a connection to its engine, an engine call, and a note
/// the owner keeps.
class HostServices {
  final settings = SettingsStore(coreSettings);
  final connections = ConnectionLibrary();

  /// Text the owner keeps in the host app; private, as it doesn't say.
  String note = 'Buy rice. Call the bank on Friday.';

  /// The prompts the engine got, newest last.
  final sent = <String>[];

  HostServices() {
    connections.add(
      Connection(
        id: 'host-engine',
        name: 'Host engine',
        engine: 'echo',
        hosted: false,
        baseUrl: 'http://127.0.0.1:11434',
        models: const ModelListSpec(path: '/v1/models', list: 'data', id: 'id'),
        model: 'echo-1',
      ),
      localAnyHost: false,
    );
  }

  /// The host's own engine call. This example only echoes, so it runs with
  /// no engine; YuemingSGLang passes its real call here.
  Future<ChatResult> chat(
    Connection c,
    ChatRequest request, {
    ChatLimits limits = const ChatLimits(),
    ReadEnvironment? readEnvironment,
    void Function(ChatPiece piece)? onPiece,
    StopSignal? stop,
  }) async {
    final prompt = request.messages.last.content;
    sent.add(prompt);
    final reply = 'Echo: $prompt';
    onPiece?.call(ChatPiece(content: reply));
    return ChatResult.ok(content: reply, outputTokens: reply.length ~/ 4);
  }

  /// The host's own node types: its tools, as nodes.
  List<HostNode> nodes() => [
    HostNode(
      NodeType(
        typeId: 'example.clock',
        title: 'Clock',
        category: 'Host tools',
        description: 'Gives the date and time now.',
        outputs: const [SocketSpec('text', 'text')],
      ),
      (call) async => HostNodeResult({
        'text': 'It is ${DateTime.now().toIso8601String()}.',
      }, label: DataLabel.public),
    ),
    HostNode(
      NodeType(
        typeId: 'example.note',
        title: 'My note',
        category: 'Host tools',
        description: 'The note you keep in this app. It is private.',
        outputs: const [SocketSpec('text', 'text')],
      ),
      (call) async => HostNodeResult({'text': note}),
    ),
  ];
}

/// A graph to start on: Clock and the host engine into an Agent, the
/// Agent's reply into an Output.
GraphEditor startGraph(WorkspaceController w) {
  final e = w.editorFor(Graph());
  e.apply([
    const AddNode('example.clock', CanvasPoint(80, 80)), // n1
    const AddNode(
      connectionNodeTypeId,
      CanvasPoint(80, 280),
      settings: {'connection': 'host-engine'},
    ), // n2
    const AddNode(
      agentNodeTypeId,
      CanvasPoint(400, 140),
      settings: {'instructions': 'Answer in one line.'},
    ), // n3
    const AddNode(outputNodeTypeId, CanvasPoint(720, 120)), // n4
    const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
    const AddLink(SocketRef('n2', 'connection'), SocketRef('n3', 'connection')),
    const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
  ]);
  return e;
}

class ExampleHost extends StatefulWidget {
  const ExampleHost({super.key, required this.host});
  final HostServices host;

  @override
  State<ExampleHost> createState() => ExampleHostState();
}

class ExampleHostState extends State<ExampleHost> {
  final _navigator = GlobalKey<NavigatorState>();
  int page = 0;

  late final workspace = WorkspaceController(
    DihuangHost(
      settings: widget.host.settings,
      connections: widget.host.connections,
      approve: _approve,
      askAgentRun: _askAgentRun,
      askAgentOutput: _askAgentOutput,
      chat: widget.host.chat,
      nodes: widget.host.nodes(),
    ),
  );

  @override
  void initState() {
    super.initState();
    workspace.use(GraphDocument(startGraph(workspace)));
  }

  @override
  void dispose() {
    workspace.dispose();
    super.dispose();
  }

  BuildContext get _dialogs => _navigator.currentContext!;

  Future<bool> _ask(String title, String text) async =>
      await showDialog<bool>(
        context: _dialogs,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              key: const ValueKey('host-no'),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('No'),
            ),
            FilledButton(
              key: const ValueKey('host-yes'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Yes'),
            ),
          ],
        ),
      ) ??
      false;

  Future<bool> _approve(List<ApprovalAsk> asks) => _ask(
    'Send this run?',
    [
      for (final a in asks)
        '${a.who.name}: '
            '${a.reasons.contains(AskReason.costsMoney) ? 'may cost money. ' : ''}'
            '${a.reasons.contains(AskReason.leavesPc) ? 'your text leaves this PC.' : ''}',
    ].join('\n'),
  );

  Future<bool> _askAgentRun(Author agent) => _ask(
    'Run this graph?',
    '${agent.name.isEmpty ? 'An agent' : agent.name} asks to run the graph.',
  );

  Future<bool> _askAgentOutput(Author agent, List<String> nodeIds) => _ask(
    'Give private text to this agent?',
    'The text in Output ${nodeIds.join(', ')} is private. A yes sends it to '
        '${agent.name.isEmpty ? 'the agent' : agent.name} and the AI model it '
        'uses.',
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Example host',
    navigatorKey: _navigator,
    theme: ThemeData(brightness: Brightness.dark),
    home: Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: page,
            onDestinationSelected: (i) => setState(() => page = i),
            labelType: NavigationRailLabelType.all,
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.chat_bubble_outline, key: ValueKey('to-chat')),
                label: Text('Chat'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.account_tree, key: ValueKey('to-canvas')),
                label: Text('Canvas'),
              ),
            ],
          ),
          Expanded(
            child: IndexedStack(
              index: page,
              children: [
                const Center(
                  key: ValueKey('chat-page'),
                  child: Text('The host app\'s chat page stays as it is.'),
                ),
                DihuangWorkspace(
                  key: const ValueKey('canvas-page'),
                  controller: workspace,
                  autofocus: false,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
