import 'author.dart';
import 'builder.dart' show builderSettings;
import 'dashboard.dart' show dashboardSettings;
import 'mcp_box.dart' show toolSettings;
import 'run.dart' show runSettings;
import 'saved_chat.dart' show chatSettings;
import 'tools.dart' show mcpSettings;
import 'subgraph.dart' show subgraphSettings;

/// Ordinary settings an agent may change; safety settings guard against
/// harm, so an agent may only make them stricter or propose a looser value.
enum SettingGroup { ordinary, safety }

enum SettingValueKind { number, toggle, choice }

/// One app setting with its shipped default and limits (docs/settings.md).
class SettingDef {
  const SettingDef.number(
    this.key, {
    required this.group,
    required num this.defaultValue,
    required num this.min,
    required num this.max,
    this.looserWhenHigher = true,
    this.integer = true,
    this.description = '',
  }) : kind = SettingValueKind.number,
       choices = const [],
       looserTrue = false;

  const SettingDef.toggle(
    this.key, {
    required this.group,
    required bool this.defaultValue,
    this.looserTrue = true,
    this.description = '',
  }) : kind = SettingValueKind.toggle,
       min = null,
       max = null,
       integer = false,
       choices = const [],
       looserWhenHigher = false;

  /// [choices] go from strictest to loosest.
  const SettingDef.choice(
    this.key, {
    required this.group,
    required String this.defaultValue,
    required this.choices,
    this.description = '',
  }) : kind = SettingValueKind.choice,
       min = null,
       max = null,
       integer = false,
       looserTrue = false,
       looserWhenHigher = true;

  final String key;
  final SettingGroup group;
  final SettingValueKind kind;
  final Object defaultValue;
  final num? min, max;
  final bool integer;
  final List<String> choices;
  final String description;

  /// Numbers: true when a higher value is looser (a bigger cap).
  final bool looserWhenHigher;

  /// Toggles: true when switching on is looser.
  final bool looserTrue;

  /// Null when [value] fits, else why not.
  String? check(Object? value) {
    switch (kind) {
      case SettingValueKind.number:
        if (value is! num) return '$key needs a number';
        if (integer && value is! int) return '$key needs a whole number';
        if (value < min! || value > max!) {
          return '$key must be from $min to $max';
        }
      case SettingValueKind.toggle:
        if (value is! bool) return '$key needs true or false';
      case SettingValueKind.choice:
        if (value is! String || !choices.contains(value)) {
          return '$key must be one of ${choices.join(', ')}';
        }
    }
    return null;
  }

  /// True when going from [from] to [to] loosens this setting.
  bool isLooser(Object from, Object to) => switch (kind) {
    SettingValueKind.number =>
      looserWhenHigher
          ? (to as num) > (from as num)
          : (to as num) < (from as num),
    SettingValueKind.toggle => to == looserTrue && from != looserTrue,
    SettingValueKind.choice =>
      choices.indexOf(to as String) > choices.indexOf(from as String),
  };
}

enum SettingChangeKind { change, reset, propose, approve, reject }

/// One line of the settings log.
class SettingChange {
  const SettingChange({
    required this.sequence,
    required this.kind,
    required this.key,
    required this.from,
    required this.to,
    required this.author,
    required this.at,
    this.proposal,
  });

  final int sequence;
  final SettingChangeKind kind;
  final String key;
  final Object? from, to;
  final Author author;
  final DateTime at;
  final int? proposal;

  Map<String, Object?> toJson() => {
    'sequence': sequence,
    'kind': kind.name,
    'key': key,
    'from': from,
    'to': to,
    'author': author.toJson(),
    'at': at.toUtc().toIso8601String(),
    if (proposal != null) 'proposal': proposal,
  };

