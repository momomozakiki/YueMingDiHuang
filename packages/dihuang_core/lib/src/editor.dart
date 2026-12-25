import 'dart:async';

import 'author.dart';
import 'commands.dart';
import 'graph.dart';
import 'graph_file.dart';
import 'node_json.dart';
import 'node_type.dart';
import 'problem.dart';
import 'subgraph.dart';
import 'ticks.dart';
import 'writers.dart';

/// Undo history limits (docs/settings.md: "Undo history").
const undoHistoryDefault = 200, undoHistoryMin = 20, undoHistoryMax = 2000;

/// What happened when a batch was tried.
class EditResult {
  const EditResult._(this.problems, this.created, this.event);

  /// Empty when the batch was applied.
  final List<GraphProblem> problems;

  /// Ids the batch made, in order (new nodes and links).
  final List<String> created;

  /// The event sent for this change; null when nothing changed.
  final GraphEvent? event;

  bool get applied => problems.isEmpty;
}

enum GraphEventKind { edit, undo, redo }

/// Sent on [GraphEditor.events] after every change. [sequence] counts up by
/// one per change and never repeats while the editor lives, so a listener
/// (canvas, dashboard, MCP client) can tell if it missed one.
class GraphEvent {
  const GraphEvent({
    required this.sequence,
    required this.kind,
    required this.author,
    required this.label,
    required this.commands,
    required this.touched,
    this.path = const [],
    this.inside = const [],
  });

  final int sequence;
  final GraphEventKind kind;
  final Author author;
  final String label;

  /// The commands that were asked for or, for undo and redo, applied, in their
  /// JSON form. The marks of who wrote what, which the editor adds to an
  /// agent's edit, aren't here: applying these for the same [author] makes them
  /// again.
  final List<Map<String, Object?>> commands;

  /// Every node and link id the change touched.
  final List<String> touched;

  /// Where the change was made: the Subgraph node ids from the top when it
  /// was made inside one (through a [SubgraphEditor]), else empty.
  final List<String> path;

  /// The node and link ids the change touched at [path] (empty when [path]
  /// is), so a listener can show the nodes inside the subgraph and not
  /// only the Subgraph node.
  final List<String> inside;

  Map<String, Object?> toJson() => {
    'sequence': sequence,
    'kind': kind.name,
    'author': author.toJson(),
    'label': label,
    'commands': commands,
    'touched': touched,
    if (path.isNotEmpty) 'path': path,
    if (path.isNotEmpty) 'inside': inside,
  };
}

/// Where a change was made, kept with its undo step.
typedef _Where = ({List<String> path, List<String> inside});

class _Step {
  _Step(this.label, this.author, this.undo, this.where);
  final String label;
  final Author author;
  final _Where? where;

  /// Commands that reverse the step, in order.
  List<GraphCommand> undo;
}

/// The one way to change a graph. It applies batches of commands all or
/// nothing, keeps undo and redo, and sends an event for every change.
class GraphEditor {
  GraphEditor(this.graph, this.types, {int historyLimit = undoHistoryDefault})
    : _historyLimit = _checkLimit(historyLimit);

  final Graph graph;
  final NodeTypeRegistry types;

  final _undo = <_Step>[];
  final _redo = <_Step>[];
  final _events = StreamController<GraphEvent>.broadcast(sync: true);
  int _sequence = 0;
  int _historyLimit;

  /// Set by [SubgraphEditor] for the change it is making on this editor.
  _Where? _where;

  Stream<GraphEvent> get events => _events.stream;

  /// The sequence number of the last event sent (0 before any).
  int get sequence => _sequence;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  String? get undoLabel => _undo.isEmpty ? null : _undo.last.label;
  String? get redoLabel => _redo.isEmpty ? null : _redo.last.label;
  int get undoDepth => _undo.length;

  int get historyLimit => _historyLimit;

  /// Changes how many steps undo keeps. Lowering it drops the oldest steps.
  set historyLimit(int value) {
    _historyLimit = _checkLimit(value);
    _trim();
  }

  static int _checkLimit(int value) {
    if (value < undoHistoryMin || value > undoHistoryMax) {
      throw RangeError.range(
        value,
        undoHistoryMin,
        undoHistoryMax,
        'historyLimit',
      );
    }
    return value;
  }

