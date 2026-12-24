import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

/// Made-up keys, built at run time so the secret scan never sees one.
final fakeKey = ['sk', 'fakeCHAT0123456789abcdef'].join('-');

final _at = DateTime.utc(2026, 12, 24, 9, 30);
const _agent = Author.mcp('claude-code');

SavedChat _chat(String id, String name, {bool named = true, String? said}) =>
    SavedChat(
      id: id,
      created: _at,
      updated: _at.add(const Duration(minutes: 5)),
      name: name,
      named: named,
      instructions: 'Secret instructions.',
      messages: [if (said != null) SavedMessage.user(said, at: _at)],
    );

void main() {
  late List<SavedChat> chats;
  late bool allowed;
  late ChatTools tools;

  setUp(() {
    allowed = true;
    chats = [
      _chat('c2', 'Penang', said: 'Plan the trip to Penang in secret'),
      _chat('c1', 'Read-only…', named: false, said: 'Read-only login'),
    ];
    tools = ChatTools(
      chats: () => chats,
      rename: (id, title, by) {
        final problem = chatNameProblem(title);
        if (problem != null) return problem;
        chats = [
          for (final c in chats) c.id == id ? c.renamed(title, by: by) : c,
        ];
        return null;
      },
      allowed: () => allowed,
    );
  });

  Future<ToolResult> call(
    String name, [
    Map<String, Object?> args = const {},
  ]) => tools.call(name, args, author: _agent);

  test('list_chats gives ids, titles and dates, and nothing else', () async {
    final r = await call('list_chats');
    expect(r.data, {
      'chats': [
        {
          'id': 'c2',
          'title': 'Penang',
          'last_used': '2026-12-24T09:35:00.000Z',
        },
        {
          'id': 'c1',
          'title': 'Read-only…',
          'last_used': '2026-12-24T09:35:00.000Z',
        },
      ],
      'total': 2,
    });
    expect(jsonEncode(r.toJson()), isNot(contains('ecret')));
    final one = (await call('list_chats', {'limit': 1})).data!;
    expect(one['chats'], hasLength(1));
    expect(one['total'], 2);
    for (final bad in [0, -1, 1.5, 'all', double.infinity]) {
      expect(
        (await call('list_chats', {'limit': bad})).code,
        'bad_arguments',
        reason: '$bad',
      );
    }
  });

  test('rename_chat names it, says who did, and can be undone', () async {
    final r = await call('rename_chat', {'id': 'c2', 'title': ' Trip\nplan '});
    expect(r.data, {
      'id': 'c2',
      'title': 'Trip plan',
      'title_before': 'Penang',
    });
    expect(chats.first.agentRename!.by, _agent);
    expect(chats.first.updated, _at.add(const Duration(minutes: 5)));
    expect(chats.first.renameUndone().name, 'Penang');
  });

  test('the rules are those of the person\'s own rename', () async {
    for (final (title, why) in [
      ('x' * 81, 'Use at most 80 characters.'),
      ('Use $fakeKey', 'This looks like a key.'),
    ]) {
      final r = await call('rename_chat', {'id': 'c2', 'title': title});
      expect((r.code, r.message), ('bad_title', why));
    }
    expect((await call('rename_chat', {'id': 'c2'})).code, 'bad_arguments');
    expect(
      (await call('rename_chat', {'id': 'c9', 'title': 'A'})).code,
      'no_chat',
    );
    expect(chats.first.name, 'Penang');
    await call('rename_chat', {'id': 'c2', 'title': ''});
    expect(chats.first.name, 'Plan the trip to Penang in secret');
    expect(chats.first.renameUndone().name, 'Penang');
  });

  test('closed, nothing is said and nothing changes', () async {
    allowed = false;
    for (final (name, args) in [
      ('list_chats', <String, Object?>{}),
      ('rename_chat', {'id': 'c2', 'title': 'A'}),
    ]) {
      final r = await call(name, args);
      expect(r.code, 'chats_off');
      expect(jsonEncode(r.toJson()), isNot(contains('Penang')));
    }
    expect(chats.first.name, 'Penang');
  });

  test('the switch is off until the owner turns it on', () {
    final s = SettingsStore(coreSettings);
    expect(s.value('chat.agent_access'), isFalse);
    expect(
      s.change('chat.agent_access', true, author: _agent).status,
      'needs_owner',
    );
    s.change('chat.agent_access', true, author: Author.owner);
    // Closing it is stricter, so an agent may.
    expect(s.change('chat.agent_access', false, author: _agent).done, isTrue);
  });

  test(
    'a group shares one limit on calls, and read-only holds in it',
    () async {
      final group = ToolGroup([
        CanvasTools(
          editor: () => GraphEditor(Graph(), NodeTypeRegistry()),
          connections: () => [],
        ),
        tools,
      ]);
      final names = [for (final s in group.specs()) s.name];
      expect(names, containsAll(['get_graph', 'list_chats', 'rename_chat']));
      expect(names.toSet(), hasLength(names.length));
      expect([
        for (final s in group.specs(readOnly: true)) s.name,
      ], allOf(contains('list_chats'), isNot(contains('rename_chat'))));
      Future<ToolResult> ask(String name, {bool readOnly = false}) =>
          group.call(
            name,
            {'id': 'c2', 'title': 'A'},
            author: _agent,
            readOnly: readOnly,
            perMinute: 3,
          );
      expect((await ask('rename_chat', readOnly: true)).code, 'read_only');
      expect((await ask('get_graph')).ok, isTrue);
      expect((await ask('list_chats')).ok, isTrue);
      expect((await ask('rename_chat')).code, 'too_many_calls');
      expect(chats.first.name, 'Penang');
    },
  );

  group('the name an agent gave', () {
    final penang = _chat('c1', 'Penang');

    test('a second one still goes back to the person\'s', () {
      final twice = penang
          .renamed('Trip', by: _agent)
          .renamed('Holiday', by: const Author.builder('n3'));
      expect(twice.agentRename!.by, const Author.builder('n3'));
      expect(twice.renameUndone().name, 'Penang');
      // Back to the person's own name: nothing left to undo.
      expect(twice.renamed('Penang', by: _agent).agentRename, isNull);
      expect(penang.renamed('Penang', by: _agent).agentRename, isNull);
    });

    test('the person\'s own rename, or Keep, ends it', () {
      final by = penang.renamed('Trip', by: _agent);
      expect(by.renamed('Mine').agentRename, isNull);
      expect(by.renameKept().name, 'Trip');
      expect(by.renameKept().agentRename, isNull);
      // Using the chat doesn't.
      expect(by.copyWith(instructions: 'Short.').agentRename, isNotNull);
    });

    test('undoing on a chat with no name of its own takes the first '
        'message\'s', () {
      final by = _chat(
        'c1',
        newChatName,
        named: false,
      ).renamed('Trip', by: _agent);
      expect(by.renameUndone().name, newChatName);
      final used = by
          .copyWith(messages: [SavedMessage.user('Plan it', at: _at)])
          .renameUndone();
      expect((used.name, used.named), ('Plan it', false));
    });

    test('it is kept in the chat\'s file, whatever the agent calls itself', () {
      final by = penang.renamed('Trip', by: _agent);
      final back = SavedChat.fromText('c1', by.toText());
      expect(back.agentRename!.by, _agent);
      expect(back.toText(), by.toText());
      expect(back.renameUndone().toText(), penang.toText());
      final odd = penang.renamed(
        'Trip',
        by: Author.mcp('$fakeKey ${'x' * 99}'),
      );
      final read = SavedChat.fromText('c1', odd.toText());
      expect(read.agentRename!.by.name, hasLength(40));
      expect(odd.toText(), isNot(contains(fakeKey)));
    });

    test('a damaged one is refused like the rest of the file', () {
      final by = penang.renamed('Trip', by: _agent).toJson();
      for (final bad in <Object>[
        'x',
        {'from': 'Penang'},
        {
          'by': {'kind': 'ghost'},
          'from': 'Penang',
        },
        {'by': _agent.toJson()},
      ]) {
        expect(
          () => SavedChat.fromText('c1', jsonEncode({...by, 'renamed': bad})),
          throwsA(isA<ChatFormatException>()),
          reason: '$bad',
        );
      }
    });
  });
}
