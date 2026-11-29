import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

final _nov1 = CivilDate(2026, 11, 1);
final _nov12 = CivilDate(2026, 11, 12);
const _mcp = Actor.fromValue('mcp:test');

List<Event> _accepted(CommandResult result) {
  expect(result, isA<Accepted>());
  return (result as Accepted).events;
}

Rejection _rejected(CommandResult result) {
  expect(result, isA<Rejected>());
  return (result as Rejected).reason;
}

/// A budget with Checking and Savings, and an Everyday group holding Dining
/// out and Groceries. Made-up names only.
final class _Budget {
  _Budget() {
    run(const CreateBudget(name: 'Home'));
    String account(String name) {
      run(
        AddAccount(
          name: name,
          type: AccountType.checking,
          startingBalance: const Money(50000),
          asOf: _nov1,
        ),
      );
      return state.accounts.firstWhere((a) => a.name == name).id;
    }

    checking = account('Checking - Checking');
    savings = account('Savings');
    group =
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
  late final String savings;
  late final String group;
  late final String diningOut;
  late final String groceries;

  BudgetEngine engine([Actor actor = Actor.userAndroid]) =>
      BudgetEngine(log: log, deviceId: 'device-a', actor: actor);

  BudgetState get state => BudgetState.replay(log.readAll());

  CommandResult execute(Command command, [Actor actor = Actor.userAndroid]) =>
      engine(actor).execute(command);

  List<Event> run(Command command, [Actor actor = Actor.userAndroid]) =>
      _accepted(execute(command, actor));

  String spend(int cents, {String? category, BusinessStatus? business}) =>
      run(
            CreateTransaction(
              accountId: checking,
              date: _nov12,
              amount: Money(-cents),
              payee: 'Corner Bistro',
              lines: [
                LineInput(
                  amount: Money(-cents),
                  category: category,
                  business: business,
                ),
              ],
            ),
          ).single.payload['transactionId']
          as String;

  TransactionLine line(String transactionId) =>
      state.transaction(transactionId)!.lines.single;
}

void main() {
  group('RenameAccount', () {
    test('renames the account and nothing else, and reverts', () {
      final budget = _Budget();
      final before = budget.state.account(budget.checking)!;

      final events = budget.run(
        RenameAccount(accountId: budget.checking, name: ' Checking '),
        _mcp,
      );

      final after = budget.state.account(budget.checking)!;
      expect(after.name, 'Checking');
      expect(after.type, before.type);
      expect(budget.state.balance(budget.checking), const Money(50000));

      budget.run(RevertGroup(groupId: events.single.groupId));
      expect(
        budget.state.account(budget.checking)!.name,
        'Checking - Checking',
      );
    });

    test('refuses an empty name, the same name and a full card number', () {
      final budget = _Budget();
      expect(
        _rejected(
          budget.execute(RenameAccount(accountId: budget.savings, name: ' ')),
        ),
        Rejection.nameRequired,
      );
      expect(
        _rejected(
          budget.execute(
            RenameAccount(accountId: budget.savings, name: 'Savings'),
          ),
        ),
        Rejection.noChange,
      );
      expect(
        _rejected(
          budget.execute(
            RenameAccount(
              accountId: budget.savings,
              name: 'Card 4111 1111 1111 1111',
            ),
          ),
        ),
        Rejection.accountNumberNotAllowed,
      );
      expect(
        _rejected(
          budget.execute(
            const RenameAccount(accountId: 'nope', name: 'Anything'),
          ),
        ),
        Rejection.unknownAccount,
      );
    });

    test('keeps a last-4 suffix', () {
      final budget = _Budget();
      budget.run(
        RenameAccount(accountId: budget.savings, name: 'Savings 1234'),
      );
      expect(budget.state.account(budget.savings)!.name, 'Savings 1234');
    });

    test('a redaction reaches the renamed name too', () {
      final budget = _Budget();
      budget.run(
        RenameAccount(accountId: budget.savings, name: 'Rainy day fund'),
      );
      budget.run(
        RedactField(
          targets: [RedactTarget(EntityRef.account(budget.savings), 'name')],
        ),
      );
      expect(
        budget.log.readAll().where(
          (event) =>
              event.type == EventType.accountRenamed &&
              event.payload['name'] == 'Rainy day fund',
        ),
        isEmpty,
      );
    });
  });

  group('RenameCategoryGroup', () {
    test('renames the group, keeps its Categories, and reverts', () {
      final budget = _Budget();
      final events = budget.run(
        RenameCategoryGroup(groupId: budget.group, name: 'Day to day'),
        _mcp,
      );

      expect(budget.state.categoryGroup(budget.group)!.name, 'Day to day');
      expect(budget.state.category(budget.diningOut)!.groupId, budget.group);

      budget.run(RevertGroup(groupId: events.single.groupId));
      expect(budget.state.categoryGroup(budget.group)!.name, 'Everyday');
    });

    test('refuses an unknown group and the same name', () {
      final budget = _Budget();
      expect(
        _rejected(
          budget.execute(
            const RenameCategoryGroup(groupId: 'nope', name: 'Anything'),
          ),
        ),
        Rejection.unknownCategoryGroup,
      );
      expect(
        _rejected(
          budget.execute(
            RenameCategoryGroup(groupId: budget.group, name: 'Everyday'),
          ),
        ),
        Rejection.noChange,
      );
    });
  });

  group('RenameCategory', () {
    test('renames a hidden Category, which stays hidden', () {
      final budget = _Budget();
      budget.run(
        ArchiveCategory(
          categoryId: budget.groceries,
          month: CalendarMonth(2026, 11),
        ),
      );

      budget.run(
        RenameCategory(categoryId: budget.groceries, name: 'Food at home'),
        _mcp,
      );

      final category = budget.state.category(budget.groceries)!;
      expect(category.name, 'Food at home');
      expect(category.archived, isTrue);
    });
  });

  group('SetLineCategory (ADR 0003, amended)', () {
    test('moves a Reviewed line, which stays Reviewed, and reverts', () {
      final budget = _Budget();
      final id = budget.spend(
        1850,
        category: budget.diningOut,
        business: const Personal(),
      );
      final line = budget.line(id);
      expect(line.reviewed, isTrue);

      final events = budget.run(
        SetLineCategory(
          transactionId: id,
          lineId: line.id,
          categoryId: budget.groceries,
        ),
        _mcp,
      );

      final moved = budget.line(id);
      expect(moved.category, budget.groceries);
      expect(moved.business, const Personal());
      expect(moved.reviewed, isTrue);
      expect(moved.amount, line.amount);

      budget.run(RevertGroup(groupId: events.single.groupId));
      expect(budget.line(id).category, budget.diningOut);
    });

    test('leaves an Unreviewed line Unreviewed', () {
      final budget = _Budget();
      final id = budget.spend(900);
      budget.run(
        SetLineCategory(
          transactionId: id,
          lineId: budget.line(id).id,
          categoryId: budget.groceries,
        ),
        _mcp,
      );
      expect(budget.line(id).category, budget.groceries);
      expect(budget.line(id).reviewed, isFalse);
    });

    test('refuses a hidden Category, the same Category and a transfer', () {
      final budget = _Budget();
      final id = budget.spend(
        1200,
        category: budget.diningOut,
        business: const Personal(),
      );
      final lineId = budget.line(id).id;
      expect(
        _rejected(
          budget.execute(
            SetLineCategory(
              transactionId: id,
              lineId: lineId,
              categoryId: budget.diningOut,
            ),
          ),
        ),
        Rejection.noChange,
      );
      budget.run(
        ArchiveCategory(
          categoryId: budget.groceries,
          month: CalendarMonth(2026, 11),
        ),
      );
      expect(
        _rejected(
          budget.execute(
            SetLineCategory(
              transactionId: id,
              lineId: lineId,
              categoryId: budget.groceries,
            ),
          ),
        ),
        Rejection.categoryArchived,
      );

      final transfer = budget.run(
        CreateTransfer(
          fromAccountId: budget.checking,
          toAccountId: budget.savings,
          amount: const Money(1000),
          date: _nov12,
        ),
      );
      final transferId = transfer.first.payload['transactionId'] as String;
      expect(
        _rejected(
          budget.execute(
            SetLineCategory(
              transactionId: transferId,
              lineId: budget.state.transaction(transferId)!.lines.single.id,
              categoryId: budget.diningOut,
            ),
          ),
        ),
        Rejection.transferNotReviewable,
      );
    });
  });

  test('execute with a groupId names the change after it', () {
    final budget = _Budget();
    final events = _accepted(
      budget
          .engine(_mcp)
          .execute(
            RenameAccount(accountId: budget.savings, name: 'Reserve'),
            groupId: 'mcp-123-abc',
          ),
    );
    expect(events.single.groupId, 'mcp-123-abc');
    expect(budget.engine().history.entry('mcp-123-abc')?.summary, isNotNull);
  });
}
