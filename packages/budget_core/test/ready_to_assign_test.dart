import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

// Ready to Assign stays true to the money (ticket 07): at any month, the
// cash in budget accounts equals Ready to Assign plus what every Category
// holds (credit overspending counted back in, since the card owes it, not
// the cash) plus Assignments made ahead. Every amount here is made up.

final _nov = CalendarMonth(2026, 11);
final _dec = CalendarMonth(2026, 12);
final _jan = CalendarMonth(2027, 1);

final class _Budget {
  _Budget() {
    run(const CreateBudget(name: 'Home'));
    group =
        run(const CreateCategoryGroup(name: 'Needs'))
                .single
                .payload['categoryGroupId']
            as String;
  }

  final log = InMemoryEventLog();
  late final engine = BudgetEngine(
    log: log,
    deviceId: 'device-a',
    actor: Actor.userAndroid,
    nowMs: () => DateTime(2026, 12, 15, 9).millisecondsSinceEpoch,
  );
  late final String group;

  BudgetState get state => engine.state;

  List<Event> run(Command command) {
    final result = engine.execute(command);
    expect(result, isA<Accepted>());
    return (result as Accepted).events;
  }

  String account(String name, AccountType type, int cents) {
    run(
      AddAccount(
        name: name,
        type: type,
        startingBalance: Money(cents),
        asOf: CivilDate(2026, 11, 1),
      ),
    );
    return state.accounts.singleWhere((a) => a.name == name).id;
  }

  String category(String name, {Target? target}) {
    final id =
        run(CreateCategory(groupId: group, name: name))
                .first
                .payload['categoryId']
            as String;
    if (target != null) run(SetTarget(categoryId: id, target: target));
    return id;
  }

  void assign(String categoryId, CalendarMonth month, int cents) => run(
    SetAssignment(categoryId: categoryId, month: month, amount: Money(cents)),
  );

  void line(String accountId, String? category, CivilDate date, int cents) =>
      run(
        CreateTransaction(
          accountId: accountId,
          date: date,
          amount: Money(cents),
          lines: [LineInput(amount: Money(cents), category: category)],
        ),
      );

  /// Cash in budget accounts less (Ready to Assign + every Category's
  /// Available and credit overspending + Assignments after [month]). Zero
  /// when no money is counted twice or lost.
  Money unaccounted(CalendarMonth month) => state.unaccounted(month);

  /// Every month from October to March adds up.
  void addsUp() {
    for (
      var month = CalendarMonth(2026, 10);
      month.compareTo(CalendarMonth(2027, 3)) <= 0;
      month = month.next
    ) {
      expect(unaccounted(month), Money.zero, reason: '$month');
    }
  }

  void transfer(String from, String to, CivilDate date, int cents) => run(
    CreateTransfer(
      fromAccountId: from,
      toAccountId: to,
      amount: Money(cents),
      date: date,
    ),
  );
}

RepeatingTarget _monthly(int cents) => RepeatingTarget(
  amount: Money(cents),
  every: 1,
  interval: TargetInterval.months,
  nextDue: CivilDate(2026, 11, 1),
);

