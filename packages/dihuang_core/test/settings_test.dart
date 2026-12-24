import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

const agent = Author.mcp('claude-desktop');
const builder = Author.builder('n4');

final defs = [
  ...coreSettings,
  const SettingDef.number(
    'builder.max_agents',
    group: SettingGroup.safety,
    defaultValue: 10,
    min: 1,
    max: 100,
    description: 'Agent nodes per build',
  ),
  const SettingDef.toggle(
    'mcp.enabled',
    group: SettingGroup.safety,
    defaultValue: false,
  ),
  const SettingDef.choice(
    'mcp.access',
    group: SettingGroup.safety,
    defaultValue: 'edit',
    choices: ['read', 'edit'],
  ),
];

void main() {
  late SettingsStore s;
  var now = DateTime.utc(2026, 12, 15, 9);
  setUp(() => s = SettingsStore(defs, clock: () => now));

  test('every setting has a default, limits and a group', () {
    for (final d in s.defs) {
      expect(s.value(d.key), d.defaultValue);
      expect(s.isDefault(d.key), isTrue);
    }
    final undo = s.def('editor.undo_steps')!;
    expect(
      [undo.group, undo.defaultValue, undo.min, undo.max],
      [SettingGroup.ordinary, 200, 20, 2000],
    );
  });

  test('the panel sizes have the limits their borders stop at', () {
    for (final (key, normal, min, max) in [
      ('canvas.nodes_width', 240, 160, 600),
      ('dashboard.width', 260, 200, 600),
      ('canvas.plan_height', 180, 60, 800),
    ]) {
      final d = s.def(key)!;
      expect(
        [d.group, d.defaultValue, d.min, d.max],
        [SettingGroup.ordinary, normal, min, max],
        reason: key,
      );
      expect(s.change(key, min, author: Author.owner).done, isTrue);
      expect(s.change(key, max, author: Author.owner).done, isTrue);
      expect(s.change(key, min - 1, author: Author.owner).status, 'bad_value');
      expect(s.change(key, max + 1, author: Author.owner).status, 'bad_value');
    }
  });

  test('values outside the limits are refused', () {
    expect(
      s.change('editor.undo_steps', 19, author: Author.owner).status,
      'bad_value',
    );
    expect(
      s.change('editor.undo_steps', 2001, author: Author.owner).status,
      'bad_value',
    );
    expect(
      s.change('editor.undo_steps', 30.5, author: Author.owner).status,
      'bad_value',
    );
    expect(
      s.change('mcp.access', 'admin', author: Author.owner).status,
      'bad_value',
    );
    expect(s.change('nope', 1, author: Author.owner).status, 'no_setting');
    expect(s.log, isEmpty);
  });

  test('an agent changes an ordinary setting directly', () {
    expect(s.change('editor.undo_steps', 500, author: agent).done, isTrue);
    expect(s.value('editor.undo_steps'), 500);
  });

  test('an agent may tighten a safety setting directly but not loosen it', () {
    expect(s.change('builder.max_agents', 5, author: builder).done, isTrue);
    expect(
      s.change('builder.max_agents', 50, author: builder).status,
      'needs_owner',
    );
    expect(s.change('mcp.enabled', true, author: agent).status, 'needs_owner');
    expect(
      s.change('mcp.access', 'read', author: agent).done,
      isTrue,
      reason: 'read only is stricter',
    );
    expect(s.change('mcp.access', 'edit', author: agent).status, 'needs_owner');
    expect(s.value('builder.max_agents'), 5);
  });

  test('the owner changes a safety setting directly, either way', () {
    expect(
      s.change('builder.max_agents', 80, author: Author.owner).done,
      isTrue,
    );
    expect(s.change('mcp.enabled', true, author: Author.owner).done, isTrue);
  });

  test(
    'a looser safety value from an agent becomes a proposal the owner approves',
    () {
      final r = s.propose(
        'builder.max_agents',
        30,
        author: agent,
        reason: 'big team build',
      );
      expect(r.status, 'proposed');
      expect(
        s.value('builder.max_agents'),
        10,
        reason: 'nothing changes until the owner approves',
      );
      expect(s.proposals.single.reason, 'big team build');
      expect(
        s.approve(r.proposal!, author: agent).status,
        'needs_owner',
        reason: 'no agent approves',
      );
      expect(s.approve(r.proposal!, author: builder).status, 'needs_owner');
      expect(s.approve(r.proposal!, author: Author.owner).done, isTrue);
      expect(s.value('builder.max_agents'), 30);
      expect(s.proposals, isEmpty);
      expect(
        s.approve(r.proposal!, author: Author.owner).status,
        'no_proposal',
      );
    },
  );

  test('the owner can reject a proposal', () {
    final id = s.propose('mcp.enabled', true, author: agent).proposal!;
    expect(s.reject(id, author: Author.owner).done, isTrue);
    expect(s.value('mcp.enabled'), false);
  });

  test('proposing what could be changed directly says so', () {
    expect(
      s.propose('editor.undo_steps', 300, author: agent).status,
      'change_directly',
    );
    expect(
      s.propose('builder.max_agents', 3, author: agent).status,
      'change_directly',
    );
  });

  test('every change is logged with who, when, from and to', () {
    s.change('editor.undo_steps', 400, author: Author.owner);
    now = now.add(const Duration(minutes: 1));
    final id = s.propose('builder.max_agents', 20, author: agent).proposal!;
    s.approve(id, author: Author.owner);
    s.reset('editor.undo_steps', author: builder);
    expect(s.log.map((c) => c.kind.name), [
      'change',
      'propose',
      'approve',
      'reset',
    ]);
    expect(s.log.map((c) => c.author.toString()), [
      'owner',
      'mcp:claude-desktop',
      'owner',
      'builder:n4',
    ]);
    expect(s.log.map((c) => c.sequence), [1, 2, 3, 4]);
    expect(s.log.first.toJson(), {
      'sequence': 1,
      'kind': 'change',
      'key': 'editor.undo_steps',
      'from': 200,
      'to': 400,
      'author': {'kind': 'owner'},
      'at': '2026-12-15T09:00:00.000Z',
    });
    expect(s.log[2].proposal, id);
  });

  test('reset goes back to the default; an agent may not reset a safety setting looser', () {
    s.change('editor.undo_steps', 900, author: Author.owner);
    expect(s.reset('editor.undo_steps', author: agent).done, isTrue);
    expect(s.value('editor.undo_steps'), 200);
    expect(s.isDefault('editor.undo_steps'), isTrue);
    s.change('builder.max_agents', 2, author: Author.owner);
    expect(
      s.reset('builder.max_agents', author: agent).status,
      'needs_owner',
      reason: 'default 10 is looser',
    );
    expect(s.reset('builder.max_agents', author: Author.owner).done, isTrue);
  });

  test('saved values load back; bad or unknown saved values are skipped', () {
    s.change('editor.undo_steps', 300, author: Author.owner);
    final saved = s.toJson();
    final again = SettingsStore(defs);
    expect(again.loadJson({...saved, 'ghost': 1, 'builder.max_agents': 5000}), [
      'ghost',
      'builder.max_agents',
    ]);
    expect(again.value('editor.undo_steps'), 300);
    expect(again.value('builder.max_agents'), 10);
  });
}
