import 'dart:io' show Platform;

import 'connection.dart';
import 'engine_profile.dart';
import 'json_call.dart';
import 'key.dart';
import 'model_list.dart';

/// What testing a connection found. A test asks only for lists and facts: it
/// never sends a prompt, so it costs nothing.
class ConnectionReport {
  const ConnectionReport({
    required this.models,
    this.balance,
    this.balanceProblem,
    this.abilities,
    this.usedKey = false,
  });

  ConnectionReport.failed(String code, String message)
    : this(models: ModelListResult.failed(code, message));

  /// The models and what the server says of each, or the problem that ended
  /// the test.
  final ModelListResult models;

  /// The account's balance, when the service tells it.
  final AccountBalance? balance;

  /// Why the balance couldn't be read; the connection still works.
  final String? balanceProblem;

  /// What the picked model can do, such as `tools`, when the server says.
  final List<String>? abilities;

  /// Whether a key was sent and accepted.
  final bool usedKey;

  bool get ok => models.ok;
  String? get code => models.code;
  String? get message => models.message;
}

/// An account's balance as the service wrote it: amounts by currency code.
class AccountBalance {
  const AccountBalance(this.amounts, {required this.enough});
  final Map<String, String> amounts;

  /// False when the service says that it's too low to send anything.
  final bool enough;
}

/// Tests [c]: reaches the server, has it accept the key, lists the models,
/// and with a [profile] reads the balance and what the picked model can do.
Future<ConnectionReport> testConnection(
  Connection c, {
  ConnectionLimits limits = const ConnectionLimits(),
  ReadEnvironment? readEnvironment,
  ReadStoredKey? storedKey,
  EngineProfile? profile,
}) async {
  // The key is read once, so every part of the test uses the same one.
  final problems = c.check(localAnyHost: limits.localAnyHost);
  if (!c.enabled) return ConnectionReport.failed('off', offMessage(c));
  if (problems.isNotEmpty) {
    return ConnectionReport.failed(problems.first.code, problems.first.message);
  }
  final found = await findKey(
    c,
    readEnvironment: readEnvironment ?? (name) => Platform.environment[name],
    storedKey: storedKey,
  );
  if (found.code != null) {
    return ConnectionReport.failed(found.code!, found.message!);
  }
  final list = await askJson(
    c,
    path: c.models.path,
    key: found.key,
    limits: limits,
    what: 'model list',
  );
  final models = modelListFrom(list, c);
  if (!models.ok) return ConnectionReport(models: models);

  AccountBalance? balance;
  String? balanceProblem;
  final b = profile?.balance;
  if (b != null) {
    final a = await askJson(
      c,
      path: b.path,
      key: found.key,
      limits: limits,
      what: 'account balance',
    );
    balance = a.ok ? _balance(a.json, b) : null;
    if (balance == null) {
      balanceProblem = a.ok
          ? 'The service didn\'t tell the balance in a way this app reads.'
          : a.message;
    }
  }
  List<String>? abilities;
  final about = profile?.about;
  if (about != null && models.models.contains(c.model)) {
    final a = await askJson(
      c,
      path: about.path,
      key: found.key,
      limits: limits,
      what: 'model description',
      body: {about.model: c.model},
    );
    if (a.json case final Map<String, Object?> m) {
      if (m[about.abilities] case final List<Object?> l) {
        abilities = [
          for (final x in l)
            if (x is String && x.length <= 40) x,
        ];
      }
    }
  }
  return ConnectionReport(
    models: models,
    balance: balance,
    balanceProblem: balanceProblem,
    abilities: abilities,
    usedKey: found.key != null,
  );
}

final _money = RegExp(r'^-?\d{1,12}(\.\d{1,12})?$');
final _currency = RegExp(r'^[A-Z]{3}$');

AccountBalance? _balance(Object? json, BalanceSpec spec) {
  if (json is! Map<String, Object?>) return null;
  final list = json[spec.list];
  if (list is! List<Object?>) return null;
  final amounts = <String, String>{};
  for (final item in list) {
    if (item is! Map<String, Object?>) continue;
    final cur = item[spec.currency], n = item[spec.amount];
    final text = n is num ? '$n' : n;
    if (cur is String &&
        text is String &&
        _currency.hasMatch(cur) &&
        _money.hasMatch(text)) {
      amounts[cur] = text;
    }
  }
  if (amounts.isEmpty) return null;
  return AccountBalance(amounts, enough: json[spec.available] != false);
}