void main() {
  group('Cards and Ready to Assign', () {
    test('a reward credited to Ready to Assign on a card takes the paid-down '
        'debt back out of its Card Payment Category', () {
      final budget = _Budget();
      budget.account('Checking', AccountType.checking, 100000);
      final card = budget.account('Visa', AccountType.creditCard, 0);
      final payment = budget.state.cardPaymentCategory(card)!.id;
      final food = budget.category('Food');
      budget.assign(food, _nov, 5000);
      budget.line(card, food, CivilDate(2026, 11, 3), -5000);
      expect(budget.state.available(payment, _nov), const Money(5000));

      // A $10 cashback credit: the card owes $40, so its Card Payment
      // Category needs $40, and Ready to Assign gains the $10.
      budget.line(card, readyToAssignCategory, CivilDate(2026, 11, 9), 1000);

      expect(budget.state.balance(card), const Money(-4000));
      expect(budget.state.available(payment, _nov), const Money(4000));
      expect(budget.state.readyToAssign(_nov), const Money(96000));
      expect(budget.unaccounted(_nov), Money.zero);
      expect(budget.unaccounted(_dec), Money.zero);
    });

    test('a reward larger than what the Card Payment Category holds is cash '
        'overspending the next month, so it is counted once', () {
      final budget = _Budget();
      budget.account('Checking', AccountType.checking, 100000);
      final card = budget.account('Visa', AccountType.creditCard, 0);
      final payment = budget.state.cardPaymentCategory(card)!.id;

      budget.line(card, readyToAssignCategory, CivilDate(2026, 11, 9), 2500);

      expect(budget.state.available(payment, _nov), const Money(-2500));
      expect(budget.state.readyToAssign(_nov), const Money(102500));
      expect(budget.state.readyToAssign(_dec), const Money(100000));
      expect(budget.unaccounted(_nov), Money.zero);
      expect(budget.unaccounted(_dec), Money.zero);
    });

    test('an opening card debt brought in as Ready to Assign on an account '
        'corrected to a card is funded, not owed twice', () {
      final budget = _Budget();
      final checking = budget.account('Checking', AccountType.checking, 100000);
      // Added as a checking account with what the card owed, as an import
      // does, then corrected to a card.
      final card = budget.account('Visa', AccountType.checking, -12000);
      budget.run(SetAccountType(accountId: card, type: AccountType.creditCard));
      final payment = budget.state.cardPaymentCategory(card)!.id;

      expect(budget.state.readyToAssign(_nov), const Money(88000));
      expect(budget.state.available(payment, _nov), const Money(12000));
      expect(budget.state.unfundedDebt(card, _nov), Money.zero);

      budget.run(
        CreateTransfer(
          fromAccountId: checking,
          toAccountId: card,
          amount: const Money(12000),
          date: CivilDate(2026, 11, 20),
        ),
      );
      expect(budget.state.available(payment, _nov), Money.zero);
      expect(budget.state.readyToAssign(_dec), const Money(88000));
      expect(budget.unaccounted(_nov), Money.zero);
      expect(budget.unaccounted(_dec), Money.zero);
    });

    test('a card corrected to a checking account brings its opening balance '
        'into Ready to Assign', () {
      final budget = _Budget();
      budget.account('Checking', AccountType.checking, 100000);
      final card = budget.account('Visa', AccountType.creditCard, -12000);
      expect(budget.state.readyToAssign(_nov), const Money(100000));

      budget.run(SetAccountType(accountId: card, type: AccountType.checking));

      expect(budget.state.readyToAssign(_nov), const Money(88000));
      expect(budget.unaccounted(_nov), Money.zero);
    });
  });

  group('Tracking accounts and Ready to Assign', () {
    test('money moved to an account later corrected to tracking leaves Ready '
        'to Assign as an uncategorized outflow', () {
      final budget = _Budget();
      final checking = budget.account('Checking', AccountType.checking, 100000);
      final brokerage = budget.account('Brokerage', AccountType.checking, 0);
      budget.run(
        CreateTransfer(
          fromAccountId: checking,
          toAccountId: brokerage,
          amount: const Money(30000),
          date: CivilDate(2026, 11, 5),
        ),
      );
      expect(budget.state.readyToAssign(_nov), const Money(100000));

      budget.run(
        SetAccountType(accountId: brokerage, type: AccountType.tracking),
      );

      expect(budget.state.readyToAssign(_nov), const Money(70000));
      expect(budget.unaccounted(_nov), Money.zero);
    });

    test('a card paid from an account later corrected to tracking leaves '
        'its Card Payment Category alone until the money has a Category', () {
      final budget = _Budget();
      budget.account('Checking', AccountType.checking, 100000);
      final card = budget.account('Visa', AccountType.creditCard, 0);
      final payment = budget.state.cardPaymentCategory(card)!.id;
      final brokerage = budget.account('Brokerage', AccountType.checking, 0);
      final food = budget.category('Food');
      budget.assign(food, _nov, 5000);
      budget.line(card, food, CivilDate(2026, 11, 3), -5000);
      budget.run(
        CreateTransfer(
          fromAccountId: brokerage,
          toAccountId: card,
          amount: const Money(5000),
          date: CivilDate(2026, 11, 20),
        ),
      );
      budget.run(
        SetAccountType(accountId: brokerage, type: AccountType.tracking),
      );

      expect(budget.state.available(payment, _nov), const Money(5000));
      expect(budget.unaccounted(_nov), Money.zero);
    });
  });

  group('Targets after money is moved out', () {
    // A monthly $40 Target holding $200 from November, with $120 moved out
    // in December and $50 spent: $30 is left, and $80 was there before any
    // spending, so the Target is met.
    late _Budget budget;
    late String care;
    setUp(() {
      budget = _Budget();
      final checking = budget.account('Checking', AccountType.checking, 100000);
      care = budget.category('Care', target: _monthly(4000));
      budget.assign(care, _nov, 20000);
      budget.assign(care, _dec, -12000);
      budget.line(checking, care, CivilDate(2026, 12, 5), -5000);
    });

    test(
      'a Category whose Carry still covers its Target is not underfunded',
      () {
        expect(budget.state.needed(care, _dec), Money.zero);
        expect(budget.state.underfunded(care, _dec), Money.zero);
        expect(budget.state.suggestionBatch(_dec), isEmpty);
        expect(budget.unaccounted(_dec), Money.zero);
      },
    );

    test('Assign all underfunded leaves it and Ready to Assign alone', () {
      final before = budget.state.readyToAssign(_dec);
      final result = budget.engine.execute(AssignAllUnderfunded(month: _dec));
      expect(result, isA<Rejected>());
      expect(budget.state.readyToAssign(_dec), before);
      expect(budget.state.assigned(care, _dec), const Money(-12000));
    });

    test('moving out more than the Target can spare asks only for the '
        'shortfall', () {
      // $200 held, $180 moved out: $20 left before spending, $20 short.
      final short = _Budget();
      short.account('Checking', AccountType.checking, 100000);
      final c = short.category('Care', target: _monthly(4000));
      short.assign(c, _nov, 20000);
      short.assign(c, _dec, -18000);

      expect(short.state.underfunded(c, _dec), const Money(2000));
      final rta = short.state.readyToAssign(_dec);
      short.run(AssignAllUnderfunded(month: _dec));
      expect(short.state.assigned(c, _dec), const Money(-16000));
      expect(short.state.available(c, _dec), const Money(4000));
      expect(short.state.readyToAssign(_dec), rta - const Money(2000));
      expect(short.unaccounted(_dec), Money.zero);
    });

    test('other kinds measure what is left the same way', () {
      final other = _Budget();
      other.account('Checking', AccountType.checking, 100000);
      final keep = other.category(
        'Keep',
        target: const KeepAtLeastTarget(amount: Money(5000)),
      );
      final save = other.category(
        'Save',
        target: ByDateTarget(
          amount: const Money(30000),
          date: CivilDate(2027, 2, 1),
        ),
      );
      for (final c in [keep, save]) {
        other.assign(c, _nov, 20000);
        other.assign(c, _dec, -17000);
      }
      // $30 left of $50 to keep: $20 short, not $170.
      expect(other.state.underfunded(keep, _dec), const Money(2000));
      // $30 of $300 by February, over three months: $90 this month.
      expect(other.state.underfunded(save, _dec), const Money(9000));
    });

    test('a positive Assignment still counts toward the Target as before', () {
      final plain = _Budget();
      plain.account('Checking', AccountType.checking, 100000);
      final c = plain.category('Care', target: _monthly(4000));
      plain.assign(c, _dec, 1500);
      expect(plain.state.underfunded(c, _dec), const Money(2500));
    });
  });

  // The cases where Ready to Assign has gone wrong before, each with its
  // numbers worked out by hand and every month checked to add up.
  group('Ready to Assign adds up', () {
    late _Budget budget;
    late String checking;
    late String card;
    late String payment;
    late String food;
    setUp(() {
      budget = _Budget();
      checking = budget.account('Checking', AccountType.checking, 100000);
      card = budget.account('Visa', AccountType.creditCard, 0);
      payment = budget.state.cardPaymentCategory(card)!.id;
      food = budget.category('Food');
    });

    test('card spending moves money to the Card Payment Category and '
        'paying the card spends it', () {
      budget.assign(food, _nov, 10000);
      budget.line(card, food, CivilDate(2026, 11, 3), -6000);
      expect(budget.state.available(food, _nov), const Money(4000));
      expect(budget.state.available(payment, _nov), const Money(6000));

      budget.transfer(checking, card, CivilDate(2026, 11, 20), 6000);
      expect(budget.state.available(payment, _nov), Money.zero);
      expect(budget.state.balance(card), Money.zero);
      expect(budget.state.readyToAssign(_nov), const Money(90000));
      expect(budget.state.readyToAssign(_dec), const Money(90000));
      budget.addsUp();
    });

    test('a card refund takes its money back out of the Card Payment '
        'Category', () {
      budget.assign(food, _nov, 10000);
      budget.line(card, food, CivilDate(2026, 11, 3), -6000);
      budget.line(card, food, CivilDate(2026, 11, 8), 2500);
      expect(budget.state.available(food, _nov), const Money(6500));
      expect(budget.state.available(payment, _nov), const Money(3500));
      expect(budget.state.readyToAssign(_nov), const Money(90000));
      budget.addsUp();
    });

    test('card overspending stays card debt and leaves next month alone', () {
      budget.assign(food, _nov, 2000);
      budget.line(card, food, CivilDate(2026, 11, 3), -5000);
      expect(budget.state.available(food, _nov), const Money(-3000));
      expect(budget.state.creditOverspending(food, _nov), const Money(3000));
      expect(budget.state.cashOverspending(food, _nov), Money.zero);
      expect(budget.state.available(payment, _nov), const Money(2000));

      expect(budget.state.available(food, _dec), Money.zero);
      expect(budget.state.readyToAssign(_dec), const Money(98000));
      expect(budget.state.unfundedDebt(card, _dec), const Money(3000));
      budget.addsUp();
    });

    test('cash overspending comes out of next month', () {
      budget.assign(food, _nov, 2000);
      budget.line(checking, food, CivilDate(2026, 11, 3), -5000);
      expect(budget.state.cashOverspending(food, _nov), const Money(3000));
      expect(budget.state.readyToAssign(_nov), const Money(98000));
      expect(budget.state.available(food, _dec), Money.zero);
      expect(budget.state.readyToAssign(_dec), const Money(95000));
      expect(budget.state.readyToAssign(_jan), const Money(95000));
      budget.addsUp();
    });

    test('paying a card more than its Card Payment Category holds is cash '
        'overspending next month', () {
      // $200 owed from before the budget, so nothing was set aside.
      final old = budget.account('Old card', AccountType.creditCard, -20000);
      final oldPayment = budget.state.cardPaymentCategory(old)!.id;
      budget.transfer(checking, old, CivilDate(2026, 11, 10), 20000);
      expect(budget.state.available(oldPayment, _nov), const Money(-20000));
      expect(budget.state.readyToAssign(_nov), const Money(100000));
      expect(budget.state.readyToAssign(_dec), const Money(80000));
      budget.addsUp();
    });

    test('money left in a Category carries into the next months', () {
      budget.assign(food, _nov, 5000);
      budget.line(checking, food, CivilDate(2026, 11, 3), -2000);
      expect(budget.state.carry(food, _dec), const Money(3000));
      expect(budget.state.available(food, _dec), const Money(3000));
      budget.line(checking, food, CivilDate(2027, 1, 4), -1000);
      expect(budget.state.available(food, _jan), const Money(2000));
      expect(budget.state.readyToAssign(_jan), const Money(95000));
      budget.addsUp();
    });

    test('a hidden Category keeps counting', () {
      budget.assign(food, _nov, 5000);
      budget.line(checking, food, CivilDate(2026, 11, 3), -5000);
      budget.run(ArchiveCategory(categoryId: food, month: _dec));
      expect(budget.state.category(food)!.archived, isTrue);
      expect(budget.state.readyToAssign(_dec), const Money(95000));
      budget.addsUp();
    });

    test('a tracking account stays out of Ready to Assign', () {
      final brokerage = budget.account(
        'Brokerage',
        AccountType.tracking,
        500000,
      );
      final saving = budget.category('Investing');
      budget.assign(saving, _nov, 30000);
      budget.run(
        CreateTransfer(
          fromAccountId: checking,
          toAccountId: brokerage,
          amount: const Money(30000),
          date: CivilDate(2026, 11, 15),
          category: saving,
        ),
      );
      budget.line(brokerage, null, CivilDate(2026, 11, 30), 12000);
      expect(budget.state.available(saving, _nov), Money.zero);
      expect(budget.state.readyToAssign(_nov), const Money(70000));
      expect(budget.state.readyToAssign(_dec), const Money(70000));
      budget.addsUp();
    });

    test('money assigned to a future month leaves Ready to Assign now', () {
      budget.assign(food, _jan, 20000);
      expect(budget.state.readyToAssign(_nov), const Money(80000));
      expect(budget.state.available(food, _nov), Money.zero);
      expect(budget.state.available(food, _jan), const Money(20000));
      budget.addsUp();
    });

    test('income dated in a future month counts from that month', () {
      budget.line(
        checking,
        readyToAssignCategory,
        CivilDate(2027, 1, 2),
        40000,
      );
      expect(budget.state.readyToAssign(_dec), const Money(100000));
      expect(budget.state.readyToAssign(_jan), const Money(140000));
      budget.addsUp();
    });

    test('money in with no Category waits outside Ready to Assign until it '
        'has one', () {
      budget.line(checking, null, CivilDate(2026, 11, 5), 12000);
      expect(budget.state.readyToAssign(_nov), const Money(100000));
      budget.addsUp();

      final deposit = budget.state.transactions.last;
      budget.run(
        SetLineCategory(
          transactionId: deposit.id,
          lineId: deposit.lines.single.id,
          categoryId: readyToAssignCategory,
        ),
      );
      expect(budget.state.readyToAssign(_nov), const Money(112000));
      budget.addsUp();
    });

    test('a cash advance adds to Ready to Assign and leaves the debt '
        'unfunded', () {
      budget.transfer(card, checking, CivilDate(2026, 11, 5), 10000);
      expect(budget.state.readyToAssign(_nov), const Money(110000));
      expect(budget.state.available(payment, _nov), Money.zero);
      expect(budget.state.unfundedDebt(card, _nov), const Money(10000));
      budget.addsUp();
    });

    test('a Category over-assigned past the cash shows as negative Ready to '
        'Assign, not as a gap', () {
      budget.assign(food, _nov, 105000);
      expect(budget.state.readyToAssign(_nov), const Money(-5000));
      budget.addsUp();
    });
  });
}
