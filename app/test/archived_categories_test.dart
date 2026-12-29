import 'package:budget/app.dart';
import 'package:budget/screens/archived_categories_screen.dart';
import 'package:budget/screens/category_history_screen.dart';
import 'package:budget/screens/transaction_screen.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _id(CommandResult result, String field) =>
    (result as Accepted).events.single.payload[field] as String;

/// A synthetic budget: Groceries is in use, Pottery class got 60.00 in
/// October 2026 and spent it, and Snow gear was never used. The last two are
/// archived.
final class _Seed {
  _Seed({bool archive = true}) {
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(50000),
        asOf: CivilDate(2026, 10, 1),
      ),
    );
    _group = _id(
      engine.execute(const CreateCategoryGroup(name: 'Fun')),
      'categoryGroupId',
    );
    _category('Groceries');
    pottery = _category('Pottery class');
    final snow = _category('Snow gear');
    final october = CalendarMonth(2026, 10);
    engine.execute(
      SetAssignment(
        categoryId: pottery,
        month: october,
        amount: const Money(6000),
      ),
    );
    engine.execute(
      CreateTransaction(
        accountId: engine.state.accounts.single.id,
        date: CivilDate(2026, 10, 14),
        amount: const Money(-6000),
        payee: 'Clay Studio',
        lines: [LineInput(amount: const Money(-6000), category: pottery)],
      ),
    );
    if (!archive) return;
    for (final id in [pottery, snow]) {
      final result = engine.execute(
        ArchiveCategory(categoryId: id, month: CalendarMonth(2026, 11)),
      );
      expect(result, isA<Accepted>());
    }
  }

  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'test-device',
    actor: Actor.userAndroid,
  );
  late final String _group;
  late final String pottery;

  String _category(String name) => _id(
    engine.execute(CreateCategory(groupId: _group, name: name)),
    'categoryId',
  );
}

Future<void> _pump(WidgetTester tester, _Seed seed, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(BudgetApp(engine: seed.engine));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

final _archived = find.byKey(const ValueKey('archived-categories'));

/// From the list: opens Pottery class, reads its past month and transaction,
/// and finds nothing to assign.
Future<void> _lookAtPottery(WidgetTester tester) async {
  expect(find.byType(ArchivedCategoriesScreen), findsOneWidget);
  expect(find.text('Fun · Last used Oct 2026'), findsOneWidget);
  expect(find.text('Fun · Never used'), findsOneWidget);
  final list = find.byType(ArchivedCategoriesScreen);
  expect(
    find.descendant(of: list, matching: find.text('Groceries')),
    findsNothing,
  );

  await _tap(tester, find.text('Pottery class'));
  expect(find.byType(CategoryHistoryScreen), findsOneWidget);
  expect(find.text('Pottery class · Archived'), findsOneWidget);
  expect(find.text('Oct 2026'), findsOneWidget);
  expect(
    find.text('Carried 0.00 · Assigned + 60.00 · Activity − 60.00'),
    findsOneWidget,
  );

  // The Assignment is there to read, but doesn't open the Assign sheet.
  await _tap(tester, find.text('Assigned').first);
  expect(find.text('+ 60.00'), findsOneWidget);
  expect(
    find.descendant(
      of: find.byType(CategoryHistoryScreen),
      matching: find.byIcon(Icons.chevron_right),
    ),
    findsNothing,
  );

  await _tap(tester, find.text('Spending'));
  await _tap(tester, find.text('Clay Studio'));
  expect(find.byType(TransactionScreen), findsOneWidget);
  await _tap(tester, find.byTooltip('Close'));

  await _tap(tester, find.byTooltip('Back'));
  expect(find.byType(ArchivedCategoriesScreen), findsOneWidget);
  await _tap(tester, find.byTooltip('Back'));
  expect(find.byType(ArchivedCategoriesScreen), findsNothing);
}

void main() {
  testWidgets('the month opens the archived Categories on a phone', (
    tester,
  ) async {
    await _pump(tester, _Seed(), const Size(400, 860));
    expect(find.text('Pottery class'), findsNothing);
    expect(find.text('Archived (2)'), findsOneWidget);

    await _tap(tester, _archived);
    await _lookAtPottery(tester);
  });

  testWidgets('the month opens the archived Categories in a window', (
    tester,
  ) async {
    await _pump(tester, _Seed(), const Size(1280, 820));
    expect(find.text('Pottery class'), findsNothing);
    expect(find.text('Archived (2)'), findsOneWidget);

    await _tap(tester, _archived);
    // The sidebar stays beside the list.
    expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    await _lookAtPottery(tester);
  });

  testWidgets('Categories & priority opens the same list', (tester) async {
    await _pump(tester, _Seed(), const Size(400, 860));
    await _tap(tester, find.byTooltip('Settings'));
    await _tap(tester, find.text('Category priority'));
    await _tap(tester, find.text('Archived'));
    await _lookAtPottery(tester);
    expect(find.text('Categories & priority'), findsOneWidget);
  });

  testWidgets('no archived Categories, no way in', (tester) async {
    await _pump(tester, _Seed(archive: false), const Size(400, 860));
    expect(find.text('Pottery class'), findsOneWidget);
    expect(_archived, findsNothing);

    await _tap(tester, find.byTooltip('Settings'));
    await _tap(tester, find.text('Category priority'));
    await _tap(tester, find.text('Archived'));
    expect(find.byType(ArchivedCategoriesScreen), findsNothing);
  });
}
