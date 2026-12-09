import 'package:budget/screens/target_parts.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final month = CalendarMonth(2026, 11);

  test(
    'a month goal still short is marked not met, even for a by-date goal',
    () {
      final outlook = targetOutlook(
        target: ByDateTarget(
          amount: const Money(60000),
          date: CivilDate(2027, 5, 1),
        ),
        month: month,
        available: const Money(10000),
        underfunded: const Money(3000),
      );

      expect(outlook.state, TargetGoalState.monthShort);
      expect(outlook.isProblem, isTrue);
      expect(outlook.label, 'Month goal not met · 30.00 short this month');
    },
  );

  test(
    'a by-date goal with the month funded is on track, showing progress',
    () {
      final outlook = targetOutlook(
        target: ByDateTarget(
          amount: const Money(60000),
          date: CivilDate(2027, 5, 1),
        ),
        month: month,
        available: const Money(10000),
        underfunded: Money.zero,
      );

      expect(outlook.state, TargetGoalState.onTrack);
      expect(outlook.isProblem, isFalse);
      expect(outlook.label, 'On track to goal · 100.00 of 600.00');
    },
  );

  test('a by-date goal that is full or past its date is met', () {
    final full = targetOutlook(
      target: ByDateTarget(
        amount: const Money(60000),
        date: CivilDate(2027, 5, 1),
      ),
      month: month,
      available: const Money(60000),
      underfunded: Money.zero,
    );
    final past = targetOutlook(
      target: ByDateTarget(
        amount: const Money(60000),
        date: CivilDate(2026, 10, 1),
      ),
      month: month,
      available: const Money(1000),
      underfunded: Money.zero,
    );

    expect(full.state, TargetGoalState.met);
    expect(full.label, 'Goal met');
    expect(past.state, TargetGoalState.met);
  });

  test('a funded monthly target is met', () {
    final outlook = targetOutlook(
      target: const KeepAtLeastTarget(amount: Money(5000)),
      month: month,
      available: const Money(6000),
      underfunded: Money.zero,
    );

    expect(outlook.state, TargetGoalState.met);
    expect(outlook.label, 'Goal met');
  });
}
