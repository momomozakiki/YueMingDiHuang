import 'dart:convert';

import 'package:dihuang_core/dihuang_core.dart';
import 'package:flutter/services.dart';

/// The connection presets bundled with the app, in the order the
/// Connections page offers them. Keep in step with `pubspec.yaml`.
const connectionPresetFiles = [
  'presets/connections/deepseek.json',
  'presets/connections/ollama.json',
  'presets/connections/sglang.json',
];

/// What the app knows about each kind of server: the settings its models take
/// and where each goes in a request, where it tells the account's balance,
/// and so on. Keep in step with `pubspec.yaml`.
const engineProfileFiles = [
  'presets/engines/deepseek.json',
  'presets/engines/ollama.json',
  'presets/engines/sglang.json',
  'presets/engines/other.json',
];

/// The profiles by engine. One that can't be read is left out: its
/// connections still work, with less said about them.
Future<Map<String, EngineProfile>> loadEngineProfiles(
  AssetBundle bundle,
) async {
  final out = <String, EngineProfile>{};
  for (final file in engineProfileFiles) {
    try {
      final (p, _) = EngineProfile.fromJson(
        jsonDecode(await bundle.loadString(file)),
      );
      if (p != null) out[p.engine] = p;
    } on Object {
      // Left out.
    }
  }
  return out;
}

/// The MCP servers the app knows, in the order the Connections page offers
/// them; the last is any other one. Keep in step with `pubspec.yaml`.
const serverPresetFiles = [
  'presets/servers/context7.json',
  'presets/servers/github.json',
  'presets/servers/files.json',
  'presets/servers/web.json',
  'presets/servers/other.json',
];

/// The server presets by kind. One that can't be read is left out.
Future<Map<String, ServerPreset>> loadServerPresets(AssetBundle bundle) async {
  final out = <String, ServerPreset>{};
  for (final file in serverPresetFiles) {
    try {
      final p = ServerPreset.fromJson(
        jsonDecode(await bundle.loadString(file)),
      );
      if (p != null) out[p.server.kind] = p;
    } on Object {
      // Left out.
    }
  }
  return out;
}

/// The [Connection.engine] of a service added as "Other service".
const otherEngine = 'other';

/// A connection to any service in the OpenAI style at [address], or null
/// with why not. A path in the address, such as `/api/v1`, goes in front of
/// the chat and model list addresses, as services write it in their guides.
(Connection?, String?) otherService({
  required String id,
  required String name,
  required String address,
}) {
  final u = Uri.tryParse(address.trim());
  if (u == null || !u.hasScheme || u.host.isEmpty) {
    return (null, 'The address must look like https://api.example.com/v1.');
  }
  var path = u.path.replaceAll(RegExp(r'/+$'), '');
  for (final end in const ['/chat/completions', '/models']) {
    if (path.endsWith(end)) path = path.substring(0, path.length - end.length);
  }
  if (path.isEmpty) path = '/v1';
  final c = Connection(
    id: id,
    name: name.trim(),
    engine: otherEngine,
    hosted: true,
    baseUrl: address.trim().substring(
      0,
      address.trim().length -
          (u.path.length +
              (u.hasQuery ? u.query.length + 1 : 0) +
              (u.hasFragment ? u.fragment.length + 1 : 0)),
    ),
    models: ModelListSpec(path: '$path/models', list: 'data', id: 'id'),
    chatPath: '$path/chat/completions',
    keyStored: true,
  );
  if (u.hasQuery || u.hasFragment) {
    return (null, 'The address must not have a ? or # part.');
  }
  final problems = c.check(localAnyHost: false);
  return problems.isEmpty ? (c, null) : (null, problems.first.message);
}

/// The presets as connections. A preset that can't be read is left out and
/// its problems returned, so a broken file never stops the app.
Future<(List<Connection>, List<GraphProblem>)> loadConnectionPresets(
  AssetBundle bundle,
) async {
  final presets = <Connection>[];
  final problems = <GraphProblem>[];
  for (final file in connectionPresetFiles) {
    try {
      final (c, found) = Connection.fromJson(
        jsonDecode(await bundle.loadString(file)),
      );
      problems.addAll(found);
      if (c != null) presets.add(c);
    } on Object {
      problems.add(
        GraphProblem(
          'bad_preset',
          'A connection preset could not be read.',
          ids: [file],
        ),
      );
    }
  }
  return (presets, problems);
}
