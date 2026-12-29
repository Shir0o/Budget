import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

final _nov = CalendarMonth(2026, 11);
final _nov1 = CivilDate(2026, 11, 1);

List<Event> _accepted(CommandResult result) {
  expect(result, isA<Accepted>());
  return (result as Accepted).events;
}

Rejection _rejected(CommandResult result) {
  expect(result, isA<Rejected>());
  return (result as Rejected).reason;
}

/// A budget with [rta] in Ready to Assign and one Category per Target, in
/// the order given.
final class _Seed {
  _Seed(Map<String, Money> targets, {this.rta = const Money(25000)}) {
    _accepted(engine.execute(const CreateBudget(name: 'Home')));
    _accepted(
      engine.execute(
        AddAccount(
          name: 'Checking',
          type: AccountType.checking,
          startingBalance: rta,
          asOf: _nov1,
        ),
      ),
    );
    final group =
        _accepted(engine.execute(const CreateCategoryGroup(name: 'Everyday')))
                .single
                .payload['categoryGroupId']
            as String;
    for (final MapEntry(key: name, value: amount) in targets.entries) {
      final id =
          _accepted(engine.execute(CreateCategory(groupId: group, name: name)))
                  .single
                  .payload['categoryId']
              as String;
      _accepted(
        engine.execute(
          SetTarget(
            categoryId: id,
            target: RepeatingTarget(
              amount: amount,
              every: 1,
              interval: TargetInterval.months,
              nextDue: _nov1,
            ),
          ),
        ),
      );
      ids[name] = id;
    }
  }

  final Money rta;
  final log = InMemoryEventLog();
  late final engine = BudgetEngine(
    log: log,
    deviceId: 'device-a',
    actor: Actor.userAndroid,
  );
  final ids = <String, String>{};

  BudgetState get state => engine.state;

  String id(String name) => ids[name]!;

  void assign(String name, int cents) => _accepted(
    engine.execute(
      SetAssignment(categoryId: id(name), month: _nov, amount: Money(cents)),
    ),
  );

  Money assigned(String name) => state.assigned(id(name), _nov);
  Money available(String name) => state.available(id(name), _nov);
}

