import 'package:budget/app.dart';
import 'package:budget/screens/review_screen.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// A synthetic budget: Checking, Dining out and Groceries, an earlier
/// Reviewed Corner Bistro meal, and two lines bank sync filled in that
/// still need Review.
final class _Seed {
  _Seed() {
    final person = _engine(Actor.userAndroid);
    person.execute(const CreateBudget(name: 'Home'));
    person.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(50000),
        asOf: today(),
      ),
    );
    final group =
        (person.execute(
              const CreateCategoryGroup(name: 'Everyday'),
            ) as Accepted).events.single.payload['categoryGroupId']
            as String;
    for (final name in ['Dining out', 'Groceries']) {
      person.execute(CreateCategory(groupId: group, name: name));
    }
    final checking = state.accounts.single.id;
    final week = CivilDate.fromDateTime(
      DateTime.now().subtract(const Duration(days: 7)),
    );
    person.execute(
      CreateTransaction(
        accountId: checking,
        date: week,
        amount: const Money(-3100),
        payee: 'Corner Bistro',
        lines: [
          LineInput(
            amount: const Money(-3100),
            category: categoryId('Dining out'),
            business: const Business('Meals'),
          ),
        ],
      ),
    );
    final bank = _engine(const Actor.fromValue('bank-sync'));
    for (final (payee, cents) in [
      ('Paper & Co.', 8640),
      ('Corner Bistro', 4820),
    ]) {
      bank.execute(
        CreateTransaction(
          accountId: checking,
          date: today(),
          amount: Money(-cents),
          payee: payee,
          lines: [LineInput(amount: Money(-cents))],
        ),
      );
    }
  }

  final log = InMemoryEventLog();

  BudgetEngine _engine(Actor actor) =>
      BudgetEngine(log: log, deviceId: 'test-device', actor: actor);

  Widget app() => BudgetApp(engine: _engine(Actor.userAndroid));

  BudgetState get state => BudgetState.replay(log.readAll());

  String categoryId(String name) =>
      state.categories.firstWhere((c) => c.name == name).id;

  TransactionLine line(String payee, int cents) => state.transactions
      .firstWhere((t) => t.payee == payee && t.amount == Money(-cents))
      .lines
      .single;
}

Future<void> _pump(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(app);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

VoidCallback? _markReviewed(WidgetTester tester) => tester
    .widget<FilledButton>(find.widgetWithText(FilledButton, 'Mark reviewed'))
    .onPressed;

String _badge(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('Review-badge')),
        matching: find.byType(Text),
      ),
    )
    .data!;

