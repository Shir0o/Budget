import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'history_screen.dart';

/// Which rows the history shows.
enum _Show { all, spending, assigned, changes }

/// One Category's history across every month, newest first: each month's
/// Carry, Assigned, Activity and Available, and below it every transaction,
/// Assignment and change with the Available it left, so nobody has to step
/// through months to find where money came in or went out.
class CategoryHistoryScreen extends StatefulWidget {
  const CategoryHistoryScreen({
    super.key,
    required this.engine,
    required this.categoryId,
    this.through,
  });

  final BudgetEngine engine;
  final String categoryId;

  /// A month to show even when nothing happened in it, such as the month
  /// the Category was opened from.
  final CalendarMonth? through;

  @override
  State<CategoryHistoryScreen> createState() => _CategoryHistoryScreenState();
}

class _CategoryHistoryScreenState extends State<CategoryHistoryScreen> {
  var _show = _Show.all;

  bool _shows(CategoryHistoryItem item) => switch ((_show, item.kind)) {
    (_Show.all, _) => true,
    (_Show.spending, CategoryHistoryKind.transaction) => true,
    (_Show.spending, CategoryHistoryKind.cardActivity) => true,
    (_Show.assigned, CategoryHistoryKind.assignment) => true,
    (_Show.changes, CategoryHistoryKind.change) => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final state = engine.state;
    final history = CategoryHistory.of(
      state,
      engine.history,
      widget.categoryId,
      through: widget.through,
    );
    final months = [
      for (final month in history.months)
        if (_show == _Show.all || month.items.any(_shows)) month,
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 16, 4),
              child: Row(
                spacing: 4,
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Back',
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    icon: Icon(Icons.chevron_left, color: context.palette.ink),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state.category(widget.categoryId)?.name ?? '',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.palette.muted,
                          ),
                        ),
                        const Text(
                          'All months',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Segmented<_Show>(
                options: const [
                  (_Show.all, 'All'),
                  (_Show.spending, 'Spending'),
                  (_Show.assigned, 'Assigned'),
                  (_Show.changes, 'Changes'),
                ],
                selected: _show,
                onChanged: (show) => setState(() => _show = show),
              ),
            ),
            Expanded(
              child: months.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Hint('Nothing here yet.'),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      itemCount: months.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) => _MonthCard(
                        engine: engine,
                        month: months[index],
                        items: months[index].items.where(_shows).toList(),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `+ 300.00` or `− 280.00`.
String _signed(Money amount) =>
    '${amount.isNegative ? '−' : '+'} ${Money(amount.cents.abs()).format()}';

class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.engine,
    required this.month,
    required this.items,
  });

  final BudgetEngine engine;
  final CategoryHistoryMonth month;
  final List<CategoryHistoryItem> items;

  @override
  Widget build(BuildContext context) {
    final available = month.available;
    return CardBox(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 2,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Text(
                        formatMonth(month.month),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      available.format(),
                      style: amountStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: available.isNegative
                            ? context.palette.problemText
                            : null,
                      ),
                    ),
                  ],
                ),
                Text(
                  'Carried ${month.carry.format()} · '
                  'Assigned ${_signed(month.assigned)} · '
                  'Activity ${_signed(month.activity)}',
                  style: TextStyle(fontSize: 12, color: context.palette.muted),
                ),
              ],
            ),
          ),
          for (final item in items) _HistoryRow(engine: engine, item: item),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 0, 18, 16),
              child: Hint('Nothing happened this month.'),
            ),
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.engine, required this.item});

  final BudgetEngine engine;
  final CategoryHistoryItem item;

  /// Where the row came from: an account, or who made the change.
  String _source() {
    final groupId = item.groupId;
    final entry = groupId == null ? null : engine.history.entry(groupId);
    return switch (item.kind) {
      CategoryHistoryKind.transaction =>
        engine.state.account(item.accountId ?? '')?.name ?? '',
      CategoryHistoryKind.cardActivity => 'For the whole month',
      _ => entry == null ? '' : actorLabel(entry),
    };
  }

  @override
  Widget build(BuildContext context) {
    final amount = item.amount;
    final balance = item.balance;
    final source = _source();
    final title = item.title.isEmpty ? 'No payee' : item.title;
    final detail = [
      formatDay(item.date),
      if (source.isNotEmpty) source,
      if (item.memo.isNotEmpty) item.memo,
    ].join(' · ');
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.divider)),
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 15)),
                Text(
                  detail,
                  style: TextStyle(fontSize: 12, color: context.palette.muted),
                ),
              ],
            ),
          ),
          if (amount != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_signed(amount), style: amountStyle(fontSize: 14)),
                if (balance != null)
                  Text(
                    balance.format(),
                    semanticsLabel: 'Available ${balance.format()}',
                    style: amountStyle(
                      fontSize: 12,
                      color: balance.isNegative
                          ? context.palette.problemText
                          : context.palette.muted,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
