import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

import 'settings_test.dart' show agent, defs;
import 'support.dart';

void main() {
  group('graph document', () {
    test('clean when opened, dirty after a change or an undo, clean after '
        'saving', () {
      final e = GraphEditor(Graph(), testTypes());
      final d = GraphDocument(e);
      expect(d.dirty, isFalse);
      expect(d.name, 'Untitled');
      e.applyOne(const AddNode('test.text', CanvasPoint(0, 0)));
      expect(d.dirty, isTrue);
      d.markSaved(r'C:\Users\me\graphs\first.ydh.json');
      expect(d.dirty, isFalse);
      expect(d.name, 'first.ydh.json');
      e.undo();
      expect(d.dirty, isTrue);
      d.markSaved('/home/me/b.json');
      expect(d.name, 'b.json');
    });

    test('a refused change leaves it clean', () {
      final e = GraphEditor(Graph(), testTypes());
      final d = GraphDocument(e);
      e.applyOne(const RemoveItems(nodes: ['nope']));
      expect(d.dirty, isFalse);
    });

    test('what it saves opens to the same graph', () {
      final e = GraphEditor(Graph(), testTypes());
      e.apply([
        const AddNode('test.text', CanvasPoint(0, 0)),
        const AddNode('test.text', CanvasPoint(300, 0)),
      ]);
      final text = GraphDocument(e).text();
      final back = graphFromText(text, testTypes());
      expect(back.problems, isEmpty);
      expect(graphToText(back.graph), text);
    });

    test('recovery copy round trip; unsaved document stays dirty', () {
      final e = GraphEditor(Graph(), testTypes());
      e.applyOne(const AddNode('test.text', CanvasPoint(40, 60)));
      final d = GraphDocument(e)..markSaved('/w/a.json');
      e.applyOne(const AddNode('test.text', CanvasPoint(400, 60)));
      final at = DateTime.utc(2026, 12, 15, 9, 30);
      final r = readRecovery(recoveryText(d, at), testTypes())!;
      expect(r.path, '/w/a.json');
      expect(r.at, at);
      expect(r.load.graph.nodes, hasLength(2));
      final back = GraphDocument.unsaved(
        GraphEditor(r.load.graph, testTypes()),
        path: r.path,
      );
      expect(back.dirty, isTrue);
    });

    test('text that is not a recovery copy reads as none', () {
      expect(readRecovery(null, testTypes()), isNull);
      expect(readRecovery('nope', testTypes()), isNull);
      expect(readRecovery('{"format":"other"}', testTypes()), isNull);
      expect(
        readRecovery(
          jsonEncode({
            'format': recoveryFormatName,
            'saved_at': '2026-12-15T00:00:00Z',
            'graph': {'format': 'other'},
          }),
          testTypes(),
        ),
        isNull,
      );
    });
  });

  group('settings file', () {
    test('values, log and proposals round trip; listeners hear changes', () {
      var heard = 0;
      final a = SettingsStore(defs)..addListener(() => heard++);
      a.change('canvas.grid_spacing', 40, author: Author.owner);
      a.change('builder.max_agents', 5, author: agent);
      a.propose('builder.max_agents', 50, author: agent, reason: 'big build');
      expect(heard, 3);
      final json = jsonDecode(jsonEncode(a.stateToJson()));

      final b = SettingsStore(defs);
      var loaded = 0;
      b.addListener(() => loaded++);
      expect(b.loadState((json as Map).cast()), isEmpty);
      expect(loaded, greaterThan(0));
      expect(b.value('canvas.grid_spacing'), 40);
      expect(b.value('builder.max_agents'), 5);
      expect(b.log, hasLength(3));
      expect(b.log.last.author, agent);
      expect(b.proposals.single.value, 50);
      // New log lines and proposals carry on from the loaded numbers.
      b.change('canvas.grid_spacing', 20, author: Author.owner);
      expect(b.log.last.sequence, 4);
      final p = b.propose('builder.max_agents', 60, author: agent);
      expect(p.proposal, 2);
      expect(b.approve(1, author: Author.owner).done, isTrue);
      expect(b.value('builder.max_agents'), 50);
    });

    test('the saved log keeps only the last entries', () {
      final a = SettingsStore(defs);
      for (var i = 0; i < 60; i++) {
        a.change('canvas.grid_spacing', 10 + i, author: Author.owner);
      }
      expect((a.stateToJson()['log'] as List), hasLength(60));
      a.change('settings.log_entries', 50, author: Author.owner);
      final log = a.stateToJson()['log'] as List;
      expect(log, hasLength(50));
      expect((log.last as Map)['key'], 'settings.log_entries');
      expect((a.stateToJson(logLimit: 3)['log'] as List), hasLength(3));
    });

    test('a bad file loads what it can and says what it could not', () {
      final b = SettingsStore(defs);
      final problems = b.loadState({
        'format': settingsFormatName,
        'version': 1,
        'values': {
          'canvas.grid_spacing': 9999,
          'gone.key': 1,
          'canvas.minimap': false,
        },
        'log': [
          {'broken': true},
        ],
        'proposals': [
          {
            'id': 3,
            'key': 'builder.max_agents',
            'value': 100000,
            'author': agent.toJson(),
          },
        ],
      });
      expect(problems, hasLength(4));
      expect(b.value('canvas.grid_spacing'), 20);
      expect(b.value('canvas.minimap'), false);
      expect(b.proposals, isEmpty);
      expect(b.loadState({'format': 'x'}), ['not a settings file']);
    });

    test('autosave and log settings have their documented defaults', () {
      final s = SettingsStore(coreSettings);
      expect(s.value('files.autosave'), true);
      expect(s.value('files.autosave_seconds'), 30);
      expect(s.def('files.autosave_seconds')!.min, 5);
      expect(s.def('files.autosave_seconds')!.max, 600);
      expect(s.value('settings.log_entries'), 500);
      expect(
        s.change('files.autosave_seconds', 4, author: Author.owner).done,
        isFalse,
      );
    });
  });
}
