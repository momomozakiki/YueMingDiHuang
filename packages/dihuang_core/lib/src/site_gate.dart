import 'dart:typed_data';

import 'connection.dart' show DataLabel;
import 'problem.dart';
import 'run_memory.dart';
import 'site.dart';
import 'unseen.dart';

/// All that an agent may do on websites, and the arguments of each. Anything
/// else is refused by name.
enum SiteAction {
  openPage('open_page', {'address'}),
  readPage('read_page', {'start'}),
  click('click', {'ref'}),
  typeText('type_text', {'ref', 'text'}),
  chooseOption('choose_option', {'ref', 'option'});

  const SiteAction(this.tool, this.fields);

  /// The name a model uses it by.
  final String tool;
  final Set<String> fields;

  bool get acts => this != openPage && this != readPage;
}

/// What the owner lets an agent do on a site they are signed in to.
enum SiteLevel {
  /// Read the open page. Each address asks; the rest is off.
  lookOnly,

  /// Read the open page. All the rest asks each time.
  askEachTime;

  /// The level called [name]. One this app doesn't know is the strictest.
  static SiteLevel byName(Object? name) => values.asNameMap()[name] ?? lookOnly;
}

/// What the owner decided about sites. It comes from the app's own settings,
/// never from a page, a model or the program that drives the browser.
class SiteRules {
  /// [signedIn] has the sites the owner is signed in to, by address.
  SiteRules({Map<String, SiteLevel> signedIn = const {}})
    : _signedIn = _read(signedIn);

  final Map<Site, SiteLevel> _signedIn;

  static Map<Site, SiteLevel> _read(Map<String, SiteLevel> given) {
    final out = <Site, SiteLevel>{};
    for (final MapEntry(key: address, value: level) in given.entries) {
      final site = SiteAddress.read(address).$1?.site;
      if (site == null) continue; // Such an address is refused anyway.
      final was = out[site];
      // The same site twice: the stricter one counts.
      out[site] = was != null && was.index < level.index ? was : level;
    }
    return out;
  }

  /// The level of [site], or null when the owner isn't signed in to it.
  SiteLevel? levelOf(Site site) => site.isOwnApp ? null : _signedIn[site];
}

/// What sort of thing on a page an action is about.
enum TargetKind {
  button,
  link,
  textField,
  choice,
  password,
  card,

  /// A code that is used once, such as one sent by SMS.
  oneTimeCode,

  /// None of these, or it can't be told.
  unknown,
}

/// What a session says an action is about, before it is done. All but [token]
/// comes from the page or from what drives it, so none of it is proof. Null is
/// "not known", which is never taken as fine.
class SiteTarget {
  const SiteTarget({
    required this.token,
    this.page,
    this.frame,
    this.kind = TargetKind.unknown,
    this.name,
    this.leadsTo,
    this.picture,
  });

  /// Stands for this very target as it is now, to do the action with.
  final String token;

  /// The real address of the open page, and of the frame the target is in.
  final String? page, frame;
  final TargetKind kind;

  /// What the page calls it; empty when it has no name.
  final String? name;

  /// Where a link goes or a button's form is sent; empty when nowhere.
  final String? leadsTo;

  /// A PNG picture of it.
  final Uint8List? picture;
}

/// Why the owner is asked about an action on a site.
enum SiteReason {
  newApp,
  newSite,

  /// Each address on a signed-in site asks.
  opensAddress,

  /// A click, typed text or a choice.
  acts,

  /// A long address that no page showed can carry text out.
  longAddress,

  /// Private text from elsewhere was read, and this could pass it on.
  privateText,

  /// Text from another service was read, which may have told the agent to.
  otherText,
  password,

  /// Something about the target is missing or doesn't fit.
  unclear,
}

/// One action that a model asks for, with its arguments checked.
class SiteRequest {
  const SiteRequest._(this.action, {this.address, this.text});
  final SiteAction action;

  /// What to open, for [SiteAction.openPage].
  final SiteAddress? address;

  /// Exactly what would be opened, typed or chosen.
  final String? text;

