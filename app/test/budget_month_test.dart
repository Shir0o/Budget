import 'package:budget/app.dart';
import 'package:budget/screens/category_screen.dart';
import 'package:budget/screens/target_parts.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

BudgetEngine _engine(EventLog log) =>
    BudgetEngine(log: log, deviceId: 'test-device', actor: Actor.userAndroid);

String _id(CommandResult result, String field) =>
    (result as Accepted).events.single.payload[field] as String;

/// A budget with $500.00 in checking and an Everyday group holding
/// Groceries and Dining out.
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
    final everyday = _id(
      engine.execute(const CreateCategoryGroup(name: 'Everyday')),
      'categoryGroupId',
    );
    groceries = _id(
      engine.execute(CreateCategory(groupId: everyday, name: 'Groceries')),
      'categoryId',
    );
    dining = _id(
      engine.execute(CreateCategory(groupId: everyday, name: 'Dining out')),
      'categoryId',
    );
  }

  final log = InMemoryEventLog();
  late final engine = _engine(log);
  final month = thisMonth();
  late final String groceries;
  late final String dining;

  void assign(String categoryId, int cents, {CalendarMonth? month}) =>
      engine.execute(
        SetAssignment(
          categoryId: categoryId,
          month: month ?? this.month,
          amount: Money(cents),
        ),
      );

  /// No command records spending until ticket 03, so this writes the
  /// TransactionCreated Event a spend from checking produces.
  void spend(String categoryId, int cents) => log.append([
    Event(
      id: newId(),
      budgetId: engine.state.budget!.id,
      deviceId: 'test-device',
      hlc: Hlc(engine.events.last.hlc.wallMs + 1, 0, 'test-device'),
      actor: Actor.userAndroid,
      groupId: newId(),
      type: EventType.transactionCreated,
      payload: {
        'transactionId': newId(),
        'accountId': engine.state.accounts.single.id,
        'date': CivilDate(month.year, month.month, 1).toIso(),
        'payee': 'Corner Bistro',
        'amountCents': -cents,
        'lines': [
          {'lineId': newId(), 'amountCents': -cents, 'category': categoryId},
        ],
      },
    ),
  ]);

  /// The app over the seeded log, as it opens after a restart.
  Widget app() => BudgetApp(engine: _engine(log));

  BudgetState get state => BudgetState.replay(log.readAll());
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The month title's text, like "December  2026 ".
String _title(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('month-title')))
    .textSpan!
    .toPlainText();

/// Opens the month picker from the title and picks [month].
Future<void> _goToMonth(
  WidgetTester tester,
  CalendarMonth month,
  CalendarMonth from,
) async {
  await _tap(tester, find.byKey(const ValueKey('month-title')));
  for (var year = from.year; year < month.year; year++) {
    await _tap(tester, find.byTooltip('Next year'));
  }
  for (var year = from.year; year > month.year; year--) {
    await _tap(tester, find.byTooltip('Previous year'));
  }
  await _tap(
    tester,
    find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text(formatMonth(month).substring(0, 3)),
    ),
  );
}

RepeatingTarget _monthly(_Seed seed, int cents) => RepeatingTarget(
  amount: Money(cents),
  every: 1,
  interval: TargetInterval.months,
  nextDue: CivilDate(seed.month.year, seed.month.month, 1),
);

Finder _in(Finder of, Finder matching, {bool self = false}) =>
    find.descendant(of: of, matching: matching, matchRoot: self);

Future<void> _assign(WidgetTester tester, String amount) async {
  await _tap(tester, find.text('Assign'));
  await tester.enterText(find.byKey(const ValueKey('assign-amount')), amount);
  await _tap(tester, find.text('Save'));
}

