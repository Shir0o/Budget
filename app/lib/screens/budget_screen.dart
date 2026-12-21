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

  /// Shows what each Category holds beyond its Target, or all of its
  /// Available when it has no Target, and returns the ticked ones to Ready
  /// to Assign once the person confirms. Card Payment Categories and
  /// overspent ones never appear.
  Future<void> _returnExtra() async {
    final extra = returnableExtra(widget.engine.state, _month);
    if (extra.isEmpty) {
      _say('Nothing extra to return.');
      return;
    }
    final chosen = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _ReturnExtraDialog(
        extra: extra,
        hasTarget: (id) => widget.engine.state.target(id) != null,
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    widget.engine.execute(ReturnExtra(month: _month, categoryIds: chosen));
    setState(() {});
  }

  /// Opens the month picker from the title and shows the month chosen.
  Future<void> _pickMonth(CalendarMonth month) async {
    final picked = await showModalBottomSheet<CalendarMonth>(
      context: context,
      showDragHandle: true,
      builder: (_) => _MonthPicker(month: month),
    );
    if (picked != null && mounted) setState(() => _month = picked);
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

    return Scaffold(
      bottomNavigationBar: MainNav(engine: engine, current: Section.budget),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _MonthTitle(
                          month: month,
                          onTap: () => _pickMonth(month),
                        ),
                      ),
                      IconButton(
                        onPressed: _openSearch,
                        tooltip: 'Search transactions',
                        icon: const Icon(Icons.search),
                        color: context.palette.ink,
                        iconSize: 22,
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                      ),
                      IconButton(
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
                      ),
                    ],
                  ),
                  _ReadyToAssignBar(
                    amount: state.readyToAssign(thisMonth()),
                    onAssign: _assign,
                    unaccounted: state.unaccounted(thisMonth()),
                  ),
                  _MonthSummary(state: state, month: month),
                ],
              ),
            ),
            Expanded(
              // A sideways swipe on the month moves to the next or last one.
              child: GestureDetector(
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (velocity.abs() < _swipeVelocity) return;
                  setState(
                    () => _month = velocity < 0 ? month.next : month.previous,
                  );
                },
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  children: [
                    if (groups.isNotEmpty) const _ColumnHeadings(),
                    for (final (group, categories) in groups) ...[
                      _GroupCard(
                        name: group.name,
                        children: [
                          for (final category in categories)
                            _CategoryRow(
                              state: state,
                              category: category,
                              month: month,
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
                    // Off the top of the month, so the Categories start higher.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          TextButton.icon(
                            key: const ValueKey('assign-all'),
                            onPressed: _assignAll,
                            icon: const Icon(
                              Icons.playlist_add_check,
                              size: 16,
                            ),
                            label: const Text('Assign all'),
                          ),
                          TextButton.icon(
                            key: const ValueKey('return-extra'),
                            onPressed: _returnExtra,
                            icon: const Icon(Icons.undo, size: 16),
                            label: const Text('Return extra'),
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
            ),
          ],
        ),
      ),
    );
  }
}

/// Above this scale a Category row puts its figures on their own line under
/// the name, so they grow with the text instead of being shrunk to fit.
const _largeText = 1.3;

/// How fast a sideways swipe must be, in logical px per second, to change the
/// month, so a slow drag while scrolling doesn't.
const _swipeVelocity = 300.0;

/// The money columns at 1x: Goal, Spent and Available.
const _goalWidth = 64.0;
const _spentWidth = 72.0;
const _availableWidth = 84.0;
const _columnGap = 6.0;

/// What was spent from [categoryId] in [month]: its outflows less refunds,
/// never below zero. Card Payment Categories have none; their Activity is
/// card spending moved in, not money spent.
Money _spent(BudgetState state, Category category, CalendarMonth month) {
  if (category.cardAccountId != null) return Money.zero;
  final activity = state.activity(category.id, month);
  return activity.isNegative ? -activity : Money.zero;
}

TargetOutlook? _outlook(
  BudgetState state,
  Category category,
  CalendarMonth month,
) {
  final target = state.target(category.id);
  if (target == null) return null;
  return targetOutlook(
    target: target,
    month: month,
    available: state.available(category.id, month),
    underfunded: state.underfunded(category.id, month),
  );
}