  /// Reads the call of [tool] with [args], or says why it is refused.
  static (SiteRequest?, GraphProblem?) read(
    String tool,
    Map<String, Object?> args,
  ) {
    final action = SiteAction.values.where((a) => a.tool == tool).firstOrNull;
    if (action == null) {
      return (null, const GraphProblem('no_tool', 'There is no such tool.'));
    }
    final wrong = GraphProblem(
      'bad_arguments',
      '$tool takes only: ${action.fields.join(', ')}.',
    );
    // An argument we don't know is one the owner wouldn't be shown.
    if (!args.keys.every(action.fields.contains)) return (null, wrong);
    if (action == SiteAction.readPage) {
      final start = args['start'] ?? 0;
      return start is int && start >= 0
          ? (SiteRequest._(action), null)
          : (null, wrong);
    }
    if (action.acts) {
      final ref = args['ref'];
      if (ref is! String || ref.isEmpty) return (null, wrong);
      if (action == SiteAction.click) return (SiteRequest._(action), null);
    }
    final text = args[action.fields.last];
    if (text is! String) return (null, wrong);
    if (action != SiteAction.openPage) {
      return (SiteRequest._(action, text: text), null);
    }
    final (address, why) = SiteAddress.read(text);
    return address == null
        ? (null, why)
        : (SiteRequest._(action, address: address, text: text), null);
  }
}

sealed class SiteVerdict {
  const SiteVerdict();
}

/// It isn't done, and the owner isn't asked.
class SiteRefuse extends SiteVerdict {
  const SiteRefuse(this.code, this.message);
  final String code, message;
}

/// It may be done on [site]: at once, or when the owner says yes to [reasons].
sealed class SiteMay extends SiteVerdict {
  const SiteMay(this.site, {required this.signedIn});
  final Site site;
  final bool signedIn;
}

class SiteAllow extends SiteMay {
  const SiteAllow(super.site, {required super.signedIn});
}

class SiteAskFirst extends SiteMay {
  const SiteAskFirst(
    super.site, {
    required super.signedIn,
    required this.reasons,
    required this.targets,
  });
  final Set<SiteReason> reasons;

  /// What a no is remembered by.
  final Set<String> targets;
}

/// Decides about [request] on [target]: refuse, ask or allow. [known] is the
/// highest label of what the model has been sent, and [session] is the line
/// to the browser it is for. It changes nothing.
SiteVerdict judgeSite(
  SiteRequest request,
  SiteTarget target, {
  required SiteRules rules,
  required RunMemory run,
  required Object session,
  required DataLabel known,
}) {
  if (run.sitesOff) return sitesOffRefusal;
  final action = request.action;
  final (site, wrong) = _siteOf(request, target);
  if (site == null) return wrong!;
  final level = rules.levelOf(site);
  if (_otherSession(site, level, run, session) case final no?) return no;
  if (known == DataLabel.secret && !site.isOwnApp) {
    return SiteRefuse(
      'too_private',
      'Some text is marked secret, so nothing may be done on $site.',
    );
  }
  if (action.acts) {
    if (level != null && level != SiteLevel.askEachTime) {
      return SiteRefuse(
        'look_only',
        'The owner lets you only look at $site. Clicking, typing and choosing '
            'are off there.',
      );
    }
    if (_secretField(site, target.kind) case final no?) return no;
  }
  if (action == SiteAction.click) {
    if (_leavesSite(site, target) case final no?) return no;
  }
  final fresh = level == null && !run.approved(site);
  // A page can send the browser on to any site, a signed-in one too. Only the
  // owner's yes to opening one there, in this very session, lets it be used.
  final opened = level == null ? !fresh : run.boundSite(session) == site;
  if (!opened && !site.isOwnApp && action != SiteAction.openPage) {
    return const SiteRefuse(
      'other_site',
      'The open page is on a site that the owner hasn\'t said yes to. Use '
          'open_page first.',
    );
  }
  final targets = _targets(site, request, target, fresh: fresh);
  if (run.saidNo({...targets, _all(site)})) {
    return const SiteRefuse(
      'refused',
      'The owner said no to this, so nothing was done. Don\'t ask for it '
          'again.',
    );
  }
  final reasons = site.isOwnApp
      ? _ownAppReasons(site, request, target, run, fresh: fresh)
      : _siteReasons(site, level, request, target, run, fresh: fresh);
  return reasons.isEmpty
      ? SiteAllow(site, signedIn: level != null)
      : SiteAskFirst(
          site,
          signedIn: level != null,
          reasons: reasons,
          targets: targets,
        );
}

