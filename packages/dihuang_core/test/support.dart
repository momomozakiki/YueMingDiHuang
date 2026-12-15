import 'package:dihuang_core/dihuang_core.dart';

/// Node types used across tests: a text source, a text sink, a number node,
/// and a node with an `any` input.
NodeTypeRegistry testTypes() => NodeTypeRegistry()
  ..register(
    NodeType(
      typeId: 'test.text',
      title: 'Text',
      outputs: const [SocketSpec('out', 'text')],
      settings: const [
        SettingSpec('value', SettingKind.multiline, defaultValue: ''),
      ],
    ),
  )
  ..register(
    NodeType(
      typeId: 'test.show',
      title: 'Show',
      inputs: const [SocketSpec('in', 'text', required: true)],
    ),
  )
  ..register(
    NodeType(
      typeId: 'test.number',
      title: 'Number',
      outputs: const [SocketSpec('out', 'number')],
      inputs: const [SocketSpec('in', 'number')],
      settings: const [
        SettingSpec('n', SettingKind.number, defaultValue: 1, min: 0, max: 10),
        SettingSpec(
          'mode',
          SettingKind.choice,
          defaultValue: 'a',
          choices: ['a', 'b'],
        ),
        SettingSpec('on', SettingKind.toggle, defaultValue: false),
      ],
    ),
  )
  ..register(
    NodeType(
      typeId: 'test.log',
      title: 'Log',
      inputs: const [SocketSpec('in', anySocketType)],
      outputs: const [SocketSpec('out', anySocketType)],
    ),
  );

GraphEditor newEditor({int historyLimit = undoHistoryDefault}) =>
    GraphEditor(Graph(), testTypes(), historyLimit: historyLimit);

/// Adds a node and returns its id.
String add(GraphEditor e, String type, [double x = 0, double y = 0]) =>
    e.applyOne(AddNode(type, CanvasPoint(x, y))).created.single;

SocketRef out(String node, [String socket = 'out']) => SocketRef(node, socket);
SocketRef inp(String node, [String socket = 'in']) => SocketRef(node, socket);