/// The phone's Ready to Assign: one slim ink bar with the amount under its
/// label and the Assign button beside them, so the month's Categories start
/// near the top. The desktop keeps the full [ReadyToAssignCard].
class _ReadyToAssignBar extends StatelessWidget {
  const _ReadyToAssignBar({
    required this.amount,
    required this.onAssign,
    required this.unaccounted,
  });

  final Money amount;
  final VoidCallback onAssign;
  final Money unaccounted;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final warning = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: palette.problemOnDark,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            MediaQuery.textScalerOf(context).scale(1) > _largeText ||
            constraints.maxWidth < 300;
        final label = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
          children: [
            Text(
              'READY TO ASSIGN',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.88,
                color: palette.heroLabel,
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                amount.formatDollars(),
                maxLines: 1,
                style: amountStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: amount.isNegative
                      ? palette.problemOnDark
                      : palette.onHero,
                ),
              ),
            ),
            if (amount.isNegative) Text('Over-assigned', style: warning),
          ],
        );
        final assign = FilledButton(
          onPressed: onAssign,
          style: FilledButton.styleFrom(
            backgroundColor: palette.heroAccent,
            foregroundColor: palette.onHeroAccent,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 20),
          ),
          child: const Text('Assign'),
        );
        return Container(
          padding: stacked
              ? const EdgeInsets.fromLTRB(16, 12, 16, 12)
              : const EdgeInsets.fromLTRB(16, 10, 10, 10),
          decoration: BoxDecoration(
            color: palette.hero,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              if (stacked)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [label, assign],
                )
              else
                Row(
                  spacing: 12,
                  children: [
                    Expanded(child: label),
                    assign,
                  ],
                ),
              if (unaccounted != Money.zero)
                Text(
                  unaccounted.isNegative
                      ? 'Off by ${(-unaccounted).formatDollars()}: Ready to '
                            'Assign and your Categories hold more than your '
                            'cash'
                      : 'Off by ${unaccounted.formatDollars()}: Ready to '
                            'Assign and your Categories hold less than your '
                            'cash',
                  key: const ValueKey('rta-unaccounted'),
                  style: warning,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The month as the page's title: "December" with the year beside it. A tap
/// opens the month picker.
class _MonthTitle extends StatelessWidget {
  const _MonthTitle({required this.month, required this.onTap});

  final CalendarMonth month;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Pick a month, ${formatMonth(month)}',
    excludeSemantics: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: FittedBox(
          // A long month at large text shrinks rather than being cut.
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            key: const ValueKey('month-title'),
            TextSpan(
              children: [
                TextSpan(
                  text: monthName(month),
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextSpan(
                  text: '  ${month.year} ',
                  style: TextStyle(fontSize: 16, color: context.palette.muted),
                ),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Icon(
                    Icons.keyboard_arrow_down,
                    size: 18,
                    color: context.palette.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A sheet with the year and its twelve months. Pops the month tapped.
class _MonthPicker extends StatefulWidget {
  const _MonthPicker({required this.month});

  final CalendarMonth month;

  @override
  State<_MonthPicker> createState() => _MonthPickerState();
}

class _MonthPickerState extends State<_MonthPicker> {
  late var _year = widget.month.year;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: () => setState(() => _year--),
                  tooltip: 'Previous year',
                  icon: Icon(Icons.chevron_left, color: palette.muted),
                ),
                SizedBox(
                  width: 72,
                  child: Text(
                    '$_year',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _year++),
                  tooltip: 'Next year',
                  icon: Icon(Icons.chevron_right, color: palette.muted),
                ),
              ],
            ),
            GridView(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                mainAxisExtent: 48,
              ),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var m = 1; m <= 12; m++)
                  _monthButton(context, CalendarMonth(_year, m)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _monthButton(BuildContext context, CalendarMonth month) {
    final palette = context.palette;
    final selected = month == widget.month;
    final label = formatMonth(month).substring(0, 3);
    return Semantics(
      selected: selected,
      child: selected
          ? FilledButton(
              onPressed: () => Navigator.of(context).pop(month),
              child: Text(label),
            )
          : OutlinedButton(
              onPressed: () => Navigator.of(context).pop(month),
              style: OutlinedButton.styleFrom(
                foregroundColor: month == thisMonth()
                    ? palette.accent
                    : palette.ink,
              ),
              child: Text(label),
            ),
    );
  }
}

/// The money columns' headings, once above the groups.
class _ColumnHeadings extends StatelessWidget {
  const _ColumnHeadings();

  @override
  Widget build(BuildContext context) {
    // At large text the figures sit under each name, so the headings would
    // label nothing.
    if (MediaQuery.textScalerOf(context).scale(1) > _largeText) {
      return const SizedBox.shrink();
    }
    final style = TextStyle(
      fontSize: 11,
      letterSpacing: 0.88,
      color: context.palette.muted,
    );
    Widget heading(String text, double width, TextAlign align) => SizedBox(
      width: width,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: align == TextAlign.center
            ? Alignment.center
            : Alignment.centerRight,
        child: Text(text, style: style),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 2, 13, 6),
      child: Row(
        spacing: _columnGap,
        children: [
          Expanded(child: Text('CATEGORY', style: style)),
          heading('GOAL', _goalWidth, TextAlign.center),
          heading('SPENT', _spentWidth, TextAlign.right),
          heading('AVAILABLE', _availableWidth, TextAlign.right),
        ],
      ),
    );
  }
}

/// One line under Ready to Assign: what the month's Categories spent, and
/// how many Targets are met, on track and short.
class _MonthSummary extends StatelessWidget {
  const _MonthSummary({required this.state, required this.month});

  final BudgetState state;
  final CalendarMonth month;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    var spent = Money.zero;
    var met = 0, onTrack = 0, short = 0;
    for (final category in state.categories) {
      if (category.archived) continue;
      spent = spent + _spent(state, category, month);
      switch (_outlook(state, category, month)?.state) {
        case TargetGoalState.met:
          met++;
        case TargetGoalState.onTrack:
          onTrack++;
        case TargetGoalState.monthShort:
          short++;
        case TargetGoalState.none || null:
          break;
      }
    }
    final goals = [
      if (met > 0)
        TextSpan(
          text: '$met met',
          style: TextStyle(color: palette.positiveText),
        ),
      if (onTrack > 0) TextSpan(text: '$onTrack on track'),
      if (short > 0)
        TextSpan(
          text: '$short short',
          style: TextStyle(color: palette.problemText),
        ),
    ];
    return Text.rich(
      key: const ValueKey('month-summary'),
      TextSpan(
        style: TextStyle(fontSize: 12, color: palette.inkSoft),
        children: [
          const TextSpan(text: 'Spent '),
          TextSpan(
            text: spent.formatDollars(),
            style: amountStyle(fontSize: 12, color: palette.inkSoft),
          ),
          if (goals.isNotEmpty) ...[
            const TextSpan(text: ' · Goals: '),
            for (final (index, goal) in goals.indexed) ...[
              if (index > 0) const TextSpan(text: ', '),
              goal,
            ],
          ],
        ],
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

/// A Category's month as a ledger row: its name, then whether its goal is
/// met, what was spent and its Available. Assigned isn't shown here; the
/// Category screen breaks Available down into Carry, Assigned and Activity.
/// Lines under the row say what needs saying: overspending, money assigned
/// to cover it, and a goal that is short or only on track.
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.state,
    required this.category,
    required this.month,
    required this.onTap,
  });

  final BudgetState state;
  final Category category;
  final CalendarMonth month;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final amount = state.available(category.id, month);
    final outlook = _outlook(state, category, month);
    final isCardPayment = category.cardAccountId != null;
    final spent = _spent(state, category, month);
    final large = MediaQuery.textScalerOf(context).scale(1) > _largeText;
    final caption = TextStyle(fontSize: 12, color: palette.muted);
    final name = Text(
      category.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15),
    );
    final goal = switch (outlook?.state) {
      TargetGoalState.met => ('✓ met', palette.positiveText),
      TargetGoalState.monthShort => (
        '${state.underfunded(category.id, month).format()} short',
        palette.problemText,
      ),
      TargetGoalState.onTrack => ('on track', palette.muted),
      _ => ('—', palette.muted),
    };
    final spentText = isCardPayment ? '—' : spent.format();
    Widget fitted(Widget child, double width, Alignment alignment) => SizedBox(
      width: width,
      child: Align(
        alignment: alignment,
        child: FittedBox(fit: BoxFit.scaleDown, child: child),
      ),
    );
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.divider)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 5,
          children: [
            if (large) ...[
              // Large text: the figures get their own line under the name,
              // so both can grow. The goal moves into the lines below.
              name,
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Text(
                      isCardPayment ? '' : 'Spent ${spent.formatDollars()}',
                      key: ValueKey('spent-${category.id}'),
                      style: caption,
                    ),
                  ),
                  AvailablePill(amount),
                ],
              ),
            ] else
              Row(
                spacing: _columnGap,
                children: [
                  Expanded(child: name),
                  fitted(
                    Text(
                      goal.$1,
                      key: ValueKey('goal-${category.id}'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: goal.$2,
                      ),
                    ),
                    _goalWidth,
                    Alignment.center,
                  ),
                  fitted(
                    Text(
                      spentText,
                      key: ValueKey('spent-${category.id}'),
                      style: amountStyle(fontSize: 13, color: palette.inkSoft),
                    ),
                    _spentWidth,
                    Alignment.centerRight,
                  ),
                  fitted(
                    AvailablePill(amount),
                    _availableWidth,
                    Alignment.centerRight,
                  ),
                ],
              ),
            if (outlook != null &&
                (large || outlook.state != TargetGoalState.met))
              Text(
                outlook.label,
                key: ValueKey('target-${category.id}'),
                style: TextStyle(
                  fontSize: 12,
                  color: switch (outlook.state) {
                    TargetGoalState.met => palette.positiveText,
                    TargetGoalState.monthShort => palette.problemText,
                    _ => palette.muted,
                  },
                ),
              ),
            if (state.covered(category.id, month) case final covered
                when covered.isPositive)
              Text(
                '${covered.formatDollars()} assigned to cover '
                'overspending',
                key: ValueKey('covered-${category.id}'),
                style: caption,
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
                style: TextStyle(fontSize: 12, color: palette.problemText),
              ),
          ],
        ),
      ),
    );
  }
}

