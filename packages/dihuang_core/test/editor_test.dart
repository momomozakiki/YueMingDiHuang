import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('batches', () {
    test('a batch applies all or nothing', () {
      final e = newEditor();
      final text = add(e, 'test.text'), number = add(e, 'test.number');
      final before = graphToText(e.graph);
      final r = e.apply([
        AddNode('test.show', const CanvasPoint(0, 0)),
        MoveNodes({text: const CanvasPoint(9, 9)}),
        AddLink(out(number), inp('n3')), // number into a text input: refused
      ]);
      expect(r.applied, isFalse);
      expect(r.problems.single.code, 'type_mismatch');
      expect(
        graphToText(e.graph),
        before,
        reason: 'the first two commands were rolled back',
      );
      expect(e.undoDepth, 2, reason: 'a refused batch adds no undo step');
    });

    test('a batch undoes as one step and redoes as one step', () {
      final e = newEditor();
      final r = e.apply([
        AddNode('test.text', const CanvasPoint(0, 0)),
        AddNode('test.show', const CanvasPoint(200, 0)),
        AddLink(out('n1'), inp('n2')),
      ], label: 'Add a text and show it');
      expect(r.created, ['n1', 'n2', 'l1']);
      expect(e.undoLabel, 'Add a text and show it');
      e.undo();
      expect(e.graph.nodes, isEmpty);
      expect(e.graph.links, isEmpty);
      e.redo();
      expect(e.graph.nodes.keys, [
        'n1',
        'n2',
      ], reason: 'redo brings back the same ids');
      expect(e.graph.links.keys, ['l1']);
    });

    test('a batch carries its author into the event', () async {
      final e = newEditor();
      final seen = <GraphEvent>[];
      e.events.listen(seen.add);
      e.apply([
        AddNode('test.text', const CanvasPoint(0, 0)),
      ], author: const Author.mcp('claude-desktop'));
      e.applyOne(
        AddNode('test.text', const CanvasPoint(0, 0)),
        author: const Author.builder('n1'),
      );
      expect(seen.map((s) => s.author.toString()), [
        'mcp:claude-desktop',
        'builder:n1',
      ]);
      expect(seen.first.author.isAgent, isTrue);
      expect(Author.owner.isAgent, isFalse);
    });
  });

  group('undo and redo', () {
    test('a new change clears redo', () {
      final e = newEditor();
      add(e, 'test.text');
      e.undo();
      expect(e.canRedo, isTrue);
      add(e, 'test.text');
      expect(e.canRedo, isFalse);
    });

    test('nothing to undo or redo returns null', () {
      final e = newEditor();
      expect(e.undo(), isNull);
      expect(e.redo(), isNull);
    });

    test('history keeps the newest steps up to its limit (default 200)', () {
      final e = newEditor();
      expect(e.historyLimit, 200);
      for (var i = 0; i < 205; i++) {
        add(e, 'test.text');
      }
      expect(e.undoDepth, 200);
      while (e.canUndo) {
        e.undo();
      }
      expect(e.graph.nodes.keys, [
        'n1',
        'n2',
        'n3',
        'n4',
        'n5',
      ], reason: 'the 5 oldest steps fell off');
    });

    test('the limit is a setting from 20 to 2,000, and lowering it drops the oldest steps', () {
      final e = newEditor(historyLimit: 20);
      for (var i = 0; i < 30; i++) {
        add(e, 'test.text');
      }
      expect(e.undoDepth, 20);
      e.historyLimit = 2000;
      expect(e.historyLimit, 2000);
      expect(() => e.historyLimit = 19, throwsRangeError);
      expect(() => e.historyLimit = 2001, throwsRangeError);
      e.historyLimit = 25;
      expect(e.undoDepth, 20);
      final store = SettingsStore(coreSettings);
      expect(store.value('editor.undo_steps'), 200);
      expect(store.def('editor.undo_steps')!.min, undoHistoryMin);
      expect(store.def('editor.undo_steps')!.max, undoHistoryMax);
    });

    test(
      'undo and redo of every command type leave the graph exactly as before',
      () {
        final e = newEditor();
        // Ids are never reused, so undo leaves the id counters where they are;
        // everything else must match.
        String shape() => (graphToJson(e.graph)..remove('next')).toString();
        final snapshots = <String>[shape()];
        void step(List<GraphCommand> c) {
          expect(e.apply(c).applied, isTrue, reason: c.first.op);
          snapshots.add(shape());
        }

        step([AddNode('test.text', const CanvasPoint(0, 0))]);
        step([AddNode('test.show', const CanvasPoint(1, 1))]);
        step([AddLink(out('n1'), inp('n2'))]);
        step([
          MoveNodes({'n1': const CanvasPoint(7, 7)}),
        ]);
        step([SetSetting('n1', 'value', 'hi')]);
        step([SetTitle('n2', 'Out')]);
        step([SetCollapsed('n2', true)]);
        step([
          RemoveItems(nodes: ['n1']),
        ]);
        for (var i = snapshots.length - 2; i >= 0; i--) {
          e.undo();
          expect(shape(), snapshots[i], reason: 'undo to step $i');
        }
        for (var i = 1; i < snapshots.length; i++) {
          e.redo();
          expect(shape(), snapshots[i], reason: 'redo to step $i');
        }
      },
    );
  });

  group('events', () {
    test(
      'every change sends an event with a sequence that counts up by one',
      () {
        final e = newEditor();
        final seen = <GraphEvent>[];
        e.events.listen(seen.add);
        add(e, 'test.text');
        add(e, 'test.show');
        e.applyOne(AddLink(out('n1'), inp('n2')));
        e.undo();
        e.redo();
        expect(seen.map((s) => s.sequence), [1, 2, 3, 4, 5]);
        expect(seen.map((s) => s.kind.name), [
          'edit',
          'edit',
          'edit',
          'undo',
          'redo',
        ]);
        expect(e.sequence, 5);
        expect(seen[2].touched, ['l1']);
        expect(seen[2].commands.single['op'], 'add_link');
        expect(seen[2].toJson()['author'], {'kind': 'owner'});
      },
    );

    test('a refused change sends no event', () {
      final e = newEditor();
      final seen = <GraphEvent>[];
      e.events.listen(seen.add);
      e.applyOne(AddNode('nope', const CanvasPoint(0, 0)));
      expect(seen, isEmpty);
      expect(e.sequence, 0);
    });
  });
}
