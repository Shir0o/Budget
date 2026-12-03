part of 'budget_state.dart';

/// One Category's figures for one month.
final class _CategoryMonth {
  const _CategoryMonth({
    required this.activity,
    required this.available,
    this.creditOverspent = Money.zero,
  });

  final Money activity;
  final Money available;
  final Money creditOverspent;

  Money get cashOverspent =>
      available.isNegative ? -available - creditOverspent : Money.zero;
}

/// Ticket 07's budget math, worked out month by month from the first month
/// with an Assignment or a transaction to the last.
///
/// Within a month, each Category starts at Carry + Assigned, and the lines
/// in budget accounts apply in date order. A card line spent in a Category
/// moves as much of it as the Category's Available covers into the card's
/// Card Payment Category; the rest is credit overspending. A card refund
/// moves back in full. Tracking accounts never count.
final class _Ledger {
  _Ledger(BudgetState state) {
    final transactions = [
      for (final t in state._transactions.values)
        if (state._accounts[t.accountId]?.type.onBudget ?? true) t,
    ];
    // List.sort isn't stable, so break ties on the position added.
    final position = {for (final (i, t) in transactions.indexed) t.id: i};
    transactions.sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate != 0 ? byDate : position[a.id]! - position[b.id]!;
    });

    final months = [
      for (final byMonth in state._assigned.values) ...byMonth.keys,
      for (final t in transactions) CalendarMonth.of(t.date),
    ]..sort();
    if (months.isEmpty) return;
    _first = months.first;
    _last = months.last;

    final ids = {
      ...state._assigned.keys,
      ...state._cardPayment.values,
      for (final t in transactions)
        for (final line in t.lines)
          if (line.category case final c? when c != readyToAssignCategory) c,
    };

    var previous = <String, Money>{};
    var previousCredit = <String, Money>{};
    var next = 0;
    for (
      var month = _first!;
      month.compareTo(_last!) <= 0;
      month = month.next
    ) {
      final balance = {
        for (final c in ids) c: _carry(previous[c]) + state.assigned(c, month),
      };
      final activity = {for (final c in ids) c: Money.zero};
      final unfunded = <String, Money>{};
      void add(String c, Money amount) {
        balance[c] = balance[c]! + amount;
        activity[c] = activity[c]! + amount;
        lastActive[c] = month;
      }

      void payFromPayment(String c, Money payment) {
        final held = balance[c]!;
        if (!held.isPositive) return;
        final applied = payment.compareTo(held) < 0 ? payment : held;
        add(c, -applied);
      }

      for (; next < transactions.length; next++) {
        final t = transactions[next];
        if (CalendarMonth.of(t.date) != month) break;
        // Card behavior follows the account's current type: a checking
        // account corrected to creditCard makes its historical spending card
        // spending again, and a card corrected back to checking stops.
        final payment =
            state.account(t.accountId)?.type == AccountType.creditCard
            ? state._cardPayment[t.accountId]
            : null;
        for (final line in t.lines) {
          final category = line.category;
          if (category == readyToAssignCategory) continue;
          if (category == null) {
            // A payment to the card spends its Card Payment Category.
            // Uncategorized card spending comes out of Ready to Assign, so
            // it is funded. A cash advance goes to Ready to Assign instead,
            // so its debt is unfunded.
            if (payment != null &&
                !t.startingBalance &&
                !state._isCashAdvance(t) &&
                (t.isTransfer || line.amount.isNegative)) {
              if (t.isTransfer) {
                payFromPayment(payment, line.amount);
              } else {
                add(payment, -line.amount);
              }
            }
            continue;
          }
          final before = balance[category]!;
          add(category, line.amount);
          if (payment == null) continue;
          if (line.amount.isNegative) {
            final spent = -line.amount;
            final funded = before.isNegative
                ? Money.zero
                : before.compareTo(spent) < 0
                ? before
                : spent;
            add(payment, funded);
            unfunded[category] =
                (unfunded[category] ?? Money.zero) + spent - funded;
          } else {
            payFromPayment(payment, line.amount);
          }
        }
      }

      for (final c in ids) {
        final available = balance[c]!;
        // The credit part of a carried negative Available stays with it: a
        // month of unfunded card spending is still credit overspending after
        // the month it happened in, not cash overspending.
        final credit =
            (previousCredit[c] ?? Money.zero) + (unfunded[c] ?? Money.zero);
        final creditOverspent = !available.isNegative
            ? Money.zero
            : (-available).compareTo(credit) < 0
            ? -available
            : credit;
        _months.putIfAbsent(c, () => {})[month] = _CategoryMonth(
          activity: activity[c]!,
          available: available,
          creditOverspent: creditOverspent,
        );
        previousCredit[c] = creditOverspent;
      }
      previous = balance;
    }
  }

  CalendarMonth? _first;
  CalendarMonth? _last;
  final _months = <String, Map<CalendarMonth, _CategoryMonth>>{};

  /// The last month each Category had any Activity.
  final lastActive = <String, CalendarMonth>{};

  /// Last month's Available, signed: a negative one carries too, and stays
  /// in the Category instead of touching Ready to Assign (ticket 07).
  static Money _carry(Money? available) => available ?? Money.zero;

  /// Null before the first month. After the last, Available rolls over.
  _CategoryMonth? at(String categoryId, CalendarMonth month) {
    final byMonth = _months[categoryId];
    if (byMonth == null || month.compareTo(_first!) < 0) return null;
    if (month.compareTo(_last!) <= 0) return byMonth[month];
    final last = byMonth[_last!]!;
    return _CategoryMonth(
      activity: Money.zero,
      available: _carry(last.available),
      // The last month's classification carries with its Available.
      creditOverspent: last.creditOverspent,
    );
  }
}