  static SettingChange fromJson(Map<String, Object?> json) => SettingChange(
    sequence: json['sequence'] as int,
    kind: SettingChangeKind.values.byName(json['kind'] as String),
    key: json['key'] as String,
    from: json['from'],
    to: json['to'],
    author: Author.fromJson((json['author'] as Map).cast()),
    at: DateTime.parse(json['at'] as String),
    proposal: json['proposal'] as int?,
  );
}

/// A looser safety value an agent asked for, waiting for the owner.
class SettingProposal {
  const SettingProposal(
    this.id,
    this.key,
    this.value,
    this.author,
    this.reason,
  );
  final int id;
  final String key;
  final Object value;
  final Author author;
  final String reason;

  Map<String, Object?> toJson() => {
    'id': id,
    'key': key,
    'value': value,
    'author': author.toJson(),
    'reason': reason,
  };

  static SettingProposal fromJson(Map<String, Object?> json) => SettingProposal(
    json['id'] as int,
    json['key'] as String,
    json['value']!,
    Author.fromJson((json['author'] as Map).cast()),
    (json['reason'] as String?) ?? '',
  );
}

/// The settings file: values, change log and open proposals.
const settingsFormatName = 'yueming_dihuang.settings';
const settingsFormatVersion = 1;

/// The answer to a settings call: done, waiting for the owner, or refused.
class SettingResult {
  const SettingResult._(this.status, this.message, {this.proposal});
  const SettingResult.done() : this._('done', '');
  const SettingResult.proposed(int id) : this._('proposed', '', proposal: id);
  const SettingResult.refused(String code, String message)
    : this._(code, message);

  /// `done`, `proposed`, or a refusal code such as `needs_owner`.
  final String status;
  final String message;
  final int? proposal;

  bool get done => status == 'done';
}

/// Holds the value of every setting, who changed it, and the proposals that
/// wait for the owner. The rules:
/// - anyone may change an ordinary setting within its limits;
/// - an agent may make a safety setting stricter, but a looser value is only
///   a proposal until the owner approves it;
/// - only the owner approves or rejects, so no agent approves its own proposal;
/// - every change goes in the log and any setting can be reset to its default.
class SettingsStore {
  SettingsStore(Iterable<SettingDef> defs, {DateTime Function()? clock})
    : _defs = {for (final d in defs) d.key: d},
      _clock = clock ?? DateTime.now;

  final Map<String, SettingDef> _defs;
  final DateTime Function() _clock;
  final _values = <String, Object>{};
  final _log = <SettingChange>[];
  final _proposals = <int, SettingProposal>{};
  int _sequence = 0, _nextProposal = 1;

  final _listeners = <void Function()>[];

