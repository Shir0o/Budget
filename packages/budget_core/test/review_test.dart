import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

final _nov1 = CivilDate(2026, 11, 1);
final _nov11 = CivilDate(2026, 11, 11);
final _nov12 = CivilDate(2026, 11, 12);

List<Event> _accepted(CommandResult result) {
  expect(result, isA<Accepted>());
  return (result as Accepted).events;
}

Rejection _rejected(CommandResult result) {
  expect(result, isA<Rejected>());
  return (result as Rejected).reason;
}

/// A budget named Home with Checking starting at 500.00, and Dining out and
/// Groceries Categories. Each command runs as [actor] over the same log.
final class _Budget {
  _Budget() {
    run(const CreateBudget(name: 'Home'));
    run(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(50000),
        asOf: _nov1,
      ),
    );
    checking = state.accounts.single.id;
    final group =
        run(const CreateCategoryGroup(name: 'Everyday'))
                .single
                .payload['categoryGroupId']
            as String;
    String category(String name) =>
        run(CreateCategory(groupId: group, name: name))
                .single
                .payload['categoryId']
            as String;
    diningOut = category('Dining out');
    groceries = category('Groceries');
  }

  final log = InMemoryEventLog();
  late final String checking;
  late final String diningOut;
  late final String groceries;

  BudgetEngine engine([Actor actor = Actor.userAndroid]) =>
      BudgetEngine(log: log, deviceId: 'device-a', actor: actor);

  BudgetState get state => BudgetState.replay(log.readAll());

  CommandResult execute(Command command, [Actor actor = Actor.userAndroid]) =>
      engine(actor).execute(command);

  List<Event> run(Command command, [Actor actor = Actor.userAndroid]) =>
      _accepted(execute(command, actor));

  /// Enters an outflow with one line and returns the transaction id.
  String spend(
    int cents, {
    String payee = 'Corner Bistro',
    CivilDate? date,
    String? category,
    BusinessStatus? business,
    String? recipient,
    Actor actor = Actor.userAndroid,
  }) =>
      run(
            CreateTransaction(
              accountId: checking,
              date: date ?? _nov12,
              amount: Money(-cents),
              payee: payee,
              lines: [
                LineInput(
                  amount: Money(-cents),
                  category: category,
                  business: business,
                  recipient: recipient,
                ),
              ],
            ),
            actor,
          ).single.payload['transactionId']
          as String;

  TransactionLine line(String transactionId) =>
      state.transaction(transactionId)!.lines.single;

  ReviewLine review(
    String transactionId, {
    String? category,
    BusinessStatus? business,
    String? recipient,
  }) => ReviewLine(
    transactionId: transactionId,
    lineId: line(transactionId).id,
    category: category,
    business: business,
    recipient: recipient,
  );

  /// Adds an account with no starting balance and returns its id.
  String addAccount(String name, AccountType type) =>
      run(
            AddAccount(
              name: name,
              type: type,
              startingBalance: Money.zero,
              asOf: _nov1,
            ),
          ).first.payload['accountId']
          as String;

  /// Moves [cents] from Checking to [toAccountId] as [actor] and returns
  /// the Checking side's transaction id.
  String transfer(String toAccountId, int cents, {required Actor actor}) =>
      run(
            CreateTransfer(
              fromAccountId: checking,
              toAccountId: toAccountId,
              amount: Money(cents),
              date: _nov12,
            ),
            actor,
          ).first.payload['transactionId']
          as String;
}

