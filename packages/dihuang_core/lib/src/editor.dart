import 'dart:async';

import 'author.dart';
import 'commands.dart';
import 'graph.dart';
import 'node_type.dart';
import 'problem.dart';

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
  });

  final int sequence;
  final GraphEventKind kind;
  final Author author;
  final String label;

  /// The commands that were applied, in their JSON form.
  final List<Map<String, Object?>> commands;

  /// Every node and link id the change touched.
  final List<String> touched;

  Map<String, Object?> toJson() => {
    'sequence': sequence,
    'kind': kind.name,
    'author': author.toJson(),
    'label': label,
    'commands': commands,
    'touched': touched,
  };
}

class _Step {
  _Step(this.label, this.author, this.undo);
  final String label;
  final Author author;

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
    final run = _run(commands);
    if (run.problems.isNotEmpty) {
      return EditResult._(run.problems, const [], null);
    }
    _undo.add(_Step(label ?? _labelFor(commands), author, run.inverse));
    _redo.clear();
    _trim();
    final event = _emit(
      GraphEventKind.edit,
      author,
      _undo.last.label,
      commands,
      run.touched,
    );
    return EditResult._(const [], run.created, event);
  }

  /// Applies one command (a batch of one).
  EditResult applyOne(
    GraphCommand command, {
    Author author = Author.owner,
    String? label,
  }) => apply([command], author: author, label: label);

  /// Reverses the last step. Returns null when there is nothing to undo.
  GraphEvent? undo({Author author = Author.owner}) =>
      _move(_undo, _redo, GraphEventKind.undo, author);

  /// Applies the last undone step again. Null when there is nothing to redo.
  GraphEvent? redo({Author author = Author.owner}) =>
      _move(_redo, _undo, GraphEventKind.redo, author);

  GraphEvent? _move(
    List<_Step> from,
    List<_Step> to,
    GraphEventKind kind,
    Author author,
  ) {
    if (from.isEmpty) return null;
    final step = from.removeLast();
    final commands = step.undo;
    final run = _run(commands);
    if (run.problems.isNotEmpty) {
      // Can only happen if the graph was changed outside the editor.
      throw StateError('could not ${kind.name}: ${run.problems.join('; ')}');
    }
    step.undo = run.inverse;
    to.add(step);
    return _emit(kind, author, step.label, commands, run.touched);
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
    List<String> touched,
  ) {
    final event = GraphEvent(
      sequence: ++_sequence,
      kind: kind,
      author: author,
      label: label,
      commands: [for (final c in commands) c.toJson()],
      touched: touched,
    );
    _events.add(event);
    return event;
  }

  static String _labelFor(List<GraphCommand> commands) =>
      commands.length == 1 ? commands.single.op : '${commands.length} changes';

  Future<void> close() => _events.close();
}
