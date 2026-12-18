import 'package:budget/screens/category_history_screen.dart';
import 'package:budget/screens/category_screen.dart';
import 'package:budget/screens/transaction_screen.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _nov = CalendarMonth(2026, 11);

/// A synthetic budget: Groceries gets 300.00 in November, then spends
/// 120.00 at Market in November and 40.00 at Bakery in December.
final class _Seed {
  _Seed() {
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(100000),
        asOf: CivilDate(2026, 11, 1),
      ),
    );
    final group =
        (engine.execute(
              const CreateCategoryGroup(name: 'Everyday'),
            ) as Accepted).events.single.payload['categoryGroupId']
            as String;
    groceries =
        (engine.execute(
              CreateCategory(groupId: group, name: 'Groceries'),
            ) as Accepted).events.single.payload['categoryId']
            as String;
    engine.execute(
      SetAssignment(
        categoryId: groceries,
        month: _nov,
        amount: const Money(30000),
      ),
    );
    spend('Market', 12000, CivilDate(2026, 11, 12));
    spend('Bakery', 4000, CivilDate(2026, 12, 3));
  }

  var _now = 1794312000000; // Nov 10, 2026
  late final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'test-device',
    actor: Actor.userAndroid,
    nowMs: () => _now += 1000,
  );
  late final String groceries;

  void spend(String payee, int cents, CivilDate date) {
    engine.execute(
      CreateTransaction(
        accountId: engine.state.accounts.single.id,
        date: date,
        amount: Money(-cents),
        payee: payee,
        lines: [LineInput(amount: Money(-cents), category: groceries)],
      ),
    );
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('All months shows every month with a running Available', (
    tester,
  ) async {
    // Tall enough that both screens build every row.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seed = _Seed();
    await tester.pumpWidget(
      MaterialApp(
        home: CategoryScreen(
          engine: seed.engine,
          categoryId: seed.groceries,
          month: _nov,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _tap(tester, find.text('All months'));
    expect(find.byType(CategoryHistoryScreen), findsOneWidget);
    expect(find.text('Dec 2026'), findsOneWidget);
    expect(find.text('Nov 2026'), findsOneWidget);

    // Newest first, each with the Available it left.
    expect(find.text('Bakery'), findsOneWidget);
    expect(find.text('− 40.00'), findsOneWidget);
    expect(find.text('140.00'), findsNWidgets(2)); // Its row and December
    expect(find.text('Market'), findsOneWidget);
    expect(find.text('− 120.00'), findsOneWidget);
    expect(find.text('180.00'), findsNWidgets(2)); // Its row and November
    expect(find.text('+ 300.00'), findsOneWidget);
    expect(find.text('300.00'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Bakery')).dy,
      lessThan(tester.getTopLeft(find.text('Market')).dy),
    );
    expect(
      find.text('Carried 180.00 · Assigned + 0.00 · Activity − 40.00'),
      findsOneWidget,
    );

    // Spending leaves out the Assignment.
    await _tap(tester, find.text('Spending'));
    expect(find.text('Market'), findsOneWidget);
    expect(find.text('+ 300.00'), findsNothing);

    // Changes leaves out the money.
    await _tap(tester, find.text('Changes'));
    expect(find.text('Market'), findsNothing);
    expect(find.text('Bakery'), findsNothing);
    expect(find.text('Nov 2026'), findsOneWidget);
    expect(find.text('Dec 2026'), findsNothing);

    await _tap(tester, find.byTooltip('Back'));
    expect(find.byType(CategoryHistoryScreen), findsNothing);
    expect(find.byType(CategoryScreen), findsOneWidget);
  });

  testWidgets('Category Activity and All months rows open the transaction', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seed = _Seed();
    await tester.pumpWidget(
      MaterialApp(
        home: CategoryScreen(
          engine: seed.engine,
          categoryId: seed.groceries,
          month: _nov,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // A line is Unreviewed until a person taps; the row says so.
    expect(find.text('Nov 12 · Checking · Unreviewed'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsWidgets);
    await _tap(tester, find.text('Market'));
    expect(find.byType(TransactionScreen), findsOneWidget);
    await _tap(tester, find.byTooltip('Close'));
    expect(find.byType(TransactionScreen), findsNothing);
    expect(find.byType(CategoryScreen), findsOneWidget);

    await _tap(tester, find.text('All months'));
    await _tap(tester, find.text('Bakery'));
    expect(find.byType(TransactionScreen), findsOneWidget);
    await _tap(tester, find.byTooltip('Close'));
    expect(find.byType(CategoryHistoryScreen), findsOneWidget);

    // The Assignment row has a chevron; a change row does not.
    await _tap(tester, find.text('Changes'));
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });
}
