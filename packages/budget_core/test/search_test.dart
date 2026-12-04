import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

final _oct20 = CivilDate(2026, 10, 20);
final _nov1 = CivilDate(2026, 11, 1);
final _nov12 = CivilDate(2026, 11, 12);
final _dec2 = CivilDate(2026, 12, 2);

List<Event> _accepted(CommandResult result) {
  expect(result, isA<Accepted>());
  return (result as Accepted).events;
}

/// A budget with a few transactions covering the fields search reads.
final class _SearchBudget {
  _SearchBudget() {
    _accepted(engine.execute(const CreateBudget(name: 'Home')));
    checking = _account('Checking');
    savings = _account('Savings');
    final everyday = _group('Everyday');
    final work = _group('Work');
    groceries = _category(everyday, 'Groceries');
    dining = _category(everyday, 'Dining');
    travel = _category(work, 'Travel');

    greenGrocer = _enter(
      payee: 'Green Grocer',
      memo: 'weekly shop',
      date: _nov12,
      amount: -4250,
      category: groceries,
      lineMemo: 'produce',
    );
    _accepted(
      engine.execute(
        EditTransaction(
          transactionId: greenGrocer,
          cleared: ClearedStatus.cleared,
        ),
      ),
    );
    cafe = _enter(
      payee: 'Cafe',
      memo: 'team lunch',
      date: _dec2,
      amount: -1250,
      category: dining,
      business: const Business('Meals'),
      recipient: 'Ana',
    );
    paycheck = _enter(
      payee: 'Employer',
      memo: 'paycheck',
      date: _nov1,
      amount: 300000,
      category: readyToAssignCategory,
    );
    bookstore = _enter(
      payee: 'Bookstore',
      memo: 'conference books',
      date: _oct20,
      amount: -6000,
      category: travel,
    );
    mystery = _enter(
      payee: 'Mystery',
      memo: 'unfinished',
      date: _dec2,
      amount: -100,
      business: null,
    );
  }

  final log = InMemoryEventLog();
  late final BudgetEngine engine = BudgetEngine(
    log: log,
    deviceId: 'device-a',
    actor: Actor.userAndroid,
  );
  late final String checking;
  late final String savings;
  late final String groceries;
  late final String dining;
  late final String travel;
  late final String greenGrocer;
  late final String cafe;
  late final String paycheck;
  late final String bookstore;
  late final String mystery;

  BudgetState get state => engine.state;

  String _account(String name) {
    _accepted(
      engine.execute(
        AddAccount(
          name: name,
          type: AccountType.checking,
          startingBalance: Money.zero,
          asOf: _oct20,
        ),
      ),
    );
    return state.accounts.last.id;
  }

  String _group(String name) {
    final event = _accepted(engine.execute(CreateCategoryGroup(name: name)))
        .single;
    return event.payload['categoryGroupId'] as String;
  }

  String _category(String group, String name) {
    final event = _accepted(
      engine.execute(CreateCategory(groupId: group, name: name)),
    ).single;
    return event.payload['categoryId'] as String;
  }

  String _enter({
    required String payee,
    required String memo,
    required CivilDate date,
    required int amount,
    String? category,
    String lineMemo = '',
    BusinessStatus? business = const Personal(),
    String? recipient,
  }) {
    final event = _accepted(
      engine.execute(
        CreateTransaction(
          accountId: checking,
          date: date,
          amount: Money(amount),
          payee: payee,
          memo: memo,
          lines: [
            LineInput(
              amount: Money(amount),
              category: category,
              memo: lineMemo,
              business: business,
              recipient: recipient,
            ),
          ],
        ),
      ),
    ).single;
    return event.payload['transactionId'] as String;
  }

  List<String> search(String query, {int? limit}) => [
    for (final transaction in TransactionSearchIndex(
      state,
    ).search(query, limit: limit))
      if (transaction.payee != 'Starting Balance') transaction.payee,
  ];
}

void main() {
  group('Transaction search', () {
    test('matches payee, memo, line memo, account, Category and group', () {
      final budget = _SearchBudget();
      expect(budget.search('green'), ['Green Grocer']);
      expect(budget.search('weekly'), ['Green Grocer']);
      expect(budget.search('produce'), ['Green Grocer']);
      expect(budget.search('savings'), isEmpty);
      expect(budget.search('dining'), ['Cafe']);
      expect(
        budget.search('everyday'),
        orderedEquals(['Cafe', 'Green Grocer']),
      );
      expect(budget.search('work'), ['Bookstore']);
    });

    test('matches Business Tag, recipient and review state', () {
      final budget = _SearchBudget();
      expect(budget.search('meals'), ['Cafe']);
      expect(budget.search('ana'), ['Cafe']);
      expect(budget.search('is:unreviewed'), ['Mystery']);
      expect(budget.search('is:cleared'), ['Green Grocer']);
      expect(budget.search('is:transfer'), isEmpty);
    });

    test('matches amounts by size and dates by month or day', () {
      final budget = _SearchBudget();
      expect(budget.search('>50'), orderedEquals(['Employer', 'Bookstore']));
      expect(
        budget.search('<50'),
        orderedEquals(['Mystery', 'Cafe', 'Green Grocer']),
      );
      expect(
        budget.search('amount:>50'),
        orderedEquals(['Employer', 'Bookstore']),
      );
      expect(budget.search('before:2026-11-01'), ['Bookstore']);
      expect(budget.search('after:2026-11-30'), ['Mystery', 'Cafe']);
      expect(
        budget.search('on:2026-11'),
        orderedEquals(['Green Grocer', 'Employer']),
      );
      expect(
        budget.search('month:2026-12'),
        orderedEquals(['Mystery', 'Cafe']),
      );
    });

    test('requires every term and supports field prefixes and exclusion', () {
      final budget = _SearchBudget();
      expect(budget.search('cafe team'), ['Cafe']);
      expect(budget.search('cafe weekly'), isEmpty);
      expect(budget.search('payee:green memo:weekly'), ['Green Grocer']);
      expect(budget.search('category:dining'), ['Cafe']);
      expect(budget.search('tag:meals'), ['Cafe']);
      expect(budget.search('account:checking -expense'), ['Employer']);
    });

    test('applies exclusions to amount and date filters', () {
      final budget = _SearchBudget();
      expect(
        budget.search('-amount:>50'),
        orderedEquals(['Mystery', 'Cafe', 'Green Grocer']),
      );
      expect(
        budget.search('-on:2026-11'),
        orderedEquals(['Mystery', 'Cafe', 'Bookstore']),
      );
    });

    test('keeps a quoted field value together and does not treat other fields as amounts', () {
      final budget = _SearchBudget();
      expect(budget.search('payee:"Green Grocer"'), ['Green Grocer']);
      expect(budget.search('memo:>50'), isEmpty);
    });

    test('a zero limit returns no rows', () {
      final budget = _SearchBudget();
      expect(
        TransactionSearchIndex(budget.state).search('cafe', limit: 0),
        isEmpty,
      );
    });

    test('is capped and lists newest first', () {
      final budget = _SearchBudget();
      expect(budget.search('category:everyday', limit: 1), ['Cafe']);
    });

    test('an empty query has no matches and recent lists newest first', () {
      final budget = _SearchBudget();
      final index = TransactionSearchIndex(budget.state);
      expect(index.search(''), isEmpty);
      expect(
        index
            .recent(limit: 10)
            .where((transaction) => transaction.payee != 'Starting Balance')
            .take(3)
            .map((transaction) => transaction.payee),
        orderedEquals(['Mystery', 'Cafe', 'Green Grocer']),
      );
    });
  });
}
