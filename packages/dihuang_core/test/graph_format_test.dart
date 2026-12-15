import 'package:dihuang_core/dihuang_core.dart';
import 'package:test/test.dart';

void main() {
  test('graph files carry a fixed format name and start at version 1', () {
    expect(graphFormatName, 'yueming_dihuang.graph');
    expect(graphFormatVersion, 1);
  });
}
