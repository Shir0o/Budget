import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../flows.dart';
import '../theme.dart';
import '../widgets.dart';
import 'add_category_screen.dart';
import 'archived_categories_screen.dart';
import 'category_history_screen.dart';
import 'move_money_screen.dart';
import 'set_target_screen.dart';
import 'target_parts.dart';

/// The Ready to Assign card, on the phone and in the desktop window. Given a
/// [month] and this month's [overspending], it also says how much of it comes
/// out of next month's Ready to Assign (ticket 07). When cash is
/// [unaccounted] for, it warns that the numbers don't add up.
class ReadyToAssignCard extends StatelessWidget {
  const ReadyToAssignCard({
    super.key,
    required this.amount,
    required this.onAssign,
    this.month,
    this.overspending,
    this.unaccounted = Money.zero,
    this.onAssignAll,
    this.onReduceOverfunding,
  });

  final Money amount;
  final VoidCallback onAssign;

  /// Null on a phone, which shows the card without the Overspending line.
  final CalendarMonth? month;

  /// This month's cash Overspending across every Category.
  final Money? overspending;

  /// [BudgetState.unaccounted]: zero while Ready to Assign, the Categories
  /// and the cash in budget accounts add up.
  final Money unaccounted;

  /// Fills every underfunded Target from Ready to Assign, in priority order.
  final VoidCallback? onAssignAll;

