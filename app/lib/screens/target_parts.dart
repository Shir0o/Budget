import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

// Shared by the Category, Set Target, Assign and schedule screens (tickets
// 08 and 10).

/// `day`, `week`, `month` or `year`.
String intervalName(TargetInterval interval, {int count = 1}) {
  final name = switch (interval) {
    TargetInterval.days => 'day',
    TargetInterval.weeks => 'week',
    TargetInterval.months => 'month',
    TargetInterval.years => 'year',
  };
  return count == 1 ? name : '${name}s';
}

/// A number of days, weeks, months or years.
class IntervalPicker extends StatelessWidget {
  const IntervalPicker({
    super.key,
    required this.value,
    required this.count,
    required this.onChanged,
  });

  final TargetInterval value;

  /// The number to pluralise with.
  final int count;
  final ValueChanged<TargetInterval> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<TargetInterval>(
    key: const ValueKey('target-interval'),
    initialValue: value,
    isExpanded: true,
    items: [
      for (final interval in TargetInterval.values)
        DropdownMenuItem(
          value: interval,
          child: Text(intervalName(interval, count: count)),
        ),
    ],
    onChanged: (interval) {
      if (interval != null) onChanged(interval);
    },
  );
}

/// `every month` or `every 6 months`.
String everyText(RepeatingTarget target) => target.every == 1
    ? 'every ${intervalName(target.interval)}'
    : 'every ${target.every} ${intervalName(target.interval, count: 2)}';

/// `Repeating · $300.00 every month`, as on the Category screen.
String describeTarget(Target target, {int scheduled = 0}) => switch (target) {
  RepeatingTarget() =>
    'Repeating · ${target.amount.formatDollars()} ${everyText(target)}',
  ByDateTarget(:final date) =>
    'One-time · ${target.amount.formatDollars()} by ${formatDate(date)}',
  KeepAtLeastTarget() => 'Keep at least · ${target.amount.formatDollars()}',
  DrivenByScheduleTarget() =>
    scheduled == 1
        ? 'Driven by schedule · 1 transaction'
        : 'Driven by schedule · $scheduled transactions',
  AverageSpendingTarget(:final months) =>
    months == 1
        ? 'Average spending · last month'
        : 'Average spending · last $months months',
};

/// `Nov`
String shortMonth(CalendarMonth month) => formatMonth(month).substring(0, 3);

/// What a Target's goal looks like in [month], so the app can say whether the
/// month's goal is still short or the Category is already on track to a
/// longer goal.
enum TargetGoalState { none, monthShort, onTrack, met }

class TargetOutlook {
  const TargetOutlook(this.state, this.label);

  final TargetGoalState state;
  final String label;

  bool get isProblem => state == TargetGoalState.monthShort;
}

/// The label for one Target in one month. The month's amount comes first: an
/// underfunded Target is never described as "on track". A By-date Target that
/// has this month's pace but has not reached its total is on track; once it
/// holds the total, or its date has passed, it is met.
TargetOutlook targetOutlook({
  required Target target,
  required CalendarMonth month,
  required Money available,
  required Money underfunded,
}) {
  if (underfunded.isPositive) {
    return TargetOutlook(
      TargetGoalState.monthShort,
      'Month goal not met · ${underfunded.format()} short this month',
    );
  }
  if (target is ByDateTarget) {
    final held = available.isPositive ? available : Money.zero;
    if (target.isCompleteIn(month) || held.compareTo(target.amount) >= 0) {
      return const TargetOutlook(TargetGoalState.met, 'Goal met');
    }
    return TargetOutlook(
      TargetGoalState.onTrack,
      'On track to goal · ${held.format()} of ${target.amount.format()}',
    );
  }
  return const TargetOutlook(TargetGoalState.met, 'Goal met');
}

