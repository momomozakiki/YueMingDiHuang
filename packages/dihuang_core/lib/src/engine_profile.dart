import 'connection.dart';
import 'model_setting.dart';
import 'price.dart';

/// What the app knows about one kind of server beyond the connection: where
/// to ask for the account balance and what a model can do, how to chat with
/// it, and the settings its models take. Data from the
/// app's presets, so no engine is named here. A connection without a profile
/// works as before.
class EngineProfile {
  const EngineProfile({
    required this.engine,
    this.balance,
    this.about,
    this.chat,
    this.settings = const [],
    this.noEffect = const [],
    this.note = '',
    this.prices,
    this.startLimit,
  });

  /// The [Connection.engine] this belongs to.
  final String engine;
  final BalanceSpec? balance;
  final AboutModelSpec? about;

  /// The engine's own chat address, for one that takes more there than in
  /// the OpenAI style; null uses [Connection.chatPath].
  final JsonLinesChat? chat;

  /// The settings its models take, in the order the page shows them.
  final List<ModelSetting> settings;
  final List<NoEffectRule> noEffect;

  /// A line for a person about what can't be set here.
  final String note;

  /// What its models cost, for a service that charges and says so.
  final PriceList? prices;

  /// The spending limit until the person sets one, in nano.
  final int? startLimit;

  /// What a new connection starts with.
  Map<String, Object> get starts => {for (final s in settings) s.id: ?s.start};

  ModelSetting? setting(String id) {
    for (final s in settings) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// The first model setting of [c] that can't be sent, in one sentence.
  String? problem(Connection c) {
    for (final s in settings) {
      final p = s.problem(c.modelSettings[s.id]);
      if (p != null) return '${c.name}, ${s.label}: $p';
    }
    return null;
  }

  /// Why setting [id] of [c] does nothing now, or null when it works.
  String? noEffectOf(Connection c, String id) {
    for (final r in noEffect) {
      if (r.setting == id && r.applies(c)) return r.say;
    }
    return null;
  }

  /// Adds the model settings of [c] to a request. The longest reply is
  /// always sent, as [longestReply]; a setting left empty is not.
  void addTo(Map<String, Object?> body, Connection c, int longestReply) {
    putAt(body, setting(longestReplyId)?.at ?? 'max_tokens', longestReply);
    for (final s in settings) {
      final v = c.modelSettings[s.id];
      if (v == null || s.id == longestReplyId) continue;
      if (s.kind == ModelSettingKind.choice) {
        for (final o in s.options) {
          if (o.value == v) mergeInto(body, o.send);
        }
      } else {
        putAt(body, s.at, v);
      }
    }
  }

  /// Reads a profile, or gives null and why not.
  static (EngineProfile?, String?) fromJson(Object? json) {
    if (json is! Map<String, Object?> || json['engine'] is! String) {
      return (null, 'A profile needs an "engine".');
    }
    Map<String, String>? part(String key, List<String> fields) {
      final v = json[key];
      if (v is! Map<String, Object?>) return null;
      final out = <String, String>{};
      for (final f in fields) {
        final t = v[f];
        if (t is! String || t.isEmpty) return null;
        out[f] = t;
      }
      return ModelListSpec.isPath(out['path']!) ? out : null;
    }

    final b = part('balance', [
      'path',
      'list',
      'currency',
      'amount',
      'available',
    ]);
    final a = part('about', ['path', 'model', 'abilities']);
    final l = part('chat', ['path']);
    List<T>? all<T>(String key, T? Function(Object? json) read) {
      final list = json[key] ?? const <Object?>[];
      if (list is! List<Object?>) return null;
      final out = [for (final x in list) ?read(x)];
      return out.length == list.length ? out : null;
    }

    final settings = all('settings', ModelSetting.fromJson);
    final noEffect = all('no_effect', NoEffectRule.fromJson);
    final prices = PriceList.fromJson(json['prices']);
    final startLimit = switch (json['start_limit']) {
      final String s => readAmount(s),
      _ => null,
    };
    if ((json['balance'] != null && b == null) ||
        (json['prices'] != null && prices == null) ||
        (json['start_limit'] != null && startLimit == null) ||
        (json['about'] != null && a == null) ||
        (json['chat'] != null && l == null) ||
        settings == null ||
        noEffect == null ||
        {for (final s in settings) s.id}.length != settings.length) {
      return (null, 'The profile of ${json['engine']} has a wrong part.');
    }
    return (
      EngineProfile(
        engine: json['engine'] as String,
        balance: b == null
            ? null
            : BalanceSpec(
                path: b['path']!,
                list: b['list']!,
                currency: b['currency']!,
                amount: b['amount']!,
                available: b['available']!,
              ),
        about: a == null
            ? null
            : AboutModelSpec(
                path: a['path']!,
                model: a['model']!,
                abilities: a['abilities']!,
              ),
        chat: l == null ? null : JsonLinesChat(l['path']!),
        settings: settings,
        noEffect: noEffect,
        note: json['note'] is String ? json['note'] as String : '',
        prices: prices,
        startLimit: startLimit,
      ),
      null,
    );
  }
}

/// Where a service tells the account's balance: `GET path`, then for each
/// item of [list] its [currency] and [amount]; [available] false means that
/// it is too low to send anything.
class BalanceSpec {
  const BalanceSpec({
    required this.path,
    required this.list,
    required this.currency,
    required this.amount,
    required this.available,
  });
  final String path, list, currency, amount, available;
}

/// Where a server tells what one model can do: `POST path` with the model's
/// name in [model]; the answer lists words in [abilities].
class AboutModelSpec {
  const AboutModelSpec({
    required this.path,
    required this.model,
    required this.abilities,
  });
  final String path, model, abilities;
}

/// A chat address that answers with one JSON object on each line, each with
/// a piece of the `message`, and the last with `done` true, the reason and
/// the token counts. Tool calls carry their arguments as an object.
class JsonLinesChat {
  const JsonLinesChat(this.path);
  final String path;
}
