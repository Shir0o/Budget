import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

final _nov = CalendarMonth(2026, 11);
final _dec = CalendarMonth(2026, 12);

List<Event> _accepted(CommandResult result) {
  expect(result, isA<Accepted>());
  return (result as Accepted).events;
}

/// Home, with Checking holding 1,000.00 and Dining out and Groceries in
/// Everyday. Its clock starts on Nov 10, 2026.
final class _Budget {
  _Budget() {
    _accepted(engine.execute(const CreateBudget(name: 'Home')));
    checking = account('Checking', AccountType.checking, 100000);
    group =
        _accepted(engine.execute(const CreateCategoryGroup(name: 'Everyday')))
                .single
                .payload['categoryGroupId']
            as String;
    dining = category('Dining out');
    groceries = category('Groceries');
  }

  var _now = 1794312000000;
  late final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'device-a',
    actor: Actor.userAndroid,
    nowMs: () => _now += 1000,
  );
  late final String checking;
  late final String group;
  late final String dining;
  late final String groceries;

  BudgetState get state => engine.state;

  String account(String name, AccountType type, int cents) {
    _accepted(
      engine.execute(
        AddAccount(
          name: name,
          type: type,
          startingBalance: Money(cents),
          asOf: CivilDate(2026, 11, 1),
        ),
      ),
    );
    return state.accounts.singleWhere((account) => account.name == name).id;
  }

  String category(String name) =>
      _accepted(engine.execute(CreateCategory(groupId: group, name: name)))
              .single
              .payload['categoryId']
          as String;

  void assign(String categoryId, int cents, {CalendarMonth? month}) {
    _accepted(
      engine.execute(
        SetAssignment(
          categoryId: categoryId,
          month: month ?? _nov,
          amount: Money(cents),
        ),
      ),
    );
  }

  void spend(
    String categoryId,
    int cents,
    CivilDate date, {
    String? accountId,
    String payee = 'Market',
  }) {
    _accepted(
      engine.execute(
        CreateTransaction(
          accountId: accountId ?? checking,
          date: date,
          amount: Money(-cents),
          payee: payee,
          lines: [LineInput(amount: Money(-cents), category: categoryId)],
        ),
      ),
    );
  }

  CategoryHistory of(String categoryId, {CalendarMonth? through}) =>
      CategoryHistory.of(state, engine.history, categoryId, through: through);
}

List<CategoryHistoryItem> _money(CategoryHistoryMonth month) => [
  for (final item in month.items)
    if (item.amount != null) item,
];