/// How [target]'s Needed in [month] is worked out, given what the Category
/// holds before assigning: `600.00 over 6 months, Nov–Apr`. [scheduled] is
/// how many Scheduled Transactions a Driven-by-schedule Target sums, and
/// [average] what an Average-spending Target averages to in [month].
String neededExplanation(
  Target target,
  CalendarMonth month,
  Money availableBeforeAssigning, {
  int scheduled = 0,
  Money average = Money.zero,
}) {
  String over(Money amount, CalendarMonth due) {
    final remaining = amount - availableBeforeAssigning;
    if (!remaining.isPositive) {
      return 'Already holds ${amount.format()}';
    }
    final months = monthsThrough(month, due);
    return months == 1
        ? '${remaining.format()} due in ${monthName(due)}'
        : '${remaining.format()} over $months months, '
              '${shortMonth(month)}–${shortMonth(due)}';
  }

  return switch (target) {
    RepeatingTarget(isShort: true) =>
      '${target.dueDatesIn(month)} due '
          '${target.dueDatesIn(month) == 1 ? 'date' : 'dates'} × '
          '${target.amount.format()}',
    RepeatingTarget(:final amount) => over(
      amount,
      CalendarMonth.of(target.dueFor(month)),
    ),
    ByDateTarget() when target.isCompleteIn(month) => 'Complete',
    ByDateTarget(:final amount, :final date) => over(
      amount,
      CalendarMonth.of(date),
    ),
    KeepAtLeastTarget(:final amount) =>
      'Tops up to ${amount.format()} · has '
          '${availableBeforeAssigning.format()}',
    DrivenByScheduleTarget() =>
      scheduled == 1
          ? 'Sums 1 scheduled transaction'
          : 'Sums $scheduled scheduled transactions',
    AverageSpendingTarget(:final months) =>
      'Tops up to the $months-month average, ${average.format()} · has '
          '${availableBeforeAssigning.format()}',
  };
}

/// The Target and Automation card on the Category screen (canvas:
/// Category).
class TargetSection extends StatelessWidget {
  const TargetSection({
    super.key,
    required this.state,
    required this.categoryId,
    required this.month,
    required this.onEdit,
    required this.onMode,
  });

  final BudgetState state;
  final String categoryId;
  final CalendarMonth month;
  final VoidCallback onEdit;
  final ValueChanged<AutomationMode> onMode;

  static const _modeHints = {
    AutomationMode.off: 'Automation leaves this Category alone.',
    AutomationMode.suggest:
        'Proposes Assignments for you to accept. Nothing moves until you do.',
    AutomationMode.auto:
        'Assigns to its Target on each run. Saved to Change History as '
        'automation.',
  };

  @override
  Widget build(BuildContext context) {
    final target = state.target(categoryId);
    final mode = state.automationMode(categoryId);
    return CardBox(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Target',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              TextButton(
                onPressed: onEdit,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(
                    fontFamily: sansFamily,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                child: Text(target == null ? 'Set' : 'Edit'),
              ),
            ],
          ),
          if (target == null)
            const Hint(
              'No Target yet. Set one so automation knows what this '
              'Category needs.',
            )
          else
            _Progress(state: state, categoryId: categoryId, month: month),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(
                'Automation',
                style: TextStyle(fontSize: 13, color: context.palette.muted),
              ),
              Segmented<AutomationMode>(
                options: const [
                  (AutomationMode.off, 'Off'),
                  (AutomationMode.suggest, 'Suggest'),
                  (AutomationMode.auto, 'Auto'),
                ],
                selected: mode,
                onChanged: onMode,
              ),
              Hint(_modeHints[mode]!),
            ],
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({
    required this.state,
    required this.categoryId,
    required this.month,
  });

  final BudgetState state;
  final String categoryId;
  final CalendarMonth month;

  @override
  Widget build(BuildContext context) {
    final target = state.target(categoryId)!;
    final underfunded = state.underfunded(categoryId, month);
    // The same bar and words as this Category's row on the Budget month.
    final bar = categoryBar(state, categoryId, month);
    final outlook = targetOutlook(
      target: target,
      month: month,
      available: state.available(categoryId, month),
      underfunded: underfunded,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(
          describeTarget(
            target,
            scheduled: state.schedulesFor(categoryId).length,
          ),
          style: const TextStyle(fontSize: 14),
        ),
        if (bar != null)
          MoneyBar(key: const ValueKey('target-bar'), bar: bar, height: 6),
        Text(
          spentLine(state, categoryId, month, outlook: outlook),
          key: const ValueKey('target-spent'),
          style: TextStyle(fontSize: 12, color: context.palette.muted),
        ),
        Text(
          outlook.label,
          style: TextStyle(
            fontSize: 12,
            color: switch (outlook.state) {
              TargetGoalState.monthShort => context.palette.problemText,
              TargetGoalState.met => context.palette.positiveText,
              _ => context.palette.muted,
            },
          ),
        ),
      ],
    );
  }
}

/// What a Category's bar shows, on the Budget month and its own screen, in
/// money: [spent] this
/// month, [funded] still there to spend, and the [total] the bar stands for.
/// Whatever [total] has beyond the two is what the goal still lacks, drawn
/// empty. [over] is an overspent Category, drawn whole in problem orange.
typedef CategoryBar = ({Money spent, Money funded, Money total, bool over});

