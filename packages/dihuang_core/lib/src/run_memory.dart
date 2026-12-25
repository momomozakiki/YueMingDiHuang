import 'connection.dart' show DataLabel;
import 'host_node.dart' show higherLabel;
import 'site.dart';

/// What one run remembers for its rules on websites. There is one for each
/// run, shared by all its agents and tool nodes, so that a second agent can't
/// ask again for what the owner refused the first. Nothing of it is kept
/// after the run.
class RunMemory {
  final _approved = <Site>{};
  final _noTo = <String>{};
  final _links = <String>{};
  final _services = <String>{};
  final _private = <String, DataLabel>{};
  final _boundTo = Map<Object, Site>.identity();
  final _stuck = Set<Object>.identity();
  Future<void> _last = Future.value();
  Site? _signedIn;
  int _noes = 0, _freeActions = 0;

  /// After this many noes the owner has said enough.
  static const noesMost = 3;

  /// More links than a run needs. One that is left out only asks more.
  static const _linksMost = 5000;

  /// Private text of which nobody wrote down where it came from.
  static const _unknownSource = 'unknown';

  int get noes => _noes;

  /// True once websites are off for the rest of the run.
  bool get sitesOff => _noes >= noesMost;

  /// Actions on sites that were done without a question.
  int get freeActions => _freeActions;

  /// The one signed-in site of the run, once it was used.
  Site? get signedIn => _signedIn;

  /// The signed-in site that [session] is on, if any.
  Site? boundSite(Object session) => _boundTo[session];

  /// True once [session] left an action without an answer. That one may still
  /// be done later, on whatever page is open by then, so nothing more is.
  bool isStuck(Object session) => _stuck.contains(session);
  void giveUp(Object session) => _stuck.add(session);

  bool approved(Site site) => _approved.contains(site);
  void approve(Site site) => _approved.add(site);

  void useSignedIn(Site site, Object session) {
    _signedIn ??= site;
    _boundTo[session] = site;
  }

  bool saidNo(Iterable<String> targets) => targets.any(_noTo.contains);
  void sayNo(Iterable<String> targets) {
    _noTo.addAll(targets);
    _noes++;
  }

  void countFree() => _freeActions++;

  bool sawLink(SiteAddress a) => _links.contains('$a');
  void seeLinks(Iterable<SiteAddress> links) {
    for (final a in links) {
      if (_links.length >= _linksMost) return;
      _links.add('$a');
    }
  }

  /// Remembers that a tool server or site gave text, and how private it was.
  void heard(String source, DataLabel label) {
    _services.add(source);
    heardPrivate(source, label);
  }

  /// Remembers where private text came from. Public text isn't kept.
  void heardPrivate(String source, DataLabel label) {
    if (label == DataLabel.public) return;
    _private[source] = higherLabel(_private[source] ?? label, label);
  }

  /// Takes in the highest label of what a model has been sent. Anything more
  /// private than every source written down came from somewhere else.
  void known(DataLabel label) {
    final written = _private.values.fold(DataLabel.public, higherLabel);
    if (label.index > written.index) heardPrivate(_unknownSource, label);
  }

  bool get hasPrivate => _private.isNotEmpty;
  bool privateNotFrom(Site site) => _private.keys.any((s) => s != '$site');
  bool textNotFrom(Site site) => _services.any((s) => s != '$site');

  /// Does [work] once all earlier work on sites is over, its question too. So
  /// two calls at once can't share one yes, or both ask before a no counts.
  Future<T> inTurn<T>(Future<T> Function() work) {
    final done = _last.then((_) => work());
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }
}
