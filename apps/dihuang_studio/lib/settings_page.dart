import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// "canvas.grid_spacing" → "Grid spacing".
String settingLabel(String key) {
  final last = key.split('.').last.replaceAll('_', ' ');
  return last.isEmpty ? key : last[0].toUpperCase() + last.substring(1);
}

/// "canvas.grid_spacing" → "Canvas": the title of the section that holds
/// the setting on the Settings page.
String settingSection(String key) => sectionFor(key).title;

/// One page of the Settings side menu.
class SettingsSection {
  const SettingsSection(
    this.id,
    this.title,
    this.icon, {
    required this.group,
    this.prefixes = const [],
    this.about = '',
  });

  /// Used in widget keys: `settings-nav-<id>`.
  final String id;
  final String title;
  final IconData icon;

  /// The heading the section sits under in the side menu.
  final String group;

  /// The first part of the setting keys it holds ("canvas" for
  /// "canvas.grid_spacing").
  final List<String> prefixes;

  /// One line under the title.
  final String about;

  bool holds(String key) => prefixes.contains(key.split('.').first);
}

const approvalsSection = SettingsSection(
  'approvals',
  'Approvals',
  Icons.verified_user_outlined,
  group: 'Review',
  about:
      'Agents may make a safety setting stricter on their own. A looser '
      'value waits here until you approve or reject it.',
);

const logSection = SettingsSection(
  'log',
  'Change log',
  Icons.history,
  group: 'Review',
  prefixes: ['settings'],
  about: 'Every change to a setting, newest first, and who made it.',
);

/// The sections in side-menu order. A setting whose first key part is not
/// listed gets a section of its own under "Other", so a new setting always
/// shows up.
const settingsSections = [
  SettingsSection(
    'canvas',
    'Canvas',
    Icons.grid_on,
    group: 'Workspace',
    prefixes: ['canvas'],
    about: 'How the canvas looks, zooms and moves.',
  ),
  SettingsSection(
    'editing',
    'Editing',
    Icons.edit_note,
    group: 'Workspace',
    prefixes: ['editor'],
    about: 'Undo and other editing behaviour.',
  ),
  SettingsSection(
    'files',
    'Files',
    Icons.save_outlined,
    group: 'Workspace',
    prefixes: ['files'],
    about: 'Saving, and the recovery copy of unsaved work.',
  ),
  SettingsSection(
    'subgraphs',
    'Subgraphs',
    Icons.account_tree_outlined,
    group: 'Workspace',
    prefixes: ['graph'],
    about: 'Graphs inside graphs.',
  ),
  SettingsSection(
    'dashboard',
    'Dashboard',
    Icons.dashboard_outlined,
    group: 'Workspace',
    prefixes: ['dashboard'],
    about: 'The panel that sums up the graph and recent changes.',
  ),
  SettingsSection(
    'chat',
    'Chat',
    Icons.chat_outlined,
    group: 'Workspace',
    prefixes: ['chat'],
    about:
        'The chat screen, how much of a long chat is sent, and what agents '
        'may do.',
  ),
  SettingsSection(
    'connections',
    'Connections',
    Icons.cable,
    group: 'Agents',
    prefixes: ['connections'],
    about:
        'How the studio talks to model servers. Your list of connections '
        'is on its own page.',
  ),
  SettingsSection(
    'runs',
    'Runs',
    Icons.play_circle_outline,
    group: 'Agents',
    prefixes: ['runs'],
    about: 'Time limits, retries, and when a run asks you first.',
  ),
  SettingsSection(
    'builder',
    'Builder',
    Icons.construction,
    group: 'Agents',
    prefixes: ['builder'],
    about: 'What a Builder node may plan and change.',
  ),
  SettingsSection(
    'tools',
    'Tools',
    Icons.handyman_outlined,
    group: 'Agents',
    prefixes: ['tools'],
    about:
        'How much an agent may do with the tools of an MCP server box. Your '
        'servers are on the Connections page.',
  ),
  SettingsSection(
    'mcp',
    'Agent access (MCP)',
    Icons.hub_outlined,
    group: 'Agents',
    prefixes: ['mcp'],
    about:
        'The server that lets agents on this PC use the canvas, and your '
        'chats if you switch that on under Chat.',
  ),
  approvalsSection,
  logSection,
];