const sitesOffRefusal = SiteRefuse(
  'off',
  'The owner said no ${RunMemory.noesMost} times, so websites are off for the '
      'rest of this run. Go on without them.',
);

/// The site an action is on: the one to open, or that of the open page.
(Site?, SiteRefuse?) _siteOf(SiteRequest request, SiteTarget target) {
  if (request.address case final a?) return (a.site, null);
  final page = SiteAddress.read(target.page ?? '').$1?.site;
  if (page == null) {
    return (
      null,
      const SiteRefuse(
        'no_page',
        'No page is open that may be used. Use open_page first.',
      ),
    );
  }
  // Reading takes in the whole page; what a frame shows is the session's to
  // leave out, so only a target has one.
  if (request.action.acts &&
      SiteAddress.read(target.frame ?? '').$1?.site != page) {
    return (
      null,
      const SiteRefuse(
        'other_site',
        'That part of the page belongs to another site.',
      ),
    );
  }
  return (page, null);
}

/// A signed-in site is the only one its session can reach, and the only one
/// of the run: two together could be played against each other.
SiteRefuse? _otherSession(
  Site site,
  SiteLevel? level,
  RunMemory run,
  Object session,
) {
  final bound = run.boundSite(session);
  if (bound != null && bound != site) {
    return SiteRefuse(
      'other_site',
      'This browser is signed in to $bound, so it opens nothing else.',
    );
  }
  final signedIn = run.signedIn;
  if (level != null && signedIn != null && signedIn != site) {
    return SiteRefuse(
      'second_site',
      'This run already uses the signed-in site $signedIn. It can use only '
          'one.',
    );
  }
  return null;
}

SiteRefuse? _secretField(Site site, TargetKind kind) => switch (kind) {
  TargetKind.card || TargetKind.oneTimeCode => const SiteRefuse(
    'secret_field',
    'Card numbers and one-time codes are only for the owner to type.',
  ),
  TargetKind.password when !site.isOwnApp => const SiteRefuse(
    'secret_field',
    'Passwords are only for the owner to type.',
  ),
  _ => null,
};

/// A click must not get round the rules for opening: what leads to another
/// site is opened with open_page or not at all.
SiteRefuse? _leavesSite(Site site, SiteTarget target) {
  final to = target.leadsTo;
  if (to == null || to.isEmpty || _runsScript(to)) return null;
  return SiteAddress.read(to).$1?.site == site
      ? null
      : const SiteRefuse(
          'other_site',
          'That leads to another site. If it is a link, use open_page with its '
              'address.',
        );
}

bool _runsScript(String address) =>
    address.trimLeft().toLowerCase().startsWith('javascript:');

Set<SiteReason> _ownAppReasons(
  Site site,
  SiteRequest request,
  SiteTarget target,
  RunMemory run, {
  required bool fresh,
}) => {
  if (fresh) SiteReason.newApp,
  if (run.privateNotFrom(site)) SiteReason.privateText,
  if (run.textNotFrom(site)) SiteReason.otherText,
  if (request.action.acts) ...{
    if (target.kind == TargetKind.password) SiteReason.password,
    if (_unclear(request.action, target)) SiteReason.unclear,
  },
};

Set<SiteReason> _siteReasons(
  Site site,
  SiteLevel? level,
  SiteRequest request,
  SiteTarget target,
  RunMemory run, {
  required bool fresh,
}) {
  // It sends nothing that wasn't sent when the page was opened.
  if (request.action == SiteAction.readPage) return const {};
  final address = request.address;
  final private = level == null ? run.hasPrivate : run.privateNotFrom(site);
  return {
    if (address == null)
      SiteReason.acts
    else ...{
      if (level != null) SiteReason.opensAddress,
      if (fresh) SiteReason.newSite,
      if (address.length > madeUpAddressMost && !run.sawLink(address))
        SiteReason.longAddress,
    },
    if (private) SiteReason.privateText,
    if (address == null && _unclear(request.action, target)) SiteReason.unclear,
  };
}

/// The longest address an agent may make up without a question. A longer one
/// has room for text that the agent was told to pass on.
const madeUpAddressMost = 100;

final _secretWords = RegExp(
  r'passw|passcode|pass phrase|card.?n|\bcvc|\bcvv|\botp\b|one.?time|'
  r'security code',
  caseSensitive: false,
);

