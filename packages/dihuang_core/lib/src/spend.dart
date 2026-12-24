import 'dart:convert';
import 'dart:math';

import 'chat.dart';
import 'connection.dart';
import 'engine_profile.dart';
import 'model_list.dart' show ReadEnvironment;
import 'price.dart';
import 'run.dart' show ChatCall;
import 'usage.dart';

/// The file behind a [SpendGuard]. [next] gets every byte after the first
/// [from] and gives back what to add at the end, or null. Nobody else, not
/// even a second window of the app, reads or writes in between, and it is done
/// only once the text is safely on disk. False, without a call to [next],
/// when the file is shorter than [from].
typedef UsageFile = Future<bool> Function(
  int from,
  String? Function(List<int> more) next,
);

/// How one service stands against its limit, in nano.
class SpendState {
  const SpendState(this.counted, this.limit);
  final int counted;

  /// Null when none was ever set.
  final int? limit;

  /// True from 80% of the limit on.
  bool get near {
    final l = limit;
    return l != null && counted * 5 >= l * 4;
  }

  double get share {
    final l = limit;
    if (l == null) return 0;
    return l == 0 ? 1 : min(1, counted / l);
  }
}

/// Keeps what paid calls cost under a limit for each service. Before a call
/// the most it could cost is set aside, and the call isn't made when that
/// would pass the limit; afterwards what it did cost takes its place. All is
/// counted at the listed price, the higher one where it changes with the hour,
/// so the limit stops early and never late.
class SpendGuard {
  SpendGuard({
    required this._file,
    required this.profileOf,
    DateTime Function()? clock,
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final UsageFile _file;

  /// What the app knows of a connection's kind of server, once that is read.
  final Future<EngineProfile?> Function(Connection c) profileOf;
  final DateTime Function() _clock;
  final Random _random;

  UsageLog _log = UsageLog();
  int _end = 0;
  String? _problem;
  final _listeners = <void Function()>[];

  void addListener(void Function() listener) => _listeners.add(listener);
  void removeListener(void Function() listener) => _listeners.remove(listener);
  void _notify() {
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  // ---- what is known ----------------------------------------------------------

  /// Whose limit [c] counts for: all connections to a service the app knows
  /// share one, and any other service has one for its address.
  static String serviceOf(Connection c, EngineProfile? p) =>
      listed(c, p) == null ? c.origin : c.engine;

  /// The prices the app has for [c], or null when it has none for its address.
  static PriceList? listed(Connection c, EngineProfile? p) {
    final l = p?.prices;
    return l == null || l.host.isEmpty || c.uri?.host.toLowerCase() == l.host
        ? l
        : null;
  }

  /// The prices for [c]: the person's own before the app's.
  static PriceList? pricesOf(Connection c, EngineProfile? p) =>
      c.ownPrices?.models.containsKey(c.model) == true
      ? c.ownPrices
      : listed(c, p);

  /// Only a service on the internet costs money, also one that was added as a
  /// local engine.
  static bool costs(Connection c) => c.onInternet;

  Iterable<UsageCall> callsOf(String service) => _log.of(service);
  Iterable<UsageCall> callsOfChat(String chat) =>
      _log.calls.where((c) => c.place.chat == chat && chat.isNotEmpty);

  SpendState stateOf(Connection c, EngineProfile? p) {
    final s = serviceOf(c, p);
    final start = listed(c, p) == null ? null : p?.startLimit;
    return SpendState(_log.counted(s), _log.limitOf(s) ?? start);
  }

  /// Why the record can't be used, so that nothing paid is sent, or null.
  String? get problem => _problem;

  /// Reads the record; done at start, so the pages show it.
  Future<void> load() async {
    await _turn(() => null);
    _notify();
  }

  // ---- the limit --------------------------------------------------------------

  /// Sets the limit of the service behind [c]. Gives back why not, or null.
  Future<String?> setLimit(Connection c, EngineProfile? p, int nano) async {
    final wrong = await _turn(
      () => UsageLog.limitLine(_clock(), serviceOf(c, p), nano),
    );
    _notify();
    return wrong;
  }

  /// The most [request] to [c] can cost, in nano. A token is at least one
  /// byte, so the request has at most as many as it has bytes, and a little
  /// for what the server puts around it.
  static int mostFor(
    Connection c,
    ChatRequest request,
    EngineProfile? p,
    ModelPrice price,
  ) {
    final bytes = utf8.encode(jsonEncode(chatBody(c, request, p))).length;
    return price.most(
      input:
          bytes +
          256 +
          16 * request.messages.length +
          (request.tools.isEmpty ? 0 : 1024),
      output: request.maxTokens,
    );
  }

  /// Why [request] can't be sent now, or null. Nothing is set aside.
  Future<String?> refusal(Connection c, ChatRequest request) async {
    if (!costs(c)) return null;
    final p = await profileOf(c);
    final wrong = await _turn(() => null);
    if (wrong != null) return wrong;
    return _refusal(c, request, p).$1;
  }

  /// Why nothing at all can be sent to [c] now, however short, or null. For a
  /// question that is asked before it is known what will be sent.
  String? blocked(Connection c, EngineProfile? p) => !costs(c)
      ? null
      : _problem ??
            _refusal(c, const ChatRequest(messages: [], maxTokens: 1), p).$1;

  (String?, int) _refusal(Connection c, ChatRequest request, EngineProfile? p) {
    final price = pricesOf(c, p)?.models[c.model];
    if (price == null) {
      return (
        'There is no price for ${c.model}, so its cost can\'t be counted and '
            'nothing was sent. Type its price under Usage and limit on the '
            'Connections page.',
        0,
      );
    }
    final state = stateOf(c, p);
    final limit = state.limit;
    if (limit == null) {
      return (
        '${c.name} has no spending limit yet, so nothing was sent. Set one '
            'under Usage and limit on the Connections page.',
        0,
      );
    }
    final most = mostFor(c, request, p, price);
    if (state.counted + most > limit) {
      return (
        'Not sent: it could cost up to ${showMoney(most)}, and '
            '${showMoney(state.counted)} of your ${showMoney(limit)} limit for '
            '${c.name} is already counted. You can raise the limit on the '
            'Connections page.',
        most,
      );
    }
    return (null, most);
  }

  // ---- calls ------------------------------------------------------------------

  /// [chat] under the limits. Every try is set aside on its own, because the
  /// service may charge for each.
  ChatCall guard(ChatCall chat, UsagePlace Function() place) =>
      (
        Connection c,
        ChatRequest request, {
        ChatLimits limits = const ChatLimits(),
        ReadEnvironment? readEnvironment,
        void Function(ChatPiece piece)? onPiece,
        StopSignal? stop,
      }) async {
        Future<ChatResult> go() => chat(
          c,
          request,
          limits: limits,
          readEnvironment: readEnvironment,
          onPiece: onPiece,
          stop: stop,
        );
        if (!costs(c)) return go();
        final p = await profileOf(c);
        final id = _newId();
        String? refused;
        final wrong = await _turn(() {
          final (no, most) = _refusal(c, request, p);
          if ((refused = no) != null) return null;
          return UsageLog.holdLine(
            UsageCall(
              id: id,
              at: _clock(),
              service: serviceOf(c, p),
              model: c.model,
              place: place(),
              held: most,
            ),
          );
        });
        final no = wrong ?? refused;
        if (no != null) {
          return ChatResult.failed('spending_limit', no, notCharged: true);
        }
        _notify();
        // When this breaks, what was set aside stays counted.
        final r = await go();
        await _settle(id, c, p, r);
        _notify();
        return r;
      };

  Future<void> _settle(
    String id,
    Connection c,
    EngineProfile? p,
    ChatResult r,
  ) => _turn(() {
    final now = _clock();
    final began = _log.callOf(id)?.at;
    // The record was taken away meanwhile, with what was set aside.
    if (began == null) return null;
    if (r.notCharged) return UsageLog.freeLine(now, id);
    final (sent, written) = (r.counts.input, r.counts.output);
    int? at(ModelPrice? price) =>
        price == null || sent == null || written == null
        ? null
        : price.cost(
            input: sent,
            output: written,
            cached: r.counts.cached ?? 0,
          );
    final prices = pricesOf(c, p);
    final cost = at(prices?.models[c.model]);
    final likely = at(prices?.likely(c.model, began));
    return UsageLog.doneLine(
      now,
      id,
      status: r.ok ? 'ok' : r.code!,
      counts: r.counts,
      cost: cost,
      likely: likely == cost ? null : likely,
    );
  });

  String _newId() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  // ---- the file ---------------------------------------------------------------

  Future<void> _last = Future.value();

  /// Reads what others added, then adds the line [write] gives, one turn at a
  /// time. Gives back why it couldn't, or null.
  Future<String?> _turn(String? Function() write) {
    final turn = _last.then((_) => _turnNow(write));
    _last = turn;
    return turn;
  }

  Future<String?> _turnNow(String? Function() write) async {
    try {
      if (!await _file(_end, (more) => _next(more, write))) {
        // Someone took the file away or put another in its place.
        _log = UsageLog();
        _end = 0;
        await _file(0, (more) => _next(more, write));
      }
      _problem = _log.problem == null
          ? null
          : 'The record of what was spent can\'t be used: ${_log.problem}. '
                'So nothing paid is sent. Look at usage.jsonl in the app\'s '
                'folder.';
    } on Object {
      // What is on disk counts, not what was going to be.
      _log = UsageLog();
      _end = 0;
      try {
        await _file(0, (more) => _next(more, () => null));
      } on Object {
        // Read again at the next turn.
      }
      _problem =
          'The record of what was spent can\'t be read or written, so nothing '
          'paid is sent. Look at usage.jsonl in the app\'s folder.';
    }
    return _problem;
  }

  String? _next(List<int> more, String? Function() write) {
    // Only a crash leaves a line without its end.
    final whole = more.lastIndexOf(10) + 1;
    if (whole > 0) {
      _log.read(utf8.decode(more.sublist(0, whole), allowMalformed: true));
      _end += whole;
    }
    if (_log.problem != null) return null;
    final add = write();
    if (add == null) return null;
    final rest = more.length - whole;
    final mend =
        '${rest > 0 || !_log.whole ? '\n${UsageLog.cutOff}' : ''}'
        '${_log.isEmpty && rest == 0 ? UsageLog.header : ''}';
    // What is added is read back the same way as what others added.
    _log.read(
      '${utf8.decode(more.sublist(whole), allowMalformed: true)}$mend$add',
    );
    _end += rest + utf8.encode('$mend$add').length;
    return '$mend$add';
  }
}
