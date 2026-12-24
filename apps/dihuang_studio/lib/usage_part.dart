import 'package:dihuang_core/dihuang_core.dart';
import 'package:material_ui/material_ui.dart';

import 'saving_box.dart';

/// "Usage and limit" of one connection: what is counted against the limit of
/// its service, the limit and the price, and the calls by day, chat or model.
class UsagePart extends StatefulWidget {
  const UsagePart({
    super.key,
    required this.connection,
    required this.profile,
    required this.spend,
    required this.boxes,
    required this.chatName,
    required this.clock,
    required this.onPrices,
    required this.onExport,
  });

  final Connection connection;
  final EngineProfile? profile;
  final SpendGuard spend;

  /// The page's boxes, saved together before they go.
  final Set<SavingBoxState> boxes;

  /// The name of a chat, or null for one that was deleted.
  final String? Function(String id) chatName;
  final DateTime Function() clock;
  final void Function(PriceList? own) onPrices;

  /// Saves the calls of [service] as a file, where the person says.
  final Future<void> Function(String service) onExport;

  @override
  State<UsagePart> createState() => _UsagePartState();
}

enum _By { day, chat, model }

class _UsagePartState extends State<UsagePart> {
  var _by = _By.day;

  /// The texts of a price that isn't whole yet: sent, from cache, written.
  List<String>? _typed;
  bool _typing = false;
  bool _exporting = false;

  Connection get _c => widget.connection;
  EngineProfile? get _p => widget.profile;
  SpendGuard get _spend => widget.spend;

  @override
  void didUpdateWidget(UsagePart old) {
    super.didUpdateWidget(old);
    if (old.connection.id != _c.id || old.connection.model != _c.model) {
      _typed = null;
      _typing = false;
    }
  }

  TextStyle get _muted => TextStyle(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    fontSize: 13,
  );