  /// Returns money above each Target to Ready to Assign.
  final VoidCallback? onReduceOverfunding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Large text leaves too little width for the amount beside Assign, so
      // the button moves below it.
      final stacked =
          constraints.maxWidth < 260 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.3;
      final button = FilledButton(
        onPressed: onAssign,
        style: FilledButton.styleFrom(
          backgroundColor: context.palette.heroAccent,
          foregroundColor: context.palette.onHeroAccent,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        child: const Text('Assign'),
      );
      return Container(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
        decoration: BoxDecoration(
          color: context.palette.hero,
          borderRadius: BorderRadius.circular(16),
        ),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  _amount(context),
                  Align(alignment: Alignment.centerRight, child: button),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 12,
                children: [
                  Expanded(child: _amount(context)),
                  button,
                ],
              ),
      );
    },
  );

  Widget _amount(BuildContext context) {
    final month = this.month;
    final overspending = this.overspending;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          'READY TO ASSIGN',
          style: TextStyle(
            fontSize: 12,
            letterSpacing: 0.96,
            color: context.palette.heroLabel,
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            amount.formatDollars(),
            maxLines: 1,
            style: amountStyle(
              fontSize: 34,
              fontWeight: FontWeight.w600,
              color: amount.isNegative
                  ? context.palette.problemOnDark
                  : context.palette.onHero,
            ).copyWith(letterSpacing: -0.68),
          ),
        ),
        if (amount.isNegative)
          Text(
            'Over-assigned',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: context.palette.problemOnDark,
            ),
          ),
        if (month != null && overspending != null && overspending.isPositive)
          Text(
            '${overspending.formatDollars()} of Overspending comes out of '
            '${monthName(month.next)}’s Ready to Assign',
            key: const ValueKey('rta-overspending'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: context.palette.problemOnDark,
            ),
          ),
        if (unaccounted != Money.zero)
          Text(
            unaccounted.isNegative
                ? 'Off by ${(-unaccounted).formatDollars()}: Ready to Assign '
                      'and your Categories hold more than your cash'
                : 'Off by ${unaccounted.formatDollars()}: Ready to Assign and '
                      'your Categories hold less than your cash',
            key: const ValueKey('rta-unaccounted'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: context.palette.problemOnDark,
            ),
          ),
        if (onAssignAll != null || onReduceOverfunding != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                if (onAssignAll != null)
                  TextButton.icon(
                    key: const ValueKey('assign-all'),
                    onPressed: onAssignAll,
                    icon: const Icon(Icons.playlist_add_check, size: 16),
                    label: const Text('Assign all'),
                    style: TextButton.styleFrom(
                      foregroundColor: context.palette.onHero,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
                if (onReduceOverfunding != null)
                  TextButton.icon(
                    key: const ValueKey('reduce-overfunding'),
                    onPressed: onReduceOverfunding,
                    icon: const Icon(Icons.unfold_less, size: 16),
                    label: const Text('Reduce overfunding'),
                    style: TextButton.styleFrom(
                      foregroundColor: context.palette.onHero,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The desktop Budget month (ticket 62): Ready to Assign above a wide
/// Category table, with the selected Category's panel beside the table — or
/// below it when the content area is narrow. The month stays visible while
/// the panel is open, so a Category is read without leaving it.
class DesktopBudgetMonth extends StatefulWidget {
  const DesktopBudgetMonth({
    super.key,
    required this.engine,
    required this.month,
    required this.onAssign,
  });

  final BudgetEngine engine;
  final CalendarMonth month;
  final VoidCallback onAssign;

  @override
  State<DesktopBudgetMonth> createState() => _DesktopBudgetMonthState();
}

/// Below this content width the panel wraps under the table.
const _panelBesideWidth = 760.0;
const _panelWidth = 360.0;

/// The money columns, shared by the header, group totals and rows so they
/// line up.
const _assignedColumn = 100.0;
const _coveredColumn = 100.0;
const _activityColumn = 100.0;
const _availableColumn = 112.0;

class _DesktopBudgetMonthState extends State<DesktopBudgetMonth> {
  String? _selectedId;

  BudgetState get _state => widget.engine.state;

  Future<void> _addCategory() async {
    await openFlow<void>(
      context,
      builder: (_) => AddCategoryScreen(engine: widget.engine),
    );
    if (mounted) setState(() {});
  }

  Future<void> _moveMoney(String fromCategoryId) async {
    await openFlow<void>(
      context,
      builder: (_) => MoveMoneyScreen(
        engine: widget.engine,
        fromCategoryId: fromCategoryId,
        month: widget.month,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openArchived() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ArchivedCategoriesScreen(engine: widget.engine),
      ),
    );
    if (mounted) setState(() {});
  }

  void _assignAll() {
    final result = widget.engine.execute(
      AssignAllUnderfunded(month: widget.month),
    );
    setState(() {});
    if (result is Rejected && result.reason == Rejection.noChange) {
      _say(
        widget.engine.state.readyToAssign(widget.month).isPositive
            ? 'Nothing is underfunded.'
            : 'Nothing in Ready to Assign.',
      );
    }
  }

  void _reduceOverfunding() {
    final result = widget.engine.execute(
      ReduceOverfunding(month: widget.month),
    );
    setState(() {});
    if (result is Rejected && result.reason == Rejection.noChange) {
      _say('Nothing is overfunded.');
    }
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final month = widget.month;
    final groups = [
      for (final group in state.categoryGroups)
        (
          group,
          [
            for (final category in state.categories)
              if (category.groupId == group.id && !category.archived) category,
          ],
        ),
    ].where((entry) => entry.$2.isNotEmpty).toList();
    // The Category the panel shows, unless it has since been archived.
    final selected = switch (state.category(_selectedId ?? '')) {
      final category? when !category.archived => category,
      _ => null,
    };
    final overspending = state.categories.fold<Money>(
      Money.zero,
      (sum, category) => sum + state.cashOverspending(category.id, month),
    );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: ReadyToAssignCard(
                amount: state.readyToAssign(month),
                month: month,
                overspending: overspending,
                unaccounted: state.unaccounted(month),
                onAssign: widget.onAssign,
                onAssignAll: _assignAll,
                onReduceOverfunding: _reduceOverfunding,
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final table = _CategoryTable(
                    key: const ValueKey('budget-table'),
                    state: state,
                    month: month,
                    groups: groups,
                    selectedId: selected?.id,
                    onSelect: (category) =>
                        setState(() => _selectedId = category.id),
                    onAddCategory: _addCategory,
                    onMoveMoney: selected == null
                        ? null
                        : () => _moveMoney(selected.id),
                    onArchived: _openArchived,
                  );
                  final panel = selected == null
                      ? null
                      : _CategoryPanel(
                          key: const ValueKey('category-panel'),
                          engine: widget.engine,
                          state: state,
                          category: selected,
                          month: month,
                          onClose: () => setState(() => _selectedId = null),
                          onChanged: () => setState(() {}),
                        );
                  if (constraints.maxWidth < _panelBesideWidth) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: [table, ?panel],
                      ),
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                          child: table,
                        ),
                      ),
                      if (panel != null)
                        SizedBox(
                          width: _panelWidth,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(0, 0, 12, 16),
                            child: panel,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One line under a Category in the table: what is wrong, or how its Target
/// stands, and whether it is a problem.
(String, bool) _status(
  BudgetState state,
  Category category,
  CalendarMonth month,
) {
  final cash = state.cashOverspending(category.id, month);
  if (cash.isPositive) {
    return (
      'Overspent · ${cash.formatDollars()} comes out of '
          '${monthName(month.next)}’s Ready to Assign',
      true,
    );
  }
  final credit = state.creditOverspending(category.id, month);
  if (credit.isPositive) {
    return ('Overspent on a card · stays as unfunded card debt', true);
  }
  if (category.cardAccountId case final card?
      when state.unfundedDebt(card, month).isPositive) {
    return (
      '${state.unfundedDebt(card, month).formatDollars()} of card debt '
          'not funded',
      true,
    );
  }
  if (state.target(category.id) == null) return ('No Target', false);
  final outlook = targetOutlook(
    underfunded: state.underfunded(category.id, month),
    dated: state.datedGoal(category.id, month),
  );
  return (outlook.label, outlook.isProblem);
}

class _CategoryTable extends StatelessWidget {
  const _CategoryTable({
    super.key,
    required this.state,
    required this.month,
    required this.groups,
    required this.selectedId,
    required this.onSelect,
    required this.onAddCategory,
    required this.onMoveMoney,
    required this.onArchived,
  });

  final BudgetState state;
  final CalendarMonth month;
  final List<(CategoryGroup, List<Category>)> groups;
  final String? selectedId;
  final ValueChanged<Category> onSelect;
  final VoidCallback onAddCategory;

  /// Null until a Category is selected: money moves from a Category.
  final VoidCallback? onMoveMoney;

  /// Opens the archived Categories, which the table leaves out.
  final VoidCallback onArchived;

  @override
  Widget build(BuildContext context) {
    final label = TextStyle(
      fontSize: 11,
      letterSpacing: 0.88,
      color: context.palette.muted,
    );
    final archived = state.categories.where((c) => c.archived).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Row(
            children: [
              Expanded(child: Text('CATEGORY', style: label)),
              SizedBox(
                width: _assignedColumn,
                child: Text(
                  'ASSIGNED',
                  style: label,
                  textAlign: TextAlign.right,
                ),
              ),
              SizedBox(
                width: _coveredColumn,
                child: Text(
                  'COVERED',
                  style: label,
                  textAlign: TextAlign.right,
                ),
              ),
              SizedBox(
                width: _activityColumn,
                child: Text(
                  'ACTIVITY',
                  style: label,
                  textAlign: TextAlign.right,
                ),
              ),
              SizedBox(
                width: _availableColumn,
                child: Text(
                  'AVAILABLE',
                  style: label,
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
        ),
        for (final (group, categories) in groups) ...[
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: context.palette.card,
              border: Border.all(color: context.palette.cardBorder),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Material(
              color: Colors.transparent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _GroupTotals(
                    key: ValueKey('group-${group.id}'),
                    name: group.name,
                    assigned: categories.fold<Money>(
                      Money.zero,
                      (sum, c) => sum + state.assigned(c.id, month),
                    ),
                    covered: categories.fold<Money>(
                      Money.zero,
                      (sum, c) => sum + state.covered(c.id, month),
                    ),
                    activity: categories.fold<Money>(
                      Money.zero,
                      (sum, c) => sum + state.activity(c.id, month),
                    ),
                    available: categories.fold<Money>(
                      Money.zero,
                      (sum, c) => sum + state.available(c.id, month),
                    ),
                  ),
                  for (final category in categories)
                    _CategoryTableRow(
                      state: state,
                      category: category,
                      month: month,
                      selected: category.id == selectedId,
                      onTap: () => onSelect(category),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (groups.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 8, 8, 16),
            child: Hint(
              'No Categories yet. Add one to start giving your money a job.',
            ),
          ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: onAddCategory,
                child: const Text('Add category'),
              ),
            ),
            Expanded(
              child: OutlinedButton(
                onPressed: onMoveMoney,
                child: const Text('Move money'),
              ),
            ),
            if (archived > 0)
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('archived-categories'),
                  onPressed: onArchived,
                  child: Text('Archived ($archived)'),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _GroupTotals extends StatelessWidget {
  const _GroupTotals({
    super.key,
    required this.name,
    required this.assigned,
    required this.covered,
    required this.activity,
    required this.available,
  });

  final String name;
  final Money assigned;
  final Money covered;
  final Money activity;
  final Money available;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            name,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.muted,
            ),
          ),
        ),
        SizedBox(
          width: _assignedColumn,
          child: Text(
            assigned.format(),
            textAlign: TextAlign.right,
            style: amountStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.palette.inkSoft,
            ),
          ),
        ),
        SizedBox(
          width: _coveredColumn,
          child: Text(
            covered.format(),
            textAlign: TextAlign.right,
            style: amountStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.palette.inkSoft,
            ),
          ),
        ),
        SizedBox(
          width: _activityColumn,
          child: Text(
            activity.format(),
            textAlign: TextAlign.right,
            style: amountStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.palette.inkSoft,
            ),
          ),
        ),
        SizedBox(
          width: _availableColumn,
          child: Align(
            alignment: Alignment.centerRight,
            child: AvailablePill(available),
          ),
        ),
      ],
    ),
  );
}

class _CategoryTableRow extends StatelessWidget {
  const _CategoryTableRow({
    required this.state,
    required this.category,
    required this.month,
    required this.selected,
    required this.onTap,
  });

  final BudgetState state;
  final Category category;
  final CalendarMonth month;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (status, problem) = _status(state, category, month);
    return InkWell(
      key: ValueKey('category-${category.id}'),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? context.palette.zeroPill : null,
          border: Border(top: BorderSide(color: context.palette.divider)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 4,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    category.name,
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
                SizedBox(
                  width: _assignedColumn,
                  child: Text(
                    state.assigned(category.id, month).format(),
                    textAlign: TextAlign.right,
                    style: amountStyle(
                      fontSize: 13,
                      color: context.palette.muted,
                    ),
                  ),
                ),
                SizedBox(
                  width: _coveredColumn,
                  child: Text(
                    state.covered(category.id, month).format(),
                    key: ValueKey('covered-${category.id}'),
                    textAlign: TextAlign.right,
                    style: amountStyle(
                      fontSize: 13,
                      color: context.palette.muted,
                    ),
                  ),
                ),
                SizedBox(
                  width: _activityColumn,
                  child: Text(
                    state.activity(category.id, month).format(),
                    textAlign: TextAlign.right,
                    style: amountStyle(
                      fontSize: 13,
                      color: context.palette.inkSoft,
                    ),
                  ),
                ),
                SizedBox(
                  width: _availableColumn,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: AvailablePill(state.available(category.id, month)),
                  ),
                ),
              ],
            ),
            Text(
              status,
              key: ValueKey('status-${category.id}'),
              style: TextStyle(
                fontSize: 12,
                color: problem
                    ? context.palette.problemText
                    : context.palette.muted,
              ),
            ),
            if (category.cardAccountId == null)
              if (state.datedGoal(category.id, month) case final goal?)
                Text(
                  [
                    ?monthShareText(goal),
                    totalGoalText(goal, month),
                  ].join(' · '),
                  key: ValueKey('dated-${category.id}'),
                  style: TextStyle(fontSize: 12, color: context.palette.muted),
                ),
          ],
        ),
      ),
    );
  }
}

