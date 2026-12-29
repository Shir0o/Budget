part of 'budget_state.dart';

// Targets, priority and automation runs (ticket 08).

/// One proposed Assignment from an automation run.
final class Suggestion {
  const Suggestion({required this.categoryId, required this.amount});

  final String categoryId;

  /// Positive. Automation never takes money out of a Category.
  final Money amount;

  @override
  bool operator ==(Object other) =>
      other is Suggestion &&
      other.categoryId == categoryId &&
      other.amount == amount;

  @override
  int get hashCode => Object.hash(categoryId, amount);

  @override
  String toString() => 'Suggestion($categoryId, $amount)';
}

/// How a Target that has a date to reach stands: the [total] to reach by
/// [date] and what is [held] toward it, and the share of it [month] asks for
/// with what was assigned toward that. [month] is null when it asks for
/// nothing of its own: the total was already there, or it is due this month,
/// so what's left of the total is the month's share.
typedef DatedGoal = ({
  Money held,
  Money total,
  CivilDate date,
  ({Money assigned, Money needed})? month,
});

extension AutomationQueries on BudgetState {
  /// [categoryId]'s Target, or null when it has none.
  Target? target(String categoryId) => _targets[categoryId];

  /// Suggest unless set, except Card Payment Categories, which are off.
  AutomationMode automationMode(String categoryId) =>
      _modes[categoryId] ??
      (_categories[categoryId]?.cardAccountId != null
          ? AutomationMode.off
          : AutomationMode.suggest);

  /// Every active Category in the order automation fills them: the order
  /// the person set, then the rest in their order on screen (group by
  /// group).
  List<Category> get priority {
    final active = [
      for (final group in _groups.values)
        for (final category in _categories.values)
          if (category.groupId == group.id && !category.archived) category,
    ];
    final ranked = {
      for (final id in _priority)
        if (_categories[id] case final category? when !category.archived)
          category,
    };
    return [...ranked, ...active.where((c) => !ranked.contains(c))];
  }

  /// What [target] counts [categoryId] as holding in [month] before any
  /// Assignment, as YNAB does. A By-date Target is a balance to reach, so
  /// this month's spending counts: Carry + Activity. Every other kind is
  /// for spending, so it counts the Carry alone, and paying the bill this
  /// month doesn't make the Category look underfunded again.
  Money availableBeforeAssigning(
    String categoryId,
    CalendarMonth month,
    Target target,
  ) => target is ByDateTarget
      ? carry(categoryId, month) + activity(categoryId, month)
      : carry(categoryId, month);

  /// What [categoryId]'s Target needs in [month]. Zero without a Target. A
  /// Driven-by-schedule Target sums the Category's Scheduled Transactions
  /// (ticket 10), which is why the sum lives in `neededFor`.
  Money needed(String categoryId, CalendarMonth month) {
    final target = this.target(categoryId);
    return target == null ? Money.zero : neededFor(categoryId, target, month);
  }

  /// max(0, Needed − Assigned). Money moved out of the Category this month
  /// (a negative Assigned) comes out of what it held before assigning
  /// instead, so the Target is measured against what is left: a Category
  /// whose Carry still covers its Target after money was moved out isn't
  /// underfunded, and one that is short asks only for what it lacks, never
  /// for the moved money back on top.
  Money underfunded(String categoryId, CalendarMonth month) {
    final target = this.target(categoryId);
    if (target == null) return Money.zero;
    final assigned = this.assigned(categoryId, month);
    if (assigned.isNegative) {
      return neededFor(categoryId, target, month, movedOut: -assigned);
    }
    final gap = neededFor(categoryId, target, month) - assigned;
    return gap.isPositive ? gap : Money.zero;
  }