void main() {
  group('AssignAllUnderfunded', () {
    test('fills Targets in priority order until Ready to Assign is 0', () {
      final seed = _Seed({
        'Rent': const Money(10000),
        'Groceries': const Money(20000),
      });

      final events = _accepted(
        seed.engine.execute(AssignAllUnderfunded(month: _nov)),
      );

      expect(
        events.map((e) => e.type),
        everyElement(EventType.assignmentChanged),
      );
      expect(events, hasLength(2));
      expect(seed.assigned('Rent'), const Money(10000));
      expect(seed.assigned('Groceries'), const Money(15000));
      expect(seed.state.readyToAssign(_nov), Money.zero);
      expect(seed.available('Rent'), const Money(10000));
    });

    test('fills Off Categories too, because a person pressed it', () {
      final seed = _Seed({'Rent': const Money(10000)});
      _accepted(
        seed.engine.execute(
          SetAutomationMode(
            categoryId: seed.id('Rent'),
            mode: AutomationMode.off,
          ),
        ),
      );

      _accepted(seed.engine.execute(AssignAllUnderfunded(month: _nov)));

      expect(seed.assigned('Rent'), const Money(10000));
    });

    test('does nothing when every Target is already funded', () {
      final seed = _Seed({'Rent': const Money(10000)});
      seed.assign('Rent', 10000);

      expect(
        _rejected(seed.engine.execute(AssignAllUnderfunded(month: _nov))),
        Rejection.noChange,
      );
    });

    test('does nothing when Ready to Assign is negative', () {
      final seed = _Seed({'Rent': const Money(10000)}, rta: Money.zero);
      seed.assign('Rent', 1000);

      expect(
        _rejected(seed.engine.execute(AssignAllUnderfunded(month: _nov))),
        Rejection.noChange,
      );
    });
  });

  group('AssignAllUnderfunded for named Categories', () {
    test('fills only those, up to Ready to Assign', () {
      final seed = _Seed({
        'Rent': const Money(10000),
        'Groceries': const Money(20000),
        'Gas': const Money(9000),
      });
      final ids = {seed.id('Groceries'), seed.id('Gas')};

      expect(
        [
          for (final (category, amount) in underfundedFill(
            seed.state,
            _nov,
            categoryIds: ids,
          ))
            (category.name, amount),
        ],
        [('Groceries', const Money(20000)), ('Gas', const Money(5000))],
      );

      _accepted(
        seed.engine.execute(
          AssignAllUnderfunded(month: _nov, categoryIds: ids),
        ),
      );
      expect(seed.assigned('Rent'), Money.zero);
      expect(seed.assigned('Groceries'), const Money(20000));
      expect(seed.assigned('Gas'), const Money(5000));
      expect(seed.state.readyToAssign(_nov), Money.zero);
    });
  });

  group('ReturnExtra', () {
    String noGoal(_Seed seed, String name, int cents) {
      final group = seed.state.categoryGroups
          .firstWhere((g) => g.name == 'Everyday')
          .id;
      final id =
          _accepted(
                seed.engine.execute(CreateCategory(groupId: group, name: name)),
              ).single.payload['categoryId']
              as String;
      seed.ids[name] = id;
      if (cents != 0) seed.assign(name, cents);
      return id;
    }

    test('lists the extra above a goal and all of a no-goal Available', () {
      final seed = _Seed({'Rent': const Money(10000)});
      seed.assign('Rent', 15000);
      noGoal(seed, 'Gifts', 3000);

      final extra = {
        for (final (category, amount) in returnableExtra(seed.state, _nov))
          category.name: amount,
      };

      expect(extra, {'Rent': const Money(5000), 'Gifts': const Money(3000)});
    });

    test('returns only the Categories named', () {
      final seed = _Seed({'Rent': const Money(10000)});
      seed.assign('Rent', 15000);
      final gifts = noGoal(seed, 'Gifts', 3000);

      _accepted(
        seed.engine.execute(ReturnExtra(month: _nov, categoryIds: {gifts})),
      );

      expect(seed.available('Gifts'), Money.zero);
      expect(seed.assigned('Rent'), const Money(15000));
      expect(seed.state.readyToAssign(_nov), const Money(10000));
    });

    test('leaves out a Category at or below zero and a short goal', () {
      final seed = _Seed({'Rent': const Money(10000)});
      seed.assign('Rent', 6000);
      noGoal(seed, 'Gifts', 0);

      expect(returnableExtra(seed.state, _nov), isEmpty);
      expect(
        _rejected(
          seed.engine.execute(
            ReturnExtra(month: _nov, categoryIds: {seed.id('Rent')}),
          ),
        ),
        Rejection.noChange,
      );
    });
  });

  test('ReturnExtra lists the same card extra ReduceOverfunding takes', () {
    BudgetState reduced(Command Function(BudgetState state) command) {
      final seed = _Seed({'Rent': const Money(10000)});
      final card =
          _accepted(
                seed.engine.execute(
                  AddAccount(
                    name: 'Visa',
                    type: AccountType.creditCard,
                    startingBalance: const Money(-3000),
                    asOf: _nov1,
                  ),
                ),
              ).first.payload['accountId']
              as String;
      final payment = seed.state.cardPaymentCategory(card)!;
      _accepted(
        seed.engine.execute(
          SetAssignment(
            categoryId: payment.id,
            month: _nov,
            amount: const Money(4500),
          ),
        ),
      );
      expect(
        [
          for (final (category, amount) in returnableExtra(seed.state, _nov))
            (category.id, amount),
        ],
        [(payment.id, const Money(1500))],
      );
      _accepted(seed.engine.execute(command(seed.state)));
      expect(seed.state.available(payment.id, _nov), const Money(3000));
      return seed.state;
    }

    final byList = reduced(
      (state) => ReturnExtra(
        month: _nov,
        categoryIds: {
          for (final (category, _) in returnableExtra(state, _nov)) category.id,
        },
      ),
    );
    final byReduce = reduced((_) => ReduceOverfunding(month: _nov));
    expect(byList.readyToAssign(_nov), byReduce.readyToAssign(_nov));
  });

  group('ReduceOverfunding', () {
    test('returns only what is above the Target', () {
      final seed = _Seed({'Rent': const Money(10000)});
      seed.assign('Rent', 15000);
      expect(seed.state.readyToAssign(_nov), const Money(10000));

      final events = _accepted(
        seed.engine.execute(ReduceOverfunding(month: _nov)),
      );

      expect(events.single.payload['deltaCents'], -5000);
      expect(seed.assigned('Rent'), const Money(10000));
      expect(seed.available('Rent'), const Money(10000));
      expect(seed.state.readyToAssign(_nov), const Money(15000));
    });

    test('leaves a Category without a Target alone', () {
      final seed = _Seed({'Rent': const Money(10000)});
      final group = seed.state.categoryGroups
          .firstWhere((g) => g.name == 'Everyday')
          .id;
      final dining =
          _accepted(
                seed.engine.execute(
                  CreateCategory(groupId: group, name: 'Dining out'),
                ),
              ).single.payload['categoryId']
              as String;
      _accepted(
        seed.engine.execute(
          SetAssignment(
            categoryId: dining,
            month: _nov,
            amount: const Money(5000),
          ),
        ),
      );

      seed.engine.execute(ReduceOverfunding(month: _nov));

      expect(seed.state.assigned(dining, _nov), const Money(5000));
    });

    test('does not touch a Category funded exactly to its Target', () {
      final seed = _Seed({'Rent': const Money(10000)});
      seed.assign('Rent', 10000);

      expect(
        _rejected(seed.engine.execute(ReduceOverfunding(month: _nov))),
        Rejection.noChange,
      );
    });

    test('keeps a By-date Target funded toward its total', () {
      final seed = _Seed({});
      final group = seed.state.categoryGroups
          .firstWhere((g) => g.name == 'Everyday')
          .id;
      final holiday =
          _accepted(
                seed.engine.execute(
                  CreateCategory(groupId: group, name: 'Holidays'),
                ),
              ).single.payload['categoryId']
              as String;
      _accepted(
        seed.engine.execute(
          SetTarget(
            categoryId: holiday,
            target: ByDateTarget(
              amount: const Money(20000),
              date: CivilDate(2027, 1, 1),
            ),
          ),
        ),
      );
      _accepted(
        seed.engine.execute(
          SetAssignment(
            categoryId: holiday,
            month: _nov,
            amount: const Money(15000),
          ),
        ),
      );

      expect(
        _rejected(seed.engine.execute(ReduceOverfunding(month: _nov))),
        Rejection.noChange,
      );
      expect(seed.state.assigned(holiday, _nov), const Money(15000));
    });

    test('pulls excess on a Card Payment Category down to card debt', () {
      final seed = _Seed({}, rta: const Money(50000));
      final cardId =
          _accepted(
                    seed.engine.execute(
                      AddAccount(
                        name: 'Visa',
                        type: AccountType.creditCard,
                        startingBalance: const Money(-10000),
                        asOf: _nov1,
                      ),
                    ),
                  )
                  .firstWhere((e) => e.type == EventType.accountCreated)
                  .payload['accountId']
              as String;
      final paymentId = seed.state.cardPaymentCategory(cardId)!.id;
      _accepted(
        seed.engine.execute(
          SetAssignment(
            categoryId: paymentId,
            month: _nov,
            amount: const Money(25000),
          ),
        ),
      );
      expect(seed.state.readyToAssign(_nov), const Money(25000));

      final events = _accepted(
        seed.engine.execute(ReduceOverfunding(month: _nov)),
      );

      expect(events.single.payload['deltaCents'], -15000);
      expect(seed.state.available(paymentId, _nov), const Money(10000));
      expect(seed.state.readyToAssign(_nov), const Money(40000));
    });

    test(
      'pulls overfunded Card Payment Category to zero when card debt is zero',
      () {
        final seed = _Seed({}, rta: const Money(50000));
        final cardId =
            _accepted(
                      seed.engine.execute(
                        AddAccount(
                          name: 'Visa',
                          type: AccountType.creditCard,
                          startingBalance: Money.zero,
                          asOf: _nov1,
                        ),
                      ),
                    )
                    .firstWhere((e) => e.type == EventType.accountCreated)
                    .payload['accountId']
                as String;
        final paymentId = seed.state.cardPaymentCategory(cardId)!.id;
        _accepted(
          seed.engine.execute(
            SetAssignment(
              categoryId: paymentId,
              month: _nov,
              amount: const Money(12000),
            ),
          ),
        );

        final events = _accepted(
          seed.engine.execute(ReduceOverfunding(month: _nov)),
        );

        expect(events.single.payload['deltaCents'], -12000);
        expect(seed.state.available(paymentId, _nov), Money.zero);
        expect(seed.state.readyToAssign(_nov), const Money(50000));
      },
    );

    test('leaves exact or underfunded Card Payment Category untouched', () {
      final seed = _Seed({}, rta: const Money(50000));
      final cardId =
          _accepted(
                    seed.engine.execute(
                      AddAccount(
                        name: 'Visa',
                        type: AccountType.creditCard,
                        startingBalance: const Money(-10000),
                        asOf: _nov1,
                      ),
                    ),
                  )
                  .firstWhere((e) => e.type == EventType.accountCreated)
                  .payload['accountId']
              as String;
      final paymentId = seed.state.cardPaymentCategory(cardId)!.id;
      _accepted(
        seed.engine.execute(
          SetAssignment(
            categoryId: paymentId,
            month: _nov,
            amount: const Money(10000),
          ),
        ),
      );

      expect(
        _rejected(seed.engine.execute(ReduceOverfunding(month: _nov))),
        Rejection.noChange,
      );
    });

    test('does not drive a later month negative when reducing overfunding', () {
      final seed = _Seed({'Rent': const Money(10000)}, rta: const Money(50000));
      seed.assign('Rent', 20000);
      final dec = _nov.next;
      // Withdraw 8000 in December so Dec Available is 12000; reducing Nov by
      // 10000 is safe (leaves Dec at 2000), whereas withdrawing 15000 in Dec
      // leaves Dec at 5000, capping Nov reduction to 5000.
      _accepted(
        seed.engine.execute(
          SetAssignment(
            categoryId: seed.id('Rent'),
            month: dec,
            amount: const Money(-15000),
          ),
        ),
      );
      expect(seed.available('Rent'), const Money(20000));
      expect(seed.state.available(seed.id('Rent'), dec), const Money(5000));

      final events = _accepted(
        seed.engine.execute(ReduceOverfunding(month: _nov)),
      );

      expect(events.single.payload['deltaCents'], -5000);
      expect(seed.state.available(seed.id('Rent'), dec), Money.zero);
    });
  });
}
