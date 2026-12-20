import 'dart:math';

import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

// Ready to Assign stays true to the money however a budget is used: random
// runs of income, spending, refunds, card payments, transfers, cash
// advances, Assignments (past, present and future), moves, edits and
// deletes must leave no cash unaccounted for in any month (ticket 07).
// Every amount is made up from a seed.

final _months = [
  for (
    var month = CalendarMonth(2026, 9);
    month.compareTo(CalendarMonth(2027, 5)) <= 0;
    month = month.next
  )
    month,
];

const _runs = 150;
const _steps = 80;

final class _Run {
  _Run(int seed) : random = Random(seed) {
    run(const CreateBudget(name: 'Home'));
    final group =
        run(const CreateCategoryGroup(name: 'Spending'))
                .single
                .payload['categoryGroupId']
            as String;
    for (final name in ['Rent', 'Food', 'Fuel', 'Gifts', 'Fun', 'Repairs']) {
      categories.add(
        run(CreateCategory(groupId: group, name: name))
                .first
                .payload['categoryId']
            as String,
      );
    }
    checking = account('Checking', AccountType.checking, 300000);
    savings = account('Savings', AccountType.savings, 100000);
    wallet = account('Wallet', AccountType.cash, 8000);
    visa = account('Visa', AccountType.creditCard, -45000);
    amex = account('Amex', AccountType.creditCard, 0);
    brokerage = account('Brokerage', AccountType.tracking, 900000);
  }

  final Random random;
  final log = InMemoryEventLog();
  late final engine = BudgetEngine(
    log: log,
    deviceId: 'device-a',
    actor: Actor.userAndroid,
    nowMs: () => DateTime(2026, 12, 15, 9).millisecondsSinceEpoch,
  );
  final categories = <String>[];
  final steps = <String>[];
  late final String checking, savings, wallet, visa, amex, brokerage;

  BudgetState get state => engine.state;

  List<Event> run(Command command) {
    final result = engine.execute(command);
    expect(result, isA<Accepted>(), reason: '$command');
    return (result as Accepted).events;
  }

  String account(String name, AccountType type, int cents) {
    run(
      AddAccount(
        name: name,
        type: type,
        startingBalance: Money(cents),
        asOf: CivilDate(2026, 10, 1),
      ),
    );
    return state.accounts.singleWhere((a) => a.name == name).id;
  }

  T pick<T>(List<T> from) => from[random.nextInt(from.length)];
  Money cents(int max) => Money(1 + random.nextInt(max));
  CivilDate date() =>
      CivilDate(2026, 10, 1).addDays(random.nextInt(31 + 30 + 31 + 31 + 28));
  String category() => pick([
    for (final c in categories)
      if (state.category(c)?.archived == false) c,
  ]);
  String cashAccount() => pick([checking, savings, wallet]);
  String card() => pick([visa, amex]);
  String budgetAccount() => pick([checking, savings, wallet, visa, amex]);

  /// A month to assign or move money in, the future ones included.
  CalendarMonth month() => pick(_months.sublist(1, _months.length - 1));

  String name(String id) =>
      state.category(id)?.name ??
      state.accounts.where((a) => a.id == id).firstOrNull?.name ??
      'Ready to Assign';

  (String, Command) line(String accountId, String? category, Money amount) {
    final on = date();
    return (
      '${name(accountId)} ${amount.formatDollars()} to '
          '${category == null ? 'no Category' : name(category)} on $on',
      CreateTransaction(
        accountId: accountId,
        date: on,
        amount: amount,
        lines: [LineInput(amount: amount, category: category)],
      ),
    );
  }

  (String, Command) transfer(String from, String to, {String? category}) {
    final amount = cents(60000);
    final on = date();
    return (
      'transfer ${amount.formatDollars()} ${name(from)} to ${name(to)}'
          '${category == null ? '' : ' (${name(category)})'} on $on',
      CreateTransfer(
        fromAccountId: from,
        toAccountId: to,
        amount: amount,
        date: on,
        category: category,
      ),
    );
  }

  (String, Command) assign() {
    final category = pick([...categories, ...cardPayments]);
    final when = month();
    final amount = Money(random.nextInt(90000) - 15000);
    return (
      'assign ${amount.formatDollars()} to ${name(category)} in $when',
      SetAssignment(categoryId: category, month: when, amount: amount),
    );
  }

  (String, Command) move() {
    final from = category();
    final to = random.nextBool() ? readyToAssignCategory : category();
    final when = month();
    final held = state.available(from, when).cents;
    final amount = Money(held > 0 ? 1 + random.nextInt(held) : 100);
    return (
      'move ${amount.formatDollars()} ${name(from)} to ${name(to)} in $when',
      MoveMoney(
        fromCategoryId: from,
        toCategoryId: to,
        month: when,
        amount: amount,
      ),
    );
  }