void main() {
  group('ReviewLine', () {
    test('a person marks a line Reviewed with a ReviewSet', () {
      final budget = _Budget();
      final id = budget.spend(4820);

      final events = budget.run(
        budget.review(
          id,
          category: budget.diningOut,
          business: const Business('Meals'),
        ),
      );

      expect(events.single.type, EventType.reviewSet);
      expect(events.single.payload, {
        'transactionId': id,
        'lineId': budget.line(id).id,
        'category': budget.diningOut,
        'business': 'business',
        'businessTag': 'Meals',
      });
      final line = budget.line(id);
      expect(line.reviewed, isTrue);
      expect(line.category, budget.diningOut);
      expect(line.business, const Business('Meals'));
      expect(budget.state.reviewQueue, isEmpty);
      // The line now counts in Dining out.
      expect(
        budget.state.activity(budget.diningOut, CalendarMonth(2026, 11)),
        const Money(-4820),
      );
    });

    test('no actor but a person can emit it (ADR 0003)', () {
      final budget = _Budget();
      final id = budget.spend(4820);

      for (final actor in const [
        Actor.fromValue('bank-sync'),
        Actor.fromValue('automation'),
        Actor.fromValue('import'),
        Actor.fromValue('mcp:Claude'),
        Actor.fromValue('revert'),
      ]) {
        expect(
          _rejected(
            budget.execute(
              budget.review(
                id,
                category: budget.diningOut,
                business: const Personal(),
              ),
              actor,
            ),
          ),
          Rejection.personRequired,
          reason: actor.value,
        );
      }
      expect(budget.line(id).reviewed, isFalse);
    });

    test('replay ignores a ReviewSet from any other actor', () {
      final budget = _Budget();
      final id = budget.spend(4820);
      final last = budget.engine().events.last.hlc;
      budget.log.append([
        Event(
          id: newId(),
          budgetId: budget.state.budget!.id,
          deviceId: 'device-b',
          hlc: Hlc(last.wallMs + 1, 0, 'device-b'),
          actor: const Actor.fromValue('mcp:Claude'),
          groupId: newId(),
          type: EventType.reviewSet,
          payload: {
            'transactionId': id,
            'lineId': budget.line(id).id,
            'category': budget.diningOut,
            'business': 'personal',
          },
        ),
      ]);

      expect(budget.line(id).reviewed, isFalse);
      expect(budget.line(id).category, isNull);
    });

    test('needs a Category, then a business status, then a tag', () {
      final budget = _Budget();
      final id = budget.spend(4820);

      expect(
        _rejected(budget.execute(budget.review(id, business: Personal()))),
        Rejection.categoryRequired,
      );
      expect(
        _rejected(
          budget.execute(budget.review(id, category: budget.diningOut)),
        ),
        Rejection.businessStatusRequired,
      );
      expect(
        _rejected(
          budget.execute(
            budget.review(
              id,
              category: budget.diningOut,
              business: const Business(' '),
            ),
          ),
        ),
        Rejection.businessTagRequired,
      );
      expect(budget.line(id).reviewed, isFalse);
    });

    test('a gift line needs a recipient', () {
      final budget = _Budget();
      final id = budget.spend(3000, payee: 'Florist');

      expect(
        _rejected(
          budget.execute(
            budget.review(
              id,
              category: budget.groceries,
              business: const Business(giftsTag),
              recipient: '  ',
            ),
          ),
        ),
        Rejection.recipientRequired,
      );

      budget.run(
        budget.review(
          id,
          category: budget.groceries,
          business: const Business(giftsTag),
          recipient: ' Dana ',
        ),
      );
      expect(budget.line(id).reviewed, isTrue);
      expect(budget.line(id).recipient, 'Dana');
    });

    test('rejects a recipient that looks like an account number', () {
      final budget = _Budget();
      final id = budget.spend(3000);

      expect(
        _rejected(
          budget.execute(
            budget.review(
              id,
              category: budget.groceries,
              business: const Business(giftsTag),
              recipient: '4111 1111 1111 1111',
            ),
          ),
        ),
        Rejection.accountNumberNotAllowed,
      );
    });

    test('transfer lines skip business status', () {
      final budget = _Budget();
      final savings = budget.addAccount('Savings', AccountType.savings);
      final id = budget.transfer(
        savings,
        10000,
        actor: const Actor.fromValue('bank-sync'),
      );
      expect(budget.line(id).reviewed, isFalse);

      // The transfer keeps its Category: it has none between two budget
      // accounts.
      budget.run(
        budget.review(
          id,
          category: budget.groceries,
          business: const Personal(),
        ),
      );

      expect(budget.line(id).reviewed, isTrue);
      expect(budget.line(id).category, isNull);
      expect(budget.line(id).business, isNull);
    });

    test('rejects an unknown line and an unchanged Reviewed line', () {
      final budget = _Budget();
      final id = budget.spend(
        4820,
        category: budget.diningOut,
        business: const Personal(),
      );

      expect(
        _rejected(
          budget.execute(
            ReviewLine(
              transactionId: id,
              lineId: 'nope',
              category: budget.diningOut,
              business: const Personal(),
            ),
          ),
        ),
        Rejection.unknownLine,
      );
      expect(
        _rejected(
          budget.execute(
            budget.review(
              id,
              category: budget.diningOut,
              business: const Personal(),
            ),
          ),
        ),
        Rejection.noChange,
      );
    });
  });

  group('the Reviewed rule on entry', () {
    test('a gift line a person enters is Reviewed only with a recipient', () {
      final budget = _Budget();
      final without = budget.spend(
        3000,
        category: budget.groceries,
        business: const Business(giftsTag),
      );
      final withRecipient = budget.spend(
        3000,
        category: budget.groceries,
        business: const Business(giftsTag),
        recipient: 'Dana',
      );

      expect(budget.line(without).reviewed, isFalse);
      expect(budget.line(withRecipient).reviewed, isTrue);
      expect(budget.line(withRecipient).recipient, 'Dana');
    });

    test('editing a gift line keeps its recipient', () {
      final budget = _Budget();
      final id = budget.spend(
        3000,
        category: budget.groceries,
        business: const Business(giftsTag),
        recipient: 'Dana',
      );

      budget.run(EditTransaction(transactionId: id, payee: 'Flower shop'));

      expect(budget.line(id).recipient, 'Dana');
      expect(budget.line(id).reviewed, isTrue);
    });

    test('a Starting Balance is Reviewed and stays out of the queue', () {
      final budget = _Budget();

      final starting = budget.state.transactions.single;
      expect(starting.payee, 'Starting Balance');
      expect(starting.lines.single.reviewed, isTrue);
      expect(budget.state.reviewQueue, isEmpty);
    });

    test('income needs a business status like any other line', () {
      final budget = _Budget();
      final id =
          budget
                  .run(
                    RecordIncome(
                      accountId: budget.checking,
                      amount: const Money(150000),
                      date: _nov12,
                      payee: 'Client',
                    ),
                  )
                  .single
                  .payload['transactionId']
              as String;

      expect(budget.state.reviewQueue.single.transaction.id, id);
      budget.run(
        budget.review(
          id,
          category: readyToAssignCategory,
          business: const Business('Self-employment income'),
        ),
      );
      expect(budget.state.reviewQueue, isEmpty);
    });
  });

  group('the Reviewed rule on edit (ADR 0003)', () {
    /// An outflow an app entered and filled in completely, so it waits in
    /// Review with values the person never chose.
    String suggested(_Budget budget) {
      final id = budget.spend(3000, actor: Actor.automation);
      budget.run(
        SuggestReview(
          transactionId: id,
          lineId: budget.line(id).id,
          category: budget.groceries,
          business: const Personal(),
        ),
        Actor.automation,
      );
      expect(budget.line(id).reviewed, isFalse);
      return id;
    }

    LineInput resubmit(TransactionLine line, {Money? amount}) => LineInput(
      id: line.id,
      amount: amount ?? line.amount,
      category: line.category,
      business: line.business,
      memo: line.memo,
      recipient: line.recipient,
    );

    test('a split that keeps the suggested values stays Unreviewed', () {
      final budget = _Budget();
      final id = suggested(budget);
      final line = budget.line(id);

      budget.run(
        EditTransaction(
          transactionId: id,
          amount: const Money(-3000),
          lines: [
            resubmit(line, amount: const Money(-2000)),
            const LineInput(amount: Money(-1000)),
          ],
        ),
      );

      final lines = budget.state.transaction(id)!.lines;
      expect(lines.first.category, budget.groceries);
      expect(lines.first.reviewed, isFalse);
      expect(budget.state.reviewQueue, hasLength(2));
    });

    test('a line whose values the person changes becomes Reviewed', () {
      final budget = _Budget();
      final id = suggested(budget);
      final line = budget.line(id);

      budget.run(
        EditTransaction(
          transactionId: id,
          lines: [
            LineInput(
              id: line.id,
              amount: line.amount,
              category: budget.diningOut,
              business: const Personal(),
            ),
          ],
        ),
      );

      expect(budget.line(id).reviewed, isTrue);
    });

    test('a new complete line the person adds is Reviewed', () {
      final budget = _Budget();
      final id = suggested(budget);
      final line = budget.line(id);

      budget.run(
        EditTransaction(
          transactionId: id,
          lines: [
            resubmit(line, amount: const Money(-2000)),
            LineInput(
              amount: const Money(-1000),
              category: budget.diningOut,
              business: const Personal(),
            ),
          ],
        ),
      );

      final lines = budget.state.transaction(id)!.lines;
      expect(lines.first.reviewed, isFalse);
      expect(lines.last.reviewed, isTrue);
    });

    test('a Reviewed line stays Reviewed through an edit', () {
      final budget = _Budget();
      final id = budget.spend(
        3000,
        category: budget.groceries,
        business: const Personal(),
      );
      expect(budget.line(id).reviewed, isTrue);

      budget.run(
        EditTransaction(
          transactionId: id,
          amount: const Money(-3500),
          lines: [resubmit(budget.line(id), amount: const Money(-3500))],
        ),
      );

      expect(budget.line(id).reviewed, isTrue);
    });
  });

  group('reviewQueue', () {
    test('lists Unreviewed lines newest first, split lines in order', () {
      final budget = _Budget();
      final older = budget.spend(275, payee: 'Metro Transit', date: _nov11);
      final reviewed = budget.spend(
        1000,
        category: budget.groceries,
        business: const Personal(),
      );
      final split =
          budget
                  .run(
                    CreateTransaction(
                      accountId: budget.checking,
                      date: _nov12,
                      amount: const Money(-8640),
                      payee: 'Paper & Co.',
                      lines: [
                        LineInput(
                          amount: const Money(-6000),
                          category: budget.groceries,
                          business: const Personal(),
                        ),
                        const LineInput(amount: Money(-2000)),
                        const LineInput(amount: Money(-640)),
                      ],
                    ),
                  )
                  .single
                  .payload['transactionId']
              as String;
      final bankSync = budget.spend(
        4820,
        category: budget.diningOut,
        business: const Personal(),
        actor: const Actor.fromValue('bank-sync'),
      );

      final queue = budget.state.reviewQueue;
      expect(queue.map((item) => item.transaction.id), [
        bankSync,
        split,
        split,
        older,
      ]);
      expect(
        queue.map((item) => item.transaction.id),
        isNot(contains(reviewed)),
      );
      expect(queue[1].line.amount, const Money(-2000));
      expect(queue[2].line.amount, const Money(-640));
    });

    test('leaves out transfer lines and tracking-account lines', () {
      final budget = _Budget();
      const bankSync = Actor.fromValue('bank-sync');
      final savings = budget.addAccount('Savings', AccountType.savings);
      final retirement = budget.addAccount('401k', AccountType.tracking);
      budget.transfer(savings, 10000, actor: bankSync);
      budget.run(
        CreateTransaction(
          accountId: retirement,
          date: _nov12,
          amount: const Money(-1500),
          payee: 'Fund fee',
          lines: [const LineInput(amount: Money(-1500))],
        ),
        bankSync,
      );
      final spend = budget.spend(4820, actor: bankSync);

      expect(budget.state.reviewQueue.map((item) => item.transaction.id), [
        spend,
      ]);
    });
  });

  group('needsReview', () {
    test('only counts lines Review would list', () {
      final budget = _Budget();
      const bankSync = Actor.fromValue('bank-sync');
      final savings = budget.addAccount('Savings', AccountType.savings);
      final retirement = budget.addAccount('401k', AccountType.tracking);
      final transfer = budget.transfer(savings, 10000, actor: bankSync);
      final fee =
          budget
                  .run(
                    CreateTransaction(
                      accountId: retirement,
                      date: _nov12,
                      amount: const Money(-1500),
                      payee: 'Fund fee',
                      lines: [const LineInput(amount: Money(-1500))],
                    ),
                    bankSync,
                  )
                  .single
                  .payload['transactionId']
              as String;
      final spend = budget.spend(4820, actor: bankSync);
      final state = budget.state;

      expect(state.needsReview(state.transaction(transfer)!), isFalse);
      expect(state.needsReview(state.transaction(fee)!), isFalse);
      expect(state.needsReview(state.transaction(spend)!), isTrue);
    });
  });

  group('payeeHint', () {
    test("is the payee's most recently Reviewed values", () {
      final budget = _Budget();
      budget.spend(
        3000,
        date: _nov1,
        category: budget.groceries,
        business: const Personal(),
      );
      budget.spend(
        5100,
        date: _nov11,
        category: budget.diningOut,
        business: const Business('Meals'),
      );
      // Pre-filled by bank sync, so not a person's choice.
      budget.spend(
        900,
        date: _nov12,
        category: budget.groceries,
        business: const Personal(),
        actor: const Actor.fromValue('bank-sync'),
      );
      final current = budget.spend(4820);

      final hint = budget.state.payeeHint(
        'corner bistro ',
        exceptTransactionId: current,
      )!;
      expect(hint.category, budget.diningOut);
      expect(hint.business, const Business('Meals'));
      // Showing the hint applies nothing.
      expect(budget.line(current).reviewed, isFalse);
      expect(budget.line(current).category, isNull);
    });

    test('is null for a new payee', () {
      final budget = _Budget();
      budget.spend(
        3000,
        category: budget.groceries,
        business: const Personal(),
      );

      expect(budget.state.payeeHint('Paper & Co.'), isNull);
    });
  });

  group('MarkImportedReviewed (ADR 0003, amended)', () {
    const mcp = Actor.fromValue('mcp:Sample client');

    test('marks only imported lines that need nothing more, as one group', () {
      final budget = _Budget();
      final ready = budget.spend(
        1200,
        category: budget.diningOut,
        business: const Personal(),
        actor: Actor.imported,
      );
      final noCategory = budget.spend(
        800,
        business: const Personal(),
        actor: Actor.imported,
      );
      final giftNoRecipient = budget.spend(
        2500,
        category: budget.groceries,
        business: const Business(giftsTag),
        actor: Actor.imported,
      );
      final fromBank = budget.spend(
        900,
        category: budget.groceries,
        business: const Personal(),
        actor: Actor.bankSync,
      );

      final events = budget.run(const MarkImportedReviewed(), mcp);

      expect(events, hasLength(1));
      expect(events.single.type, EventType.transactionSplitSet);
      expect(events.single.actor, mcp);
      expect(budget.line(ready).reviewed, isTrue);
      expect(budget.line(ready).category, budget.diningOut);
      expect(budget.line(noCategory).reviewed, isFalse);
      expect(budget.line(giftNoRecipient).reviewed, isFalse);
      expect(budget.line(fromBank).reviewed, isFalse);
    });

    test('reverting the change puts the lines back in Review', () {
      final budget = _Budget();
      final first = budget.spend(
        1200,
        category: budget.diningOut,
        business: const Personal(),
        actor: Actor.imported,
      );
      final second = budget.spend(
        3400,
        category: budget.groceries,
        business: const Personal(),
        actor: Actor.imported,
      );
      final events = budget.run(const MarkImportedReviewed(), mcp);
      expect(events, hasLength(2));
      expect(events.map((e) => e.groupId).toSet(), hasLength(1));
      expect(
        ChangeHistory.of(budget.log.readAll())
            .entry(events.first.groupId)
            ?.summary,
        'Marked 2 transactions Reviewed',
      );

      budget.run(RevertGroup(groupId: events.first.groupId), mcp);

      expect(budget.line(first).reviewed, isFalse);
      expect(budget.line(second).reviewed, isFalse);
    });

    test('the summary counts lines when a transaction has several', () {
      final budget = _Budget();
      budget.spend(
        1200,
        category: budget.diningOut,
        business: const Personal(),
        actor: Actor.imported,
      );
      budget.run(
        CreateTransaction(
          accountId: budget.checking,
          date: CivilDate(2026, 11, 3),
          amount: const Money(-5000),
          payee: 'Sample Market',
          lines: [
            LineInput(
              amount: const Money(-3000),
              category: budget.groceries,
              business: const Personal(),
            ),
            LineInput(
              amount: const Money(-2000),
              category: budget.diningOut,
              business: const Personal(),
            ),
          ],
        ),
        Actor.imported,
      );

      final events = budget.run(const MarkImportedReviewed(), mcp);

      expect(
        ChangeHistory.of(budget.log.readAll())
            .entry(events.first.groupId)
            ?.summary,
        'Marked 3 lines Reviewed in 2 transactions',
      );
    });

    test('a person may run it too, but not bank sync or automation', () {
      final budget = _Budget();
      budget.spend(
        1200,
        category: budget.diningOut,
        business: const Personal(),
        actor: Actor.imported,
      );
      for (final actor in [Actor.bankSync, Actor.automation, Actor.imported]) {
        expect(
          _rejected(budget.execute(const MarkImportedReviewed(), actor)),
          Rejection.personRequired,
        );
      }
      expect(budget.run(const MarkImportedReviewed()), hasLength(1));
    });

    test('marks imported transfer and tracking-account lines too', () {
      final budget = _Budget();
      final savings = budget.addAccount('Savings', AccountType.savings);
      final retirement = budget.addAccount('401k', AccountType.tracking);
      final importedTransfer = budget.transfer(
        savings,
        10000,
        actor: Actor.imported,
      );
      final bankTransfer = budget.transfer(
        savings,
        2500,
        actor: Actor.bankSync,
      );
      String fee(Actor actor) =>
          budget
                  .run(
                    CreateTransaction(
                      accountId: retirement,
                      date: _nov12,
                      amount: const Money(-1500),
                      payee: 'Fund fee',
                      lines: [const LineInput(amount: Money(-1500))],
                    ),
                    actor,
                  )
                  .single
                  .payload['transactionId']
              as String;
      final importedFee = fee(Actor.imported);
      final bankFee = fee(Actor.bankSync);
      final otherSide = budget.state
          .transaction(importedTransfer)!
          .transferTransactionId!;

      budget.run(const MarkImportedReviewed(), mcp);

      expect(budget.line(importedTransfer).reviewed, isTrue);
      expect(budget.line(otherSide).reviewed, isTrue);
      expect(budget.line(importedFee).reviewed, isTrue);
      expect(budget.line(bankTransfer).reviewed, isFalse);
      expect(budget.line(bankFee).reviewed, isFalse);
    });

    test('changes nothing when no imported line is ready', () {
      final budget = _Budget();
      budget.spend(800, business: const Personal(), actor: Actor.imported);
      expect(
        _rejected(budget.execute(const MarkImportedReviewed(), mcp)),
        Rejection.noChange,
      );
    });
  });

  group('SplitLine (ADR 0003, amended)', () {
    const mcp = Actor.fromValue('mcp:test');
    const gift = Business(giftsTag);

    test('splits a Reviewed line into Reviewed parts', () {
      final budget = _Budget();
      final id = budget.spend(
        1723,
        category: budget.diningOut,
        business: const Business('Other business expense'),
      );
      final original = budget.line(id);

      budget.run(
        SplitLine(
          transactionId: id,
          lineId: original.id,
          parts: const [
            LinePart(amount: Money(-862), business: gift, recipient: ' Sam '),
            LinePart(amount: Money(-861), business: gift, recipient: 'Ari'),
          ],
        ),
        mcp,
      );

      final lines = budget.state.transaction(id)!.lines;
      expect(lines.map((line) => line.amount), const [
        Money(-862),
        Money(-861),
      ]);
      expect(lines.map((line) => line.recipient), ['Sam', 'Ari']);
      expect(lines.first.id, original.id);
      expect(lines.every((line) => line.category == budget.diningOut), isTrue);
      expect(lines.every((line) => line.reviewed), isTrue);
      expect(budget.state.reviewQueue, isEmpty);
    });

    test('a gift part can wait for its recipient', () {
      final budget = _Budget();
      final id = budget.spend(
        1000,
        category: budget.diningOut,
        business: const Personal(),
      );
      budget.run(
        SplitLine(
          transactionId: id,
          lineId: budget.line(id).id,
          parts: const [
            LinePart(amount: Money(-600), business: gift, recipient: 'Sam'),
            LinePart(
              amount: Money(-400),
              business: gift,
              recipientNeeded: true,
            ),
          ],
        ),
        mcp,
      );
      final lines = budget.state.transaction(id)!.lines;
      expect(lines.map((line) => line.recipient), ['Sam', null]);
      expect(lines.every((line) => line.reviewed), isTrue);
    });

    test('refuses parts that leave a Reviewed line needing something', () {
      final budget = _Budget();
      final id = budget.spend(
        1000,
        category: budget.diningOut,
        business: const Personal(),
      );
      final lineId = budget.line(id).id;
      SplitLine split(List<LinePart> parts) =>
          SplitLine(transactionId: id, lineId: lineId, parts: parts);

      expect(
        _rejected(
          budget.execute(
            split(const [
              LinePart(amount: Money(-500), business: gift),
              LinePart(amount: Money(-500), business: Personal()),
            ]),
            mcp,
          ),
        ),
        Rejection.recipientRequired,
      );
      expect(
        _rejected(
          budget.execute(
            split(const [
              LinePart(amount: Money(-600), business: Personal()),
              LinePart(amount: Money(-500), business: Personal()),
            ]),
            mcp,
          ),
        ),
        Rejection.splitDoesNotSum,
      );
      expect(
        _rejected(
          budget.execute(
            split(const [
              LinePart(amount: Money(-1100), business: Personal()),
              LinePart(amount: Money(100), business: Personal()),
            ]),
            mcp,
          ),
        ),
        Rejection.splitPartSign,
      );
      expect(
        _rejected(
          budget.execute(
            split(const [LinePart(amount: Money(-1000), business: Personal())]),
            mcp,
          ),
        ),
        Rejection.splitNeedsTwoParts,
      );
      expect(budget.state.transaction(id)!.lines, hasLength(1));
    });

    test('keeps an Unreviewed line\'s parts Unreviewed', () {
      final budget = _Budget();
      final id = budget.spend(1000, actor: Actor.bankSync);

      budget.run(
        SplitLine(
          transactionId: id,
          lineId: budget.line(id).id,
          parts: const [
            LinePart(amount: Money(-400), business: Personal()),
            LinePart(amount: Money(-600), business: Personal(), memo: 'x'),
          ],
        ),
        mcp,
      );

      final lines = budget.state.transaction(id)!.lines;
      expect(lines.every((line) => !line.reviewed), isTrue);
      expect(lines.last.memo, 'x');
    });
  });

  group('RetagLine (ADR 0003, amended)', () {
    RetagLine retag(
      _Budget budget,
      String id,
      BusinessStatus business, {
      String? recipient,
      bool recipientNeeded = false,
    }) => RetagLine(
      transactionId: id,
      lineId: budget.line(id).id,
      business: business,
      recipient: recipient,
      recipientNeeded: recipientNeeded,
    );

    test('changes a Reviewed line, which stays Reviewed', () {
      final budget = _Budget();
      final id = budget.spend(
        2561,
        category: budget.diningOut,
        business: const Business('Other business expense'),
      );
      expect(budget.line(id).reviewed, isTrue);

      budget.run(
        retag(budget, id, const Business(' Meals ')),
        const Actor.fromValue('mcp:test'),
      );

      final line = budget.line(id);
      expect(line.business, const Business('Meals'));
      expect(line.category, budget.diningOut);
      expect(line.reviewed, isTrue);
      expect(budget.state.reviewQueue, isEmpty);
    });

    test('leaves an Unreviewed line Unreviewed', () {
      final budget = _Budget();
      final id = budget.spend(2561, actor: Actor.bankSync);

      budget.run(
        retag(budget, id, const Personal()),
        const Actor.fromValue('mcp:test'),
      );

      expect(budget.line(id).business, const Personal());
      expect(budget.line(id).reviewed, isFalse);
    });

    test('a gift on a Reviewed line needs a recipient', () {
      final budget = _Budget();
      final id = budget.spend(
        2000,
        category: budget.diningOut,
        business: const Personal(),
      );

      expect(
        budget.execute(retag(budget, id, const Business(giftsTag))),
        isA<Rejected>().having(
          (r) => r.reason,
          'reason',
          Rejection.recipientRequired,
        ),
      );
      budget.run(retag(budget, id, const Business(giftsTag), recipient: 'Sam'));
      expect(budget.line(id).recipient, 'Sam');
      expect(budget.line(id).reviewed, isTrue);

      // Leaving Gifts drops the recipient.
      budget.run(retag(budget, id, const Personal()));
      expect(budget.line(id).recipient, isNull);
    });

    test('a gift can wait for its recipient, at \$0 on the report', () {
      final budget = _Budget();
      final id = budget.spend(
        2000,
        category: budget.diningOut,
        business: const Personal(),
      );

      budget.run(
        retag(budget, id, const Business(giftsTag), recipientNeeded: true),
      );
      expect(budget.line(id).business, const Business(giftsTag));
      expect(budget.line(id).recipient, isNull);
      expect(budget.line(id).reviewed, isTrue);
      expect(budget.state.reviewQueue, isEmpty);
      var report = budget.state.businessReport(_nov12.year);
      final waiting = report.warnings.whereType<GiftWithoutRecipient>().single;
      expect(waiting.line.line.id, budget.line(id).id);
      expect(report.lines.single.deductible, Money.zero);

      // Naming the recipient later counts it, up to the cap.
      budget.run(retag(budget, id, const Business(giftsTag), recipient: 'Sam'));
      report = budget.state.businessReport(_nov12.year);
      expect(report.warnings.whereType<GiftWithoutRecipient>(), isEmpty);
      expect(report.lines.single.deductible, const Money(2000));
    });

    test('refuses a transfer, an empty tag and no change', () {
      final budget = _Budget();
      final savings = budget.addAccount('Savings', AccountType.savings);
      final transfer = budget.transfer(savings, 1000, actor: Actor.userAndroid);
      final id = budget.spend(
        500,
        category: budget.diningOut,
        business: const Personal(),
      );

      Rejection reason(Command command) =>
          (budget.execute(command) as Rejected).reason;
      expect(
        reason(retag(budget, transfer, const Personal())),
        Rejection.transferNotReviewable,
      );
      expect(
        reason(retag(budget, id, const Business(' '))),
        Rejection.businessTagRequired,
      );
      expect(reason(retag(budget, id, const Personal())), Rejection.noChange);
    });
  });

  group('memo on Review', () {
    test('Mark reviewed saves the memo the person typed', () {
      final budget = _Budget();
      final id = budget.spend(1250);

      final events = budget.run(
        ReviewLine(
          transactionId: id,
          lineId: budget.line(id).id,
          category: budget.groceries,
          business: const Business('Supplies'),
          memo: '  Paper plates for the party  ',
        ),
      );

      expect(events.map((e) => e.type), [
        EventType.transactionFieldsSet,
        EventType.reviewSet,
      ]);
      final transaction = budget.state.transaction(id)!;
      expect(transaction.memo, 'Paper plates for the party');
      expect(transaction.lines.single.reviewed, isTrue);
    });

    test('an unchanged memo adds no event', () {
      final budget = _Budget();
      final id = budget.spend(1250);

      final events = budget.run(
        ReviewLine(
          transactionId: id,
          lineId: budget.line(id).id,
          category: budget.groceries,
          business: const Personal(),
          memo: '',
        ),
      );

      expect(events.single.type, EventType.reviewSet);
    });

    test('a memo with an account number is refused', () {
      final budget = _Budget();
      final id = budget.spend(1250);

      expect(
        _rejected(
          budget.execute(
            ReviewLine(
              transactionId: id,
              lineId: budget.line(id).id,
              category: budget.groceries,
              business: const Personal(),
              memo: 'Card 4111 1111 1111 1111',
            ),
          ),
        ),
        Rejection.accountNumberNotAllowed,
      );
      expect(budget.line(id).reviewed, isFalse);
    });

    test('a suggestion fills the memo and leaves the line Unreviewed', () {
      final budget = _Budget();
      final id = budget.spend(1250, actor: Actor.automation);

      final events = budget.run(
        SuggestReview(
          transactionId: id,
          lineId: budget.line(id).id,
          category: budget.groceries,
          business: const Business('Supplies'),
          memo: 'Paper plates for the party',
        ),
        const Actor.fromValue('mcp:Claude'),
      );

      expect(events.map((e) => e.type), [
        EventType.transactionFieldsSet,
        EventType.transactionSplitSet,
      ]);
      final transaction = budget.state.transaction(id)!;
      expect(transaction.memo, 'Paper plates for the party');
      expect(transaction.lines.single.category, budget.groceries);
      expect(transaction.lines.single.reviewed, isFalse);
    });

    test('a suggestion of only a memo leaves the line as it is', () {
      final budget = _Budget();
      final id = budget.spend(1250, actor: Actor.automation);
      final before = budget.line(id);

      final events = budget.run(
        SuggestReview(
          transactionId: id,
          lineId: before.id,
          memo: 'Spoons and bowls',
        ),
        const Actor.fromValue('mcp:Claude'),
      );

      expect(events.single.type, EventType.transactionFieldsSet);
      expect(budget.state.transaction(id)!.memo, 'Spoons and bowls');
      final after = budget.line(id);
      expect(after.category, before.category);
      expect(after.business, before.business);
      expect(after.reviewed, isFalse);
    });

    test('a suggestion with the same memo is no change', () {
      final budget = _Budget();
      final id = budget.spend(1250, actor: Actor.automation);
      SuggestReview suggest() => SuggestReview(
        transactionId: id,
        lineId: budget.line(id).id,
        memo: 'Spoons and bowls',
      );
      const mcp = Actor.fromValue('mcp:Claude');

      budget.run(suggest(), mcp);

      expect(_rejected(budget.execute(suggest(), mcp)), Rejection.noChange);
    });

    test('a Reconciled transaction keeps its memo', () {
      final budget = _Budget();
      final id = budget.spend(1250, actor: Actor.automation);
      budget.run(
        EditTransaction(transactionId: id, cleared: ClearedStatus.cleared),
      );
      budget.run(
        Reconcile(
          accountId: budget.checking,
          date: _nov12,
          bankBalance: const Money(48750),
        ),
      );
      expect(budget.state.transaction(id)!.cleared, ClearedStatus.reconciled);
      final lineId = budget.line(id).id;

      expect(
        _rejected(
          budget.execute(
            SuggestReview(transactionId: id, lineId: lineId, memo: 'New'),
            const Actor.fromValue('mcp:Claude'),
          ),
        ),
        Rejection.reconciledNeedsConfirmation,
      );
      expect(
        _rejected(
          budget.execute(
            ReviewLine(
              transactionId: id,
              lineId: lineId,
              category: budget.groceries,
              business: const Personal(),
              memo: 'New',
            ),
          ),
        ),
        Rejection.reconciledNeedsConfirmation,
      );
    });
  });
}