void main() {
  testWidgets('the hint fills the fields and only Mark reviewed reviews', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());

    // The badge matches the queue.
    expect(seed.state.reviewQueue, hasLength(2));
    expect(_badge(tester), '2');

    await _tap(tester, find.text('Review'));
    expect(find.text('Corner Bistro'), findsOneWidget);
    expect(find.text('Paper & Co.'), findsOneWidget); // Up next
    expect(_markReviewed(tester), isNull);
    expect(find.text('Pick a category to finish this line'), findsOneWidget);

    await _tap(tester, find.text('Last time: Dining out · Business (Meals)'));
    // The hint applied nothing to the budget yet.
    expect(seed.line('Corner Bistro', 4820).reviewed, isFalse);
    expect(seed.line('Corner Bistro', 4820).category, isNull);
    expect(find.text('Dining out'), findsOneWidget);
    expect(find.text('Meals: 50% deductible · \$24.10'), findsOneWidget);
    expect(_markReviewed(tester), isNotNull);

    await _tap(tester, find.text('Mark reviewed'));
    final line = seed.line('Corner Bistro', 4820);
    expect(line.reviewed, isTrue);
    expect(line.category, seed.categoryId('Dining out'));
    expect(line.business, const Business('Meals'));
    expect(_badge(tester), '1');
    expect(find.text('Paper & Co.'), findsOneWidget);
  });

  testWidgets('Skip and Up next move through the queue without reviewing', (
    tester,
  ) async {
    final seed = _Seed();
    final corner = seed.state.transactions.firstWhere(
      (t) => t.payee == 'Corner Bistro' && t.amount == const Money(-4820),
    );
    final paper = seed.state.transactions.firstWhere(
      (t) => t.payee == 'Paper & Co.' && t.amount == const Money(-8640),
    );
    String key(Transaction t) => '${t.id}/${t.lines.single.id}';

    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));

    // The first line is the open card; the next one is tappable Up next.
    expect(
      find.byKey(ValueKey('review-current-${key(corner)}')),
      findsOneWidget,
    );
    await _tap(tester, find.byKey(ValueKey('review-up-next-${key(paper)}')));
    expect(
      find.byKey(ValueKey('review-current-${key(paper)}')),
      findsOneWidget,
    );

    // Skip moves to the next line, wrapping back to the skipped one.
    await _tap(tester, find.byKey(const ValueKey('review-skip')));
    expect(
      find.byKey(ValueKey('review-current-${key(corner)}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('review-up-next-${key(paper)}')),
      findsOneWidget,
    );

    // Neither line was reviewed or dismissed.
    expect(seed.state.reviewQueue, hasLength(2));
    expect(seed.line('Corner Bistro', 4820).reviewed, isFalse);
    expect(seed.line('Paper & Co.', 8640).reviewed, isFalse);
    expect(_badge(tester), '2');
  });

  testWidgets('Split divides a transaction and leaves its lines in Review', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));

    await _tap(tester, find.byKey(const ValueKey('review-split')));
    await _tap(tester, find.text('Uncategorized'));
    await tester.enterText(find.byKey(const ValueKey('line-amount')), '28.20');
    await _tap(tester, find.text('Done'));
    expect(find.text('Left to split 20.00'), findsOneWidget);

    await _tap(tester, find.text('Add line'));
    await _tap(tester, find.text('Done'));
    expect(find.text('Left to split 0.00'), findsOneWidget);
    await _tap(tester, find.text('Save'));

    final transaction = seed.state.transactions.firstWhere(
      (t) => t.payee == 'Corner Bistro' && t.amount == const Money(-4820),
    );
    expect(transaction.lines, hasLength(2));
    expect(
      transaction.lines.map((line) => line.amount.cents),
      unorderedEquals([-2820, -2000]),
    );
    expect(transaction.lines.every((line) => !line.reviewed), isTrue);
    expect(
      seed.state.reviewQueue.where(
        (item) => item.transaction.id == transaction.id,
      ),
      hasLength(2),
    );
  });

  testWidgets('Split save reloads the values saved on the current line', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));
    await _tap(tester, find.text('Last time: Dining out · Business (Meals)'));

    await _tap(tester, find.byKey(const ValueKey('review-split')));
    await _tap(tester, find.text('Uncategorized'));
    await tester.enterText(find.byKey(const ValueKey('line-amount')), '28.20');
    await _tap(tester, find.byKey(const ValueKey('line-category')));
    await _tap(
      tester,
      find.byKey(ValueKey('pick-${seed.categoryId('Groceries')}')),
    );
    await _tap(tester, find.text('Done'));
    await _tap(tester, find.text('Add line'));
    await _tap(tester, find.text('Done'));
    await _tap(tester, find.text('Save'));

    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Dining out'), findsNothing);
    expect(
      find.text('Choose Personal or Business to finish this line'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Personal'));
    await _tap(tester, find.text('Mark reviewed'));

    final line = seed.state.transactions
        .firstWhere(
          (t) => t.payee == 'Corner Bistro' && t.amount == const Money(-4820),
        )
        .lines
        .firstWhere((line) => line.amount == const Money(-2820));
    expect(line.reviewed, isTrue);
    expect(line.category, seed.categoryId('Groceries'));
    expect(line.business, const Personal());
  });

  testWidgets('the memo field saves a note with Mark reviewed', (tester) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));

    final memo = find.byKey(const ValueKey('review-memo'));
    await tester.ensureVisible(memo);
    await tester.enterText(memo, 'Dinner with a client');
    await _tap(tester, find.text('Last time: Dining out · Business (Meals)'));
    await _tap(tester, find.text('Mark reviewed'));

    final transaction = seed.state.transactions.firstWhere(
      (t) => t.payee == 'Corner Bistro' && t.amount == const Money(-4820),
    );
    expect(transaction.memo, 'Dinner with a client');
    expect(transaction.lines.single.reviewed, isTrue);
  });

  testWidgets('the memo field starts with a suggested memo', (tester) async {
    final seed = _Seed();
    final line = seed.line('Corner Bistro', 4820);
    final transactionId = seed.state.transactions
        .firstWhere((t) => t.lines.single.id == line.id)
        .id;
    BudgetEngine(
      log: seed.log,
      deviceId: 'test-device',
      actor: const Actor.fromValue('mcp:Claude'),
    ).execute(
      SuggestReview(
        transactionId: transactionId,
        lineId: line.id,
        memo: 'Lunch meeting',
      ),
    );
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('review-memo')),
    );
    expect(field.controller!.text, 'Lunch meeting');
  });

  testWidgets('a gift line needs a recipient before Mark reviewed', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));

    await _tap(tester, find.byKey(const ValueKey('review-category')));
    await _tap(tester, find.text('Groceries').last);
    expect(
      find.text('Choose Personal or Business to finish this line'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Business'));
    expect(
      find.text('Choose a Business Tag to finish this line'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Gifts'));
    expect(
      find.text('Add who received the gift to finish this line'),
      findsOneWidget,
    );
    expect(_markReviewed(tester), isNull);

    await tester.enterText(
      find.byKey(const ValueKey('review-recipient')),
      'Dana',
    );
    await tester.pump();
    await _tap(tester, find.text('Mark reviewed'));

    final line = seed.line('Corner Bistro', 4820);
    expect(line.reviewed, isTrue);
    expect(line.recipient, 'Dana');
  });

  testWidgets('shows All caught up when nothing is left', (tester) async {
    final seed = _Seed();
    final engine = BudgetEngine(
      log: seed.log,
      deviceId: 'test-device',
      actor: Actor.userAndroid,
    );
    for (final item in engine.state.reviewQueue) {
      engine.execute(
        ReviewLine(
          transactionId: item.transaction.id,
          lineId: item.line.id,
          category: seed.categoryId('Groceries'),
          business: const Personal(),
        ),
      );
    }
    await _pump(tester, seed.app());

    expect(find.byKey(const ValueKey('Review-badge')), findsNothing);
    await _tap(tester, find.text('Review'));
    expect(find.text('All caught up'), findsOneWidget);
  });

  testWidgets('the Review tab is a button a screen reader can tap', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final seed = _Seed();
    await _pump(tester, seed.app());

    final review = find.semantics.byLabel('Review, 2 to review');
    final data = review.evaluate().single.getSemanticsData();
    expect(data.hasFlag(SemanticsFlag.isButton), isTrue);
    expect(data.hasFlag(SemanticsFlag.isSelected), isFalse);
    expect(data.hasAction(SemanticsAction.tap), isTrue);

    // Activating the node, as VoiceOver does, opens Review and marks the tab
    // selected.
    tester.semantics.tap(review);
    await tester.pumpAndSettle();
    expect(find.byType(ReviewScreen), findsOneWidget);
    expect(
      find.semantics
          .byLabel('Review, 2 to review')
          .evaluate()
          .single
          .getSemanticsData()
          .hasFlag(SemanticsFlag.isSelected),
      isTrue,
    );
    handle.dispose();
  });

  testWidgets('the Personal/Business segments are buttons a screen reader can '
      'tap', (tester) async {
    final handle = tester.ensureSemantics();
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));
    await _tap(tester, find.byKey(const ValueKey('review-category')));
    // Giving the line a category leaves Personal/Business as the next need.
    await _tap(tester, find.text('Groceries').last);

    SemanticsData segment(String label) =>
        find.semantics.byLabel(label).evaluate().single.getSemanticsData();

    expect(segment('Personal').hasFlag(SemanticsFlag.isButton), isTrue);
    expect(segment('Personal').hasFlag(SemanticsFlag.isSelected), isFalse);
    expect(segment('Personal').hasAction(SemanticsAction.tap), isTrue);
    expect(segment('Business').hasAction(SemanticsAction.tap), isTrue);

    // Activating Business from the semantics tree selects it and moves the
    // form on to its tag, as a tap does.
    tester.semantics.tap(find.semantics.byLabel('Business'));
    await tester.pumpAndSettle();
    expect(segment('Business').hasFlag(SemanticsFlag.isSelected), isTrue);
    expect(segment('Personal').hasFlag(SemanticsFlag.isSelected), isFalse);
    expect(
      find.text('Choose a Business Tag to finish this line'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('the hint chip is a 48 px target with ink above its pill', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));

    final ink = find
        .ancestor(
          of: find.text('Last time: Dining out · Business (Meals)'),
          matching: find.byType(InkWell),
        )
        .first;
    // The target is at least 48 px even when a longer hint makes the pill
    // itself taller than 44.
    expect(tester.getSize(ink).height, greaterThanOrEqualTo(48));
    // The ink paints on a transparent Material above the pill's own fill,
    // so a tap or a focus is visible.
    expect(
      tester
          .widget<Material>(
            find.ancestor(of: ink, matching: find.byType(Material)).first,
          )
          .color,
      Colors.transparent,
    );

    // The top edge of the target, above the pill, still fills the fields.
    final rect = tester.getRect(ink);
    await tester.tapAt(Offset(rect.center.dx, rect.top + 1));
    await tester.pumpAndSettle();
    expect(find.text('Dining out'), findsOneWidget);
    expect(_markReviewed(tester), isNotNull);
  });

  testWidgets('a possible bank match row paints its ink above the card', (
    tester,
  ) async {
    final seed = _Seed();
    BudgetEngine(
      log: seed.log,
      deviceId: 'test-device',
      actor: const Actor.fromValue('bank-sync'),
    ).execute(
      ImportBankTransactions(
        entries: [
          BankEntry(
            accountId: seed.state.accounts.single.id,
            bankId: 'bank-1',
            date: today().addDays(-7),
            amount: const Money(-3100),
            description: 'Corner Bistro',
          ),
        ],
      ),
    );
    expect(seed.state.proposedMatches, hasLength(1));

    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));

    final row = find.byKey(const ValueKey('review-possible-matches'));
    expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
    // The card paints its own fill, so the row's ink needs a transparent
    // Material above it.
    expect(
      tester
          .widget<Material>(
            find.ancestor(of: row, matching: find.byType(Material)).first,
          )
          .color,
      Colors.transparent,
    );

    await _tap(tester, row);
    expect(find.text('Possible match'), findsOneWidget);
  });

  testWidgets('the category picker border is the palette outline', (
    tester,
  ) async {
    final seed = _Seed();
    await _pump(tester, seed.app());
    await _tap(tester, find.text('Review'));
    await _tap(tester, find.byKey(const ValueKey('review-category')));
    await _tap(tester, find.text('Groceries').last);

    final button = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('review-category')),
    );
    // The theme's `outline`, not the lighter `fieldBorder`.
    expect(
      button.style?.side?.resolve(<WidgetState>{}),
      const BorderSide(color: Color(0xFF8C928A)),
    );
  });
}
