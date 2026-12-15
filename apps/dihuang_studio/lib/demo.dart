import 'package:dihuang_core/dihuang_core.dart';

/// Demo node types so the studio has something to try before the real
/// connection and agent nodes arrive (stage 2 onward). They do nothing
/// when run; they only show each kind of setting.
NodeTypeRegistry demoTypes() => NodeTypeRegistry()
  ..register(
    NodeType(
      typeId: 'demo.text',
      title: 'Text',
      category: 'Demo',
      description: 'A piece of text you type, such as a prompt.',
      outputs: const [SocketSpec('text', 'text')],
      settings: const [
        SettingSpec('value', SettingKind.multiline, defaultValue: 'Hello'),
      ],
    ),
  )
  ..register(
    NodeType(
      typeId: 'demo.number',
      title: 'Number',
      category: 'Demo',
      description: 'A number from 0 to 100, whole or with decimals.',
      outputs: const [SocketSpec('value', 'number')],
      settings: const [
        SettingSpec(
          'value',
          SettingKind.number,
          defaultValue: 3,
          min: 0,
          max: 100,
        ),
        SettingSpec(
          'mode',
          SettingKind.choice,
          defaultValue: 'whole',
          choices: ['whole', 'decimal'],
        ),
      ],
    ),
  )
  ..register(
    NodeType(
      typeId: 'demo.show',
      title: 'Show',
      category: 'Demo',
      description: 'Shows the text and number linked into it.',
      inputs: const [
        SocketSpec('text', 'text'),
        SocketSpec('number', 'number'),
      ],
      settings: const [
        SettingSpec('label', SettingKind.text, defaultValue: 'Result'),
        SettingSpec('pinned', SettingKind.toggle, defaultValue: false),
      ],
    ),
  );

/// A small starter graph: two sources linked into a Show node, laid out
/// left to right.
GraphEditor demoEditor([NodeTypeRegistry? types]) {
  final editor = GraphEditor(Graph(), types ?? demoTypes());
  editor.apply([
    const AddNode('demo.text', CanvasPoint(80, 80)), // n1
    const AddNode('demo.number', CanvasPoint(80, 280)), // n2
    const AddNode('demo.show', CanvasPoint(420, 160)), // n3
    const AddLink(SocketRef('n1', 'text'), SocketRef('n3', 'text')),
    const AddLink(SocketRef('n2', 'value'), SocketRef('n3', 'number')),
  ], label: 'Starter graph');
  return editor;
}
