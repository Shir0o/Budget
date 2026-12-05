import 'actor.dart';
import 'budget_state.dart';
import 'civil_date.dart';
import 'event.dart';
import 'event_effects.dart';
import 'history.dart';
import 'money.dart';

/// What one row of a Category's history is.
enum CategoryHistoryKind {
  /// A transaction line in the Category.
  transaction,

  /// An Assignment change: assigned, unassigned or moved, by a person, an
  /// automation run, an import, an MCP client or a revert.
  assignment,

  /// A Card Payment Category's card spending moved in, less refunds and
  /// payments, for the whole month.
  cardActivity,

  /// A change to the Category itself, such as a rename or a Target. It
  /// moves no money.
  change,
}

/// One row of a Category's history.
final class CategoryHistoryItem {
  const CategoryHistoryItem({
    required this.kind,
    required this.date,
    required this.title,
    this.amount,
    this.balance,
    this.actor,
    this.madeAt,
    this.transactionId,
    this.accountId,
    this.groupId,
    this.memo = '',
  });

  final CategoryHistoryKind kind;

  /// Where the row sits in its month: a transaction's date, the day an
  /// Assignment counts from (the first of the month for one made ahead),
  /// or the day a change was made.
  final CivilDate date;

  /// A payee, `Assigned`, `Moved from Dining out` or a Change History
  /// summary.
  final String title;

  /// The money it moved in or out of the Category. Null for a [change].
  final Money? amount;

  /// The Category's Available after this row. Null for a [change].
  final Money? balance;

  /// Who or what made an Assignment or a change. Null for a transaction.
  final Actor? actor;

  /// When an Assignment or a change was made.
  final DateTime? madeAt;

  final String? transactionId;
  final String? accountId;

  /// The Change History group of an Assignment or a change.
  final String? groupId;

  /// A transaction line's memo, or else the transaction's.
  final String memo;
}

/// One month of a Category's history: Carry + Assigned + Activity =
/// Available, and its rows, newest first.
final class CategoryHistoryMonth {
  const CategoryHistoryMonth({
    required this.month,
    required this.carry,
    required this.assigned,
    required this.activity,
    required this.available,
    required this.items,
  });

  final CalendarMonth month;
  final Money carry;
  final Money assigned;
  final Money activity;
  final Money available;

  /// Newest first.
  final List<CategoryHistoryItem> items;
}

/// A Category's history across every month: its transactions, Assignments
/// and changes in one timeline, with a running Available, so nobody has to
/// step through months to find where money came in or went out.
final class CategoryHistory {
  const CategoryHistory._(this.categoryId, this.months);

  /// Every month in which [categoryId] has a transaction, an Assignment or
  /// a change, and [through] when given, newest first. [history] is the
  /// budget's Change History, which says who made each Assignment.
  factory CategoryHistory.of(
    BudgetState state,
    ChangeHistory history,
    String categoryId, {
    CalendarMonth? through,
  }) {
    final histories = CategoryHistory.all(
      state,
      history,
      [categoryId],
      through: through,
    );
    return histories[categoryId]!;
  }

  /// [CategoryHistory.of] for each of [categoryIds], in one pass over the
  /// budget.
  static Map<String, CategoryHistory> all(
    BudgetState state,
    ChangeHistory history,
    Iterable<String> categoryIds, {
    CalendarMonth? through,
  }) {
    final rows = {
      for (final id in categoryIds) id: <CalendarMonth, List<_Row>>{},
    };
    var order = 0;
    void add(String categoryId, CalendarMonth month, _Row row) =>
        rows[categoryId]!.putIfAbsent(month, () => []).add(row);

    for (final transaction in state.transactions) {
      // Tracking accounts never count toward a Category, as in the math.
      if (state.account(transaction.accountId)?.type.onBudget == false) {
        continue;
      }
      for (final line in transaction.lines) {
        final categoryId = line.category;
        if (categoryId == null || !rows.containsKey(categoryId)) continue;
        add(
          categoryId,
          CalendarMonth.of(transaction.date),
          _Row(
            CategoryHistoryItem(
              kind: CategoryHistoryKind.transaction,
              date: transaction.date,
              title: transaction.payee,
              amount: line.amount,
              transactionId: transaction.id,
              accountId: transaction.accountId,
              memo: line.memo.isNotEmpty ? line.memo : transaction.memo,
            ),
            rank: 1,
            order: order++,
          ),
        );
      }
    }

    for (final entry in history.entries().reversed) {
      final changed = <String>{};
      for (final event in entry.events) {
        if (event.type != EventType.assignmentChanged) {
          changed.addAll(_changedCategories(event).where(rows.containsKey));
          continue;
        }
        final categoryId = event.payload['category'];
        if (categoryId is! String || !rows.containsKey(categoryId)) continue;
        final month = CalendarMonth.parse(event.payload['month'] as String);
        final delta = Money(event.payload['deltaCents'] as int);
        final first = CivilDate(month.year, month.month, 1);
        final last = _lastDay(month);
        // As in Covered: an imported Assignment, or one made before the
        // month, counts from its first day.
        final madeAt = DateTime.fromMillisecondsSinceEpoch(event.hlc.wallMs);
        final made = event.actor == Actor.imported
            ? null
            : CivilDate.fromDateTime(madeAt);
        final bool ahead;
        final CivilDate date;
        if (made == null || made.compareTo(first) < 0) {
          ahead = true;
          date = first;
        } else {
          ahead = false;
          date = made.compareTo(last) > 0 ? last : made;
        }
        add(
          categoryId,
          month,
          _Row(
            CategoryHistoryItem(
              kind: CategoryHistoryKind.assignment,
              date: date,
              title: _assignmentTitle(state, entry, event, delta),
              amount: delta,
              actor: event.actor,
              madeAt: madeAt,
              groupId: entry.groupId,
            ),
            rank: ahead ? 0 : 2,
            order: order++,
          ),
        );
      }
      final day = CivilDate.fromDateTime(entry.time);
      for (final categoryId in changed) {
        add(
          categoryId,
          CalendarMonth.of(day),
          _Row(
            CategoryHistoryItem(
              kind: CategoryHistoryKind.change,
              date: day,
              title: entry.summary,
              actor: entry.actor,
              madeAt: entry.time,
              groupId: entry.groupId,
            ),
            rank: 4,
            order: order++,
          ),
        );
      }
    }

    final histories = <String, CategoryHistory>{};
    for (final MapEntry(key: id, value: byMonth) in rows.entries) {
      final months = _months(state, id, byMonth, through: through);
      histories[id] = CategoryHistory._(id, months);
    }
    return histories;
  }