/// The list "Return extra" asks about: each Category and what would go back
/// to Ready to Assign, ticked, so the person can keep one before confirming.
class _ReturnExtraDialog extends StatefulWidget {
  const _ReturnExtraDialog({required this.extra, required this.hasTarget});

  final List<(Category, Money)> extra;
  final bool Function(String categoryId) hasTarget;

  @override
  State<_ReturnExtraDialog> createState() => _ReturnExtraDialogState();
}

class _ReturnExtraDialogState extends State<_ReturnExtraDialog> {
  late final _chosen = {for (final (category, _) in widget.extra) category.id};

  @override
  Widget build(BuildContext context) {
    var total = Money.zero;
    for (final (category, amount) in widget.extra) {
      if (_chosen.contains(category.id)) total = total + amount;
    }
    return AlertDialog(
      title: const Text('Return extra to Ready to Assign?'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(
              'Above its goal, or everything in a Category without a goal.',
              style: TextStyle(fontSize: 13, color: context.palette.muted),
            ),
            const SizedBox(height: 8),
            for (final (category, amount) in widget.extra)
              CheckboxListTile(
                key: ValueKey('return-${category.id}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _chosen.contains(category.id),
                onChanged: (checked) => setState(
                  () => checked == true
                      ? _chosen.add(category.id)
                      : _chosen.remove(category.id),
                ),
                title: Text(category.name),
                subtitle: Text(
                  widget.hasTarget(category.id) ? 'Above its goal' : 'No goal',
                ),
                secondary: Text(
                  amount.formatDollars(),
                  style: amountStyle(fontSize: 13),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.of(context).pop(Set.of(_chosen)),
          child: Text('Return ${total.formatDollars()}'),
        ),
      ],
    );
  }
}
