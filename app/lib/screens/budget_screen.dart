import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../flows.dart';
import '../services.dart';
import '../theme.dart';
import '../widgets.dart';
import 'add_account_screen.dart';
import 'add_category_screen.dart';
import 'assign_screen.dart';
import 'budget_desktop.dart';
import 'budget_switcher.dart';
import 'category_screen.dart';
import 'new_transaction_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'target_parts.dart';

/// The Budget month (canvas: Main): Ready to Assign with the Assign
/// button, then each category group's Categories with their Assigned and
/// Available for the month.
///
/// The first time a budget opens in a month, an automation run starts for
/// that month (ticket 08).
class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key, required this.engine});

  final BudgetEngine engine;

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  var _month = thisMonth();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _firstOpenRun());
  }

  Future<void> _firstOpenRun() async {
    final budget = widget.engine.state.budget;
    if (budget == null) return;
    final prefs = AppServicesScope.of(context).prefs;
    final month = thisMonth();
    if (await prefs.readAutomationMonth(budget.id) == month) return;
    await prefs.writeAutomationMonth(budget.id, month);
    if (!mounted) return;
    if (widget.engine.execute(RunAutomation(month: month)) is Accepted) {
      setState(() {});
    }
  }

  /// A run by hand, then the month's Suggestion Batch. On a phone the run
  /// comes first. On desktop the sheet opens without writing anything, so Esc
  /// changes nothing, and the run happens when the batch is accepted.
  Future<void> _assign() {
    final window = DesktopWindowScope.maybeOf(context);
    if (window == null) {
      widget.engine.execute(RunAutomation(month: thisMonth()));
      return _openFlow(AssignScreen(engine: widget.engine));
    }
    return _openFlow(
      AssignScreen(
        engine: widget.engine,
        month: window.month,
        runAutomationOnAccept: true,
      ),
    );
  }

  /// Fills every underfunded Target, in priority order, from Ready to
  /// Assign. The person pressed this, so it doesn't skip Off Categories.
  void _assignAll() {
    final result = widget.engine.execute(AssignAllUnderfunded(month: _month));
    setState(() {});
    if (result is Rejected && result.reason == Rejection.noChange) {
      _say(
        widget.engine.state.readyToAssign(_month).isPositive
            ? 'Nothing is underfunded.'
            : 'Nothing in Ready to Assign.',
      );
    }
  }

  /// Returns anything above a Target's holding to Ready to Assign.
  void _reduceOverfunding() {
    final result = widget.engine.execute(ReduceOverfunding(month: _month));
    setState(() {});
    if (result is Rejected && result.reason == Rejection.noChange) {
      _say('Nothing is overfunded.');
    }
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    setState(() {}); // The engine's state may have changed.
  }

  /// Opens one of the short flows (ticket 60), then shows the new numbers.
  Future<void> _openFlow(Widget screen) async {
    await openFlow<void>(context, builder: (_) => screen);
    if (mounted) setState(() {});
  }

  Future<void> _openSearch() =>
      _open(TransactionSearchScreen(engine: widget.engine));

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final state = engine.state;
    // In the desktop window the month is the wide table and side panel
    // (ticket 62); its toolbar carries the budget name, the month and
    // Settings, so the phone's header is not repeated here.
    if (DesktopWindowScope.maybeOf(context) case final window?) {
      return DesktopBudgetMonth(
        engine: engine,
        month: window.month,
        onAssign: _assign,
      );
    }
    final month = _month;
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
    // Matches the header's own check: the page's 20px side padding, so the
    // columns tighten exactly when the header stacks the month.
    final compact = _isCompact(
      MediaQuery.sizeOf(context).width - 40,
      MediaQuery.textScalerOf(context).scale(1),
    );

    return Scaffold(
      bottomNavigationBar: MainNav(engine: engine, current: Section.budget),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final name = Semantics(
                        button: true,
                        label: 'Switch budget',
                        child: InkWell(
                          onTap: () => showBudgetSwitcher(context),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Flexible(
                                  child: Text(
                                    state.budget?.name ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const Icon(Icons.keyboard_arrow_down, size: 16),
                              ],
                            ),
                          ),
                        ),
                      );
                      final switcher = MonthSwitcher(
                        month: month,
                        onChanged: (changed) =>
                            setState(() => _month = changed),
                      );
                      final settings = IconButton(
                        onPressed: () => _open(
                          SettingsScreen(
                            engine: widget.engine,
                            services: AppServicesScope.of(context),
                          ),
                        ),
                        tooltip: 'Settings',
                        icon: const Icon(Icons.settings_outlined),
                        color: context.palette.ink,
                        iconSize: 22,
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                      );
                      final search = IconButton(
                        onPressed: _openSearch,
                        tooltip: 'Search transactions',
                        icon: const Icon(Icons.search),
                        color: context.palette.ink,
                        iconSize: 22,
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                      );
                      // A narrow phone, a crowded row, or large text gives
                      // the month its own line so nothing is clipped.
                      final compact =
                          _isCompact(
                            constraints.maxWidth,
                            MediaQuery.textScalerOf(context).scale(1),
                          ) ||
                          constraints.maxWidth < _headerSingleRowWidth;
                      if (!compact) {
                        return Row(
                          children: [
                            Expanded(child: name),
                            switcher,
                            search,
                            settings,
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 6,
                        children: [
                          Row(
                            children: [
                              Expanded(child: name),
                              search,
                              settings,
                            ],
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: switcher,
                          ),
                        ],
                      );
                    },
                  ),
                  ReadyToAssignCard(
                    amount: state.readyToAssign(thisMonth()),
                    onAssign: _assign,
                    unaccounted: state.unaccounted(thisMonth()),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          key: const ValueKey('assign-all'),
                          onPressed: _assignAll,
                          icon: const Icon(Icons.playlist_add_check, size: 16),
                          label: const Text('Assign all'),
                        ),
                        TextButton.icon(
                          key: const ValueKey('reduce-overfunding'),
                          onPressed: _reduceOverfunding,
                          icon: const Icon(Icons.unfold_less, size: 16),
                          label: const Text('Reduce overfunding'),
                        ),
                      ],
                    ),
                  ),
                  _ColumnLabels(compact: compact),
                  for (final (group, categories) in groups) ...[
                    _GroupCard(
                      name: group.name,
                      children: [
                        for (final category in categories)
                          _CategoryRow(
                            state: state,
                            category: category,
                            month: month,
                            compact: compact,
                            onTap: () => _open(
                              CategoryScreen(
                                engine: engine,
                                categoryId: category.id,
                                month: month,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (groups.isEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(8, 8, 8, 16),
                      child: Hint(
                        'No Categories yet. Add one to start giving your '
                        'money a job.',
                      ),
                    ),
                  const SizedBox(height: 6),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () =>
                            _openFlow(NewTransactionScreen(engine: engine)),
                        child: const Text('New transaction'),
                      ),
                      OutlinedButton(
                        onPressed: () =>
                            _openFlow(AddCategoryScreen(engine: engine)),
                        child: const Text('Add category'),
                      ),
                      OutlinedButton(
                        onPressed: () =>
                            _openFlow(AddAccountScreen(engine: engine)),
                        child: const Text('Add account'),
                      ),
                    ],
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

/// A narrow phone, or large text: the month takes its own line, so nothing is
/// clipped.
bool _isCompact(double width, double textScale) =>
    width < 340 || textScale > _largeText;

/// The width the header needs for one row: the month switcher's two 48 px
/// targets around a 96 px month, Search and Settings at 48 px each, and room
/// for a short or medium budget name beside its chevron.
///
/// A 390 px phone leaves 350 px inside the header's padding, which would cut
/// "Home" down to "Ho...". Below this width the month takes its own line.
const _headerSingleRowWidth = 404.0;

/// Above this scale a Category row puts its money on its own line under the
/// name, so the figures grow with the text instead of being shrunk to fit a
/// fixed column.
const _largeText = 1.3;

const _assignedWidth = 84.0;
const _availableWidth = 96.0;
const _compactAssignedWidth = 68.0;
const _compactAvailableWidth = 80.0;

/// The gap between the Assigned and Available columns when they sit on their
/// own line.
const _moneyGap = 8.0;

/// The Category group card's 1 px border on each side. The rows' content is
/// inset by it, so the headings outside the card give up the same 2 px to keep
/// their columns over the rows'.
const _cardBorder = 2.0;

/// The Assigned and Available column widths for a row.
class _MoneyColumns {
  const _MoneyColumns(this.assigned, this.available);

  final double assigned;
  final double available;
}

/// The money columns for a row [innerWidth] wide at [textScale].
///
/// Up to [_largeText] these are the ledger's fixed columns. Above it the row
/// stacks and the columns grow with the text, so 200% text gets 200% figures.
/// They stop growing at 200%; beyond that the row is out of width and the
/// figure's `FittedBox` scales it down, so nothing overflows.
_MoneyColumns _moneyColumns(
  double innerWidth,
  double textScale, {
  required bool compact,
}) {
  if (textScale <= _largeText) {
    return compact
        ? const _MoneyColumns(_compactAssignedWidth, _compactAvailableWidth)
        : const _MoneyColumns(_assignedWidth, _availableWidth);
  }
  final scale = textScale > 2 ? 2.0 : textScale;
  final assigned = _compactAssignedWidth * scale;
  final available = _compactAvailableWidth * scale;
  final room = innerWidth - assigned - _moneyGap;
  return _MoneyColumns(assigned, available < room ? available : room);
}

class _ColumnLabels extends StatelessWidget {
  const _ColumnLabels({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final style = TextStyle(
      fontSize: 11,
      letterSpacing: 0.88,
      color: context.palette.muted,
    );
    Widget label(String text, double width) => SizedBox(
      width: width,
      child: Align(
        alignment: Alignment.centerRight,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text, style: style),
        ),
      ),
    );
    final category = Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('CATEGORY', style: style),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = _moneyColumns(
            constraints.maxWidth - _cardBorder,
            textScale,
            compact: compact,
          );
          final assigned = label('ASSIGNED', columns.assigned);
          final available = label('AVAILABLE', columns.available);
          if (textScale > _largeText) {
            // The rows' money sits under the name, so the headings stack too
            // rather than squeezing CATEGORY into the last few pixels.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                category,
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: _moneyGap,
                  children: [assigned, available],
                ),
              ],
            );
          }
          return Row(
            spacing: 8,
            children: [
              Expanded(child: category),
              assigned,
              available,
            ],
          );
        },
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.name, required this.children});

  final String name;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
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
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Text(
              name,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.palette.muted,
              ),
            ),
          ),
          ...children,
        ],
      ),
    ),
  );
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.state,
    required this.category,
    required this.month,
    required this.compact,
    required this.onTap,
  });

  final BudgetState state;
  final Category category;
  final CalendarMonth month;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final amount = state.available(category.id, month);
    final target = state.target(category.id);
    final outlook = target == null
        ? null
        : targetOutlook(
            target: target,
            month: month,
            available: amount,
            underfunded: state.underfunded(category.id, month),
          );
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.palette.divider)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final columns = _moneyColumns(
              constraints.maxWidth,
              textScale,
              compact: compact,
            );
            final name = Text(
              category.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15),
            );
            final assigned = SizedBox(
              width: columns.assigned,
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    state.assigned(category.id, month).format(),
                    textAlign: TextAlign.right,
                    style: amountStyle(
                      fontSize: 13,
                      color: context.palette.muted,
                    ),
                  ),
                ),
              ),
            );
            final available = SizedBox(
              width: columns.available,
              child: Align(
                alignment: Alignment.centerRight,
                child: AvailablePill(amount),
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                if (textScale > _largeText) ...[
                  // Large text: the money gets its own line under the name, so
                  // both the Category and the figures can grow. The name never
                  // runs into the amounts.
                  name,
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    spacing: _moneyGap,
                    children: [assigned, available],
                  ),
                ] else
                  Row(
                    children: [
                      Expanded(child: name),
                      assigned,
                      available,
                    ],
                  ),
                if (state.covered(category.id, month) case final covered
                    when covered.isPositive)
                  Text(
                    '${covered.formatDollars()} assigned to cover '
                    'overspending',
                    key: ValueKey('covered-${category.id}'),
                    style: TextStyle(
                      fontSize: 12,
                      color: context.palette.muted,
                    ),
                  ),
                for (final note in [
                  if (state.cashOverspending(category.id, month).isPositive)
                    'Overspent · comes out of '
                        '${monthName(month.next)}’s Ready to Assign',
                  if (state.creditOverspending(category.id, month).isPositive)
                    'Overspent on a card · stays as unfunded card debt',
                  if (category.cardAccountId case final card?
                      when state.unfundedDebt(card, month).isPositive)
                    '${state.unfundedDebt(card, month).formatDollars()} of card '
                        'debt not funded',
                ])
                  Text(
                    note,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.palette.problemText,
                    ),
                  ),
                if (outlook != null && outlook.state != TargetGoalState.met)
                  Text(
                    outlook.label,
                    key: ValueKey('target-${category.id}'),
                    style: TextStyle(
                      fontSize: 12,
                      color: outlook.isProblem
                          ? context.palette.problemText
                          : context.palette.muted,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