/// The section that holds [key].
SettingsSection sectionFor(String key) {
  for (final s in settingsSections) {
    if (s.holds(key)) return s;
  }
  final first = key.split('.').first;
  final title = first.isEmpty
      ? key
      : first[0].toUpperCase() + first.substring(1).replaceAll('_', ' ');
  return SettingsSection(
    'other-$first',
    title,
    Icons.tune,
    group: 'Other',
    prefixes: [first],
  );
}

String _show(Object? v) => switch (v) {
  true => 'on',
  false => 'off',
  double d when d == d.roundToDouble() => d.toInt().toString(),
  _ => '$v',
};

String _who(Author a) => switch (a.kind) {
  AuthorKind.owner => 'you',
  AuthorKind.system => 'the app',
  AuthorKind.builder => 'builder ${a.name}',
  AuthorKind.mcp => 'MCP ${a.name}',
};

String _when(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// Below this width the side menu becomes a drop-down above the page.
const settingsNarrowWidth = 720.0;

/// The Settings page: a side menu of sections with a search box, and the
/// chosen section's settings on the right, each with its value, default,
/// limits and Reset. "Approvals" holds what agents asked for, and
/// "Change log" every change.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.store,
    this.initialSection,
    this.onSectionChanged,
    this.onManageConnections,
  });

  final SettingsStore store;

  /// The section to open on, such as the one shown last time. Open
  /// approvals always win, so a request never waits unseen.
  final String? initialSection;

  /// Told each time another section is opened, to open there next time.
  final ValueChanged<String>? onSectionChanged;

  /// Opens the Connections page; null hides the button for it.
  final VoidCallback? onManageConnections;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  SettingsStore get _s => widget.store;

  /// Why the last typed value was refused, by setting.
  final Map<String, String> _errors = {};

  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'settings-search');
  final _navFocus = <String, FocusNode>{};
  late String _current;
  bool _onlyChanged = false, _onlySafety = false;

  @override
  void initState() {
    super.initState();
    _s.addListener(_changed);
    _search.addListener(_changed);
    final ids = _sections().map((s) => s.id).toSet();
    _current = _s.proposals.isNotEmpty
        ? approvalsSection.id
        : ids.contains(widget.initialSection)
        ? widget.initialSection!
        : _sections().first.id;
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    _search.dispose();
    _searchFocus.dispose();
    for (final f in _navFocus.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  // ---- what is shown --------------------------------------------------------

  /// Sections that hold at least one setting, in menu order, then Other,
  /// with Approvals and Change log always there.
  List<SettingsSection> _sections() {
    final used = <String, SettingsSection>{};
    for (final d in _s.defs) {
      final s = sectionFor(d.key);
      used.putIfAbsent(s.id, () => s);
    }
    final known = [
      for (final s in settingsSections)
        if (used.containsKey(s.id) || s == approvalsSection || s == logSection)
          s,
    ];
    final other = [
      for (final s in used.values)
        if (s.group == 'Other') s,
    ];
    // Other goes before Review, so Review stays last.
    final review = known.where((s) => s.group == 'Review').toList();
    return [...known.where((s) => s.group != 'Review'), ...other, ...review];
  }

  SettingsSection _byId(String id) =>
      _sections().firstWhere((s) => s.id == id, orElse: () => logSection);

  List<SettingDef> _defsIn(SettingsSection s) => [
    for (final d in _s.defs)
      if (sectionFor(d.key).id == s.id) d,
  ];

  bool get _filtering =>
      _search.text.trim().isNotEmpty || _onlyChanged || _onlySafety;

  bool _matches(SettingDef d) {
    if (_onlyChanged && _s.isDefault(d.key)) return false;
    if (_onlySafety && d.group != SettingGroup.safety) return false;
    final words = _search.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final text = [
      settingLabel(d.key),
      d.key,
      d.description,
      sectionFor(d.key).title,
      if (d.group == SettingGroup.safety) 'safety',
    ].join(' ').toLowerCase();
    return words.every((w) => w.isEmpty || text.contains(w));
  }

  void _open(String id) {
    final searching = _filtering;
    setState(() {
      _current = id;
      if (searching) {
        _search.clear();
        _onlyChanged = _onlySafety = false;
      }
    });
    widget.onSectionChanged?.call(id);
  }

  void _step(int by) {
    final list = _sections();
    final i = list.indexWhere((s) => s.id == _current);
    final next = list[(i + by).clamp(0, list.length - 1)];
    if (next.id == _current) return;
    _open(next.id);
    _navFocus[next.id]?.requestFocus();
  }

  void _set(SettingDef d, Object value) {
    final r = _s.change(d.key, value, author: Author.owner);
    setState(() {
      if (r.done) {
        _errors.remove(d.key);
      } else {
        _errors[d.key] = r.message;
      }
    });
  }

  // ---- layout ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
          _searchFocus.requestFocus(),
    },
    // Takes the keyboard when the page opens, so Ctrl+F works at once.
    child: Focus(autofocus: true, child: _scaffold()),
  );

  Widget _scaffold() => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: LayoutBuilder(
      builder: (context, box) => box.maxWidth < settingsNarrowWidth
          ? Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    children: [
                      Expanded(child: _searchBox()),
                      const SizedBox(width: 12),
                      _sectionMenu(),
                    ],
                  ),
                ),
                Expanded(child: _pane()),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 248, child: _nav()),
                VerticalDivider(
                  width: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                Expanded(child: _pane()),
              ],
            ),
    ),
  );

  Widget _searchBox() => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (_search.text.isEmpty) {
          _searchFocus.unfocus();
        } else {
          _search.clear();
        }
      },
    },
    child: _searchField(),
  );

  Widget _searchField() => TextField(
    key: const ValueKey('settings-search'),
    controller: _search,
    focusNode: _searchFocus,
    decoration: InputDecoration(
      isDense: true,
      hintText: 'Search settings',
      prefixIcon: const Icon(Icons.search, size: 18),
      border: const OutlineInputBorder(),
      suffixIcon: _search.text.isEmpty
          ? null
          : IconButton(
              key: const ValueKey('settings-search-clear'),
              tooltip: 'Clear',
              icon: const Icon(Icons.close, size: 16),
              onPressed: _search.clear,
            ),
    ),
    onSubmitted: (_) => _searchFocus.requestFocus(),
    onTapOutside: (_) => _searchFocus.unfocus(),
  );

  /// The narrow-window stand-in for the side menu.
  Widget _sectionMenu() => DropdownButton<String>(
    key: const ValueKey('settings-section-menu'),
    value: _current,
    items: [
      for (final s in _sections())
        DropdownMenuItem(
          value: s.id,
          child: Text(
            s == approvalsSection && _s.proposals.isNotEmpty
                ? '${s.title} (${_s.proposals.length})'
                : s.title,
          ),
        ),
    ],
    onChanged: (id) {
      if (id != null) _open(id);
    },
  );

  Widget _nav() {
    final t = Theme.of(context);
    final list = _sections();
    final children = <Widget>[];
    String? group;
    for (final s in list) {
      if (s.group != group) {
        group = s.group;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 4),
            child: Text(
              group,
              style: t.textTheme.labelMedium?.copyWith(
                color: t.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }
      children.add(_navItem(s));
    }
    return Material(
      color: t.colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: _searchBox(),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 6,
              children: [
                FilterChip(
                  key: const ValueKey('settings-filter-changed'),
                  label: const Text('Changed'),
                  tooltip: 'Only settings that differ from their default',
                  selected: _onlyChanged,
                  onSelected: (v) => setState(() => _onlyChanged = v),
                  visualDensity: VisualDensity.compact,
                ),
                FilterChip(
                  key: const ValueKey('settings-filter-safety'),
                  label: const Text('Safety'),
                  tooltip: 'Only safety settings',
                  selected: _onlySafety,
                  onSelected: (v) => setState(() => _onlySafety = v),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    _step(1),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    _step(-1),
              },
              child: FocusTraversalGroup(
                child: ListView(
                  key: const ValueKey('settings-nav'),
                  padding: const EdgeInsets.only(bottom: 12),
                  children: children,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem(SettingsSection s) {
    final t = Theme.of(context);
    final selected = !_filtering && s.id == _current;
    final matches = _filtering && s != approvalsSection
        ? _defsIn(s).where(_matches).length
        : null;
    final waiting = s == approvalsSection ? _s.proposals.length : 0;
    final dim = matches == 0;
    final color = dim
        ? t.colorScheme.onSurface.withValues(alpha: 0.38)
        : selected
        ? t.colorScheme.onSecondaryContainer
        : t.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        color: selected ? t.colorScheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          key: ValueKey('settings-nav-${s.id}'),
          focusNode: _navFocus.putIfAbsent(
            s.id,
            () => FocusNode(debugLabel: 'settings-nav-${s.id}'),
          ),
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            _open(s.id);
            _navFocus[s.id]?.requestFocus();
          },
          child: Semantics(
            selected: selected,
            button: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(s.icon, size: 18, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      s.title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: color,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                  if (matches != null && matches > 0)
                    Text(
                      '$matches',
                      key: ValueKey('settings-nav-count-${s.id}'),
                      style: t.textTheme.labelSmall?.copyWith(color: color),
                    ),
                  if (waiting > 0)
                    Badge(
                      key: const ValueKey('settings-nav-waiting'),
                      label: Text('$waiting'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---- the right-hand pane ------------------------------------------------

  /// Everything on the right, as rows for one lazy list.
  Widget _pane() {
    final rows = <Widget Function()>[];
    final waiting = _s.proposals.length;
    if (waiting > 0 && (_filtering || _current != approvalsSection.id)) {
      rows.add(() => _waitingBanner(waiting));
    }
    if (_filtering) {
      _results(rows);
    } else {
      final s = _byId(_current);
      rows.add(() => _header(s));
      if (s == approvalsSection) {
        _approvals(rows);
      } else {
        for (final d in _defsIn(s)) {
          rows.add(() => _row(d));
        }
        if (s == logSection) _log(rows);
      }
    }
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView.builder(
          key: const ValueKey('settings-list'),
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          itemCount: rows.length,
          itemBuilder: (context, i) => rows[i](),
        ),
      ),
    );
  }

  void _results(List<Widget Function()> rows) {
    final query = _search.text.trim();
    rows.add(
      () => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          query.isEmpty ? 'Filtered settings' : 'Results for "$query"',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
      ),
    );
    var any = false;
    for (final s in _sections()) {
      final found = _defsIn(s).where(_matches).toList();
      if (found.isEmpty) continue;
      any = true;
      rows.add(() => _groupTitle(s.title));
      for (final d in found) {
        rows.add(() => _row(d));
      }
    }
    if (!any) {
      rows.add(
        () => Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(
            query.isEmpty
                ? 'No settings match these filters.'
                : 'No settings match "$query".',
            key: const ValueKey('settings-no-results'),
          ),
        ),
      );
    }
  }

  Widget _groupTitle(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 16, 0, 6),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget _waitingBanner(int n) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      key: const ValueKey('settings-waiting-banner'),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(
          children: [
            const Icon(Icons.pending_actions, size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                n == 1
                    ? 'An agent asks to loosen a safety setting.'
                    : '$n agent requests to loosen safety settings.',
              ),
            ),
            TextButton(
              key: const ValueKey('settings-waiting-open'),
              onPressed: () => _open(approvalsSection.id),
              child: const Text('Review'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _header(SettingsSection s) {
    final t = Theme.of(context);
    final changed = [
      for (final d in _defsIn(s))
        if (!_s.isDefault(d.key)) d,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.title,
                  key: const ValueKey('settings-section-title'),
                  style: t.textTheme.headlineSmall,
                ),
                if (s.about.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    s.about,
                    style: t.textTheme.bodyMedium?.copyWith(
                      color: t.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (s.id == 'connections' && widget.onManageConnections != null)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: OutlinedButton.icon(
                key: const ValueKey('settings-manage-connections'),
                onPressed: widget.onManageConnections,
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Manage connections'),
              ),
            ),
          if (s != approvalsSection)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Tooltip(
                message:
                    'Put every setting in this section back to its '
                    'default',
                child: TextButton(
                  key: const ValueKey('settings-reset-section'),
                  onPressed: changed.isEmpty
                      ? null
                      : () => _resetSection(s, changed),
                  child: const Text('Reset section'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _resetSection(
    SettingsSection s,
    List<SettingDef> changed,
  ) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('reset-section-dialog'),
        title: Text('Reset ${s.title}?'),
        content: SizedBox(
          width: 420,
          child: Text(
            '${changed.length == 1 ? 'One setting goes' : '${changed.length} settings go'} '
            'back to the default: '
            '${changed.map((d) => settingLabel(d.key)).join(', ')}. '
            'Each reset is in the change log.',
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('reset-section-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('reset-section-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    for (final d in changed) {
      _s.reset(d.key, author: Author.owner);
      _errors.remove(d.key);
    }
  }

  void _approvals(List<Widget Function()> rows) {
    final proposals = _s.proposals;
    if (proposals.isEmpty) {
      rows.add(
        () => const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Text(
            'Nothing is waiting for you.',
            key: ValueKey('approvals-empty'),
          ),
        ),
      );
    }
    for (final p in proposals) {
      rows.add(() => _proposal(p));
    }
  }

  void _log(List<Widget Function()> rows) {
    final log = _s.log;
    rows.add(() => _groupTitle('Changes'));
    if (log.isEmpty) {
      rows.add(
        () => const ListTile(
          key: ValueKey('log-empty'),
          title: Text('No changes yet.'),
        ),
      );
      return;
    }
    for (var i = log.length - 1; i >= 0; i--) {
      final c = log[i];
      rows.add(
        () => ListTile(
          key: ValueKey('log-${c.sequence}'),
          dense: true,
          leading: Icon(
            sectionFor(c.key).icon,
            size: 18,
            semanticLabel: sectionFor(c.key).title,
          ),
          title: Text('${settingLabel(c.key)}: ${_logText(c)}'),
          subtitle: Text('${_when(c.at)} by ${_who(c.author)} · ${c.key}'),
        ),
      );
    }
  }

  String _logText(SettingChange c) => switch (c.kind) {
    SettingChangeKind.change => '${_show(c.from)} to ${_show(c.to)}',
    SettingChangeKind.reset => 'reset to ${_show(c.to)}',
    SettingChangeKind.propose => 'asked for ${_show(c.to)}',
    SettingChangeKind.approve => 'approved ${_show(c.to)}',
    SettingChangeKind.reject => 'rejected ${_show(c.to)}',
  };

  Widget _card({Key? key, required Widget child, bool marked = false}) {
    final t = Theme.of(context);
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: t.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A bar on the left marks a changed setting, as code editors
              // mark changed lines.
              Container(
                width: 3,
                color: marked ? t.colorScheme.primary : Colors.transparent,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 12, 12, 12),
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _proposal(SettingProposal p) {
    final d = _s.def(p.key);
    return _card(
      key: ValueKey('proposal-${p.id}'),
      marked: true,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_who(p.author)} asks to set ${settingLabel(p.key)} to '
                  '${_show(p.value)} (now ${_show(_s.value(p.key))})',
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (p.reason.isNotEmpty) p.reason,
                    '${sectionFor(p.key).title} · ${p.key}'
                        '${d == null ? '' : ' · default ${_show(d.defaultValue)}'}',
                  ].join('\n'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            key: ValueKey('reject-${p.id}'),
            onPressed: () => _s.reject(p.id, author: Author.owner),
            child: const Text('Reject'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: ValueKey('approve-${p.id}'),
            onPressed: () => _s.approve(p.id, author: Author.owner),
            child: const Text('Approve'),
          ),
        ],
      ),
    );
  }

  Widget _row(SettingDef d) {
    final t = Theme.of(context);
    final changed = !_s.isDefault(d.key);
    final safety = d.group == SettingGroup.safety;
    final limits = d.kind == SettingValueKind.number
        ? ', ${_show(d.min)} to ${_show(d.max)}'
        : '';
    return _card(
      key: ValueKey('setting-${d.key}'),
      marked: changed,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(settingLabel(d.key), style: t.textTheme.titleSmall),
                    if (safety)
                      Tooltip(
                        message:
                            'Safety setting: an agent may make it stricter, '
                            'but a looser value waits for your approval.',
                        child: _badge(
                          'Safety',
                          strong: true,
                          icon: Icons.shield_outlined,
                        ),
                      ),
                    if (changed) _badge('Changed'),
                  ],
                ),
                if (d.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(d.description),
                ],
                const SizedBox(height: 2),
                Text(
                  'Default ${_show(d.defaultValue)}$limits · ${d.key}',
                  style: t.textTheme.bodySmall?.copyWith(
                    color: t.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (_errors[d.key] != null)
                  Text(
                    _errors[d.key]!,
                    key: ValueKey('error-${d.key}'),
                    style: TextStyle(color: t.colorScheme.error),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _control(d),
          const SizedBox(width: 8),
          Tooltip(
            message: 'Back to the default, ${_show(d.defaultValue)}',
            child: TextButton(
              key: ValueKey('reset-${d.key}'),
              onPressed: changed
                  ? () {
                      _s.reset(d.key, author: Author.owner);
                      _errors.remove(d.key);
                    }
                  : null,
              child: const Text('Reset'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, {bool strong = false, IconData? icon}) {
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        color: strong
            ? t.colorScheme.errorContainer
            : t.colorScheme.surfaceContainerHighest,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: t.colorScheme.onErrorContainer),
            const SizedBox(width: 3),
          ],
          Text(text, style: t.textTheme.labelSmall),
        ],
      ),
    );
  }

  Widget _control(SettingDef d) {
    final v = _s.value(d.key);
    switch (d.kind) {
      case SettingValueKind.toggle:
        return Switch(
          key: ValueKey('value-${d.key}'),
          value: v as bool,
          onChanged: (on) => _set(d, on),
        );
      case SettingValueKind.choice:
        return DropdownButton<String>(
          key: ValueKey('value-${d.key}'),
          value: v as String,
          items: [
            for (final c in d.choices)
              DropdownMenuItem(value: c, child: Text(c.replaceAll('_', ' '))),
          ],
          onChanged: (c) {
            if (c != null) _set(d, c);
          },
        );
      case SettingValueKind.number:
        return SizedBox(
          width: 96,
          child: _NumberField(
            key: ValueKey('value-${d.key}'),
            value: v as num,
            onSubmit: (text) {
              final n = num.tryParse(text.trim());
              if (n == null) {
                setState(() => _errors[d.key] = 'Type a number.');
                return;
              }
              _set(d, d.integer && n == n.roundToDouble() ? n.toInt() : n);
            },
          ),
        );
    }
  }
}

/// A number box that sends its text on Enter or when it loses focus, and
/// shows the stored value again when that changes.
class _NumberField extends StatefulWidget {
  const _NumberField({super.key, required this.value, required this.onSubmit});

  final num value;
  final void Function(String text) onSubmit;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final _text = TextEditingController(text: _show(widget.value));
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _text.text != _show(widget.value)) {
        widget.onSubmit(_text.text);
      }
    });
  }

  @override
  void didUpdateWidget(_NumberField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _text.text = _show(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    textAlign: TextAlign.end,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: const InputDecoration(isDense: true),
    onSubmitted: widget.onSubmit,
  );
}
