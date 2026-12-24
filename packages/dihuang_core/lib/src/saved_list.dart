import 'connection.dart' show fileHoldsKey;
import 'problem.dart';

/// Things a person has set up, such as connections, each with an id and kept
/// in one file of the app's data folder. Nothing is kept that has a problem.
abstract class SavedList<T extends Object> {
  SavedList({
    required String formatName,
    required int formatVersion,
    required this.listName,
    required this.one,
  }) : _format = formatName,
       _version = formatVersion;

  final String _format;
  final int _version;

  /// The field that holds the list, and what one of them is called.
  final String listName, one;

  String idOf(T item);
  Map<String, Object?> write(T item);
  (T?, List<GraphProblem>) read(Object? json);
  List<GraphProblem> check(T item, {required bool localAnyHost});

  final _items = <String, T>{};
  final _listeners = <void Function()>[];

  void addListener(void Function() listener) => _listeners.add(listener);
  void removeListener(void Function() listener) => _listeners.remove(listener);
  void _notify() {
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  List<T> get all => List.unmodifiable(_items.values);
  T? byId(String id) => _items[id];
  bool get isEmpty => _items.isEmpty;

  /// Adds [item]. Nothing changes when there are problems.
  List<GraphProblem> add(T item, {required bool localAnyHost}) {
    final id = idOf(item);
    if (_items.containsKey(id)) {
      return [
        GraphProblem(
          'id_taken',
          'Another $one already uses this id.',
          ids: [id],
        ),
      ];
    }
    return _put(id, item, localAnyHost);
  }

  /// Replaces the one with the same id. Nothing changes when there are
  /// problems.
  List<GraphProblem> change(T item, {required bool localAnyHost}) {
    final id = idOf(item);
    if (!_items.containsKey(id)) {
      return [
        GraphProblem('no_$one', 'There is no such $one.', ids: [id]),
      ];
    }
    return _put(id, item, localAnyHost);
  }

  List<GraphProblem> _put(String id, T item, bool localAnyHost) {
    final problems = check(item, localAnyHost: localAnyHost);
    if (problems.isNotEmpty) return problems;
    // What the file couldn't be read back with is refused now, while the
    // person can still mend it: at the next start it would just be gone.
    final json = write(item);
    if (json.entries.where((e) => fileHoldsKey({e.key: e.value})).firstOrNull
        case final held?) {
      return [
        GraphProblem(
          'key_in_file',
          'Not saved: "${held.key}" of this $one holds what looks like a key. '
              'Keys go under Key on the Connections page, never in a file.',
          ids: [id],
        ),
      ];
    }
    final (back, wrong) = read(json);
    if (back == null) return wrong;
    _items[id] = item;
    _notify();
    return const [];
  }

  /// False when there was no such one.
  bool remove(String id) {
    if (_items.remove(id) == null) return false;
    _notify();
    return true;
  }

  /// An unused id made from [from]: `local`, then `local-2`, `local-3`...
  String freeId(String from) {
    var base = from.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]+'), '-');
    base = base.replaceAll(RegExp(r'^[^a-z]+'), '');
    if (base.isEmpty) base = one;
    if (base.length > 56) base = base.substring(0, 56);
    if (!_items.containsKey(base)) return base;
    for (var n = 2; ; n++) {
      final id = '$base-$n';
      if (!_items.containsKey(id)) return id;
    }
  }

  Map<String, Object?> toJson() => {
    'format': _format,
    'version': _version,
    listName: [for (final i in _items.values) write(i)],
  };

  /// Replaces everything with [json]. One that can't be used is left out and
  /// its problems listed; a file of another kind loads nothing and changes
  /// nothing.
  List<GraphProblem> loadJson(Object? json) {
    if (json is! Map<String, Object?> || json['format'] != _format) {
      return [GraphProblem('bad_format', 'This is not a $listName file.')];
    }
    final version = json['version'];
    if (version is! int || version > _version) {
      return [
        GraphProblem(
          'newer_format',
          'This $listName file is from a newer version of the app.',
        ),
      ];
    }
    final list = json[listName];
    if (list is! List<Object?>) {
      return [GraphProblem('bad_format', 'The $listName file has no list.')];
    }
    final problems = <GraphProblem>[];
    final loaded = <String, T>{};
    for (final entry in list) {
      final (item, found) = read(entry);
      problems.addAll(found);
      if (item == null) continue;
      final id = idOf(item);
      if (loaded.containsKey(id)) {
        problems.add(
          GraphProblem(
            'id_taken',
            'Two $listName use the same id; the second was left out.',
            ids: [id],
          ),
        );
        continue;
      }
      loaded[id] = item;
    }
    _items
      ..clear()
      ..addAll(loaded);
    _notify();
    return problems;
  }
}
