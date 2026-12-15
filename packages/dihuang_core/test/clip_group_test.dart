import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('copy and paste', () {
    late GraphEditor e;
    late String a, b, c;

    setUp(() {
      e = newEditor();
      a = add(e, 'test.text', 0, 0);
      b = add(e, 'test.show', 300, 0);
      c = add(e, 'test.log', 300, 200);
      e.applyOne(SetSetting(a, 'value', 'hi'));
      e.applyOne(SetTitle(b, 'Out'));
      e.applyOne(SetCollapsed(c, true));
      e.applyOne(AddLink(out(a), inp(b), via: const [CanvasPoint(150, 50)]));
      e.applyOne(AddLink(out(a), inp(c)));
    });

    test('copy keeps links inside and notes links coming in', () {
      final clip = copyNodes(e.graph, [b, c]);
      expect(clip['format'], clipFormatName);
      expect(clip['nodes'], hasLength(2));
      expect(clip['links'], isEmpty);
      expect(clip['incoming'], hasLength(2));
      final both = copyNodes(e.graph, [a, b]);
      expect(both['links'], hasLength(1));
      expect(both['incoming'], isEmpty);
    });

    test('paste makes new ids at the point, with settings, title, collapse, '
        'links and reroute points; one undo step', () {
      final clip = readClip(copyNodesText(e.graph, [a, b, c]))!;
      final plan = planPaste(
        e.graph,
        e.types,
        clip,
        const CanvasPoint(1000, 500),
      );
      expect(plan.nodes, ['n4', 'n5', 'n6']);
      final r = e.apply(plan.commands, label: 'Paste');
      expect(r.problems, isEmpty);
      expect(e.graph.nodes['n4']!.position, const CanvasPoint(1000, 500));
      expect(e.graph.nodes['n5']!.position, const CanvasPoint(1300, 500));
      expect(e.graph.nodes['n4']!.settings['value'], 'hi');
      expect(e.graph.nodes['n5']!.title, 'Out');
      expect(e.graph.nodes['n6']!.collapsed, isTrue);
      final pasted = [
        for (final l in e.graph.linksInOrder)
          if (l.from.node == 'n4') l,
      ];
      expect(pasted, hasLength(2));
      expect(pasted.first.via, const [CanvasPoint(1150, 550)]);
      e.undo();
      expect(e.graph.nodes.keys.toSet(), {a, b, c});
    });

    test('links coming in are made only when asked and still there', () {
      final clip = copyNodes(e.graph, [b]);
      var plan = planPaste(e.graph, e.types, clip, const CanvasPoint(0, 400));
      expect(plan.commands.whereType<AddLink>(), isEmpty);
      plan = planPaste(
        e.graph,
        e.types,
        clip,
        const CanvasPoint(0, 400),
        keepIncoming: true,
      );
      e.apply(plan.commands);
      expect(e.graph.linkInto(inp(plan.nodes.single))!.from, out(a));

      e.applyOne(RemoveItems(nodes: [a]));
      plan = planPaste(
        e.graph,
        e.types,
        clip,
        const CanvasPoint(0, 600),
        keepIncoming: true,
      );
      expect(plan.commands.whereType<AddLink>(), isEmpty);
    });

    test('other clipboard text is not a clip', () {
      expect(readClip('hello'), isNull);
      expect(readClip('{"format": "other", "nodes": []}'), isNull);
      expect(
        readClip('{"format": "$clipFormatName", "version": 99, "nodes": []}'),
        isNull,
      );
      expect(readClip(null), isNull);
    });
  });

  group('groups', () {
    test('add, rename, resize, remove and undo; saved in the file', () {
      final e = newEditor();
      final id = e
          .applyOne(const AddGroup('Inputs', CanvasRect(0, 0, 400, 300)))
          .created
          .single;
      expect(id, 'g1');
      e.applyOne(SetGroup(id, title: 'Sources'));
      e.applyOne(SetGroup(id, box: const CanvasRect(0, 0, 500, 300)));
      expect(e.graph.groups[id]!.title, 'Sources');
      final copy = graphFromText(graphToText(e.graph), e.types).graph;
      expect(copy.groups[id]!.box, const CanvasRect(0, 0, 500, 300));
      expect(copy.nextGroupNumber, 2);
      e.undo();
      expect(e.graph.groups[id]!.box, const CanvasRect(0, 0, 400, 300));
      e.undo();
      expect(e.graph.groups[id]!.title, 'Inputs');
      e.applyOne(RemoveItems(groups: [id]));
      expect(e.graph.groups, isEmpty);
      e.undo();
      expect(e.graph.groups[id]!.title, 'Inputs');
      // A removed group's id is never used again.
      e.applyOne(RemoveItems(groups: [id]));
      final next = e
          .applyOne(const AddGroup('B', CanvasRect(0, 0, 10, 10)))
          .created
          .single;
      expect(next, 'g2');
    });

    test('a group needs a size; unknown groups are refused', () {
      final e = newEditor();
      expect(
        e
            .applyOne(const AddGroup('x', CanvasRect(0, 0, 0, 10)))
            .problems
            .single
            .code,
        'bad_box',
      );
      expect(
        e.applyOne(const SetGroup('g9', title: 'x')).problems.single.code,
        'no_group',
      );
      // The refused add did not use up an id.
      expect(e.graph.nextGroupNumber, 1);
    });

    test('a file with no groups still opens', () {
      final e = newEditor();
      add(e, 'test.text');
      final json = graphToJson(e.graph)
        ..remove('groups')
        ..['next'] = {'node': 2, 'link': 1};
      final copy = graphFromJson(json, e.types).graph;
      expect(copy.groups, isEmpty);
      expect(copy.nextGroupNumber, 1);
    });

    test('the box around nodes and which nodes a group carries', () {
      final e = newEditor();
      final a = add(e, 'test.show', 100, 100);
      final b = add(e, 'test.show', 400, 100);
      final layouts = layoutGraph(e.graph, e.types);
      final box = groupBoxAround([layouts[a]!]);
      expect(box.left, 100 - groupMargin);
      expect(box.top, 100 - groupMargin - groupTitleHeight);
      final g = Group(id: 'g1', title: 'G', box: box);
      expect(nodesInGroup(g, layouts), [a]);
      expect(
        nodesInGroup(g.copyWith(box: groupBoxAround(layouts.values)), layouts),
        [a, b],
      );
      e.graph.groups['g1'] = g;
      expect(
        groupTitleAt(CanvasPoint(box.left + 5, box.top + 5), e.graph),
        'g1',
      );
      expect(
        groupTitleAt(CanvasPoint(box.left + 5, box.top + 40), e.graph),
        isNull,
      );
    });

    test('commands round-trip as JSON', () {
      for (final c in [
        const AddGroup('A', CanvasRect(1, 2, 3, 4)),
        const SetGroup('g1', title: 'B'),
        const SetGroup('g1', box: CanvasRect(0, 0, 5, 5)),
        const RemoveItems(groups: ['g1']),
      ]) {
        expect(GraphCommand.fromJson(c.toJson()).toJson(), c.toJson());
      }
    });
  });

  test('the minimap setting', () {
    final store = SettingsStore(coreSettings);
    expect(CanvasPrefs.fromStore(store).minimap, isTrue);
    store.change('canvas.minimap', false, author: Author.owner);
    expect(CanvasPrefs.fromStore(store).minimap, isFalse);
  });
}