  /// Applies [commands] as one step. If any command is refused, the ones
  /// already applied are reversed, the graph is left as it was and the
  /// problems come back. One undo reverses the whole batch.
  EditResult apply(
    List<GraphCommand> commands, {
    Author author = Author.owner,
    String? label,
  }) {
    if (commands.isEmpty) return const EditResult._([], [], null);
    // `SetSubgraph` checks itself. An undo puts back only what was fine once.
    if (commands.any((c) => c is RestoreItems && nestsTooDeep(c.argsJson()))) {
      return const EditResult._(
        [GraphProblem('bad_subgraph', graphTooDeepText)],
        [],
        null,
      );
    }
    final ticked = author.isAgent ? countTicks(graph) : null;
    final nodes = author.isAgent ? Map.of(graph.nodes) : null;
    final counters = (
      graph.nextNodeNumber,
      graph.nextLinkNumber,
      graph.nextGroupNumber,
    );
    final run = _run(commands);
    if (run.problems.isNotEmpty) {
      return EditResult._(run.problems, const [], null);
    }
    // Which tools an agent may use is the owner's to say, so an agent's edit
    // that ticks one is taken back, however it was wrapped. They are counted,
    // as a copy of a ticked box could serve another agent.
    EditResult refuse(List<GraphProblem> problems) {
      _takeBack(run.inverse);
      graph.rewindCounters(
        node: counters.$1,
        link: counters.$2,
        group: counters.$3,
      );
      return EditResult._(problems, const [], null);
    }

    if (ticked != null && moreTicks(ticked, countTicks(graph))) {
      return refuse(const [
        GraphProblem(
          'owner_only',
          'Only the owner can tick the tools of an MCP server, copy a node '
              'that has ticked tools, or move ticked tools to another '
              'server. Leave "tools" out and ask the owner to tick them.',
        ),
      ]);
    }
    final signed = nodes == null
        ? null
        : _run(signTexts(nodes, graph, types, author));
    // Only for a graph that the agent put somewhere new and that can't be read.
    if (signed != null && signed.problems.isNotEmpty) {
      return refuse(signed.problems);
    }
    _undo.add(
      _Step(label ?? _labelFor(commands), author, [
        ...?signed?.inverse,
        ...run.inverse,
      ], _where),
    );
    _redo.clear();
    _trim();
    final event = _emit(
      GraphEventKind.edit,
      author,
      _undo.last.label,
      commands,
      run.touched,
      _where,
    );
    return EditResult._(const [], run.created, event);
  }

  /// Applies one command (a batch of one).
  EditResult applyOne(
    GraphCommand command, {
    Author author = Author.owner,
    String? label,
  }) => apply([command], author: author, label: label);

  void _takeBack(List<GraphCommand> inverse) {
    final back = _run(inverse);
    if (back.problems.isNotEmpty) {
      throw StateError('rollback failed: ${back.problems.join('; ')}');
    }
  }

  /// Reverses the last step. Returns null when there is nothing to undo, or
  /// when an agent asks and it would tick a tool.
  GraphEvent? undo({Author author = Author.owner}) =>
      _move(_undo, _redo, GraphEventKind.undo, author);

  /// Applies the last undone step again. Null when there is nothing to redo,
  /// or when an agent asks and it would tick a tool.
  GraphEvent? redo({Author author = Author.owner}) =>
      _move(_redo, _undo, GraphEventKind.redo, author);

  GraphEvent? _move(
    List<_Step> from,
    List<_Step> to,
    GraphEventKind kind,
    Author author,
  ) {
    if (from.isEmpty) return null;
    final step = from.last;
    final commands = step.undo;
    final ticked = author.isAgent ? countTicks(graph) : null;
    final run = _run(commands);
    if (run.problems.isNotEmpty) {
      // Can only happen if the graph was changed outside the editor.
      throw StateError('could not ${kind.name}: ${run.problems.join('; ')}');
    }
    if (ticked != null && moreTicks(ticked, countTicks(graph))) {
      _takeBack(run.inverse);
      return null;
    }
    from.removeLast();
    step.undo = run.inverse;
    to.add(step);
    return _emit(kind, author, step.label, commands, run.touched, step.where);
  }

  ({
    List<GraphProblem> problems,
    List<GraphCommand> inverse,
    List<String> created,
    List<String> touched,
  })
  _run(List<GraphCommand> commands) {
    final done = <CommandOutcome>[];
    final nodeCounter = graph.nextNodeNumber,
        linkCounter = graph.nextLinkNumber,
        groupCounter = graph.nextGroupNumber;
    for (final c in commands) {
      final outcome = c.apply(graph, types);
      if (!outcome.applied) {
        for (final d in done.reversed) {
          for (final inv in d.inverse) {
            final back = inv.apply(graph, types);
            if (!back.applied) {
              throw StateError('rollback failed: ${back.problems.join('; ')}');
            }
          }
        }
        graph.rewindCounters(
          node: nodeCounter,
          link: linkCounter,
          group: groupCounter,
        );
        return (
          problems: outcome.problems,
          inverse: const [],
          created: const [],
          touched: const [],
        );
      }
      done.add(outcome);
    }
    return (
      problems: const [],
      inverse: [for (final d in done.reversed) ...d.inverse],
      created: [for (final d in done) ...d.created],
      touched: {for (final d in done) ...d.touched}.toList(),
    );
  }

  void _trim() {
    while (_undo.length > _historyLimit) {
      _undo.removeAt(0);
    }
  }

  GraphEvent _emit(
    GraphEventKind kind,
    Author author,
    String label,
    List<GraphCommand> commands,
    List<String> touched, [
    _Where? where,
  ]) {
    final event = GraphEvent(
      sequence: ++_sequence,
      kind: kind,
      author: author,
      label: label,
      commands: [for (final c in commands) c.toJson()],
      touched: touched,
      path: where?.path ?? const [],
      inside: where?.inside ?? const [],
    );
    _events.add(event);
    return event;
  }

