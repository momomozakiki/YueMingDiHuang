import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('node types', () {
    test('registry finds a type, refuses a second with the same id', () {
      final types = testTypes();
      expect(types['test.text']!.title, 'Text');
      expect(types['nope'], isNull);
      expect(
        () => types.register(NodeType(typeId: 'test.text', title: 'Again')),
        throwsArgumentError,
      );
    });

    test('a type with a repeated socket or setting key is refused', () {
      expect(
        () => NodeType(
          typeId: 'x',
          title: 'X',
          inputs: const [SocketSpec('a', 't'), SocketSpec('a', 't')],
        ),
        throwsArgumentError,
      );
      expect(
        () => NodeType(
          typeId: 'x',
          title: 'X',
          settings: const [
            SettingSpec('s', SettingKind.text),
            SettingSpec('s', SettingKind.text),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('setting specs check kind and limits', () {
      final n = testTypes()['test.number']!;
      expect(n.setting('n')!.check(5, 'n1'), isNull);
      expect(n.setting('n')!.check(11, 'n1')!.code, 'bad_setting');
      expect(n.setting('n')!.check(-1, 'n1')!.code, 'bad_setting');
      expect(n.setting('n')!.check('5', 'n1')!.code, 'bad_setting');
      expect(n.setting('mode')!.check('c', 'n1')!.code, 'bad_setting');
      expect(n.setting('on')!.check(1, 'n1')!.code, 'bad_setting');
      expect(
        n.setting('n')!.check(null, 'n1'),
        isNull,
        reason: 'null means use the default',
      );
    });
  });

  group('ids', () {
    test('the core makes ids and never reuses one, even after delete, undo and reload', () {
      final e = newEditor();
      final a = add(e, 'test.text'), b = add(e, 'test.text');
      expect([a, b], ['n1', 'n2']);
      e.applyOne(RemoveItems(nodes: [b]));
      expect(
        add(e, 'test.text'),
        'n3',
        reason: 'n2 was deleted but is not handed out again',
      );
      final reloaded = graphFromJson(graphToJson(e.graph), testTypes()).graph;
      expect(reloaded.takeNodeId(), 'n4');
    });

    test('a restored id moves the counter past it', () {
      final g = Graph()
        ..reserveId('n41')
        ..reserveId('l7');
      expect(g.takeNodeId(), 'n42');
      expect(g.takeLinkId(), 'l8');
    });

    test('graph ids are random and distinct', () {
      final ids = {for (var i = 0; i < 100; i++) Graph().id};
      expect(ids.length, 100);
      expect(ids.first, matches(RegExp(r'^g[a-z0-9]{10}$')));
    });
  });

  group('link rules', () {
    late GraphEditor e;
    late String text, text2, show, number, log;
    setUp(() {
      e = newEditor();
      text = add(e, 'test.text');
      text2 = add(e, 'test.text');
      show = add(e, 'test.show');
      number = add(e, 'test.number');
      log = add(e, 'test.log');
    });

    test('matching types link', () {
      final r = e.applyOne(AddLink(out(text), inp(show)));
      expect(r.applied, isTrue);
      expect(e.graph.links.values.single.to, inp(show));
    });

    test('an output feeds many inputs', () {
      final log2 = add(e, 'test.log');
      expect(e.applyOne(AddLink(out(text), inp(show))).applied, isTrue);
      expect(e.applyOne(AddLink(out(text), inp(log))).applied, isTrue);
      expect(e.applyOne(AddLink(out(text), inp(log2))).applied, isTrue);
      expect(e.graph.links, hasLength(3));
    });

    test('an input takes one link: a new link replaces the old, and undo puts it back', () {
      e.applyOne(AddLink(out(text), inp(show)));
      final first = e.graph.links.keys.single;
      e.applyOne(AddLink(out(text2), inp(show)));
      expect(e.graph.links, hasLength(1));
      expect(e.graph.links.values.single.from.node, text2);
      e.undo();
      expect(e.graph.links.keys.single, first);
      expect(e.graph.links.values.single.from.node, text);
    });

    test('mismatched types are refused with a type_mismatch problem', () {
      final r = e.applyOne(AddLink(out(number), inp(show)));
      expect(r.applied, isFalse);
      expect(r.problems.single.code, 'type_mismatch');
      expect(e.graph.links, isEmpty);
    });

    test('an any socket links to every type, both ways', () {
      expect(e.applyOne(AddLink(out(number), inp(log))).applied, isTrue);
      expect(e.applyOne(AddLink(out(log), inp(show))).applied, isTrue);
    });

    test('a node cannot link to itself', () {
      expect(
        e.applyOne(AddLink(out(number), inp(number))).problems.single.code,
        'self_link',
      );
    });

    test('unknown nodes and sockets are problems, not exceptions', () {
      expect(
        e.applyOne(AddLink(out('n99'), inp(show))).problems.single.code,
        'no_node',
      );
      expect(
        e.applyOne(AddLink(out(text, 'nope'), inp(show))).problems.single.code,
        'no_socket',
      );
      expect(
        e.applyOne(AddLink(out(text), inp(show, 'nope'))).problems.single.code,
        'no_socket',
      );
      expect(
        e.applyOne(AddLink(inp(show), out(text))).problems.first.code,
        'no_socket',
        reason: 'input-to-output is the wrong way round',
      );
    });

    test('problems carry a code, a sentence and ids, and turn into JSON', () {
      final p = e.applyOne(AddLink(out(number), inp(show))).problems.single;
      expect(p.message, isNotEmpty);
      expect(p.ids, isNotEmpty);
      expect(p.toJson().keys, containsAll(['code', 'message', 'ids']));
    });

    test('removing a node removes its links', () {
      e.applyOne(AddLink(out(text), inp(show)));
      e.applyOne(AddLink(out(text), inp(log)));
      e.applyOne(RemoveItems(nodes: [text]));
      expect(e.graph.links, isEmpty);
      e.undo();
      expect(e.graph.links, hasLength(2));
    });
  });
}
