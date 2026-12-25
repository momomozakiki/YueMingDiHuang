import 'dart:convert';

/// How many levels JSON from a model may have. Far more than any tool takes,
/// and few enough to go through, and write again, by functions that call
/// themselves for each level.
const jsonLevelsMost = 100;

/// Reads [text] as JSON. Throws a [FormatException] when it isn't, or when it
/// has more than [jsonLevelsMost] levels: a model may write thousands, and
/// going through those ends the app's stack.
Object? decodeShallow(String text) {
  final json = jsonDecode(text);
  return isShallow(json)
      ? json
      : throw const FormatException('nested too deeply');
}

/// True when [json] has at most [levels] levels.
bool isShallow(Object? json, [int levels = jsonLevelsMost]) => switch (json) {
  Map() || List() when levels == 0 => false,
  final Map<Object?, Object?> m => m.values.every(
    (v) => isShallow(v, levels - 1),
  ),
  final List<Object?> l => l.every((v) => isShallow(v, levels - 1)),
  _ => true,
};
