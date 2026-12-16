import 'package:budget/screens/account_register_screen.dart';
import 'package:budget/screens/history_screen.dart';
import 'package:budget/theme.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Synthetic data only: one account with thousands of made-up transactions.
const _count = 5000;

BudgetEngine _longAccount() {
  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'test-device',
    actor: Actor.userAndroid,
  );
  engine.execute(const CreateBudget(name: 'Test'));
  engine.execute(
    AddAccount(
      name: 'Checking',
      type: AccountType.checking,
      startingBalance: const Money(0),
      asOf: today(),
    ),
  );
  final account = engine.state.accounts.single.id;
  // One bank fetch, so the budget is replayed once, not once per row.
  engine.execute(
    ImportBankTransactions(
      entries: [
        for (var i = 0; i < _count; i++)
          BankEntry(
            accountId: account,
            bankId: 'fake-$i',
            date: today(),
            amount: const Money(-100),
            description: 'Payee $i',
          ),
      ],
      fetchedAccounts: [account],
    ),
  );
  return engine;
}

Widget _host(Widget screen) => MaterialApp(
  theme: buildTheme(Palette.light, Brightness.light),
  home: screen,
);

void main() {
  late BudgetEngine engine;
  late String account;

  setUpAll(() {
    engine = _longAccount();
    account = engine.state.accounts.single.id;
  });

  testWidgets('a long register builds only the rows on screen', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final watch = Stopwatch()..start();
    await tester.pumpWidget(
      _host(AccountRegisterScreen(engine: engine, accountId: account)),
    );
    watch.stop();
    // ignore: avoid_print
    print(
      'register first frame with $_count transactions: '
      '${watch.elapsedMilliseconds} ms',
    );

    expect(engine.state.register(account).length, greaterThanOrEqualTo(_count));
    final built = find.textContaining('Payee ').evaluate().length;
    expect(built, greaterThan(0));
    expect(built, lessThan(60));

    // Scrolling builds more rows without ever building them all.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pump();
    final after = find.textContaining('Payee ').evaluate().length;
    expect(after, greaterThan(0));
    expect(after, lessThan(60));
  });

  testWidgets('a long Change History builds only the entries on screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final history = BudgetEngine(
      log: InMemoryEventLog(),
      deviceId: 'test-device',
      actor: Actor.userAndroid,
    );
    history.execute(const CreateBudget(name: 'Test'));
    for (var i = 0; i < 400; i++) {
      history.execute(CreateCategoryGroup(name: 'Group $i'));
    }
    final total = history.history.entries().length;
    expect(total, greaterThan(400));

    final watch = Stopwatch()..start();
    await tester.pumpWidget(_host(HistoryScreen(engine: history)));
    watch.stop();
    // ignore: avoid_print
    print(
      'history first frame with $total entries: '
      '${watch.elapsedMilliseconds} ms',
    );

    final built = find.text('Revert').evaluate().length;
    expect(built, greaterThan(0));
    expect(built, lessThan(30));
  });
}
