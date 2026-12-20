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
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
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
                          icon: const Icon(Icons.playlist_add_check, size: 16),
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

/// The width the header needs for one row: the month switcher's two 44 px
/// targets around a 96 px month, Search and Settings at 44 px each, and room
/// for a short budget name beside its chevron.
///
/// A 412 px phone (a Pixel Pro) leaves 372 px inside the header's padding,
/// which keeps a name like "Home" whole, so the month shares its row and the
/// Categories start higher. A 390 px phone, at 350 px, would cut it to "Ho...",
/// so below this width the month takes its own line.
const _headerSingleRowWidth = 372.0;

/// Above this scale a Category row puts its Available on its own line under
/// the name, so the figure grows with the text instead of being shrunk to fit.
const _largeText = 1.3;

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

/// The phone's Ready to Assign: one slim ink bar with the amount beside the
/// Assign button, so the month's Categories start near the top. The desktop
/// keeps the full [ReadyToAssignCard].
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
        if (amount.isNegative) Text('Over-assigned', style: warning),
      ],
    );
    final figure = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(
        amount.formatDollars(),
        maxLines: 1,
        style: amountStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: amount.isNegative ? palette.problemOnDark : palette.onHero,
        ),
      ),
    );
    final button = FilledButton(
      onPressed: onAssign,
      style: FilledButton.styleFrom(
        backgroundColor: palette.heroAccent,
        foregroundColor: palette.onHeroAccent,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
      ),
      child: const Text('Assign'),
    );
    // Large text leaves too little width for the figure beside the label and
    // the button, so the bar stacks.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > _largeText;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
      decoration: BoxDecoration(
        color: palette.hero,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          if (stacked) ...[
            label,
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: figure),
                ),
                button,
              ],
            ),
          ] else
            Row(
              spacing: 10,
              children: [
                Expanded(child: label),
                Flexible(child: figure),
                button,
              ],
            ),
          if (unaccounted != Money.zero)
            Padding(
              padding: const EdgeInsets.only(right: 10, bottom: 4),
              child: Text(
                unaccounted.isNegative
                    ? 'Off by ${(-unaccounted).formatDollars()}: Ready to '
                          'Assign and your Categories hold more than your cash'
                    : 'Off by ${unaccounted.formatDollars()}: Ready to Assign '
                          'and your Categories hold less than your cash',
                key: const ValueKey('rta-unaccounted'),
                style: warning,
              ),
            ),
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
            child: Row(
              spacing: 8,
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
                // The one money column the rows show, named once per group.
                Text(
                  'AVAILABLE',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.88,
                    color: context.palette.muted,
                  ),
                ),
              ],
            ),
          ),
          ...children,
        ],
      ),
    ),
  );
}

/// A Category's month: its name and Available, a bar of what's been spent
/// from what it had, and one line saying what was spent and how its Target
/// stands. Assigned isn't shown here; the Category screen breaks Available
/// down into Carry, Assigned and Activity.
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
    // What the Category had to spend this month: what's gone plus what's
    // left.
    final had = spent + (amount.isPositive ? amount : Money.zero);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final caption = TextStyle(fontSize: 12, color: palette.muted);
    final name = Text(
      category.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15),
    );
    final available = AvailablePill(amount);
    final status = <Widget>[
      if (!isCardPayment)
        Text(
          spent.isPositive && had.isPositive
              ? 'Spent ${spent.formatDollars()} of ${had.formatDollars()}'
              : spent.isPositive
              ? 'Spent ${spent.formatDollars()}'
              : 'Nothing spent yet',
          key: ValueKey('spent-${category.id}'),
          style: caption,
        ),
      if (outlook != null)
        Text(
          outlook.label,
          key: ValueKey('target-${category.id}'),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: switch (outlook.state) {
              TargetGoalState.met => palette.positiveText,
              TargetGoalState.monthShort => palette.problemText,
              _ => palette.muted,
            },
          ),
        ),
    ];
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
            if (textScale > _largeText) ...[
              // Large text: Available gets its own line under the name, so
              // both can grow. The name never runs into the figure.
              name,
              Align(alignment: Alignment.centerRight, child: available),
            ] else
              Row(
                spacing: 8,
                children: [
                  Expanded(child: name),
                  available,
                ],
              ),
            if (!isCardPayment && had.isPositive)
              _SpentBar(
                fraction: spent.cents / had.cents,
                over: amount.isNegative,
              ),
            if (status.isNotEmpty)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final (index, part) in status.indexed) ...[
                    if (index > 0) Text(' · ', style: caption),
                    part,
                  ],
                ],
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

/// A thin bar of what's been spent from what a Category had this month. It
/// turns problem orange when the Category is overspent.
class _SpentBar extends StatelessWidget {
  const _SpentBar({required this.fraction, required this.over});

  final double fraction;
  final bool over;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 4,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: context.palette.zeroPill),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: over ? 1 : fraction.clamp(0, 1).toDouble(),
              child: ColoredBox(
                color: over
                    ? context.palette.problemFill
                    : context.palette.accent,
              ),
            ),
          ],
        ),
      ),
    ),
  );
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