  final String categoryId;

  /// Newest first.
  final List<CategoryHistoryMonth> months;
}

final class _Row {
  const _Row(this.item, {required this.rank, required this.order});

  final CategoryHistoryItem item;

  /// Within a day: Assignments made ahead, then transactions, then
  /// Assignments made that day, then card activity, then changes.
  final int rank;
  final int order;
}

/// [rows] as months, newest first, each with a running Available.
List<CategoryHistoryMonth> _months(
  BudgetState state,
  String categoryId,
  Map<CalendarMonth, List<_Row>> rows, {
  CalendarMonth? through,
}) {
  if (rows.isEmpty) return const [];
  if (through != null) rows.putIfAbsent(through, () => []);

  final months = <CategoryHistoryMonth>[];
  for (final month in rows.keys.toList()..sort()) {
    final list = rows[month]!;
    final activity = state.activity(categoryId, month);
    // A Card Payment Category's Activity is mostly card spending moved
    // in from other Categories, which no line of its own shows.
    final lines = list
        .where((row) => row.item.kind == CategoryHistoryKind.transaction)
        .fold(Money.zero, (sum, row) => sum + row.item.amount!);
    if (activity != lines) {
      list.add(
        _Row(
          CategoryHistoryItem(
            kind: CategoryHistoryKind.cardActivity,
            date: _lastDay(month),
            title: 'Card spending and payments',
            amount: activity - lines,
          ),
          rank: 3,
          order: 0,
        ),
      );
    }
    // List.sort isn't stable, so break ties on the order added.
    list.sort((a, b) {
      final byDate = a.item.date.compareTo(b.item.date);
      if (byDate != 0) return byDate;
      final byRank = a.rank - b.rank;
      return byRank != 0 ? byRank : a.order - b.order;
    });
    final carry = state.carry(categoryId, month);
    var balance = carry;
    final items = <CategoryHistoryItem>[];
    for (final row in list) {
      final item = row.item;
      final amount = item.amount;
      if (amount == null) {
        items.add(item);
        continue;
      }
      balance += amount;
      items.add(
        CategoryHistoryItem(
          kind: item.kind,
          date: item.date,
          title: item.title,
          amount: amount,
          balance: balance,
          actor: item.actor,
          madeAt: item.madeAt,
          transactionId: item.transactionId,
          accountId: item.accountId,
          groupId: item.groupId,
          memo: item.memo,
        ),
      );
    }
    months.add(
      CategoryHistoryMonth(
        month: month,
        carry: carry,
        assigned: state.assigned(categoryId, month),
        activity: activity,
        available: state.available(categoryId, month),
        items: items.reversed.toList(),
      ),
    );
  }
  return months.reversed.toList();
}

CivilDate _lastDay(CalendarMonth month) {
  final next = month.next;
  return CivilDate(next.year, next.month, 1).addDays(-1);
}

/// The Categories [event] changes themselves, rather than their Assigned.
Iterable<String> _changedCategories(Event event) {
  final spec = eventSpecs[event.type];
  if (spec == null) return const [];
  return {
    for (final effect in spec.effects(event.payload))
      if (effect is! AddsDelta && effect.entity.kind == EntityKind.category)
        effect.entity.id,
  };
}

/// `Moved from Dining out` when [entry] moved money between two
/// Categories, or else `Assigned` or `Unassigned`.
String _assignmentTitle(
  BudgetState state,
  HistoryEntry entry,
  Event event,
  Money delta,
) {
  final others = [
    for (final other in entry.events)
      if (other.type == EventType.assignmentChanged &&
          other.payload['month'] == event.payload['month'] &&
          other.payload['category'] != event.payload['category'])
        other,
  ];
  if (others.length == 1 &&
      others.single.payload['deltaCents'] == -delta.cents) {
    final name = switch (others.single.payload['category']) {
      readyToAssignCategory => 'Ready to Assign',
      final String id => state.category(id)?.name ?? 'a deleted Category',
      _ => 'a Category',
    };
    return delta.isNegative ? 'Moved to $name' : 'Moved from $name';
  }
  return delta.isNegative ? 'Unassigned' : 'Assigned';
}
