import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

import 'exact_text.dart';

/// The title of a question about an action on a website. The site stands in it
/// as this app worked it out, never as the page writes it.
String siteTitle(SiteFacts f) => switch (f.action) {
  SiteAction.openPage => 'Open a page on ${_site(f)}?',
  SiteAction.readPage => 'Read the open page on ${_site(f)}?',
  SiteAction.click => 'Click on something on ${_site(f)}?',
  SiteAction.typeText => 'Type text on ${_site(f)}?',
  SiteAction.chooseOption => 'Choose an option on ${_site(f)}?',
};

/// Whole: a name may be 253 characters, and its end is what counts.
String _site(SiteFacts f) => shownName(f.site, max: 300);

bool _mixed(SiteFacts f) =>
    f.reasons.contains(SiteReason.privateText) ||
    f.reasons.contains(SiteReason.otherText);

/// What a yes is good for. [span] is what it can last for: a run, or a reply
/// in a chat.
String siteYes(SiteFacts f, {String span = 'run'}) => [
  if (f.reasons.contains(SiteReason.newApp) && _mixed(f))
    'Your yes is for this once. The agent has read text from elsewhere, so in '
        'this $span it asks each time it uses this app.'
  else if (f.reasons.contains(SiteReason.newApp))
    'Your yes is for this app until the $span ends. The agent may then open, '
        'read, click and type in it without asking, passwords aside. After it '
        'reads text from elsewhere, it asks each time again.'
  else if (f.reasons.contains(SiteReason.newSite) && _mixed(f))
    'The agent may then read this page. Each further address, click, text and '
        'choice asks again.'
  else if (f.reasons.contains(SiteReason.newSite))
    'Your yes is for this site until the $span ends. The agent may then open and '
        'read its pages. Clicking, typing and choosing still ask each time.'
  else
    'Your yes is for this once.',
  'After a no, the agent goes on without it. After '
      '${RunMemory.noesMost} noes, websites are off for the rest of the $span.',
].join(' ');

/// The body of a question about an action on a website.
class SiteQuestion extends StatelessWidget {
  const SiteQuestion({
    super.key,
    required this.facts,
    required this.who,
    this.span = 'run',
  });
  final SiteFacts facts;

  /// Who wants it, for a person to read.
  final String who;

  /// As for [siteYes].
  final String span;

  String _why(SiteReason r) => switch (r) {
    SiteReason.newApp => 'This $span hasn\'t used this app on your PC yet.',
    SiteReason.newSite => 'This $span hasn\'t opened this site yet.',
    SiteReason.opensAddress => 'You are signed in to this site.',
    SiteReason.acts => 'It may send or change something.',
    SiteReason.longAddress =>
      'The address is long and no page showed it, so the agent made it up. It '
          'could carry text out.',
    SiteReason.privateText =>
      'Some of what was read so far is private, and this could pass it on.',
    SiteReason.otherText =>
      'Text from another service was read, and that may have told the agent to '
          'do this.',
    SiteReason.password => 'It is a password field.',
    SiteReason.unclear =>
      'What this does isn\'t clear: something about it is missing or doesn\'t '
          'fit.',
  };

  static String _kind(TargetKind k) => switch (k) {
    TargetKind.button => 'A button',
    TargetKind.link => 'A link',
    TargetKind.textField => 'A text field',
    TargetKind.choice => 'A list or box to choose in',
    TargetKind.password => 'A password field',
    TargetKind.card => 'A card field',
    TargetKind.oneTimeCode => 'A field for a one-time code',
    TargetKind.unknown => 'Something of an unknown kind',
  };

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final text = facts.text, words = facts.fromPage;
    final what = switch (facts.action) {
      SiteAction.openPage => 'open exactly this address',
      SiteAction.typeText => 'type exactly this',
      SiteAction.chooseOption => 'choose exactly this',
      SiteAction.click => 'click on what is shown below',
      SiteAction.readPage => 'read the open page',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final r in facts.reasons) Text('• ${_why(r)}'),
        const SizedBox(height: 12),
        Text(
          '$who wants to $what on ${_site(facts)}'
          '${text == null ? '.' : ':'}',
          key: const ValueKey('tool-ask-site'),
          style: small,
        ),
        if (text != null) ...[
          const SizedBox(height: 4),
          ExactText(showUnseen(text), name: 'tool-ask-args'),
        ],
        if (words != null) ...[
          const SizedBox(height: 12),
          _FromPage(words, _kind(words.kind)),
        ],
        const SizedBox(height: 12),
        Text(siteYes(facts, span: span)),
      ],
    );
  }
}

/// What the page says, in a frame of its own that says so.
class _FromPage extends StatelessWidget {
  const _FromPage(this.words, this.kind);
  final PageWords words;
  final String kind;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final picture = words.picture;
    return Container(
      key: const ValueKey('tool-ask-page'),
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: t.colorScheme.error, width: 2),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'From the page. It may be false',
            style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.error),
          ),
          const SizedBox(height: 4),
          Text(
            words.name.isEmpty
                ? '$kind without a name'
                : '$kind called “${shownName(words.name, max: PageWords.nameMost)}”',
          ),
          if (words.leadsTo.isNotEmpty)
            Text(
              'It leads to: '
              '${shownName(words.leadsTo, max: PageWords.leadsToMost)}',
            ),
          if (picture != null) ...[
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 120),
              child: Image.memory(
                picture,
                key: const ValueKey('tool-ask-picture'),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) =>
                    const Text('Its picture can\'t be shown.'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
