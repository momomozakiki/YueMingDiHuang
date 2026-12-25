import 'dart:convert';

import 'editor.dart';
import 'graph_file.dart';
import 'node_json.dart';
import 'node_type.dart';
import 'problem.dart';

/// A graph being edited and the file it belongs to: its path (null until
/// first saved) and whether it has changes that are not saved.
class GraphDocument {
  GraphDocument(this.editor, {this.path}) : _saved = editor.sequence;

  /// A document with changes that were never saved, such as one brought
  /// back from a recovery copy.
  GraphDocument.unsaved(this.editor, {this.path}) : _saved = -1;

  final GraphEditor editor;
  String? path;
  int _saved;

  /// True after any change since the last save or open, undo included.
  bool get dirty => editor.sequence != _saved;

  /// The file name without folders, or "Untitled".
  String get name {
    final p = path;
    if (p == null || p.isEmpty) return 'Untitled';
    return p.split(RegExp(r'[\\/]')).last;
  }

  /// The text to write to the file.
  String text() => graphToText(editor.graph);

  /// Call after writing [text] to [to]: the document is clean again. With the
  /// editor's [sequence] from when [text] was made, a change made while it was
  /// written still counts as not saved.
  void markSaved(String to, {int? sequence}) {
    path = to;
    _saved = sequence ?? editor.sequence;
  }
}

/// The recovery copy kept while there are unsaved changes.
const recoveryFormatName = 'yueming_dihuang.recovery';
const recoveryFormatVersion = 1;

/// The recovery copy of [doc]: the graph, the file it belongs to and when.
String recoveryText(GraphDocument doc, DateTime at) =>
    const JsonEncoder.withIndent('  ').convert({
      'format': recoveryFormatName,
      'version': recoveryFormatVersion,
      'path': doc.path,
      'saved_at': at.toUtc().toIso8601String(),
      'graph': graphToJson(doc.editor.graph),
    });

/// A recovery copy read back.
class Recovery {
  const Recovery(this.path, this.at, this.load);

  /// The file the work belonged to, or null for an untitled graph.
  final String? path;
  final DateTime at;
  final LoadResult load;
}

/// Reads a recovery copy; null when [text] isn't one.
Recovery? readRecovery(String? text, NodeTypeRegistry types) {
  if (text == null) return null;
  Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (json is! Map || json['format'] != recoveryFormatName) return null;
  final graph = json['graph'];
  final at = DateTime.tryParse('${json['saved_at']}');
  if (graph is! Map || at == null || nestsTooDeep(graph)) return null;
  try {
    return Recovery(
      json['path'] as String?,
      at,
      graphFromJson(graph.cast<String, Object?>(), types),
    );
  } on GraphFormatException {
    return null;
  }
}
