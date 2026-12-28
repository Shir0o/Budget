import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';

import '../flows.dart';
import '../theme.dart';
import '../widgets.dart';
import 'possible_match_screen.dart';
import 'possible_transfer_screen.dart';
import 'review_desktop.dart';
import 'transaction_parts.dart';

/// The Business Tags shown before "All tags" (canvas: Review).
const _featuredTags = [
  'Meals',
  giftsTag,
  'Supplies',
  'Conferences & education',
  'Software & subscriptions',
];

/// Review (canvas: Review): one Unreviewed line at a time. A person sets its
/// Category and business status and taps Mark reviewed. The hint chip only
/// fills the fields, and there is no approve-all (ADR 0003).
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.engine});

  final BudgetEngine engine;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  /// The line the fields below belong to, as `transactionId/lineId`.
  String? _key;

  /// The line chosen from Up next or Skip. It stays in the Review queue.
  String? _selectedKey;
  String? _category;
  BusinessStatus? _business;
  final _recipient = TextEditingController();
  final _memo = TextEditingController();
  var _allTags = false;
  String? _recipientError;
  String? _memoError;

  @override
  void dispose() {
    _recipient.dispose();
    _memo.dispose();
    super.dispose();
  }

  static String _itemKey(ReviewItem item) =>
      '${item.transaction.id}/${item.line.id}';

  /// Starts the fields from [item]'s values, which bank sync or an import
  /// may have filled in. They are not Reviewed until the person taps.
  void _load(ReviewItem item) {
    final key = _itemKey(item);
    if (key == _key) return;
    _key = key;
    _selectedKey = key;
    _category = item.line.category;
    _business = item.transaction.isTransfer ? null : item.line.business;
    _recipient.text = item.line.recipient ?? '';
    _memo.text = item.transaction.memo;
    _allTags = false;
    _recipientError = null;
    _memoError = null;
  }

  /// Moves to [item] without reviewing the current one. Its fields reset to
  /// what the budget already holds; the line itself stays in the queue.
  void _select(ReviewItem item) {
    final key = _itemKey(item);
    if (key == _key) return;
    setState(() {
      _selectedKey = key;
      _key = null;
      _recipientError = null;
      _memoError = null;
    });
  }

  /// Skip moves to the next line in the queue, wrapping when at the end.
  void _skip(ReviewItem item) {
    final queue = widget.engine.state.reviewQueue;
    if (queue.length <= 1) return;
    final index = queue.indexWhere(
      (entry) => _itemKey(entry) == _itemKey(item),
    );
    if (index < 0) return;
    _select(queue[(index + 1) % queue.length]);
  }

  void _markReviewed(ReviewItem item) {
    if (containsSensitiveNumber(_memo.text)) {
      setState(() => _memoError = accountNumberMessage);
      return;
    }
    final queue = widget.engine.state.reviewQueue;
    final index = queue.indexWhere(
      (entry) => _itemKey(entry) == _itemKey(item),
    );
    final nextKey = queue.length > 1 && index >= 0
        ? _itemKey(queue[(index + 1) % queue.length])
        : null;
    final result = widget.engine.execute(
      ReviewLine(
        transactionId: item.transaction.id,
        lineId: item.line.id,
        category: _category,
        business: _business,
        recipient: _recipient.text,
        memo: reviewMemo(item.transaction, _memo.text),
      ),
    );
    setState(() {
      if (result is Accepted) {
        // The reviewed line leaves the queue; select the next one around,
        // keeping a skipped line reachable when wrapping.
        _selectedKey = nextKey;
        _key = null;
      }
      _memoError = null;
      _recipientError =
          result is Rejected &&
              result.reason == Rejection.accountNumberNotAllowed
          ? accountNumberMessage
          : null;
    });
  }

  Future<void> _openPossibleMatches() async {
    await openFlow<void>(
      context,
      builder: (_) => PossibleMatchScreen(engine: widget.engine),
    );
    setState(() {}); // The engine's state may have changed.
  }

  Future<void> _openPossibleTransfers() async {
    await openFlow<void>(
      context,
      builder: (_) => PossibleTransferScreen(engine: widget.engine),
    );
    setState(() {}); // The engine's state may have changed.
  }

  Future<void> _openSplit(ReviewItem item) async {
    final saved = await openFlow<bool>(
      context,
      presentation: FlowPresentation.sheet,
      builder: (_) => ReviewSplitSheet(
        engine: widget.engine,
        transactionId: item.transaction.id,
      ),
    );
    if (mounted) {
      setState(() {
        // A save may have changed this line without changing its id. Cancel
        // keeps the person's unsaved Review values.
        if (saved == true) _key = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // In the desktop window Review is a list with a detail panel beside it
    // (ticket 64). The phone keeps one line at a time.
    if (DesktopWindowScope.maybeOf(context) != null) {
      return DesktopReviewScreen(engine: widget.engine);
    }
    final state = widget.engine.state;
    final queue = state.reviewQueue;
    final attention = needsAttention(state);
    final matches = state.proposedMatches;
    final transfers = state.proposedTransfers;
    final selected = _selectedKey == null
        ? -1
        : queue.indexWhere((entry) => _itemKey(entry) == _selectedKey);
    final selectedIndex = selected >= 0 ? selected : 0;
    final item = queue.isEmpty ? null : queue[selectedIndex];
    if (item != null) _load(item);
    final upNext = queue.length > 1
        ? [
            for (var offset = 1; offset < queue.length; offset++)
              queue[(selectedIndex + offset) % queue.length],
          ].take(3).toList()
        : const <ReviewItem>[];
    return Scaffold(
      bottomNavigationBar: MainNav(
        engine: widget.engine,
        current: Section.review,
      ),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Review',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                  ),
                  if (queue.isNotEmpty)
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${selectedIndex + 1}',
                            style: amountStyle(fontSize: 14),
                          ),
                          const TextSpan(text: ' of '),
                          TextSpan(
                            text: '${queue.length}',
                            style: amountStyle(fontSize: 14),
                          ),
                        ],
                      ),
                      style: TextStyle(
                        fontSize: 14,
                        color: context.palette.muted,
                      ),
                    ),
                ],
              ),
            ),
            if (attention.isNotEmpty) ...[
              _NeedsAttention(items: attention),
              const SizedBox(height: 12),
            ],
            if (matches.isNotEmpty) ...[
              _PossibleMatches(
                count: matches.length,
                onTap: _openPossibleMatches,
              ),
              const SizedBox(height: 12),
            ],
            if (transfers.isNotEmpty) ...[
              PossibleTransfersLink(
                count: transfers.length,
                onTap: _openPossibleTransfers,
              ),
              const SizedBox(height: 12),
            ],
            if (item == null)
              CardBox(
                padding: EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      'All caught up',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Every line has been reviewed.',
                      style: TextStyle(
                        fontSize: 14,
                        color: context.palette.muted,
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              _lineCard(state, item, canSkip: queue.length > 1),
              if (upNext.isNotEmpty) ...[
                const SizedBox(height: 12),
                _UpNext(state: state, items: upNext, onTap: _select),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _lineCard(
    BudgetState state,
    ReviewItem item, {
    required bool canSkip,
  }) {
    final transaction = item.transaction;
    final transfer = transaction.isTransfer;
    final hint = state.payeeHint(
      transaction.payee,
      exceptTransactionId: transaction.id,
    );
    final business = _business;
    final need = reviewNeed(
      category: _category,
      business: business,
      recipient: _recipient.text,
      transfer: transfer,
    );
    final account = state.account(transaction.accountId)?.name ?? '';
    final payee = transaction.payee.isEmpty ? 'No payee' : transaction.payee;
    return CardBox(
      key: ValueKey('review-current-${_itemKey(item)}'),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      payee,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      [
                        formatDay(transaction.date),
                        account,
                        if (transaction.isSplit)
                          'line ${transaction.lines.indexOf(item.line) + 1} '
                              'of ${transaction.lines.length}',
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 13,
                        color: context.palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                formatSigned(item.line.amount),
                style: amountStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          if (hint != null)
            Align(
              alignment: Alignment.centerLeft,
              child: _HintChip(
                label: 'Last time: ${_describe(state, hint)}',
                onTap: () => setState(() {
                  _category = hint.category;
                  if (!transfer) _business = hint.business;
                }),
              ),
            ),
          // Bank sync put the line back in Review because its amount
          // changed (ticket 10).
          if (item.line.note case final note?)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: context.palette.problemPill,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Icon(
                    Icons.change_circle_outlined,
                    size: 18,
                    color: context.palette.problemText,
                  ),
                  Expanded(
                    child: Text(
                      note,
                      key: const ValueKey('review-bank-note'),
                      style: TextStyle(
                        fontSize: 13,
                        color: context.palette.problemText,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          LabeledField(
            label: 'Category',
            child: OutlinedButton(
              key: const ValueKey('review-category'),
              onPressed: () async {
                final picked = await pickCategory(
                  context,
                  state,
                  payee: transaction.payee,
                  date: transaction.date,
                );
                if (picked != null) setState(() => _category = picked);
              },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                side: BorderSide(color: context.palette.outline),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _category == null
                          ? 'Choose a category'
                          : categoryName(state, _category),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w400,
                        color: _category == null
                            ? context.palette.muted
                            : context.palette.ink,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.keyboard_arrow_down,
                    size: 18,
                    color: _category == null
                        ? context.palette.muted
                        : context.palette.ink,
                  ),
                ],
              ),
            ),
          ),
          if (transfer)
            const Hint(
              'A transfer isn’t spending, so it skips Personal or '
              'Business.',
            )
          else
            _businessField(state, item),
          ReviewMemoField(
            controller: _memo,
            transaction: transaction,
            errorText: _memoError,
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('review-skip'),
                      onPressed: canSkip ? () => _skip(item) : null,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      child: const Text('Skip'),
                    ),
                  ),
                  Expanded(
                    child: TextButton(
                      key: const ValueKey('review-split'),
                      onPressed: () => _openSplit(item),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        foregroundColor: context.palette.accent,
                      ),
                      child: const Text('Split'),
                    ),
                  ),
                ],
              ),
              FilledButton(
                onPressed: need == null ? () => _markReviewed(item) : null,
                style: FilledButton.styleFrom(
                  disabledBackgroundColor: context.palette.disabledFill,
                  disabledForegroundColor: context.palette.disabledText,
                ),
                child: const Text('Mark reviewed'),
              ),
              if (need != null)
                Text(
                  switch (need) {
                    ReviewNeed.category =>
                      'Pick a category to finish this line',
                    ReviewNeed.businessStatus =>
                      'Choose Personal or Business to finish this line',
                    ReviewNeed.businessTag =>
                      'Choose a Business Tag to finish this line',
                    ReviewNeed.recipient =>
                      'Add who received the gift to finish this line',
                  },
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.palette.problemText,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _businessField(BudgetState state, ReviewItem item) {
    final business = _business;
    final tag = business is Business ? business.tag : null;
    final tags = _allTags
        ? [for (final preset in state.businessTags) preset.name]
        : [
            ..._featuredTags,
            if (tag != null && tag.isNotEmpty && !_featuredTags.contains(tag))
              tag,
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const FieldLabel('Personal or business'),
        Segmented<bool>(
          options: const [(false, 'Personal'), (true, 'Business')],
          selected: business == null ? null : business is Business,
          onChanged: (isBusiness) => setState(() {
            if (isBusiness && business is! Business) {
              _business = const Business('');
            } else if (!isBusiness) {
              _business = const Personal();
            }
          }),
        ),
        if (business is Business) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final t in tags)
                // SelectChip fills the width it is given; keep it pill-sized.
                IntrinsicWidth(
                  child: SelectChip(
                    label: t,
                    selected: t == tag,
                    onTap: () => setState(() => _business = Business(t)),
                  ),
                ),
              if (!_allTags)
                TextButton(
                  onPressed: () => setState(() => _allTags = true),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    foregroundColor: context.palette.accent,
                    textStyle: const TextStyle(
                      fontFamily: sansFamily,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  child: const Text('All tags'),
                ),
            ],
          ),
          if (tag == 'Meals')
            Text.rich(
              TextSpan(
                text: 'Meals: 50% deductible · ',
                children: [
                  TextSpan(
                    // Rounded down to the cent.
                    text: Money(item.line.amount.cents.abs() ~/ 2)
                        .formatDollars(),
                    style: amountStyle(fontSize: 12),
                  ),
                ],
              ),
              style: TextStyle(fontSize: 12, color: context.palette.muted),
            ),
          if (tag == giftsTag)
            LabeledField(
              label: 'Recipient',
              child: RecipientField(
                fieldKey: const ValueKey('review-recipient'),
                controller: _recipient,
                names: widget.engine.state.giftRecipients,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 15),
                decoration: InputDecoration(
                  hintText: 'Who received the gift',
                  errorText: _recipientError,
                  helperText:
                      'Deductible gifts are capped at \$25 per '
                      'recipient each tax year.',
                  helperStyle: TextStyle(
                    fontSize: 12,
                    color: context.palette.muted,
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  String _describe(BudgetState state, PayeeHint hint) {
    final category = categoryName(state, hint.category);
    return switch (hint.business) {
      Business(:final tag) => '$category · Business ($tag)',
      Personal() => '$category · Personal',
      null => category,
    };
  }
}

/// The dashed "Last time" chip. Tapping fills the fields; it never marks
/// the line Reviewed.
class _HintChip extends StatelessWidget {
  const _HintChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
      // A transparent Material inside the 48 px target lets the pill's own
      // fill be an Ink decoration, so a tap's ink paints above it. The pill
      // stays 44 px tall inside the taller target.
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Center(
            widthFactor: 1,
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: context.palette.subtle,
                border: Border.all(color: context.palette.outline),
                borderRadius: BorderRadius.circular(999),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      Icon(
                        Icons.history,
                        size: 16,
                        color: context.palette.muted,
                      ),
                      Flexible(
                        child: Text(
                          label,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The next few Unreviewed lines; tapping one makes it the open Review card.
class _UpNext extends StatelessWidget {
  const _UpNext({
    required this.state,
    required this.items,
    required this.onTap,
  });

  final BudgetState state;
  final List<ReviewItem> items;
  final ValueChanged<ReviewItem> onTap;

  @override
  Widget build(BuildContext context) => CardBox(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Text(
            'Up next',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.muted,
            ),
          ),
        ),
        for (final item in items)
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey(
                'review-up-next-${item.transaction.id}/${item.line.id}',
              ),
              onTap: () => onTap(item),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: context.palette.divider),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.transaction.payee.isEmpty
                                ? 'No payee'
                                : item.transaction.payee,
                            style: const TextStyle(fontSize: 14),
                          ),
                          Text(
                            '${formatDay(item.transaction.date)} · '
                            '${state.account(item.transaction.accountId)?.name ?? ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: context.palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      formatSigned(item.line.amount),
                      style: amountStyle(fontSize: 14),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Bank charges that look like a line someone entered by hand (ticket 10,
/// step 4). Tapping opens Possible match; nothing is decided here.
class _PossibleMatches extends StatelessWidget {
  const _PossibleMatches({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CardBox(
    padding: EdgeInsets.zero,
    // The card paints its own fill, so the row's ink needs a transparent
    // Material above it to be visible.
    child: Material(
      color: Colors.transparent,
      child: Semantics(
        button: true,
        child: InkWell(
          key: const ValueKey('review-possible-matches'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              spacing: 12,
              children: [
                Icon(
                  Icons.compare_arrows,
                  size: 20,
                  color: context.palette.bankText,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        count == 1
                            ? '1 possible bank match'
                            : '$count possible bank matches',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        'A bank charge looks like one of your lines',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: context.palette.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// What a merge left broken, kept in Review until a person repairs it
/// (ticket 06). Nothing here is fixed silently.
class _NeedsAttention extends StatelessWidget {
  const _NeedsAttention({required this.items});

  final List<NeedsAttention> items;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('review-needs-attention'),
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    decoration: BoxDecoration(
      color: context.palette.problemPill,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(
          spacing: 8,
          children: [
            Icon(
              Icons.report_outlined,
              size: 18,
              color: context.palette.problemText,
            ),
            Text(
              items.length == 1
                  ? 'Needs attention'
                  : '${items.length} need attention',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: context.palette.problemText,
              ),
            ),
          ],
        ),
        for (final item in items)
          Text(
            item.message,
            style: TextStyle(
              fontSize: 13,
              color: context.palette.problemText,
              height: 1.4,
            ),
          ),
      ],
    ),
  );
}
