import 'package:dihuang_core/dihuang_core.dart';

/// What a new graph's Prompt node asks, so a first run has something to
/// send.
const starterPrompt = 'Say hello in five words.';

/// The graph the studio starts on and New makes: Prompt and Connection
/// linked into an Agent, the Agent's reply into an Output. [connection] is
/// the connection the Connection node picks ('' picks none yet).
GraphEditor starterEditor(NodeTypeRegistry types, {String connection = ''}) {
  final editor = GraphEditor(Graph(), types);
  editor.apply([
    const AddNode(
      promptNodeTypeId,
      CanvasPoint(80, 80),
      settings: {'text': starterPrompt},
    ), // n1
    AddNode(
      connectionNodeTypeId,
      const CanvasPoint(80, 300),
      settings: {'connection': connection},
    ), // n2
    const AddNode(agentNodeTypeId, CanvasPoint(400, 160)), // n3
    const AddNode(outputNodeTypeId, CanvasPoint(720, 120)), // n4
    const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'prompt')),
    const AddLink(SocketRef('n2', 'connection'), SocketRef('n3', 'connection')),
    const AddLink(SocketRef('n3', 'reply'), SocketRef('n4', 'text')),
  ], label: 'Starter graph');
  return editor;
}
