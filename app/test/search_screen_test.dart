import 'package:budget/screens/search_screen.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A synthetic budget with one Dining transaction and one other purchase.
BudgetEngine _engine() {
  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'test-device',
    actor: Actor.userAndroid,
  );
  engine.execute(const CreateBudget(name: 'Home'));
  engine.execute(
    AddAccount(
      name: 'Checking',
      type: AccountType.checking,
      startingBalance: const Money(500000),
      asOf: CivilDate(2026, 11, 1),
    ),
  );
  final group =
      (engine.execute(
            const CreateCategoryGroup(name: 'Everyday'),
          ) as Accepted).events.single.payload['categoryGroupId']
          as String;
  String category(String name) =>
      (engine.execute(
            CreateCategory(groupId: group, name: name),
          ) as Accepted).events.single.payload['categoryId']
          as String;
  final dining = category('Dining');
  final account = engine.state.accounts.first.id;
  engine.execute(
    CreateTransaction(
      accountId: account,
      date: CivilDate(2026, 11, 12),
      amount: const Money(-2450),
      payee: 'Cafe',
      memo: 'team lunch',
      lines: [
        LineInput(
          amount: const Money(-2450),
          category: dining,
          business: const Personal(),
        ),
      ],
    ),
  );
  engine.execute(
    CreateTransaction(
      accountId: account,
      date: CivilDate(2026, 11, 13),
      amount: const Money(-800),
      payee: 'Bookstore',
      lines: [
        LineInput(
          amount: const Money(-800),
          category: dining,
          business: const Personal(),
        ),
      ],
    ),
  );
  return engine;
}

void main() {
  testWidgets('mobile search filters across Category and amount', (
    tester,
  ) async {
    final engine = _engine();
    await tester.pumpWidget(
      MaterialApp(home: TransactionSearchScreen(engine: engine)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Recent transactions · Try “coffee >20”'), findsOneWidget);
    expect(find.text('Cafe'), findsOneWidget);
    expect(find.text('Bookstore'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('transaction-search-field')),
      'category:dining >20',
    );
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();

    expect(
      find.text('1 match · Try “coffee >20” or category:dining'),
      findsOneWidget,
    );
    expect(find.text('Cafe'), findsOneWidget);
    expect(find.text('Bookstore'), findsNothing);
  });

  testWidgets('opening a mobile result shows the transaction', (tester) async {
    final engine = _engine();
    final cafe = engine.state.transactions.firstWhere(
      (transaction) => transaction.payee == 'Cafe',
    );
    await tester.pumpWidget(
      MaterialApp(home: TransactionSearchScreen(engine: engine)),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(ValueKey('transaction-search-result-${cafe.id}')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Transaction'), findsOneWidget);
    expect(find.text('Cafe'), findsOneWidget);
  });
}
