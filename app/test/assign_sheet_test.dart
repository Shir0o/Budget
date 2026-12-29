import 'package:budget/screens/category_screen.dart';
import 'package:budget/theme.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A synthetic budget: 500.00 in Checking, 300.00 of it in Travel and 40.00
/// in Gifts, so Ready to Assign holds 160.00. Dining out has nothing.
final class _Seed {
  _Seed() {
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(50000),
        asOf: CivilDate(month.year, month.month, 1),
      ),
    );
    group = _id(
      engine.execute(const CreateCategoryGroup(name: 'Everyday')),
      'categoryGroupId',
    );
    dining = _category('Dining out');
    travel = _category('Travel');
    gifts = _category('Gifts');
    assign(travel, 30000);
    assign(gifts, 4000);
  }

  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'test-device',
    actor: Actor.userAndroid,
  );
  final month = thisMonth();
  late final String group;
  late final String dining;
  late final String travel;
  late final String gifts;

  static String _id(CommandResult result, String key) =>
      (result as Accepted).events.first.payload[key] as String;

  String _category(String name) => _id(
    engine.execute(CreateCategory(groupId: group, name: name)),
    'categoryId',
  );

  void assign(String categoryId, int cents) => engine.execute(
    SetAssignment(categoryId: categoryId, month: month, amount: Money(cents)),
  );

  void spend(String categoryId, int cents, CalendarMonth month) =>
      engine.execute(
        CreateTransaction(
          accountId: state.accounts.single.id,
          date: CivilDate(month.year, month.month, 1),
          amount: Money(-cents),
          lines: [LineInput(amount: Money(-cents), category: categoryId)],
        ),
      );

  BudgetState get state => engine.state;
  Money get readyToAssign => state.readyToAssign(month);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Opens Dining out's assign sheet for [month] and types [amount].
Future<void> _type(
  WidgetTester tester,
  _Seed seed,
  String amount, {
  CalendarMonth? month,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Palette.light, Brightness.light),
      home: CategoryScreen(
        engine: seed.engine,
        categoryId: seed.dining,
        month: month ?? seed.month,
      ),
    ),
  );
  await _tap(tester, find.text('Assign'));
  await tester.enterText(find.byKey(const ValueKey('assign-amount')), amount);
  await tester.pumpAndSettle();
}

final _source = find.byKey(const ValueKey('assign-source'));

void main() {
  testWidgets('assigns up to all of Ready to Assign without asking', (
    tester,
  ) async {
    final seed = _Seed();
    await _type(tester, seed, '160');
    expect(_source, findsNothing);
    await _tap(tester, find.text('Save'));

    expect(seed.state.assigned(seed.dining, seed.month), const Money(16000));
    expect(seed.readyToAssign, Money.zero);
  });

  testWidgets('going over stops and takes the rest from a picked Category', (
    tester,
  ) async {
    final seed = _Seed();
    await _type(tester, seed, '250');
    expect(
      find.text('That’s \$90.00 more than Ready to Assign has.'),
      findsOneWidget,
    );

    // Save asks instead of assigning.
    await _tap(tester, find.text('Save'));
    expect(find.text('Take \$90.00 from'), findsOneWidget);
    expect(seed.state.assigned(seed.dining, seed.month), Money.zero);

    // Only what can give the whole rest is listed.
    expect(find.byKey(ValueKey('pick-${seed.travel}')), findsOneWidget);
    expect(find.byKey(ValueKey('pick-${seed.gifts}')), findsNothing);
    expect(find.byKey(ValueKey('pick-${seed.dining}')), findsNothing);
    expect(
      find.byKey(const ValueKey('pick-$readyToAssignCategory')),
      findsNothing,
    );

    await _tap(tester, find.byKey(ValueKey('pick-${seed.travel}')));
    expect(
      find.descendant(of: _source, matching: find.text('Travel')),
      findsOneWidget,
    );
    expect(seed.state.assigned(seed.dining, seed.month), Money.zero);

    await _tap(tester, find.text('Save'));
    expect(find.byKey(const ValueKey('assign-amount')), findsNothing);
    expect(seed.state.assigned(seed.dining, seed.month), const Money(25000));
    expect(seed.state.available(seed.travel, seed.month), const Money(21000));
    expect(seed.readyToAssign, Money.zero);
  });

  testWidgets('dismissing the picker assigns nothing', (tester) async {
    final seed = _Seed();
    await _type(tester, seed, '250');
    await _tap(tester, find.text('Save'));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('Choose a Category'), findsOneWidget);
    expect(seed.state.assigned(seed.dining, seed.month), Money.zero);
    expect(seed.readyToAssign, const Money(16000));
  });

  testWidgets('a picked Category that no longer holds the rest is asked for '
      'again', (tester) async {
    final seed = _Seed();
    await _type(tester, seed, '250');
    await _tap(tester, _source);
    await _tap(tester, find.byKey(ValueKey('pick-${seed.travel}')));
    await tester.enterText(find.byKey(const ValueKey('assign-amount')), '470');
    await tester.pumpAndSettle();
    expect(find.text('Choose a Category'), findsOneWidget);

    await _tap(tester, find.text('Save'));
    expect(
      find.text(
        'No other Category has \$310.00 Available. Go back and assign less.',
      ),
      findsOneWidget,
    );
    expect(seed.state.assigned(seed.dining, seed.month), Money.zero);
  });

  testWidgets('with Ready to Assign below zero, an Assignment can go down, '
      'and all of a raise comes from a Category', (tester) async {
    final seed = _Seed();
    seed.assign(seed.dining, 20000);
    expect(seed.readyToAssign, const Money(-4000));

    await _type(tester, seed, '190');
    expect(_source, findsNothing);
    await _tap(tester, find.text('Save'));
    expect(seed.state.assigned(seed.dining, seed.month), const Money(19000));
    expect(seed.readyToAssign, const Money(-3000));

    await _type(tester, seed, '200');
    await _tap(tester, find.text('Save'));
    expect(find.text('Take \$10.00 from'), findsOneWidget);
    await _tap(tester, find.byKey(ValueKey('pick-${seed.gifts}')));
    await _tap(tester, find.text('Save'));
    expect(seed.state.assigned(seed.dining, seed.month), const Money(20000));
    expect(seed.state.available(seed.gifts, seed.month), const Money(3000));
    expect(seed.readyToAssign, const Money(-3000));
  });

  testWidgets('a month ahead stops at what overspending leaves for it', (
    tester,
  ) async {
    final seed = _Seed();
    seed.spend(seed.gifts, 10000, seed.month); // 60.00 overspent
    await _type(tester, seed, '110', month: seed.month.next);

    expect(find.text('Ready to Assign: \$100.00'), findsOneWidget);
    expect(
      find.text('That’s \$10.00 more than Ready to Assign has.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'a Category whose money is spent in a later month can’t give it',
    (tester) async {
      final seed = _Seed();
      seed.spend(seed.travel, 25000, seed.month.next);
      await _type(tester, seed, '250');
      await _tap(tester, _source);
      await _tap(tester, find.byKey(ValueKey('pick-${seed.travel}')));
      await _tap(tester, find.text('Save'));

      expect(
        find.text(
          'Travel needs that money in a later month. Pick another Category.',
        ),
        findsOneWidget,
      );
      expect(seed.state.assigned(seed.dining, seed.month), Money.zero);
      expect(seed.readyToAssign, const Money(16000));
    },
  );
}