  (String, Command) split() {
    final total = cents(30000);
    final first = Money(total.cents ~/ 2);
    final account = budgetAccount();
    final (a, b) = (category(), category());
    final on = date();
    return (
      'split ${name(account)} ${(-total).formatDollars()} to ${name(a)} and '
          '${name(b)} on $on',
      CreateTransaction(
        accountId: account,
        date: on,
        amount: -total,
        lines: [
          LineInput(amount: -first, category: a),
          LineInput(amount: first - total, category: b),
        ],
      ),
    );
  }

  (String, Command) change(List<Transaction> transactions) {
    final t = pick(transactions);
    final what =
        '${name(t.accountId)} ${t.amount.formatDollars()} on ${t.date}';
    if (random.nextBool()) {
      return ('delete $what', DeleteTransaction(transactionId: t.id));
    }
    final on = date();
    return (
      'move $what to $on',
      EditTransaction(transactionId: t.id, date: on, confirmReconciled: true),
    );
  }

  /// One random step. Steps the engine rejects, such as archiving a
  /// Category that still holds money, change nothing and are skipped.
  void step() {
    final transactions = state.transactions;
    final (label, command) = switch (random.nextInt(36)) {
      < 2 => (
        'income',
        RecordIncome(
          accountId: cashAccount(),
          amount: cents(300000),
          date: date(),
        ),
      ),
      < 7 => line(cashAccount(), category(), -cents(40000)),
      < 12 => line(card(), category(), -cents(40000)),
      < 14 => line(budgetAccount(), category(), cents(8000)),
      < 16 => transfer(pick([checking, savings]), card()),
      < 18 => () {
        final from = cashAccount();
        return transfer(from, pick([checking, savings, wallet]..remove(from)));
      }(),
      < 19 => transfer(cashAccount(), brokerage, category: category()),
      < 20 => transfer(
        brokerage,
        cashAccount(),
        category: random.nextBool() ? readyToAssignCategory : category(),
      ),
      < 21 => transfer(card(), pick([checking, wallet])),
      < 26 => assign(),
      < 28 => move(),
      < 30 => line(
        budgetAccount(),
        random.nextBool() ? null : readyToAssignCategory,
        random.nextBool() ? cents(15000) : -cents(15000),
      ),
      < 32 => split(),
      < 35 when transactions.isNotEmpty => change(transactions),
      _ when categories.where((c) => !state.category(c)!.archived).length > 2 =>
        () {
          final c = category();
          final when = month();
          return (
            'archive ${name(c)} in $when',
            ArchiveCategory(categoryId: c, month: when),
          );
        }(),
      _ => assign(),
    };
    final result = engine.execute(command);
    steps.add(switch (result) {
      Accepted() => label,
      Rejected(:final reason) => 'rejected ($reason): $label',
    });
  }

  List<String> get cardPayments => [
    for (final card in [visa, amex]) state.cardPaymentCategory(card)!.id,
  ];
}

void main() {
  test('every month adds up after each step of random runs', () {
    for (var seed = 0; seed < _runs; seed++) {
      final run = _Run(seed);
      for (var i = 0; i < _steps; i++) {
        run.step();
        for (final month in _months) {
          final gap = run.state.unaccounted(month);
          if (gap != Money.zero) {
            fail(
              'Seed $seed, step $i: ${gap.formatDollars()} unaccounted in '
              '$month.\nSteps:\n'
              '${run.steps.join('\n')}',
            );
          }
        }
      }
    }
  });

  test('Ready to Assign moves only by what a step adds to or takes from '
      'it', () {
    // Spending, refunds, card payments and transfers between budget
    // accounts leave the Ready to Assign of a month with no overspending
    // alone; only income, Assignments and money in or out with no
    // Category move it. A run that only spends what is assigned checks it.
    for (var seed = 0; seed < 40; seed++) {
      final run = _Run(seed);
      final month = CalendarMonth(2026, 11);
      final food = run.categories[1];
      run.run(
        SetAssignment(categoryId: food, month: month, amount: Money(50000)),
      );
      final before = run.state.readyToAssign(month);
      var left = 50000;
      while (left > 0) {
        final spent = min(left, 1 + run.random.nextInt(9000));
        left -= spent;
        final account = run.pick([run.checking, run.wallet, run.visa]);
        run.run(
          CreateTransaction(
            accountId: account,
            date: CivilDate(2026, 11, 1 + run.random.nextInt(30)),
            amount: Money(-spent),
            lines: [LineInput(amount: Money(-spent), category: food)],
          ),
        );
      }
      run.run(
        CreateTransfer(
          fromAccountId: run.checking,
          toAccountId: run.visa,
          amount: run.state.available(run.cardPayments.first, month),
          date: CivilDate(2026, 11, 30),
        ),
      );
      expect(run.state.readyToAssign(month), before, reason: 'seed $seed');
      expect(run.state.readyToAssign(month.next), before, reason: 'seed $seed');
      expect(run.state.available(food, month), Money.zero);
      for (final m in _months) {
        expect(run.state.unaccounted(m), Money.zero, reason: 'seed $seed $m');
      }
    }
  });
}