void main() {
  test('a Category with nothing in it has no months', () {
    final budget = _Budget();
    final history = CategoryHistory.of(
      budget.state,
      budget.engine.history,
      'no-such-category',
    );
    expect(history.months, isEmpty);
  });

  test('one month: Assignments, a move and spending, newest first', () {
    final budget = _Budget();
    budget.assign(budget.groceries, 30000);
    budget.assign(budget.dining, 10000);
    _accepted(
      budget.engine.execute(
        MoveMoney(
          fromCategoryId: budget.dining,
          toCategoryId: budget.groceries,
          month: _nov,
          amount: const Money(5000),
        ),
      ),
    );
    budget.spend(budget.groceries, 12000, CivilDate(2026, 11, 12));

    final month = budget.of(budget.groceries).months.single;
    expect(month.month, _nov);
    expect(month.carry, Money.zero);
    expect(month.assigned, const Money(35000));
    expect(month.activity, const Money(-12000));
    expect(month.available, const Money(23000));

    final rows = _money(month);
    final titles = [for (final row in rows) row.title];
    expect(titles, ['Market', 'Moved from Dining out', 'Assigned']);
    final amounts = [for (final row in rows) row.amount];
    expect(amounts, const [Money(-12000), Money(5000), Money(30000)]);
    final balances = [for (final row in rows) row.balance];
    expect(balances, const [Money(23000), Money(35000), Money(30000)]);
    expect(rows.first.kind, CategoryHistoryKind.transaction);
    expect(rows.first.date, CivilDate(2026, 11, 12));
    expect(rows.first.actor, isNull);
    expect(rows[1].kind, CategoryHistoryKind.assignment);
    expect(rows[1].actor, Actor.userAndroid);
    expect(rows[1].groupId, isNotNull);

    final dining = _money(budget.of(budget.dining).months.single);
    final diningTitles = [for (final row in dining) row.title];
    expect(diningTitles, ['Moved to Groceries', 'Assigned']);
    expect(dining.first.balance, const Money(5000));
  });

  test('months run newest first and carry over', () {
    final budget = _Budget();
    budget.assign(budget.groceries, 30000);
    budget.spend(budget.groceries, 10000, CivilDate(2026, 11, 20));
    // Made in November for December, so it counts from December 1.
    budget.assign(budget.groceries, 5000, month: _dec);
    budget.spend(budget.groceries, 4000, CivilDate(2026, 12, 3));

    final months = budget.of(budget.groceries).months;
    expect([for (final month in months) month.month], [_dec, _nov]);
    final dec = months.first;
    expect(dec.carry, const Money(20000));
    expect(dec.available, const Money(21000));

    final rows = _money(dec);
    final dates = [for (final row in rows) row.date];
    expect(dates, [CivilDate(2026, 12, 3), CivilDate(2026, 12, 1)]);
    final balances = [for (final row in rows) row.balance];
    expect(balances, const [Money(21000), Money(25000)]);
    for (final month in months) {
      expect(_money(month).first.balance, month.available);
    }
  });

  test('a change to the Category moves no money', () {
    final budget = _Budget();
    budget.assign(budget.groceries, 30000);
    _accepted(
      budget.engine.execute(
        RenameCategory(categoryId: budget.groceries, name: 'Food'),
      ),
    );

    final month = budget.of(budget.groceries).months.single;
    final changes = [
      for (final item in month.items)
        if (item.kind == CategoryHistoryKind.change) item,
    ];
    // Created, then renamed.
    expect(changes, hasLength(2));
    expect(changes.first.amount, isNull);
    expect(changes.first.balance, isNull);
    expect(changes.first.actor, Actor.userAndroid);
    expect(changes.first.title, isNotEmpty);
    expect(_money(month).single.balance, const Money(30000));
  });

  test('through adds an empty month that shows the carry', () {
    final budget = _Budget();
    budget.assign(budget.groceries, 30000);

    final months = budget.of(budget.groceries, through: _dec).months;
    expect([for (final month in months) month.month], [_dec, _nov]);
    expect(months.first.items, isEmpty);
    expect(months.first.carry, const Money(30000));
    expect(months.first.available, const Money(30000));
  });

  test('a Card Payment Category shows its card spending as one row', () {
    final budget = _Budget();
    final visa = budget.account('Visa', AccountType.creditCard, 0);
    final payment = budget.state.cardPaymentCategory(visa)!.id;
    budget.assign(budget.groceries, 10000);
    budget.spend(
      budget.groceries,
      6000,
      CivilDate(2026, 11, 14),
      accountId: visa,
    );

    final month = budget.of(payment).months.single;
    expect(month.available, const Money(6000));
    final row = _money(month).single;
    expect(row.kind, CategoryHistoryKind.cardActivity);
    expect(row.amount, const Money(6000));
    expect(row.balance, const Money(6000));
    expect(row.date, CivilDate(2026, 11, 30));
  });

  test('a tracking account counts toward no Category', () {
    final budget = _Budget();
    budget.assign(budget.groceries, 10000);
    final house = budget.account('House', AccountType.tracking, 0);
    // Even a line that names a Category.
    budget.engine.execute(
      CreateTransaction(
        accountId: house,
        date: CivilDate(2026, 11, 15),
        amount: const Money(-2000),
        lines: [
          LineInput(amount: const Money(-2000), category: budget.groceries),
        ],
      ),
    );

    final month = budget.of(budget.groceries).months.single;
    expect(month.available, const Money(10000));
    expect(_money(month).single.kind, CategoryHistoryKind.assignment);
  });
}