  /// Called after every change, reset, proposal, decision and load.
  void addListener(void Function() listener) => _listeners.add(listener);
  void removeListener(void Function() listener) => _listeners.remove(listener);
  void _notify() {
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  Iterable<SettingDef> get defs => _defs.values;
  SettingDef? def(String key) => _defs[key];
  List<SettingChange> get log => List.unmodifiable(_log);
  List<SettingProposal> get proposals => List.unmodifiable(_proposals.values);

  Object value(String key) => _values[key] ?? _need(key).defaultValue;
  bool isDefault(String key) => !_values.containsKey(key);

  SettingResult change(String key, Object value, {required Author author}) {
    final def = _defs[key];
    if (def == null) {
      return SettingResult.refused('no_setting', 'There is no setting "$key".');
    }
    final bad = def.check(value);
    if (bad != null) return SettingResult.refused('bad_value', bad);
    final old = this.value(key);
    if (def.group == SettingGroup.safety &&
        author.isAgent &&
        def.isLooser(old, value)) {
      return SettingResult.refused(
        'needs_owner',
        '$key is a safety setting and the new value is looser, so it needs the owner. Propose it instead.',
      );
    }
    _set(key, old, value, SettingChangeKind.change, author);
    return const SettingResult.done();
  }

  /// Asks for a value. Ordinary settings and stricter safety values are not
  /// proposals: use [change]. A looser safety value waits for [approve].
  SettingResult propose(
    String key,
    Object value, {
    required Author author,
    String reason = '',
  }) {
    final def = _defs[key];
    if (def == null) {
      return SettingResult.refused('no_setting', 'There is no setting "$key".');
    }
    final bad = def.check(value);
    if (bad != null) return SettingResult.refused('bad_value', bad);
    if (def.group != SettingGroup.safety ||
        !def.isLooser(this.value(key), value)) {
      return SettingResult.refused(
        'change_directly',
        'This value can be set directly with change.',
      );
    }
    final id = _nextProposal++;
    _proposals[id] = SettingProposal(id, key, value, author, reason);
    _record(
      SettingChangeKind.propose,
      key,
      this.value(key),
      value,
      author,
      proposal: id,
    );
    return SettingResult.proposed(id);
  }

  SettingResult approve(int proposal, {required Author author}) =>
      _decide(proposal, author, true);
  SettingResult reject(int proposal, {required Author author}) =>
      _decide(proposal, author, false);

  SettingResult _decide(int id, Author author, bool approve) {
    if (author.kind != AuthorKind.owner) {
      return SettingResult.refused(
        'needs_owner',
        'Only the owner can approve or reject a proposal.',
      );
    }
    final p = _proposals.remove(id);
    if (p == null) {
      return SettingResult.refused(
        'no_proposal',
        'There is no open proposal $id.',
      );
    }
    if (approve) {
      _set(
        p.key,
        value(p.key),
        p.value,
        SettingChangeKind.approve,
        author,
        proposal: id,
      );
    } else {
      _record(
        SettingChangeKind.reject,
        p.key,
        value(p.key),
        p.value,
        author,
        proposal: id,
      );
    }
    return const SettingResult.done();
  }

  /// Back to the shipped default. Resetting a safety setting is allowed for
  /// an agent only when the default is not looser than the current value.
  SettingResult reset(String key, {required Author author}) {
    final def = _defs[key];
    if (def == null) {
      return SettingResult.refused('no_setting', 'There is no setting "$key".');
    }
    final old = value(key);
    if (def.group == SettingGroup.safety &&
        author.isAgent &&
        def.isLooser(old, def.defaultValue)) {
      return SettingResult.refused(
        'needs_owner',
        'Resetting $key would loosen it, so it needs the owner.',
      );
    }
    _values.remove(key);
    _record(SettingChangeKind.reset, key, old, def.defaultValue, author);
    return const SettingResult.done();
  }

  /// Values that differ from the default, for saving.
  Map<String, Object> toJson() => Map.of(_values);

  /// Loads saved values. Unknown keys and values out of limits are skipped
  /// and returned, so a bad file never sets a value outside its limits.
  List<String> loadJson(Map<String, Object?> json) {
    final skipped = <String>[];
    for (final e in json.entries) {
      final def = _defs[e.key];
      if (def == null || e.value == null || def.check(e.value) != null) {
        skipped.add(e.key);
      } else if (e.value == _defs[e.key]!.defaultValue) {
        _values.remove(e.key);
      } else {
        _values[e.key] = e.value!;
      }
    }
    _notify();
    return skipped;
  }

  /// Everything to save: values that differ from the default, the last
  /// [logLimit] log entries (the `settings.log_entries` setting when it
  /// exists) and the open proposals.
  Map<String, Object?> stateToJson({int? logLimit}) {
    final limit =
        logLimit ??
        (_defs.containsKey('settings.log_entries')
            ? (value('settings.log_entries') as num).toInt()
            : 500);
    final log = _log.length > limit ? _log.sublist(_log.length - limit) : _log;
    return {
      'format': settingsFormatName,
      'version': settingsFormatVersion,
      'values': toJson(),
      'log': [for (final c in log) c.toJson()],
      'proposals': [for (final p in _proposals.values) p.toJson()],
    };
  }

  /// Loads a saved settings file. Returns what could not be used (a bad
  /// value, an unknown setting, a broken log line); the rest still loads.
  List<String> loadState(Map<String, Object?> json) {
    if (json['format'] != settingsFormatName) {
      return ['not a settings file'];
    }
    final problems = <String>[];
    final version = json['version'];
    if (version is! int || version > settingsFormatVersion) {
      problems.add('settings file version $version is newer than this app');
    }
    final values = json['values'];
    if (values is Map) {
      problems.addAll([
        for (final k in loadJson(values.cast<String, Object?>()))
          'setting $k: unknown or out of limits',
      ]);
    }
    final log = json['log'];
    if (log is List) {
      for (final e in log) {
        try {
          _log.add(SettingChange.fromJson((e as Map).cast()));
        } on Object {
          problems.add('a change log line could not be read');
        }
      }
      for (final c in _log) {
        if (c.sequence > _sequence) _sequence = c.sequence;
      }
    }
    final proposals = json['proposals'];
    if (proposals is List) {
      for (final e in proposals) {
        try {
          final p = SettingProposal.fromJson((e as Map).cast());
          if (_defs[p.key]?.check(p.value) != null || _defs[p.key] == null) {
            problems.add('proposal for ${p.key}: unknown or out of limits');
            continue;
          }
          _proposals[p.id] = p;
          if (p.id >= _nextProposal) _nextProposal = p.id + 1;
        } on Object {
          problems.add('a proposal could not be read');
        }
      }
    }
    _notify();
    return problems;
  }

  void _set(
    String key,
    Object old,
    Object value,
    SettingChangeKind kind,
    Author author, {
    int? proposal,
  }) {
    if (value == _defs[key]!.defaultValue) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
    _record(kind, key, old, value, author, proposal: proposal);
  }

  void _record(
    SettingChangeKind kind,
    String key,
    Object? from,
    Object? to,
    Author author, {
    int? proposal,
  }) {
    _log.add(
      SettingChange(
        sequence: ++_sequence,
        kind: kind,
        key: key,
        from: from,
        to: to,
        author: author,
        at: _clock(),
        proposal: proposal,
      ),
    );
    _notify();
  }

  SettingDef _need(String key) =>
      _defs[key] ?? (throw ArgumentError('no setting "$key"'));
}

/// The settings the core itself uses. Later stages add theirs.
const coreSettings = [
  SettingDef.number(
    'editor.undo_steps',
    group: SettingGroup.ordinary,
    defaultValue: 200,
    min: 20,
    max: 2000,
    description: 'How many steps undo keeps.',
  ),
  ...canvasSettings,
  ...fileSettings,
  ...connectionSettings,
  ...runSettings,
  ...toolSettings,
  ...chatSettings,
  ...mcpSettings,
  ...builderSettings,
  ...dashboardSettings,
  ...subgraphSettings,
];

/// Connections to model servers (stage 2). Read them with `ConnectionLimits`.
const connectionSettings = [
  SettingDef.number(
    'connections.test_seconds',
    group: SettingGroup.ordinary,
    defaultValue: 10,
    min: 1,
    max: 120,
    description: 'Seconds to wait for a server when testing a connection.',
  ),
  SettingDef.number(
    'connections.answer_kb',
    group: SettingGroup.ordinary,
    defaultValue: 1024,
    min: 16,
    max: 16384,
    description: 'Largest model list answer to read, in KB.',
  ),
  SettingDef.toggle(
    'connections.local_any_host',
    group: SettingGroup.safety,
    defaultValue: false,
    description:
        'Let a local engine connection reach another computer. Local engines '
        'have no password, so this is off: a local connection only talks to '
        'this machine. One at a public address counts as a service on the '
        'internet: it needs a price and a spending limit.',
  ),
];

/// Saving and the settings log (stage 1f).
const fileSettings = [
  SettingDef.toggle(
    'files.autosave',
    group: SettingGroup.ordinary,
    defaultValue: true,
    description:
        'Keep a recovery copy of unsaved work, offered back if the app '
        'closes without saving. Your own file is only written when you '
        'save.',
  ),
  SettingDef.number(
    'files.autosave_seconds',
    group: SettingGroup.ordinary,
    defaultValue: 30,
    min: 5,
    max: 600,
    description: 'Seconds after a change before the recovery copy is written.',
  ),
  SettingDef.number(
    'settings.log_entries',
    group: SettingGroup.ordinary,
    defaultValue: 500,
    min: 50,
    max: 10000,
    description: 'How many settings changes the change log keeps.',
  ),
];

/// The canvas view settings (stage 1b). Read them with `CanvasPrefs`.
const canvasSettings = [
  SettingDef.number(
    'canvas.nodes_width',
    group: SettingGroup.ordinary,
    defaultValue: 240,
    min: 160,
    max: 600,
    description:
        'Width of the Nodes list beside the canvas. Drag its edge to change '
        'it; double-click the edge for the normal width.',
  ),
  SettingDef.number(
    'canvas.plan_height',
    group: SettingGroup.ordinary,
    defaultValue: 180,
    min: 60,
    max: 800,
    description:
        'Most height a Builder\'s plan may take above the canvas. Drag its '
        'lower edge to change it; double-click the edge for the normal '
        'height.',
  ),
  SettingDef.number(
    'canvas.zoom_min',
    group: SettingGroup.ordinary,
    defaultValue: 10,
    min: 5,
    max: 100,
    description: 'Smallest zoom, in percent.',
  ),
  SettingDef.number(
    'canvas.zoom_max',
    group: SettingGroup.ordinary,
    defaultValue: 300,
    min: 100,
    max: 500,
    description: 'Largest zoom, in percent.',
  ),
  SettingDef.number(
    'canvas.zoom_step',
    group: SettingGroup.ordinary,
    defaultValue: 1.1,
    min: 1.01,
    max: 2.5,
    integer: false,
    description: 'How much one wheel notch or one + or - key press zooms.',
  ),
  SettingDef.number(
    'canvas.grid_spacing',
    group: SettingGroup.ordinary,
    defaultValue: 20,
    min: 4,
    max: 200,
    description: 'Canvas units between grid lines.',
  ),
  SettingDef.toggle(
    'canvas.snap_always',
    group: SettingGroup.ordinary,
    defaultValue: false,
    description:
        'Moved nodes always land on the grid. Off: hold Shift while '
        'dragging to snap.',
  ),
  SettingDef.number(
    'canvas.nodes_warning',
    group: SettingGroup.ordinary,
    defaultValue: 500,
    min: 10,
    max: 100000,
    description:
        'Show a note that the canvas may slow down above this many nodes.',
  ),
  SettingDef.number(
    'canvas.detail_zoom',
    group: SettingGroup.ordinary,
    defaultValue: 50,
    min: 0,
    max: 100,
    description:
        'Below this zoom, in percent, nodes are drawn as plain boxes with '
        'no text or controls, so big graphs stay smooth. 0 always draws '
        'full nodes.',
  ),
  SettingDef.number(
    'canvas.link_snap',
    group: SettingGroup.ordinary,
    defaultValue: 20,
    min: 0,
    max: 60,
    description:
        'A link you drag joins a fitting socket this many screen pixels '
        'away. 0 means you drop it on the socket dot itself.',
  ),
  SettingDef.toggle(
    'canvas.minimap',
    group: SettingGroup.ordinary,
    defaultValue: true,
    description:
        'Show a small map of the whole graph in a corner; click or drag '
        'on it to move the view.',
  ),
  SettingDef.choice(
    'canvas.drag_style',
    group: SettingGroup.ordinary,
    defaultValue: 'pan',
    choices: ['pan', 'select'],
    description:
        'pan: left drag on empty canvas pans and the wheel zooms. '
        'select: left drag draws a selection box, the wheel pans and '
        'Ctrl+wheel zooms, like design tools.',
  ),
];
