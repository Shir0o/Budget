part of 'budget_state.dart';

/// One Category's figures for one month.
final class _CategoryMonth {
  const _CategoryMonth({
    required this.activity,
    required this.available,
    this.creditOverspent = Money.zero,
    this.covered = Money.zero,
  });

  final Money activity;
  final Money available;
  final Money creditOverspent;
  final Money covered;

  Money get cashOverspent =>
      available.isNegative ? -available - creditOverspent : Money.zero;
}

typedef _Change = ({
  String category,
  CalendarMonth month,
  Money delta,
  CivilDate? madeOn,
});

/// Ticket 07's budget math, worked out month by month from the first month
/// with an Assignment or a transaction to the last.
///
/// Within a month, each Category starts at Carry + Assigned, and the lines
/// in budget accounts apply in date order. A card line spent in a Category
/// moves as much of it as the Category's Available covers into the card's
/// Card Payment Category; the rest is credit overspending for now. At the
/// end of the month, card spending that is no longer overspent, because
/// money came back into the Category later in the month, moves too. A card
/// refund moves back in full, even below zero. Tracking accounts never
/// count.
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

    final changes = <CalendarMonth, List<_Change>>{};
    for (final change in state._assignmentChanges) {
      changes.putIfAbsent(change.month, () => []).add(change);
    }

    var previous = <String, Money>{};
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
      // Card spending each Category didn't cover, by Card Payment Category,
      // in the order spent.
      final unfunded = <String, Map<String, Money>>{};
      void add(String c, Money amount) {
        balance[c] = balance[c]! + amount;
        activity[c] = activity[c]! + amount;
        lastActive[c] = month;
      }

      // Covered: the same month again, with each Assignment applied on the
      // day it was made instead of at the start. Money assigned while the
      // Category is already below zero covers spending. This pass only
      // counts; Available above doesn't depend on it.
      final running = {for (final c in ids) c: _carry(previous[c])};
      final covered = <String, Money>{};
      final firstDay = CivilDate(month.year, month.month, 1);
      final later = <_Change>[];
      for (final change in changes[month] ?? const <_Change>[]) {
        if (change.madeOn case final made? when made.compareTo(firstDay) >= 0) {
          later.add(change);
        } else {
          running[change.category] = running[change.category]! + change.delta;
        }
      }
      // List.sort isn't stable, so break ties on the order applied.
      final indexed = later.indexed.toList()
        ..sort((a, b) {
          final byDay = a.$2.madeOn!.compareTo(b.$2.madeOn!);
          return byDay != 0 ? byDay : a.$1 - b.$1;
        });
      later
        ..clear()
        ..addAll([for (final (_, change) in indexed) change]);
      var nextChange = 0;
      // Applies the Assignments made before [day], or all that are left.
      void assignBefore(CivilDate? day) {
        for (; nextChange < later.length; nextChange++) {
          final change = later[nextChange];
          if (day != null && change.madeOn!.compareTo(day) >= 0) return;
          final held = running[change.category]!;
          if (change.delta.isPositive && held.isNegative) {
            covered[change.category] =
                (covered[change.category] ?? Money.zero) +
                (change.delta.compareTo(-held) < 0 ? change.delta : -held);
          }
          running[change.category] = held + change.delta;
        }
      }

      for (; next < transactions.length; next++) {
        final t = transactions[next];
        if (CalendarMonth.of(t.date) != month) break;
        assignBefore(t.date);
        // Card behavior follows the account's current type: a checking
        // account corrected to creditCard makes its historical spending card
        // spending again, and a card corrected back to checking stops.
        final payment =
            state.account(t.accountId)?.type == AccountType.creditCard
            ? state._cardPayment[t.accountId]
            : null;
        for (final line in t.lines) {
          final category = line.category;
          if (category == readyToAssignCategory) {
            // A card line in Ready to Assign moves its Card Payment Category
            // by its full amount, as a line in any Category does: a debt
            // charged to Ready to Assign (an opening balance brought in as
            // income) is funded, and a reward or statement credit added to
            // Ready to Assign takes back what the paid-down debt no longer
            // needs, even below zero. Otherwise the same money counts twice.
            if (payment != null) add(payment, -line.amount);
            continue;
          }
          if (category == null) {
            // A payment to the card spends its Card Payment Category by its
            // full amount, even below zero: the part beyond what it held
            // paid unfunded debt with cash, so it is cash overspending and
            // comes out of the next month's Ready to Assign (ticket 07
            // example 11). Uncategorized card spending comes out of Ready to
            // Assign, so it is funded. A cash advance goes to Ready to Assign
            // instead, so its debt is unfunded. Money in from a tracking
            // account with no Category is uncategorized income, which
            // doesn't count until it has one, so it leaves the Card Payment
            // Category alone.
            if (payment != null &&
                !t.startingBalance &&
                !state._isCashAdvance(t) &&
                ((t.isTransfer && !state._isFromTracking(t)) ||
                    line.amount.isNegative)) {
              add(payment, -line.amount);
            }
            continue;
          }
          final before = balance[category]!;
          add(category, line.amount);
          running[category] = running[category]! + line.amount;
          if (payment == null) continue;
          if (line.amount.isNegative) {
            final spent = -line.amount;
            final funded = before.isNegative
                ? Money.zero
                : before.compareTo(spent) < 0
                ? before
                : spent;
            add(payment, funded);
            if (funded != spent) {
              final byPayment = unfunded.putIfAbsent(category, () => {});
              byPayment[payment] =
                  (byPayment[payment] ?? Money.zero) + spent - funded;
            }
          } else {
            // A refund takes its full amount back, even below zero, as in
            // YNAB: the part beyond what the Card Payment Category held is
            // cash overspending.
            add(payment, -line.amount);
          }
        }
      }

      assignBefore(null);

      // Settle card funding at the end of the month. Only what is still
      // overspent stays credit overspending; the rest of the Category's
      // unfunded card spending was covered by money that came in later in
      // the month, so it moves into the Card Payment Categories, the
      // earliest spending first.
      final credit = <String, Money>{};
      final release = <(String, Money)>[];
      for (final MapEntry(key: c, value: byPayment) in unfunded.entries) {
        final total = byPayment.values.fold(Money.zero, (a, b) => a + b);
        final available = balance[c]!;
        final stays = !available.isNegative
            ? Money.zero
            : (-available).compareTo(total) < 0
            ? -available
            : total;
        credit[c] = stays;
        var left = total - stays;
        for (final MapEntry(key: p, value: amount) in byPayment.entries) {
          if (!left.isPositive) break;
          final moved = amount.compareTo(left) < 0 ? amount : left;
          release.add((p, moved));
          left -= moved;
        }
      }
      for (final (payment, moved) in release) {
        add(payment, moved);
      }

      for (final c in ids) {
        final available = balance[c]!;
        final unfundedLeft = credit[c] ?? Money.zero;
        final assigned = state.assigned(c, month);
        final cover = covered[c] ?? Money.zero;
        _months.putIfAbsent(c, () => {})[month] = _CategoryMonth(
          activity: activity[c]!,
          available: available,
          creditOverspent: !available.isNegative
              ? Money.zero
              : (-available).compareTo(unfundedLeft) < 0
              ? -available
              : unfundedLeft,
          covered: !assigned.isPositive
              ? Money.zero
              : cover.compareTo(assigned) > 0
              ? assigned
              : cover,
        );
      }
      previous = balance;
    }
  }

  CalendarMonth? _first;
  CalendarMonth? _last;
  final _months = <String, Map<CalendarMonth, _CategoryMonth>>{};

  /// The last month each Category had any Activity.
  final lastActive = <String, CalendarMonth>{};

  /// Last month's Available when it was 0 or more. A negative Available
  /// doesn't carry: it resets to 0, and its cash part comes out of the next
  /// month's Ready to Assign (ticket 07).
  static Money _carry(Money? available) =>
      available == null || available.isNegative ? Money.zero : available;

  /// Null before the first month. After the last, Available rolls over.
  _CategoryMonth? at(String categoryId, CalendarMonth month) {
    final byMonth = _months[categoryId];
    if (byMonth == null || month.compareTo(_first!) < 0) return null;
    if (month.compareTo(_last!) <= 0) return byMonth[month];
    return _CategoryMonth(
      activity: Money.zero,
      available: _carry(byMonth[_last!]!.available),
    );
  }

  /// Every Category's cash overspending in the months before [month].
  Money cashOverspentBefore(CalendarMonth month) {
    var total = Money.zero;
    for (final byMonth in _months.values) {
      for (final MapEntry(key: m, value: figures) in byMonth.entries) {
        if (m.compareTo(month) < 0) total += figures.cashOverspent;
      }
    }
    return total;
  }
}
