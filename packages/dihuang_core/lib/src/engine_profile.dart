import 'connection.dart';

/// What the app knows about one kind of server beyond the connection: where
/// to ask for the account balance and what a model can do. Data from the
/// app's presets, so no engine is named here. A connection without a profile
/// works as before.
class EngineProfile {
  const EngineProfile({required this.engine, this.balance, this.about});

  /// The [Connection.engine] this belongs to.
  final String engine;
  final BalanceSpec? balance;
  final AboutModelSpec? about;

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
    if ((json['balance'] != null && b == null) ||
        (json['about'] != null && a == null)) {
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
