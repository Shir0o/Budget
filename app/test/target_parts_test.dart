import 'package:budget/screens/target_parts.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final month = CalendarMonth(2026, 11);

  DatedGoal goal(int held, {CivilDate? date, bool share = true}) => (
    held: Money(held),
    total: const Money(60000),
    date: date ?? CivilDate(2027, 5, 1),
    month: share
        ? (assigned: const Money(2000), needed: const Money(5000))
        : null,
  );

  test('a month still short is marked not met, even for a goal with a later '
      'date', () {
    final outlook = targetOutlook(
      dated: goal(10000),
      underfunded: const Money(3000),
    );

    expect(outlook.state, TargetGoalState.monthShort);
    expect(outlook.isProblem, isTrue);
    expect(outlook.label, 'Month goal not met · 30.00 short this month');
  });

  test('a goal with a later date and the month funded is on track', () {
    final outlook = targetOutlook(dated: goal(10000), underfunded: Money.zero);

    expect(outlook.state, TargetGoalState.onTrack);
    expect(outlook.isProblem, isFalse);
    expect(outlook.label, 'On track to goal');
  });

  test('a goal that holds its total, or has no later date, is met', () {
    final full = targetOutlook(dated: goal(60000), underfunded: Money.zero);
    final monthly = targetOutlook(underfunded: Money.zero);

    expect(full.state, TargetGoalState.met);
    expect(full.label, 'Goal met');
    expect(monthly.state, TargetGoalState.met);
    expect(monthly.label, 'Goal met');
  });

  test('the month and the total each get their own words', () {
    expect(monthShareText(goal(10000)), r'$20.00 of $50.00 this month');
    expect(monthShareText(goal(10000, share: false)), isNull);
    expect(
      totalGoalText(goal(10000), month),
      r'$100.00 of $600.00 by May 1, 2027',
    );
    // The year is left out when it is the month's own.
    expect(
      totalGoalText(goal(10000, date: CivilDate(2026, 12, 20)), month),
      r'$100.00 of $600.00 by Dec 20',
    );
  });
}
