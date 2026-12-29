import 'package:budget/app.dart';
import 'package:budget/services.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_simplefin/budget_simplefin.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A synthetic budget: Checking with 500.00 in Ready to Assign, and
/// Groceries in Everyday.
final class _Seed {
  _Seed() {
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(50000),
        asOf: today(),
      ),
    );
    final group =
        (engine.execute(
              const CreateCategoryGroup(name: 'Everyday'),
            ) as Accepted).events.single.payload['categoryGroupId']
            as String;
    engine.execute(CreateCategory(groupId: group, name: 'Groceries'));
  }

  final log = InMemoryEventLog();
  late final engine = _engine();

  BudgetEngine _engine() =>
      BudgetEngine(log: log, deviceId: 'test-device', actor: Actor.userAndroid);

  /// The app over the seeded log, as it opens after a restart.
  Widget app() => BudgetApp(engine: _engine());

  BudgetState get state => BudgetState.replay(log.readAll());

  String accountId(String name) =>
      state.accounts.firstWhere((a) => a.name == name).id;
}

/// Pumps [app] on a phone-sized screen, like the canvas's 390 × 844.
Future<void> _pump(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(app);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('adds a card whose existing balance is unfunded debt', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());

    await _tap(tester, find.text('Accounts'));
    expect(find.textContaining('\$500.00'), findsOneWidget); // Net worth
    await _tap(tester, find.text('Add account'));
    await _tap(tester, find.text('Credit card'));
    expect(find.text('Amount owed'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('account-name')), 'Visa');
    await tester.enterText(
      find.byKey(const ValueKey('account-balance')),
      '642.18',
    );
    await _tap(tester, find.text('Save'));

    expect(find.text('Budget accounts'), findsOneWidget);
    expect(find.text('Visa'), findsOneWidget);
    expect(find.text('−642.18'), findsOneWidget);
    expect(find.text('642.18 not funded'), findsOneWidget);
    expect(find.text('−142.18'), findsOneWidget); // Budget accounts total
    expect(
      tester.widget<Text>(find.text('642.18 not funded')).style?.color,
      const Color(0xFF8F3F09),
    );

    // The Budget month shows the Card Payment Category, and Ready to Assign
    // is unchanged.
    await _tap(tester, find.text('Budget'));
    expect(find.text('Credit Card Payments'), findsOneWidget);
    expect(find.text('Visa Payment'), findsOneWidget);
    expect(find.text('\$642.18 of card debt not funded'), findsOneWidget);
    expect(find.text('\$500.00'), findsOneWidget);

    final state = seed.state;
    final visa = seed.accountId('Visa');
    expect(state.account(visa)?.type, AccountType.creditCard);
    expect(state.cardPaymentCategory(visa)?.name, 'Visa Payment');
    expect(state.readyToAssign(thisMonth()), const Money(50000));
  });

  testWidgets('tracking accounts count toward net worth only', (tester) async {
    final seed = _Seed();
    seed.engine.execute(
      AddAccount(
        name: 'Retirement 401k',
        type: AccountType.tracking,
        startingBalance: const Money(4830000),
        asOf: today(),
      ),
    );
    await _pump(tester, seed.app());

    expect(find.text('\$500.00'), findsOneWidget); // Ready to Assign
    await _tap(tester, find.text('Accounts'));
    expect(find.text('Tracking accounts'), findsOneWidget);
    expect(find.text('Net worth only'), findsOneWidget);
    expect(find.text('48,300.00'), findsNWidgets(2)); // Row and subtotal
    expect(find.textContaining('\$48,800.00'), findsOneWidget); // Net worth
  });

  testWidgets('pays a card with a transfer from checking', (tester) async {
    final seed = _Seed();
    seed.engine.execute(
      AddAccount(
        name: 'Visa',
        type: AccountType.creditCard,
        startingBalance: const Money(-6000),
        asOf: today(),
      ),
    );
    await _pump(tester, seed.app());

    await _tap(tester, find.byTooltip('New transaction'));
    await _tap(tester, find.text('Transfer'));
    await tester.enterText(
      find.byKey(const ValueKey('transaction-amount')),
      '60',
    );
    await _tap(tester, find.byTooltip('Choose account to transfer to'));
    await _tap(tester, find.text('Visa').last);
    await _tap(tester, find.text('Save'));

    final state = seed.state;
    expect(state.balance(seed.accountId('Visa')), Money.zero);
    expect(state.balance(seed.accountId('Checking')), const Money(44000));

    await _tap(tester, find.text('Accounts'));
    await _tap(tester, find.text('Checking'));
    expect(find.text('Transfer to Visa'), findsOneWidget);
  });

  testWidgets('a bank discrepancy badge is a 48 px target with ink above its '
      'pill', (tester) async {
    final seed = _Seed();
    final services = AppServices.inMemory();
    await services.prefs.writeSimpleFinBook(
      SimpleFinBook(
        links: [
          LinkedAccount(
            simpleFinId: 'acct-1',
            institution: 'Sample Bank',
            name: 'Checking ...1234',
            linkedFrom: today().addDays(-30),
            accountId: seed.accountId('Checking'),
            bankBalance: const Money(52000),
            balanceDate: today(),
          ),
        ],
      ),
    );
    await _pump(tester, BudgetApp(engine: seed.engine, services: services));
    await _tap(tester, find.text('Accounts'));

    final badge = find.byKey(const ValueKey('account-discrepancy'));
    expect(find.text('Bank differs +20.00'), findsOneWidget);
    // The pill stays 32 px tall; the target around it is 48.
    expect(tester.getSize(badge).height, 48);
    // The ink paints on a transparent Material above the pill's own fill.
    expect(
      tester
          .widget<Material>(
            find.ancestor(of: badge, matching: find.byType(Material)).first,
          )
          .color,
      Colors.transparent,
    );

    // The top edge of the target, above the pill, still opens Reconcile.
    final rect = tester.getRect(badge);
    await tester.tapAt(Offset(rect.center.dx, rect.top + 1));
    await tester.pumpAndSettle();
    expect(find.text('Reconcile Checking'), findsOneWidget);
  });

  testWidgets('archives a zero-balance account and brings it back', (
    tester,
  ) async {
    final seed = _Seed();
    seed.engine.execute(
      AddAccount(
        name: 'Old savings',
        type: AccountType.savings,
        startingBalance: Money.zero,
        asOf: today(),
      ),
    );
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Accounts'));

    await _tap(tester, find.text('Old savings'));
    await tester.tap(find.byTooltip('Account options'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Archive account'));

    expect(find.text('Archived accounts'), findsOneWidget);
    expect(seed.state.account(seed.accountId('Old savings'))!.archived, isTrue);
    // Its balance still counts, and the archive list shows it.
    expect(find.text('Archived'), findsOneWidget);

    await _tap(tester, find.text('Old savings'));
    await tester.tap(find.byTooltip('Account options'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Unarchive account'));
    await _tap(tester, find.byTooltip('Back'));

    expect(find.text('Archived accounts'), findsNothing);
    expect(
      seed.state.account(seed.accountId('Old savings'))!.archived,
      isFalse,
    );
  });

  testWidgets('will not archive an account that still holds money', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Accounts'));

    await _tap(tester, find.text('Checking'));
    await tester.tap(find.byTooltip('Account options'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Archive account'));

    expect(find.text('Empty its balance first'), findsOneWidget);
    await _tap(tester, find.text('OK'));
    expect(seed.state.account(seed.accountId('Checking'))!.archived, isFalse);
  });

  testWidgets('changes an account type from the register options', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Accounts'));
    await _tap(tester, find.text('Checking'));
    await tester.tap(find.byTooltip('Account options'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Account type'));

    // The current type is shown, with all five types to choose from.
    expect(find.text('Current type: Checking'), findsOneWidget);
    for (final label in accountTypeLabels.values) {
      expect(find.text(label), findsWidgets, reason: label);
    }

    // Saving without a change is refused, and the rejection shows.
    await _tap(tester, find.text('Save'));
    expect(find.text('It already has that type.'), findsOneWidget);
    expect(
      seed.state.account(seed.accountId('Checking'))!.type,
      AccountType.checking,
    );

    // Changing to a credit card carries the recomputes warning, and saving
    // creates its Card Payment Category.
    await _tap(tester, find.text('Credit card'));
    expect(find.textContaining('recomputes the budget math'), findsOneWidget);
    await _tap(tester, find.text('Save'));

    expect(
      seed.state.account(seed.accountId('Checking'))!.type,
      AccountType.creditCard,
    );
    expect(
      seed.state.cardPaymentCategory(seed.accountId('Checking')),
      isNotNull,
    );
  });

  testWidgets('an account removed while the type sheet is open stays safe', (
    tester,
  ) async {
    final seed = _Seed();
    final checkingId = seed.accountId('Checking');
    // The app over the same engine, so the sheet and the revert see one
    // budget.
    await _pump(tester, BudgetApp(engine: seed.engine));
    await _tap(tester, find.text('Accounts'));
    await _tap(tester, find.text('Checking'));
    await tester.tap(find.byTooltip('Account options'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Account type'));
    expect(find.text('Current type: Checking'), findsOneWidget);

    // Sync removes the account while the sheet is open: reverting the group
    // that added it takes it out of the state the sheet reads.
    final accountGroup = seed.engine.history
        .entries()
        .firstWhere((entry) => entry.summary == 'Added account Checking')
        .groupId;
    seed.engine.execute(RevertGroup(groupId: accountGroup));

    // The sheet's next rebuild (any interaction) must not crash, and shows
    // what happened instead of the form.
    await _tap(tester, find.text('Savings'));
    expect(find.text('The account is gone. Close and reopen.'), findsOneWidget);
    expect(find.text('Current type: Checking'), findsNothing);
    // The safe screen has no Save action.
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
    expect(seed.state.account(checkingId), isNull);
  });
}
