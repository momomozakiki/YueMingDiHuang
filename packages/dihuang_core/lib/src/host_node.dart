import 'chat.dart' show StopSignal;
import 'connection.dart' show DataLabel;
import 'node_type.dart';

/// What a host node gets when a run reaches it.
class HostNodeCall {
  const HostNodeCall({
    required this.nodeId,
    required this.inputs,
    required this.settings,
    required this.inputLabel,
    required this.progress,
    this.stop,
  });

  /// The node's id in the whole file ("n5/n2" inside Subgraph n5).
  final String nodeId;

  /// The text linked into each input, by input key; '' when nothing is
  /// linked.
  final Map<String, String> inputs;

  /// The node's settings, with the type's defaults filled in.
  final Map<String, Object?> settings;

  /// The highest data label of the text linked in.
  final DataLabel inputLabel;

  /// Shows a short line on the node while it works, such as "Reading…".
  final void Function(String message) progress;

  /// Set when the owner presses Stop; a long job should check it.
  final StopSignal? stop;
}

/// What a host node gives back.
class HostNodeResult {
  /// The node worked: [outputs] by output key. [label] says how private the
  /// text it brought in is; null leaves it unlabelled, which counts as the
  /// "runs.unlabelled_label" setting (private unless changed).
  const HostNodeResult(this.outputs, {this.label, this.message = ''})
    : error = null;

  /// The node failed; [error] is a plain sentence that it shows.
  const HostNodeResult.failed(String this.error)
    : outputs = const {},
      label = null,
      message = '';

  final Map<String, String> outputs;
  final DataLabel? label;
  final String? error;

  /// A short note shown on the node when it is done.
  final String message;

  bool get ok => error == null;
}

/// Runs one host node.
typedef HostNodeRun = Future<HostNodeResult> Function(HostNodeCall call);

/// A node type the host app adds, such as one of its tools, with the code
/// that runs it. The canvas shows it like any other node, and a run calls
/// [run] when it reaches one.
class HostNode {
  const HostNode(this.type, this.run);

  final NodeType type;
  final HostNodeRun run;
}

/// The higher of [a] and [b].
DataLabel higherLabel(DataLabel a, DataLabel b) => a.index >= b.index ? a : b;

/// The marker that stands in for text a connection may not get. It carries
/// the label only, like the host app's (Yueming) redaction marker.
String redactionMarker(DataLabel label) => '[redacted: ${label.name}]';