  @override
  Widget build(BuildContext context) {
    if (!SpendGuard.costs(_c)) {
      return Text(
        'No cost. Nothing is counted for a server that you run yourself.',
        key: ValueKey('no-cost-${_c.id}'),
      );
    }
    final state = _spend.stateOf(_c, _p);
    final sum = UsageSum(_spend.callsOf(SpendGuard.serviceOf(_c, _p)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_spend.problem case final wrong?) ...[
          Text(
            wrong,
            key: const ValueKey('usage-problem'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 12),
        ],
        LayoutBuilder(
          builder: (context, box) {
            final narrow = box.maxWidth < 520;
            final counted = _counted(state, sum);
            final limit = _limit(state);
            return narrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [counted, const SizedBox(height: 16), limit],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: counted),
                      const SizedBox(width: 20),
                      Expanded(child: limit),
                    ],
                  );
          },
        ),
        const SizedBox(height: 16),
        ..._price(),
        if (sum.calls > 0) ...[const SizedBox(height: 20), ..._calls()],
      ],
    );
  }

  // ---- counted and limit ------------------------------------------------------

  Widget _counted(SpendState state, UsageSum sum) {
    final scheme = Theme.of(context).colorScheme;
    final limit = state.limit;
    final shared = SpendGuard.listed(_c, _p) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          limit == null
              ? '${showMoney(state.counted)} counted, with no limit yet'
              : '${showMoney(state.counted)} of ${showMoney(limit)} counted',
          key: ValueKey('counted-${_c.id}'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          key: ValueKey('counted-bar-${_c.id}'),
          value: state.share,
          color: state.near ? scheme.error : null,
          semanticsLabel: 'How much of the limit is used',
        ),
        const SizedBox(height: 8),
        if (state.near)
          Text(
            state.counted >= limit!
                ? 'The limit is reached, so paid messages stop.'
                : '${(state.share * 100).floor()}% of the limit is used.',
            key: ValueKey('near-${_c.id}'),
            style: TextStyle(color: scheme.error),
          ),
        if (sum.likely != sum.counted)
          Text(
            'The bill is likely about ${showMoney(sum.likely)}.',
            key: ValueKey('likely-${_c.id}'),
          ),
        if (sum.held > 0)
          Text(
            '${showMoney(sum.held)} of it is set aside for replies whose cost '
            'isn\'t known, such as one that was stopped.',
            key: ValueKey('held-${_c.id}'),
            style: _muted,
          ),
        Text(
          shared
              ? 'Every connection to ${_service()} shares this count, and '
                    'deleting one doesn\'t clear it.'
              : 'Every connection to this address shares this count, and '
                    'deleting one doesn\'t clear it.',
          style: _muted,
        ),
      ],
    );
  }

  /// The service's name: that of its address without `api.` and the ending.
  String _service() {
    final host = _c.uri?.host ?? '';
    final parts = host.split('.');
    return parts.length < 2
        ? _c.name
        : parts.sublist(parts.length - 2).join('.');
  }

  static String? _limitProblem(String text) =>
      readAmount(text.replaceAll(',', ''), most: 1000) == null
      ? 'Type an amount from 0 to 1,000, such as 5 or 0.50.'
      : null;

  Widget _limit(SpendState state) => SavingBox(
    key: ValueKey('field-limit-${_c.id}'),
    boxes: widget.boxes,
    name: 'limit',
    label: 'Stop at, in US\$',
    value: state.limit == null ? '' : writeAmount(state.limit!),
    problem: _limitProblem,
    help: '0 to 1,000. You get a notice at 80%.',
    onSave: (t) async {
      final wrong = await _spend.setLimit(
        _c,
        _p,
        readAmount(t.replaceAll(',', ''), most: 1000)!,
      );
      if (wrong != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(wrong)));
      }
    },
  );

  // ---- the price --------------------------------------------------------------

  static String _dollars(int price) =>
      'US\$${writeAmount(price, decimals: ModelPrice.decimals)}';

  List<Widget> _price() {
    if (_c.model.isEmpty) {
      return [Text('Pick a model to see its price.', style: _muted)];
    }
    final own = _c.ownPrices?.models[_c.model];
    final prices = SpendGuard.listed(_c, _p);
    final listed = prices?.models[_c.model];
    if (own == null && listed != null && !_typing) {
      final off = prices!.offPeak[_c.model];
      return [
        Text(
          'Price of ${_c.model} for a million tokens: '
          '${_dollars(listed.input)} sent, ${_dollars(listed.cached)} from '
          'cache, ${_dollars(listed.output)} written.',
          key: ValueKey('price-${_c.id}'),
        ),
        const SizedBox(height: 4),
        Text(
          off == null
              ? 'From the service\'s own page on ${prices.asOf}.'
              : 'The peak price on the service\'s own page on ${prices.asOf}. '
                    'Outside peak hours it is ${_dollars(off.input)}, '
                    '${_dollars(off.cached)} and ${_dollars(off.output)}, so '
                    'the bill can be lower than the count.',
          style: _muted,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: ValueKey('price-own-${_c.id}'),
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => setState(() => _typing = true),
            child: const Text('The price changed? Type the new one'),
          ),
        ),
      ];
    }
    final now = own ?? (_typing ? listed : null);
    final texts =
        _typed ??
        [
          for (final n in [now?.input, now?.cached, now?.output])
            n == null ? '' : writeAmount(n, decimals: ModelPrice.decimals),
        ];
    Widget box(int i, String name, String label, String help) => SavingBox(
      key: ValueKey('field-price-$name-${_c.id}-${_c.model}'),
      boxes: widget.boxes,
      name: 'price-$name',
      label: label,
      value: texts[i],
      problem: (t) => i == 1 && t.trim().isEmpty ? null : _priceProblem(t),
      help: help,
      onSave: (t) => _savePrice([...texts]..[i] = t.trim()),
    );
    return [
      Text('Price of ${_c.model} for a million tokens, in US\$'),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: box(0, 'input', 'Sent', 'Such as 0.30')),
          const SizedBox(width: 12),
          Expanded(
            child: box(1, 'cached', 'From cache', 'Empty: the same as sent'),
          ),
          const SizedBox(width: 12),
          Expanded(child: box(2, 'output', 'Written', 'Such as 1.20')),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        own == null && listed == null
            ? 'Without a price the cost can\'t be counted, so nothing is sent.'
            : own == null
            ? 'The listed price counts until you change one.'
            : 'Your price counts, as you typed it on ${_c.ownPrices!.asOf}.',
        key: ValueKey('price-help-${_c.id}'),
        style: _muted,
      ),
      if (listed != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: ValueKey('price-listed-${_c.id}'),
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () {
              setState(() {
                _typing = false;
                _typed = null;
              });
              if (own != null) _putOwn(null);
            },
            child: const Text('Use the listed price'),
          ),
        ),
    ];
  }

  static String? _priceProblem(String text) =>
      readAmount(text, decimals: ModelPrice.decimals, most: 10000) == null
      ? 'Type an amount such as 0.30.'
      : null;

  void _savePrice(List<String> texts) {
    final price = ModelPrice.fromJson({
      'input': texts[0],
      if (texts[1].isNotEmpty) 'cached': texts[1],
      'output': texts[2],
    });
    // One that isn't whole yet waits here for the rest.
    setState(() => _typed = price == null ? texts : null);
    if (price != null) _putOwn(price);
  }

  void _putOwn(ModelPrice? price) {
    final models = {...?_c.ownPrices?.models}..remove(_c.model);
    if (price != null) models[_c.model] = price;
    final t = widget.clock();
    String two(int n) => '$n'.padLeft(2, '0');
    widget.onPrices(
      models.isEmpty
          ? null
          : PriceList(
              asOf: '${t.year}-${two(t.month)}-${two(t.day)}',
              models: models,
            ),
    );
  }

  // ---- the calls --------------------------------------------------------------

  static const _shown = 30;

  List<Widget> _calls() {
    final calls = _spend.callsOf(SpendGuard.serviceOf(_c, _p));
    final lines = sumBy(calls, (c) {
      final t = c.at.toLocal();
      return switch (_by) {
        _By.day =>
          '${t.year}-${'${t.month}'.padLeft(2, '0')}-'
              '${'${t.day}'.padLeft(2, '0')}',
        _By.chat => c.place.chat,
        _By.model => c.model,
      };
    });
    String name(String of) => _by != _By.chat
        ? of
        : of.isEmpty
        ? 'Canvas'
        : widget.chatName(of) ?? 'Deleted chat';
    return [
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<_By>(
            key: ValueKey('usage-by-${_c.id}'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _By.day, label: Text('By day')),
              ButtonSegment(value: _By.chat, label: Text('By chat')),
              ButtonSegment(value: _By.model, label: Text('By model')),
            ],
            selected: {_by},
            onSelectionChanged: (v) => setState(() => _by = v.first),
          ),
          OutlinedButton.icon(
            key: ValueKey('usage-export-${_c.id}'),
            onPressed: _exporting
                ? null
                : () async {
                    setState(() => _exporting = true);
                    await widget.onExport(SpendGuard.serviceOf(_c, _p));
                    if (mounted) setState(() => _exporting = false);
                  },
            icon: const Icon(Icons.download, size: 18),
            label: const Text('Save as CSV'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Table(
        key: ValueKey('usage-table-${_c.id}'),
        columnWidths: const {0: FlexColumnWidth(2.2)},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: TableBorder(
          horizontalInside: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        children: [
          TableRow(
            children: [
              for (final (i, h) in const [
                'Used in',
                'Calls',
                'Sent',
                'From cache',
                'Written',
                'Counted',
              ].indexed)
                _tableCell(
                  i > 0 || _by == _By.chat
                      ? h
                      : _by == _By.day
                      ? 'Day'
                      : 'Model',
                  first: i == 0,
                  head: true,
                ),
            ],
          ),
          for (final (of, sum) in lines.take(_shown))
            TableRow(
              children: [
                _tableCell(name(of), first: true),
                _tableCell(ModelSetting.show(sum.calls)),
                _tableCell(_count(sum.input)),
                _tableCell(switch (sum.cacheShare) {
                  null => 'not reported',
                  final s => '${(s * 100).round()}%',
                }),
                _tableCell(_count(sum.output)),
                _tableCell(showMoney(sum.counted)),
              ],
            ),
        ],
      ),
      if (lines.length > _shown)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'and ${lines.length - _shown} older ones, in the CSV file',
            style: _muted,
          ),
        ),
    ];
  }

  static String _count(UsageCount n) => switch (n.sum) {
    null => 'not reported',
    final s when n.someMissing => '${ModelSetting.show(s)} or more',
    final s => ModelSetting.show(s),
  };

  Widget _tableCell(String text, {bool first = false, bool head = false}) =>
      Padding(
        padding: EdgeInsets.fromLTRB(first ? 0 : 8, 8, 0, 8),
        child: Text(
          text,
          textAlign: first ? TextAlign.start : TextAlign.end,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: head
              ? _muted
              : const TextStyle(
                  fontSize: 14,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
        ),
      );
}