/// True when a fact is missing, or the facts don't fit each other or [action].
bool _unclear(SiteAction action, SiteTarget t) {
  final name = t.name, leadsTo = t.leadsTo;
  if (name == null || (action == SiteAction.click && leadsTo == null)) {
    return true;
  }
  if (leadsTo != null &&
      (_runsScript(leadsTo) || t.kind == TargetKind.link && leadsTo.isEmpty)) {
    return true;
  }
  // It calls itself a password field, but isn't said to be one.
  if (t.kind == TargetKind.textField && _secretWords.hasMatch(_start(name))) {
    return true;
  }
  return switch (t.kind) {
    TargetKind.unknown || TargetKind.card || TargetKind.oneTimeCode => true,
    TargetKind.textField ||
    TargetKind.password => action == SiteAction.chooseOption,
    TargetKind.choice => action == SiteAction.typeText,
    TargetKind.button || TargetKind.link => action != SiteAction.click,
  };
}

String _start(String name) => name.length > 500 ? name.substring(0, 500) : name;

String _all(Site site) => '$site all';

/// What a no to this stands for. A target goes by its name and by where it
/// leads, never by its token or number, or a new look at the page would make
/// it a new one. Two buttons with one name count as the same: it is better to
/// refuse the second than to ask twice for the first.
Set<String> _targets(
  Site site,
  SiteRequest request,
  SiteTarget target, {
  required bool fresh,
}) {
  final leadsTo = target.kind == TargetKind.link
      ? SiteAddress.read(target.leadsTo ?? '').$1
      : null;
  return {
    if (fresh) _all(site),
    if (request.address case final a?) '$site opens ${a.page}',
    if (request.action == SiteAction.readPage) '$site read',
    if (request.action.acts) ...{
      '$site name ${_plainName(target.name ?? '')}',
      // The page behind a refused link isn't opened by its address either.
      if (leadsTo != null) '$site opens ${leadsTo.page}',
    },
  };
}

String _plainName(String name) =>
    withoutUnseen(_start(name)).replaceAll(RegExp(r'\s+'), '').toLowerCase();

/// What the page says about a target, for a question. Kept apart from the
/// rest, so that it is always shown as the page's own word.
class PageWords {
  const PageWords({
    required this.kind,
    required this.name,
    this.leadsTo = '',
    this.picture,
  });

  factory PageWords.of(SiteTarget t) => PageWords(
    kind: t.kind,
    name: shownName(t.name ?? '', max: nameMost),
    leadsTo: shownName(t.leadsTo ?? '', max: leadsToMost),
    picture: pagePicture(t.picture),
  );

  static const nameMost = 200, leadsToMost = 300;
  final TargetKind kind;
  final String name, leadsTo;
  final Uint8List? picture;
}

/// What a question about an action on a site shows.
class SiteFacts {
  const SiteFacts({
    required this.site,
    required this.action,
    required this.reasons,
    this.text,
    this.fromPage,
  });

  factory SiteFacts.of(SiteRequest r, SiteAskFirst v, SiteTarget t) =>
      SiteFacts(
        site: '${v.site}',
        action: r.action,
        reasons: v.reasons,
        text: r.text,
        fromPage: r.action.acts ? PageWords.of(t) : null,
      );

  /// In plain technical form, worked out by this app and not by the page.
  final String site;
  final SiteAction action;
  final Set<SiteReason> reasons;

  /// Exactly what would be opened, typed or chosen.
  final String? text;
  final PageWords? fromPage;
}

/// The biggest picture that is shown, in bytes and in width or height.
const pictureMostBytes = 512 * 1024, pictureMostSide = 4000;

/// [bytes] when they start like a PNG picture of a modest size, else null: a
/// small file can unfold into a huge picture.
Uint8List? pagePicture(Uint8List? bytes) {
  const start = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (bytes == null || bytes.length < 24 || bytes.length > pictureMostBytes) {
    return null;
  }
  for (final (i, b) in start.indexed) {
    if (bytes[i] != b) return null;
  }
  final sizes = ByteData.sublistView(bytes, 16, 24);
  bool fine(int side) => side > 0 && side <= pictureMostSide;
  return fine(sizes.getUint32(0)) && fine(sizes.getUint32(4)) ? bytes : null;
}