  /// [categoryId]'s [DatedGoal] in [month], or null when its Target is only
  /// about the month: no Target, a By-date Target whose date has passed, a
  /// Repeating Target due this month or counted in days or weeks, or a kind
  /// with no date.
  ///
  /// What is held follows what `needed` counts: a By-date Target is a balance
  /// to reach, so it is Available; a Repeating Target is for spending, so
  /// what was spent this month still counts. The month's needed less its
  /// assigned is always [underfunded], or below zero when it isn't short.
  DatedGoal? datedGoal(String categoryId, CalendarMonth month) {
    final target = this.target(categoryId);
    final (total, date) = switch (target) {
      ByDateTarget target when !target.isCompleteIn(month) => (
        target.amount,
        target.date,
      ),
      RepeatingTarget target
          when !target.isShort &&
              CalendarMonth.of(target.dueFor(month)) != month =>
        (target.amount, target.dueFor(month)),
      _ => (null, null),
    };
    if (total == null || date == null) return null;
    final activity = this.activity(categoryId, month);
    var held = available(categoryId, month);
    if (target is RepeatingTarget && activity.isNegative) held -= activity;
    final assigned = this.assigned(categoryId, month);
    // Money moved out counts as no longer held, as in [underfunded].
    final needed = assigned.isNegative
        ? underfunded(categoryId, month)
        : this.needed(categoryId, month);
    return (
      held: held.isPositive ? held : Money.zero,
      total: total,
      date: date,
      month: needed.isPositive && CalendarMonth.of(date) != month
          ? (
              assigned: assigned.isPositive ? assigned : Money.zero,
              needed: needed,
            )
          : null,
    );
  }

  /// What [categoryId] should hold in [month] for its Target or Card Payment
  /// Category, or null when "reduce overfunding" doesn't apply: a dormant Card
  /// Payment Category, no Target, a By-date Target whose date has passed, a
  /// short Repeating Target with no due date this month, or a
  /// Driven-by-schedule Target, which has no fixed amount of its own. An
  /// Average-spending Target holds this month's average.
  Money? targetHolding(String categoryId, CalendarMonth month) {
    if (category(categoryId)?.cardAccountId case final cardId?) {
      if (account(cardId)?.type != AccountType.creditCard) return null;
      final debt = -_sum(
        cardId,
        (t) => CalendarMonth.of(t.date).compareTo(month) <= 0,
      );
      return debt.isPositive ? debt : Money.zero;
    }
    final target = this.target(categoryId);
    if (target == null) return null;
    return switch (target) {
      RepeatingTarget target when target.isShort => switch (target.dueDatesIn(
        month,
      )) {
        0 => null,
        final count => Money(target.amount.cents * count),
      },
      RepeatingTarget(:final amount) => amount,
      ByDateTarget target when target.isCompleteIn(month) => null,
      ByDateTarget(:final amount) => amount,
      KeepAtLeastTarget(:final amount) => amount,
      DrivenByScheduleTarget() => null,
      AverageSpendingTarget t => averageSpending(categoryId, month, t.months),
    };
  }

  /// What [categoryId] spent on average in the [months] months before
  /// [month], rounded up to the cent: its Activity's outflows less refunds,
  /// over [months] even when some had no spending, as in Actual Budget. Zero
  /// when refunds outweigh spending. [month] itself never counts, so a
  /// future month's average includes months that haven't ended yet.
  Money averageSpending(String categoryId, CalendarMonth month, int months) {
    var spent = 0;
    var before = month;
    for (var i = 0; i < months; i++) {
      before = before.previous;
      spent -= activity(categoryId, before).cents;
    }
    return spent > 0 ? Money((spent + months - 1) ~/ months) : Money.zero;
  }

  /// The Suggestion Batch for [month]: the suggest-mode lines of a run.
  List<Suggestion> suggestionBatch(CalendarMonth month) =>
      _fill(month, AutomationMode.suggest);

  /// The Assignments a run makes for auto-mode Categories in [month].
  List<Suggestion> autoAssignments(CalendarMonth month) =>
      _fill(month, AutomationMode.auto);

  /// Goes through the Categories in [priority] order, giving each one that
  /// isn't off min(Underfunded, remaining Ready to Assign), and keeps the
  /// lines for [mode]. It stops when Ready to Assign reaches 0, so it never
  /// takes it negative, and it only assigns to [month].
  ///
  /// Once a run's auto lines are assigned, those Categories are no longer
  /// underfunded and Ready to Assign is down by the same amount, so the
  /// suggest lines come out the same as before.
  List<Suggestion> _fill(CalendarMonth month, AutomationMode mode) {
    var remaining = readyToAssign(month);
    final lines = <Suggestion>[];
    for (final category in priority) {
      if (!remaining.isPositive) break;
      final categoryMode = automationMode(category.id);
      if (categoryMode == AutomationMode.off) continue;
      final gap = underfunded(category.id, month);
      if (!gap.isPositive) continue;
      final amount = gap.compareTo(remaining) < 0 ? gap : remaining;
      remaining -= amount;
      if (categoryMode == mode) {
        lines.add(Suggestion(categoryId: category.id, amount: amount));
      }
    }
    return lines;
  }
}