void main() {
  testWidgets('adds a Category and assigns to it from Ready to Assign', (
    tester,
  ) async {
    final log = InMemoryEventLog();
    final engine = _engine(log);
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(50000),
        asOf: today(),
      ),
    );
    await tester.pumpWidget(BudgetApp(engine: _engine(log)));

    expect(find.text('Budget'), findsOneWidget); // the bottom nav
    await _tap(tester, find.text('Add category'));
    await tester.enterText(find.byKey(const ValueKey('group-name')), 'Bills');
    await tester.enterText(find.byKey(const ValueKey('category-name')), 'Rent');
    await _tap(tester, find.text('Save'));

    expect(find.text('Bills'), findsOneWidget);
    await _tap(tester, find.text('Rent'));
    expect(find.text('Bills · ${formatMonth(thisMonth())}'), findsOneWidget);
    await _assign(tester, '300');

    expect(find.text('\$300.00'), findsOneWidget); // Available
    expect(find.text('+ 300.00'), findsOneWidget);
    await _tap(tester, find.byTooltip('Back to budget'));

    expect(find.text('\$200.00'), findsOneWidget);
    final state = BudgetState.replay(log.readAll());
    final rent = state.categories.single;
    expect(state.categoryGroup(rent.groupId)?.name, 'Bills');
    expect(state.assigned(rent.id, thisMonth()), const Money(30000));
  });

  testWidgets('assigning ahead reduces Ready to Assign right away', (
    tester,
  ) async {
    final seed = _Seed();
    await tester.pumpWidget(seed.app());

    expect(find.text('\$500.00'), findsOneWidget);
    await _goToMonth(tester, seed.month.next, seed.month);
    expect(_title(tester), contains(monthName(seed.month.next)));
    await _tap(tester, find.text('Groceries'));
    await _assign(tester, '120');
    await _tap(tester, find.byTooltip('Back to budget'));

    expect(find.text('\$380.00'), findsOneWidget);
    expect(
      seed.state.assigned(seed.groceries, seed.month.next),
      const Money(12000),
    );

    // This month's Groceries still has nothing assigned.
    await _goToMonth(tester, seed.month, seed.month.next);
    expect(find.text('\$380.00'), findsOneWidget);
    expect(find.text('120.00'), findsNothing);
  });

  testWidgets('moving money covers overspending and leaves Ready to Assign '
      'unchanged', (tester) async {
    final seed = _Seed();
    seed.assign(seed.groceries, 6000);
    seed.assign(seed.dining, 2000);
    seed.spend(seed.dining, 5000);
    await tester.pumpWidget(seed.app());

    expect(find.text('\$420.00'), findsOneWidget);
    expect(find.text('−30.00'), findsOneWidget);
    expect(
      find.text(
        'Overspent · comes out of ${monthName(seed.month.next)}’s '
        'Ready to Assign',
      ),
      findsOneWidget,
    );

    await _tap(tester, find.text('Groceries'));
    await _tap(tester, find.text('Move money'));
    await _tap(tester, find.text('Choose a Category'));
    await _tap(tester, find.text('Dining out'));
    await _tap(tester, find.text('Cover overspending'));

    expect(find.text('60.00 → 30.00'), findsOneWidget);
    expect(find.text('−30.00 → 0.00'), findsOneWidget);
    expect(find.text('Ready to Assign doesn’t change.'), findsOneWidget);
    await _tap(tester, find.text('Move \$30.00'));

    expect(find.text('\$30.00'), findsOneWidget); // Groceries Available
    await _tap(tester, find.byTooltip('Back to budget'));
    expect(find.text('\$420.00'), findsOneWidget);
    expect(find.textContaining('Overspent'), findsNothing);
    expect(seed.state.available(seed.dining, seed.month), Money.zero);
  });

  testWidgets('shows over-assigned when Ready to Assign is negative', (
    tester,
  ) async {
    final seed = _Seed();
    seed.assign(seed.groceries, 65000);
    await tester.pumpWidget(seed.app());

    expect(find.text('−\$150.00'), findsOneWidget);
    expect(find.text('Over-assigned'), findsOneWidget);
  });

  testWidgets('Available scales up at 200% text instead of shrinking', (
    tester,
  ) async {
    final seed = _Seed();
    seed.assign(seed.groceries, 6000);
    seed.spend(seed.groceries, 1000);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    tester.platformDispatcher.textScaleFactorTestValue = 1;
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle();

    final amount = find.descendant(
      of: find.byType(AvailablePill),
      matching: find.text('50.00'),
    );

    Future<Rect> measureAt(double textScale) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      await tester.pumpAndSettle();
      // No RenderFlex overflow at either scale.
      expect(tester.takeException(), isNull);
      return tester.getRect(amount);
    }

    final atOne = await measureAt(1);
    final atTwo = await measureAt(2);

    // The figure grew with the text instead of being scaled back to fit its
    // column; the bug left it at roughly 11 px at 200%.
    expect(atTwo.height, greaterThan(atOne.height * 1.8));

    // The row still lays out the Category's name and its Available, with
    // nothing overlapping.
    final name = tester.getRect(find.text('Groceries'));
    expect(name.overlaps(atTwo), isFalse);
    expect(atTwo.right, lessThanOrEqualTo(390));
  });

  testWidgets('the month title is not clipped at 200% text', (tester) async {
    final seed = _Seed();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final scale in [1.0, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final paragraph = tester.renderObject<RenderParagraph>(
        find
            .descendant(
              of: find.byKey(const ValueKey('month-title')),
              matching: find.byType(RichText),
            )
            .first,
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        paragraph.size.width,
        greaterThanOrEqualTo(
          paragraph.getMaxIntrinsicWidth(double.infinity) - 0.01,
        ),
      );
      // Search and Settings keep finger-sized targets beside it.
      for (final tooltip in ['Search transactions', 'Settings']) {
        expect(tester.getSize(find.byTooltip(tooltip)), const Size(44, 44));
        expect(
          tester.getBottomRight(find.byTooltip(tooltip)).dx,
          lessThanOrEqualTo(390),
        );
      }
    }
  });

  testWidgets('a sideways swipe moves to the next and last month', (
    tester,
  ) async {
    final seed = _Seed();
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle();

    await tester.fling(find.text('Groceries'), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(_title(tester), contains(monthName(seed.month.next)));

    await tester.fling(find.text('Groceries'), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(_title(tester), contains(monthName(seed.month)));
  });

  testWidgets('archiving is blocked until the Available is 0.00', (
    tester,
  ) async {
    final seed = _Seed();
    seed.assign(seed.groceries, 6000);
    await tester.pumpWidget(seed.app());

    await _tap(tester, find.text('Groceries'));
    await _tap(tester, find.byTooltip('Category options'));
    await _tap(tester, find.text('Archive category'));
    expect(find.text('Move its money first'), findsOneWidget);
    await _tap(tester, find.text('OK'));
    expect(seed.state.category(seed.groceries)?.archived, isFalse);
    await _tap(tester, find.byTooltip('Back to budget'));

    await _tap(tester, find.text('Dining out'));
    await _tap(tester, find.byTooltip('Category options'));
    await _tap(tester, find.text('Archive category'));

    expect(find.text('Dining out', skipOffstage: false), findsNothing);
    // Scrolled out of view by the tap on Dining out, but still listed.
    expect(find.text('Groceries', skipOffstage: false), findsOneWidget);
    expect(seed.state.category(seed.dining)?.archived, isTrue);
  });

  testWidgets('archiving a category can be undone from the snackbar', (
    tester,
  ) async {
    final seed = _Seed();
    await tester.pumpWidget(seed.app());

    await _tap(tester, find.text('Dining out'));
    await _tap(tester, find.byTooltip('Category options'));
    await _tap(tester, find.text('Archive category'));

    expect(seed.state.category(seed.dining)?.archived, isTrue);
    expect(find.text('Category archived.'), findsOneWidget);

    await _tap(tester, find.text('Undo'));
    await tester.pumpAndSettle();

    expect(seed.state.category(seed.dining)?.archived, isFalse);
    expect(find.text('Dining out'), findsOneWidget);
  });

  testWidgets('a row shows spent, Available and its goal, not Assigned', (
    tester,
  ) async {
    final seed = _Seed();
    seed.engine.execute(
      SetTarget(
        categoryId: seed.groceries,
        target: KeepAtLeastTarget(amount: const Money(5000)),
      ),
    );
    seed.assign(seed.groceries, 6000);
    seed.spend(seed.groceries, 1000);
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle();

    expect(find.text('Spent \$10.00 of \$60.00'), findsOneWidget);
    expect(find.text('Goal met'), findsOneWidget);
    expect(find.text('50.00'), findsOneWidget); // Groceries Available
    expect(find.text('60.00'), findsNothing); // its Assigned
    expect(find.text('ASSIGNED'), findsNothing);
    expect(find.text('Nothing spent yet'), findsOneWidget); // Dining out
    expect(find.byKey(const ValueKey('month-summary')), findsOneWidget);
    // Nothing is short or overfunded, so there are no tiles.
    expect(find.byKey(const ValueKey('short-tile')), findsNothing);
    expect(find.byKey(const ValueKey('overfunded-tile')), findsNothing);
  });

  testWidgets('the short tile counts short goals and funds the ticked ones', (
    tester,
  ) async {
    final seed = _Seed();
    for (final categoryId in [seed.groceries, seed.dining]) {
      seed.engine.execute(
        SetTarget(categoryId: categoryId, target: _monthly(seed, 10000)),
      );
    }
    seed.assign(seed.groceries, 7500); // $25.00 short
    seed.assign(seed.dining, 6000); // $40.00 short
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle();

    final tile = find.byKey(const ValueKey('short-tile'));
    expect(_in(tile, find.text('2 short')), findsOneWidget);
    expect(_in(tile, find.text('\$65.00 to fund')), findsOneWidget);
    expect(find.text('\$25.00 short'), findsOneWidget);
    expect(find.text('\$40.00 short'), findsOneWidget);

    // Cancel changes nothing.
    await _tap(tester, tile);
    expect(find.text('Assign \$65.00'), findsOneWidget);
    expect(find.text('\$365.00 → \$300.00'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(seed.state.assigned(seed.dining, seed.month), const Money(6000));

    await _tap(tester, tile);
    await _tap(tester, find.byKey(ValueKey('tick-${seed.groceries}')));
    await _tap(tester, find.text('Assign \$40.00'));

    final state = seed.state;
    expect(state.assigned(seed.groceries, seed.month), const Money(7500));
    expect(state.assigned(seed.dining, seed.month), const Money(10000));
    expect(_in(tile, find.text('1 short')), findsOneWidget);
  });

  testWidgets('funding short goals never takes Ready to Assign below zero', (
    tester,
  ) async {
    final seed = _Seed();
    seed.engine.execute(
      SetTarget(categoryId: seed.dining, target: _monthly(seed, 30000)),
    );
    seed.assign(seed.groceries, 40000); // leaves \$100.00
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle();

    await _tap(tester, find.byKey(const ValueKey('short-tile')));
    expect(
      find.text('Covers \$100.00 of \$300.00, in priority order.'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Assign \$100.00'));
    expect(seed.state.assigned(seed.dining, seed.month), const Money(10000));
    expect(seed.state.readyToAssign(seed.month), Money.zero);

    // With nothing left the list still opens, but there is nothing to do.
    await _tap(tester, find.byKey(const ValueKey('short-tile')));
    expect(
      find.text('Nothing in Ready to Assign to fund these.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('sheet-confirm')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('the Categories start right under Ready to Assign', (
    tester,
  ) async {
    final seed = _Seed();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle();

    // The month is the header's only line: the title sits level with
    // Search and Settings.
    expect(
      tester.getCenter(find.byKey(const ValueKey('month-title'))).dy,
      closeTo(tester.getCenter(find.byTooltip('Settings')).dy, 4),
    );
    final bar = tester.getRect(find.text('Assign'));
    final first = tester.getRect(find.text('Groceries'));
    expect(first.top - bar.bottom, lessThan(160));
  });

  testWidgets('the overfunded tile counts only what is above a goal, and '
      'returns the ticked ones', (tester) async {
    final seed = _Seed();
    seed.engine.execute(
      SetTarget(
        categoryId: seed.groceries,
        target: const KeepAtLeastTarget(amount: Money(4000)),
      ),
    );
    seed.assign(seed.groceries, 6000); // $20.00 above its goal
    seed.assign(seed.dining, 3000); // no goal: offered, never counted
    await tester.pumpWidget(seed.app());
    await tester.pumpAndSettle();

    final tile = find.byKey(const ValueKey('overfunded-tile'));
    expect(_in(tile, find.text('1 overfunded')), findsOneWidget);
    expect(_in(tile, find.text('\$20.00 extra')), findsOneWidget);
    expect(find.text('\$20.00 over goal'), findsOneWidget);
    // The tile opens the list, so there is no second way in.
    expect(find.byKey(const ValueKey('return-extra')), findsNothing);

    // Only the goal starts ticked. Cancel changes nothing.
    await _tap(tester, tile);
    expect(find.text('Goal \$40.00 · holds \$60.00'), findsOneWidget);
    expect(find.text('Holds \$30.00'), findsOneWidget);
    expect(find.text('Move \$20.00'), findsOneWidget);
    expect(find.text('\$410.00 → \$430.00'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(seed.state.assigned(seed.groceries, seed.month), const Money(6000));

    await _tap(tester, tile);
    await _tap(tester, find.text('Move \$20.00'));
    var state = seed.state;
    expect(state.available(seed.groceries, seed.month), const Money(4000));
    expect(state.assigned(seed.dining, seed.month), const Money(3000));
    expect(state.readyToAssign(seed.month), const Money(43000));

    // Nothing is above a goal now, so the tile is gone. Money without a goal
    // can still go back, once the person ticks it.
    expect(tile, findsNothing);
    await _tap(tester, find.byKey(const ValueKey('return-extra')));
    expect(find.text('Above their goal'), findsNothing);
    await _tap(tester, find.byKey(ValueKey('tick-${seed.dining}')));
    await _tap(tester, find.text('Move \$30.00'));
    state = seed.state;
    expect(state.available(seed.dining, seed.month), Money.zero);
    expect(find.byKey(const ValueKey('return-extra')), findsNothing);
  });

  group('a goal with a later date shows the month and the total', () {
    /// The first of the month after next, so a goal spreads over 3 months.
    CivilDate due(_Seed seed) {
      final month = seed.month.next.next;
      return CivilDate(month.year, month.month, 1);
    }

    String by(_Seed seed, [CivilDate? date]) {
      final day = date ?? due(seed);
      return day.year == seed.month.year ? formatDay(day) : formatDate(day);
    }

    void saveBy(_Seed seed, int cents, CivilDate date) => seed.engine.execute(
      SetTarget(
        categoryId: seed.dining,
        target: ByDateTarget(amount: Money(cents), date: date),
      ),
    );

    Finder dated(_Seed seed, Finder finder) => find.descendant(
      of: find.byKey(ValueKey('dated-${seed.dining}')),
      matching: finder,
    );

    /// How much of the bar called [key] is funded.
    double filled(WidgetTester tester, _Seed seed, String key) {
      final bar = dated(seed, find.byKey(ValueKey(key)));
      final part = find.descendant(
        of: bar,
        matching: find.byKey(const ValueKey('bar-funded')),
      );
      return tester.getSize(part).width / tester.getSize(bar).width;
    }

    testWidgets('on track, with a bar for each', (tester) async {
      final seed = _Seed();
      saveBy(seed, 30000, due(seed));
      seed.assign(seed.dining, 10000);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();

      expect(find.text('\$100.00 of \$100.00 this month'), findsOneWidget);
      expect(find.text('\$100.00 of \$300.00 by ${by(seed)}'), findsOneWidget);
      expect(find.text('On track'), findsOneWidget);
      expect(filled(tester, seed, 'month-bar'), closeTo(1, 0.01));
      expect(filled(tester, seed, 'total-bar'), closeTo(1 / 3, 0.01));
    });

    testWidgets('short this month, said beside the month', (tester) async {
      final seed = _Seed();
      saveBy(seed, 30000, due(seed));
      seed.assign(seed.dining, 4000);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();

      final month = find.text('\$40.00 of \$100.00 this month');
      final total = find.text('\$40.00 of \$300.00 by ${by(seed)}');
      final short = dated(seed, find.text('\$60.00 short'));
      expect(month, findsOneWidget);
      expect(total, findsOneWidget);
      expect(tester.getCenter(short).dy, tester.getCenter(month).dy);
      expect(filled(tester, seed, 'month-bar'), closeTo(0.4, 0.01));
    });

    testWidgets('what was spent keeps its own line and colour', (tester) async {
      final seed = _Seed();
      saveBy(seed, 30000, due(seed));
      seed.assign(seed.dining, 10000);
      seed.spend(seed.dining, 2500);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();

      expect(find.text('Spent \$25.00 this month'), findsOneWidget);
      expect(find.text('\$75.00 of \$300.00 by ${by(seed)}'), findsOneWidget);
      // The empty part is what the total still lacks.
      final bar = categoryBar(seed.state, seed.dining, seed.month)!;
      expect(bar.spent, const Money(2500));
      expect(bar.funded, const Money(7500));
      expect(bar.total - bar.spent - bar.funded, const Money(22500));
    });

    testWidgets('a goal due this month has one bar and one line', (
      tester,
    ) async {
      final seed = _Seed();
      final last = CivilDate(seed.month.year, seed.month.month, 28);
      saveBy(seed, 30000, last);
      seed.assign(seed.dining, 10000);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();

      expect(find.textContaining('this month'), findsNothing);
      expect(
        find.text('\$100.00 of \$300.00 by ${by(seed, last)}'),
        findsOneWidget,
      );
      expect(dated(seed, find.text('\$200.00 short')), findsOneWidget);
      expect(dated(seed, find.byType(MoneyBar)), findsOneWidget);
    });

    testWidgets('a repeating goal due in a later month shows both too', (
      tester,
    ) async {
      final seed = _Seed();
      seed.engine.execute(
        SetTarget(
          categoryId: seed.dining,
          target: RepeatingTarget(
            amount: const Money(30000),
            every: 6,
            interval: TargetInterval.months,
            nextDue: due(seed),
          ),
        ),
      );
      seed.assign(seed.dining, 10000);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();

      expect(find.text('\$100.00 of \$100.00 this month'), findsOneWidget);
      expect(find.text('\$100.00 of \$300.00 by ${by(seed)}'), findsOneWidget);
      // It used to say "Goal met" with a third of the money there.
      expect(find.text('On track'), findsOneWidget);
      expect(find.text('Goal met'), findsNothing);
    });

    testWidgets('a full goal is met and asks for nothing this month', (
      tester,
    ) async {
      final seed = _Seed();
      saveBy(seed, 30000, due(seed));
      seed.assign(seed.dining, 32000, month: seed.month.previous);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();

      expect(find.textContaining('this month'), findsNothing);
      expect(find.text('\$320.00 of \$300.00 by ${by(seed)}'), findsOneWidget);
      expect(dated(seed, find.text('\$20.00 over goal')), findsOneWidget);
    });

    testWidgets('the Category screen shows the same two', (tester) async {
      final seed = _Seed();
      saveBy(seed, 30000, due(seed));
      seed.assign(seed.dining, 4000);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dining out'));
      await tester.pumpAndSettle();

      Finder on(Finder finder) =>
          find.descendant(of: find.byType(CategoryScreen), matching: finder);
      final progress = on(find.byType(DatedGoalProgress));
      await tester.ensureVisible(progress);
      await tester.pumpAndSettle();
      expect(on(find.text('\$40.00 of \$100.00 this month')), findsOneWidget);
      expect(
        on(find.text('\$40.00 of \$300.00 by ${by(seed)}')),
        findsOneWidget,
      );
      expect(
        on(find.text('Month goal not met · 60.00 short this month')),
        findsOneWidget,
      );
      expect(
        tester
            .getSize(
              find.descendant(
                of: progress,
                matching: find.byKey(const ValueKey('month-bar')),
              ),
            )
            .height,
        6,
      );
    });

    testWidgets('fits a small phone at large text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final seed = _Seed();
      saveBy(seed, 1234567, due(seed));
      seed.assign(seed.dining, 4000);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();

      final progress = find.byKey(ValueKey('dated-${seed.dining}'));
      await tester.scrollUntilVisible(
        progress,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(progress, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('each row\'s bar shows spent, funded and what the goal lacks', () {
    void repeating(_Seed seed, String categoryId, int cents) =>
        seed.engine.execute(
          SetTarget(
            categoryId: categoryId,
            target: RepeatingTarget(
              amount: Money(cents),
              every: 1,
              interval: TargetInterval.months,
              nextDue: CivilDate(seed.month.year, seed.month.month, 1),
            ),
          ),
        );

    CategoryBar? bar(_Seed seed, String categoryId) =>
        categoryBar(seed.state, categoryId, seed.month);

    Finder part(String categoryId, String key) => find.descendant(
      of: find.byKey(ValueKey('bar-$categoryId')),
      matching: find.byKey(ValueKey(key)),
    );

    testWidgets('partly funded and nothing spent', (tester) async {
      final seed = _Seed();
      repeating(seed, seed.dining, 10000);
      seed.assign(seed.dining, 4000);

      expect(bar(seed, seed.dining), (
        spent: Money.zero,
        funded: const Money(4000),
        total: const Money(10000),
        over: false,
      ));
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();
      expect(find.text('\$40.00 funded, nothing spent yet'), findsOneWidget);
      expect(
        _in(
          find.byKey(ValueKey('target-${seed.dining}')),
          find.text('\$60.00 short'),
          self: true,
        ),
        findsOneWidget,
      );
      expect(part(seed.dining, 'bar-funded'), findsOneWidget);
      expect(part(seed.dining, 'bar-spent'), findsNothing);
      // The funded part is 40% of the bar, not an empty bar.
      final whole = tester.getSize(find.byKey(ValueKey('bar-${seed.dining}')));
      final funded = tester.getSize(part(seed.dining, 'bar-funded'));
      expect(funded.width / whole.width, closeTo(0.4, 0.01));
      // The tint fills the bar's full height, so it can actually be seen.
      expect(funded.height, whole.height);
      expect(whole.height, greaterThan(0));
    });

    testWidgets('partly funded and partly spent', (tester) async {
      final seed = _Seed();
      repeating(seed, seed.dining, 10000);
      seed.assign(seed.dining, 4000);
      seed.spend(seed.dining, 1000);

      expect(bar(seed, seed.dining), (
        spent: const Money(1000),
        funded: const Money(3000),
        total: const Money(10000),
        over: false,
      ));
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();
      expect(find.text('Spent \$10.00 of \$40.00'), findsOneWidget);
      expect(part(seed.dining, 'bar-spent'), findsOneWidget);
      expect(part(seed.dining, 'bar-funded'), findsOneWidget);
    });

    test('money carried over counts as funded', () {
      final seed = _Seed();
      repeating(seed, seed.dining, 10000);
      seed.assign(seed.dining, 6000, month: seed.month.previous);

      final result = bar(seed, seed.dining)!;
      expect(result.funded, const Money(6000));
      // The empty part is exactly what the row says is short.
      expect(
        result.total - result.spent - result.funded,
        seed.state.underfunded(seed.dining, seed.month),
      );
    });

    testWidgets('the Category screen shows the same bar and words', (
      tester,
    ) async {
      // \$60 carried over toward a \$100 goal, \$10 of it spent. The
      // Category screen used to count only this month's Assigned and drew
      // this as an empty bar.
      final seed = _Seed();
      repeating(seed, seed.dining, 10000);
      seed.assign(seed.dining, 6000, month: seed.month.previous);
      seed.spend(seed.dining, 1000);
      expect(bar(seed, seed.dining), (
        spent: const Money(1000),
        funded: const Money(5000),
        total: const Money(10000),
        over: false,
      ));

      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();
      Size size(Finder bar, String key) => tester.getSize(
        find.descendant(of: bar, matching: find.byKey(ValueKey(key))),
      );
      final row = find.byKey(ValueKey('bar-${seed.dining}'));
      final rowWidth = tester.getSize(row).width;
      final rowSpent = size(row, 'bar-spent').width / rowWidth;
      final rowFunded = size(row, 'bar-funded').width / rowWidth;
      expect(rowSpent, closeTo(0.1, 0.01));
      expect(rowFunded, closeTo(0.5, 0.01));

      await tester.tap(find.text('Dining out'));
      await tester.pumpAndSettle();
      final screen = find.byType(CategoryScreen);
      final target = find.descendant(
        of: screen,
        matching: find.byKey(const ValueKey('target-bar')),
      );
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      final width = tester.getSize(target).width;
      expect(size(target, 'bar-spent').width / width, closeTo(rowSpent, 0.01));
      expect(
        size(target, 'bar-funded').width / width,
        closeTo(rowFunded, 0.01),
      );
      expect(size(target, 'bar-funded').height, 6);
      expect(
        find.descendant(
          of: screen,
          matching: find.text('Spent \$10.00 of \$60.00'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: screen,
          matching: find.text('Month goal not met · 40.00 short this month'),
        ),
        findsOneWidget,
      );
    });

    test('fully funded', () {
      final seed = _Seed();
      repeating(seed, seed.dining, 10000);
      seed.assign(seed.dining, 10000);
      seed.spend(seed.dining, 2500);

      expect(bar(seed, seed.dining), (
        spent: const Money(2500),
        funded: const Money(7500),
        total: const Money(10000),
        over: false,
      ));
    });

    testWidgets('overspent', (tester) async {
      final seed = _Seed();
      seed.assign(seed.dining, 1000);
      seed.spend(seed.dining, 3000);

      expect(bar(seed, seed.dining)!.over, isTrue);
      await tester.pumpWidget(seed.app());
      await tester.pumpAndSettle();
      expect(part(seed.dining, 'bar-spent'), findsOneWidget);
      expect(part(seed.dining, 'bar-funded'), findsNothing);
    });

    test('no goal', () {
      final seed = _Seed();
      seed.assign(seed.dining, 5000);
      seed.spend(seed.dining, 2000);

      expect(bar(seed, seed.dining), (
        spent: const Money(2000),
        funded: const Money(3000),
        total: const Money(5000),
        over: false,
      ));
      // No goal, nothing funded, nothing spent: no bar at all.
      expect(bar(seed, seed.groceries), isNull);
    });

    test('a save-by-date goal fills toward its whole amount', () {
      final seed = _Seed();
      seed.engine.execute(
        SetTarget(
          categoryId: seed.dining,
          target: ByDateTarget(
            amount: const Money(60000),
            date: CivilDate(seed.month.year, seed.month.month, 1).addMonths(6),
          ),
        ),
      );
      seed.assign(seed.dining, 10000);

      expect(bar(seed, seed.dining), (
        spent: Money.zero,
        funded: const Money(10000),
        total: const Money(60000),
        over: false,
      ));
    });
  });
}