/// The bar for [category] in [month], or null when it has none: a Card
/// Payment Category, or one with nothing spent, funded or asked for.
///
/// Without a goal the bar is what the Category had: spent, then what's left.
/// A goal adds what it still lacks this month, the same Underfunded the
/// "short this month" line and the Assign screen use, so the empty part and
/// that line always agree. A By-date goal that isn't complete stands for its
/// whole amount instead, matching its "of" line, so a goal saved for over
/// many months fills up over those months.
CategoryBar? categoryBar(
  BudgetState state,
  String categoryId,
  CalendarMonth month,
) {
  final category = state.category(categoryId);
  if (category == null || category.cardAccountId != null) return null;
  final available = state.available(categoryId, month);
  final spent = _spentIn(state, categoryId, month);
  if (available.isNegative) {
    return (spent: spent, funded: Money.zero, total: spent, over: true);
  }
  var total = spent + available;
  final target = state.target(categoryId);
  if (target is ByDateTarget && !target.isCompleteIn(month)) {
    if (total.compareTo(target.amount) < 0) total = target.amount;
  } else if (target != null) {
    total = total + state.underfunded(categoryId, month);
  }
  if (!total.isPositive) return null;
  return (spent: spent, funded: available, total: total, over: false);
}

/// A Category's bar: what's been spent in the accent colour, what's funded
/// but not yet spent in a light tint of it, and what the goal still lacks
/// left empty. The words on the row say the same, so the colours are never
/// the only way to tell.
class MoneyBar extends StatelessWidget {
  const MoneyBar({super.key, required this.bar, this.height = 4});

  final CategoryBar bar;

  /// 4 px in a row on the Budget month, 6 px on the Category screen.
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final total = bar.total.cents;
    double part(Money amount) =>
        total <= 0 ? 0 : (amount.cents / total).clamp(0, 1).toDouble();
    final spent = bar.over ? 1.0 : part(bar.spent);
    final funded = bar.over
        ? 0.0
        : part(bar.funded).clamp(0, 1 - spent).toDouble();
    // Whole thousandths of the bar, so each part's flex is a positive whole
    // number and a sliver too thin to see is left out.
    final spentFlex = (spent * 1000).round();
    final fundedFlex = (funded * 1000).round();
    final emptyFlex = 1000 - spentFlex - fundedFlex;
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: SizedBox(
          height: height,
          child: ColoredBox(
            color: palette.zeroPill,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (spentFlex > 0)
                  Expanded(
                    flex: spentFlex,
                    child: ColoredBox(
                      key: const ValueKey('bar-spent'),
                      color: bar.over ? palette.problemFill : palette.accent,
                    ),
                  ),
                if (fundedFlex > 0)
                  Expanded(
                    flex: fundedFlex,
                    child: ColoredBox(
                      key: const ValueKey('bar-funded'),
                      color: palette.accent.withValues(alpha: 0.4),
                    ),
                  ),
                if (emptyFlex > 0)
                  Expanded(flex: emptyFlex, child: const SizedBox.shrink()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What [categoryId] spent in [month]: its outflow, or nothing when money
/// came in. A Card Payment Category spends nothing.
Money _spentIn(BudgetState state, String categoryId, CalendarMonth month) {
  final activity = state.activity(categoryId, month);
  return activity.isNegative ? -activity : Money.zero;
}

/// The line under a Category's bar, in words that say what the bar shows:
/// "Spent \$12.00 of \$60.00", "\$60.00 funded, nothing spent yet",
/// "Nothing funded yet" for a goal that is short with nothing in it, or
/// "Nothing spent yet".
String spentLine(
  BudgetState state,
  String categoryId,
  CalendarMonth month, {
  TargetOutlook? outlook,
}) {
  final spent = _spentIn(state, categoryId, month);
  final available = state.available(categoryId, month);
  // What the Category had to spend this month: what's gone plus what's
  // left.
  final had = spent + (available.isPositive ? available : Money.zero);
  if (spent.isPositive && had.isPositive) {
    return 'Spent ${spent.formatDollars()} of ${had.formatDollars()}';
  }
  if (spent.isPositive) return 'Spent ${spent.formatDollars()}';
  if (had.isPositive) return '${had.formatDollars()} funded, nothing spent yet';
  if (outlook?.state == TargetGoalState.monthShort) return 'Nothing funded yet';
  return 'Nothing spent yet';
}