  static String _labelFor(List<GraphCommand> commands) =>
      commands.length == 1 ? commands.single.op : '${commands.length} changes';

  Future<void> close() => _events.close();
}

/// Edits the graph inside a Subgraph node (or inside one inside that, as
/// [path] says) as if it were a graph of its own, so the canvas can show it.
///
/// Every change is made on the whole file through [root], as one
/// "set_subgraph" step on the outermost Subgraph node, so undo and redo
/// (which go to [root] too) work the same inside and out. When [root]
/// changes in any way, [graph] is read again from it and an event is sent.
/// When the path no longer leads to a Subgraph (it was removed, or undo
/// took it away), [open] turns false and [graph] stays as it last was.
class SubgraphEditor extends GraphEditor {
  SubgraphEditor(this.root, List<String> path)
    : path = List.unmodifiable(path),
      super(Graph(id: 'inner'), root.types) {
    if (path.isEmpty) throw ArgumentError('path is empty');
    _open = _read();
    _rootEvents = root.events.listen(_rootChanged);
  }

  /// The editor of the whole file.
  final GraphEditor root;

  /// Subgraph node ids from the top: ["n5"], or ["n5", "n2"] for n2 inside
  /// n5.
  final List<String> path;

  late StreamSubscription<GraphEvent> _rootEvents;
  bool _open = false;
  ({List<GraphCommand> commands, List<String> touched})? _mine;

  /// False once the path no longer leads to a Subgraph node.
  bool get open => _open;

  /// The graphs along [path]: the root's graph first, then each inside.
  List<Graph>? _levels() {
    final levels = <Graph>[root.graph];
    for (final id in path) {
      final n = levels.last.nodes[id];
      if (n == null || n.typeId != subgraphNodeTypeId) return null;
      levels.add(innerGraph(n, types));
    }
    return levels;
  }

  bool _read() {
    final levels = _levels();
    if (levels == null) return false;
    graph.replaceWith(levels.last);
    return true;
  }

  void _rootChanged(GraphEvent e) {
    _open = _read();
    final mine = _mine;
    _mine = null;
    _emit(
      e.kind,
      e.author,
      e.label,
      mine?.commands ?? const [],
      mine?.touched ?? [...graph.nodes.keys, ...graph.links.keys],
    );
  }

  @override
  bool get canUndo => root.canUndo;
  @override
  bool get canRedo => root.canRedo;
  @override
  String? get undoLabel => root.undoLabel;
  @override
  String? get redoLabel => root.redoLabel;
  @override
  int get undoDepth => root.undoDepth;

  @override
  EditResult apply(
    List<GraphCommand> commands, {
    Author author = Author.owner,
    String? label,
  }) {
    if (commands.isEmpty) return const EditResult._([], [], null);
    final levels = _levels();
    if (levels == null) {
      return EditResult._(
        [
          GraphProblem(
            'subgraph_gone',
            'Subgraph ${path.join('/')} is no longer there.',
            ids: [path.first],
          ),
        ],
        const [],
        null,
      );
    }
    // Make the change on a copy of the inside first.
    final copy = GraphEditor(
      graphFromJson(graphToJson(levels.last), types).graph,
      types,
    );
    final tried = copy.apply(commands, author: author, label: label);
    if (!tried.applied) return EditResult._(tried.problems, const [], null);
    // Then carry it outwards, one level at a time, so each level drops the
    // links to sockets the change took away.
    var inside = graphToJson(copy.graph);
    for (var i = path.length - 1; i >= 1; i--) {
      final level = GraphEditor(
        graphFromJson(graphToJson(levels[i]), types).graph,
        types,
      );
      final r = level.apply([SetSubgraph(path[i], inside)]);
      if (!r.applied) return EditResult._(r.problems, const [], null);
      inside = graphToJson(level.graph);
    }
    _mine = (commands: commands, touched: tried.event?.touched ?? const []);
    root._where = (path: path, inside: _mine!.touched);
    final done = root.apply(
      [SetSubgraph(path.first, inside)],
      author: author,
      label: label ?? tried.event?.label,
    );
    root._where = null;
    _mine = null;
    if (!done.applied) return EditResult._(done.problems, const [], null);
    return EditResult._(const [], tried.created, _lastEvent);
  }

  GraphEvent? _lastEvent;

  @override
  GraphEvent _emit(
    GraphEventKind kind,
    Author author,
    String label,
    List<GraphCommand> commands,
    List<String> touched, [
    _Where? where,
  ]) => _lastEvent = super._emit(kind, author, label, commands, touched, where);

  @override
  GraphEvent? undo({Author author = Author.owner}) {
    return root.undo(author: author) == null ? null : _lastEvent;
  }

  @override
  GraphEvent? redo({Author author = Author.owner}) {
    return root.redo(author: author) == null ? null : _lastEvent;
  }

  /// Stops following [root]. The root editor stays open.
  ///
  /// The cancel is not waited for: its future comes from the root zone, so
  /// awaiting it never ends under a test's fake clock (a Flutter widget
  /// test), and nothing needs it to have finished.
  @override
  Future<void> close() {
    unawaited(_rootEvents.cancel());
    return super.close();
  }
}
