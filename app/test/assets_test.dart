import 'package:budget/screens/asset_detail_screen.dart';
import 'package:budget/screens/assets_screen.dart';
import 'package:budget/services.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _nov1 = CivilDate(2026, 11, 1);

BudgetEngine _engine() {
  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'device-a',
    actor: Actor.userAndroid,
  );
  engine.execute(const CreateBudget(name: 'Home'));
  engine.execute(
    AddAccount(
      name: 'Checking',
      type: AccountType.checking,
      startingBalance: Money.zero,
      asOf: _nov1,
    ),
  );
  engine.execute(CreateCategoryGroup(name: 'Gear'));
  engine.execute(
    CreateCategory(
      groupId: engine.state.categoryGroups.single.id,
      name: 'Replacement',
    ),
  );
  return engine;
}

Widget _app(BudgetEngine engine, Widget home) {
  final services = AppServices.inMemory();
  return MaterialApp(
    builder: (context, child) =>
        AppServicesScope(services: services, child: child!),
    home: home,
  );
}

void main() {
  testWidgets('card logs a use with one tap', (tester) async {
    final engine = _engine();
    final created = engine.execute(
      CreateAsset(
        name: 'Camera',
        acquiredDate: _nov1,
        initialCost: const Money(100000),
      ),
    ) as Accepted;
    final assetId = created.events.single.payload['assetId'] as String;

    await tester.pumpWidget(_app(engine, AssetsScreen(engine: engine)));
    await tester.pumpAndSettle();

    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('\$1,000.00'), findsWidgets);
    await tester.tap(find.byKey(ValueKey('asset-use-$assetId')));
    await tester.pumpAndSettle();

    expect(engine.state.usesForAsset(assetId), hasLength(1));
    expect(find.text('1 use logged'), findsOneWidget);
  });

  testWidgets('creates an asset from the Add asset form', (tester) async {
    final engine = _engine();
    await tester.pumpWidget(_app(engine, AssetsScreen(engine: engine)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add-asset')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('asset-name')),
      'Winter boots',
    );
    await tester.enterText(find.byKey(const ValueKey('asset-cost')), '180.00');
    await tester.enterText(find.byKey(const ValueKey('asset-lifespan')), '730');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('save-asset')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-asset')));
    await tester.pumpAndSettle();

    final asset = engine.state.assets.single;
    expect(asset.name, 'Winter boots');
    expect(asset.initialCost, const Money(18000));
    expect(asset.expectedLifespanDays, 730);
    expect(find.text('Winter boots'), findsOneWidget);
  });

  testWidgets('detail creates an explicit Replacement Target', (tester) async {
    final engine = _engine();
    final created = engine.execute(
      CreateAsset(
        name: 'Laptop',
        acquiredDate: _nov1,
        initialCost: const Money(200000),
      ),
    ) as Accepted;
    final assetId = created.events.single.payload['assetId'] as String;

    await tester.pumpWidget(
      _app(engine, AssetDetailScreen(engine: engine, assetId: assetId)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cost of ownership'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('asset-replacement')));
    await tester.pumpAndSettle();
    expect(find.text('Create Replacement Target'), findsOneWidget);
    await tester.tap(find.text('Create Target'));
    await tester.pumpAndSettle();

    final category = engine.state.categories.single;
    expect(
      engine.state.asset(assetId)!.replacementTargetCategoryId,
      category.id,
    );
    expect(
      engine.state.targetHolding(category.id, CalendarMonth(2026, 11)),
      isNotNull,
    );
  });
}