/// The selected Category's panel: its Available, its Target and Automation
/// Mode, and the month's recent activity.
class _CategoryPanel extends StatelessWidget {
  const _CategoryPanel({
    super.key,
    required this.engine,
    required this.state,
    required this.category,
    required this.month,
    required this.onClose,
    required this.onChanged,
  });

  final BudgetEngine engine;
  final BudgetState state;
  final Category category;
  final CalendarMonth month;
  final VoidCallback onClose;
  final VoidCallback onChanged;

  Future<void> _editTarget(BuildContext context) async {
    await openFlow<void>(
      context,
      builder: (_) => SetTargetScreen(
        engine: engine,
        categoryId: category.id,
        month: month,
      ),
    );
    onChanged();
  }

  void _setMode(AutomationMode mode) {
    engine.execute(SetAutomationMode(categoryId: category.id, mode: mode));
    onChanged();
  }

  Future<void> _allMonths(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CategoryHistoryScreen(
          engine: engine,
          categoryId: category.id,
          through: month,
        ),
      ),
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final available = state.available(category.id, month);
    final lines = [
      for (final transaction in state.transactions.reversed)
        if (CalendarMonth.of(transaction.date) == month)
          for (final line in transaction.lines)
            if (line.category == category.id) (transaction, line),
    ].take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        CardBox(
          padding: const EdgeInsets.fromLTRB(18, 10, 10, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      category.name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    tooltip: 'Close panel',
                    icon: const Icon(Icons.close, size: 20),
                    color: context.palette.muted,
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 40,
                    ),
                  ),
                ],
              ),
              Text(
                '${state.categoryGroup(category.groupId)?.name} · '
                '${formatMonth(month)}',
                style: TextStyle(fontSize: 12, color: context.palette.muted),
              ),
              const SizedBox(height: 10),
              Text(
                'AVAILABLE',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 0.88,
                  color: context.palette.muted,
                ),
              ),
              Text(
                available.formatDollars(),
                key: const ValueKey('panel-available'),
                style: amountStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w600,
                  color: available.isNegative
                      ? context.palette.problemText
                      : available.isPositive
                      ? context.palette.positiveText
                      : context.palette.ink,
                ).copyWith(letterSpacing: -0.6),
              ),
            ],
          ),
        ),
        TargetSection(
          state: state,
          categoryId: category.id,
          month: month,
          onEdit: () => _editTarget(context),
          onMode: _setMode,
        ),
        CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 8, 2),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Recent activity',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _allMonths(context),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('All months'),
                    ),
                  ],
                ),
              ),
              for (final (transaction, line) in lines)
                _PanelActivityRow(
                  payee: transaction.payee,
                  detail:
                      '${formatDay(transaction.date)} · '
                      '${state.account(transaction.accountId)?.name}',
                  amount: line.amount,
                ),
              if (lines.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(18, 0, 18, 16),
                  child: Hint('No transactions this month.'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PanelActivityRow extends StatelessWidget {
  const _PanelActivityRow({
    required this.payee,
    required this.detail,
    required this.amount,
  });

  final String payee;
  final String detail;
  final Money amount;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 48),
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.palette.divider)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(payee, style: const TextStyle(fontSize: 14)),
              Text(
                detail,
                style: TextStyle(fontSize: 12, color: context.palette.muted),
              ),
            ],
          ),
        ),
        Text(amount.format(), style: amountStyle(fontSize: 13)),
      ],
    ),
  );
}
