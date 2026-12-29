import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'category_history_screen.dart';

/// The archived Categories, which every other list leaves out. A row opens
/// the Category's history across every month, to look at and not to assign
/// to.
class ArchivedCategoriesScreen extends StatefulWidget {
  const ArchivedCategoriesScreen({super.key, required this.engine});

  final BudgetEngine engine;

  @override
  State<ArchivedCategoriesScreen> createState() =>
      _ArchivedCategoriesScreenState();
}

class _ArchivedCategoriesScreenState extends State<ArchivedCategoriesScreen> {
  Future<void> _open(String categoryId) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CategoryHistoryScreen(
          engine: widget.engine,
          categoryId: categoryId,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.engine.state;
    final categories = [
      for (final category in state.categories)
        if (category.archived) category,
    ];
    // The date of each Category's latest transaction. Tracking accounts
    // never count toward a Category, so its history leaves them out too.
    final lastUsed = <String, CivilDate>{};
    for (final transaction in state.transactions) {
      if (state.account(transaction.accountId)?.type.onBudget == false) {
        continue;
      }
      for (final line in transaction.lines) {
        final id = line.category;
        if (id == null) continue;
        final last = lastUsed[id];
        if (last == null || transaction.date.compareTo(last) > 0) {
          lastUsed[id] = transaction.date;
        }
      }
    }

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
                  const Expanded(
                    child: Text(
                      'Archived categories',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  if (categories.isEmpty)
                    const Hint('No archived Categories.')
                  else
                    CardBox(
                      padding: EdgeInsets.zero,
                      child: Material(
                        color: Colors.transparent,
                        child: Column(
                          children: [
                            for (final (i, category) in categories.indexed)
                              _ArchivedRow(
                                name: category.name,
                                detail: [
                                  ?state.categoryGroup(category.groupId)?.name,
                                  if (lastUsed[category.id] case final date?)
                                    'Last used '
                                        '${formatMonth(CalendarMonth.of(date))}'
                                  else
                                    'Never used',
                                ].join(' · '),
                                divided: i > 0,
                                onTap: () => _open(category.id),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArchivedRow extends StatelessWidget {
  const _ArchivedRow({
    required this.name,
    required this.detail,
    required this.divided,
    required this.onTap,
  });

  final String name;
  final String detail;
  final bool divided;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        border: divided
            ? Border(top: BorderSide(color: context.palette.divider))
            : null,
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontSize: 15)),
                Text(
                  detail,
                  style: TextStyle(fontSize: 12, color: context.palette.muted),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, size: 18, color: context.palette.muted),
        ],
      ),
    ),
  );
}
