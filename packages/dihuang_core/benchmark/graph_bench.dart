// Measures the work that grows with the number of links: opening a file,
// undoing a large delete and planning a run. Run it with
//   dart run benchmark/graph_bench.dart
// It prints milliseconds per size, median of 5 rounds.
import 'package:dihuang_core/dihuang_core.dart';

NodeTypeRegistry _types() => NodeTypeRegistry()
  ..register(
    NodeType(
      typeId: 'bench.log',
      title: 'Log',
      inputs: const [SocketSpec('in', anySocketType)],
      outputs: const [SocketSpec('out', anySocketType)],
    ),
  );

/// A chain of [n] nodes: n0 -> n1 -> ... with n - 1 links.
Map<String, Object?> chain(int n) => {
  'format': graphFormatName,
  'version': graphFormatVersion,
  'id': 'gbench00001',
  'next': {'node': n + 1, 'link': n + 1},
  'nodes': [
    for (var i = 0; i < n; i++)
      {
        'id': 'n$i',
        'type': 'bench.log',
        'typeVersion': 1,
        'pos': [i * 10, 0],
      },
  ],
  'links': [
    for (var i = 1; i < n; i++)
      {
        'id': 'l$i',
        'from': ['n${i - 1}', 'out'],
        'to': ['n$i', 'in'],
      },
  ],
};

double _median(List<double> xs) => (xs..sort())[xs.length ~/ 2];

/// Median milliseconds of 5 rounds; [setUp] runs before each round and
/// is not timed.
double time(void Function() f, {Object? Function()? setUp}) {
  final rounds = <double>[];
  for (var r = 0; r < 5; r++) {
    setUp?.call();
    final sw = Stopwatch()..start();
    f();
    rounds.add(sw.elapsedMicroseconds / 1000);
  }
  return _median(rounds);
}

void main() {
  final types = _types();
  print('nodes\topen_ms\tundo_delete_half_ms');
  for (final n in [500, 1000, 2000, 4000, 8000]) {
    final json = chain(n);
    final open = time(() => graphFromJson(json, types));
    late GraphEditor e;
    final undo = time(
      () => e.undo(),
      setUp: () {
        e = GraphEditor(graphFromJson(json, types).graph, types);
        // Delete the second half: its links come back on undo while the
        // first half's links are still there.
        e.applyOne(
          RemoveItems(nodes: [for (var i = n ~/ 2; i < n; i++) 'n$i']),
        );
        return null;
      },
    );
    print('$n\t${open.toStringAsFixed(1)}\t${undo.toStringAsFixed(1)}');
  }
}
