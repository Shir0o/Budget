import 'package:budget/app.dart';
import 'package:budget/services.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opening the window syncs the open budget on its own, before anyone visits
/// Settings (ticket 12). The Mac runs the same shell as the phone, so this
/// covers both.
void main() {
  testWidgets('opening the app syncs a budget whose sync is on', (
    tester,
  ) async {
    final engine = BudgetEngine(
      log: InMemoryEventLog(),
      deviceId: 'test-device',
      actor: Actor.userMac,
    );
    engine.execute(const CreateBudget(name: 'Home'));
    final budgetId = engine.state.budget!.id;

    final services = AppServices.inMemory();
    await services.prefs.writeSyncBook(budgetId, const SyncBook(enabled: true));

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(BudgetApp(engine: engine, services: services));
    await tester.pumpAndSettle();

    final drive = services.drive as InMemoryDrive;
    expect(drive.uploads, isNotEmpty);
    expect((await services.prefs.readSyncBook(budgetId)).lastSync, isNotNull);
  });

  testWidgets('opening the app writes nothing when sync is off', (
    tester,
  ) async {
    final engine = BudgetEngine(
      log: InMemoryEventLog(),
      deviceId: 'test-device',
      actor: Actor.userMac,
    );
    engine.execute(const CreateBudget(name: 'Home'));

    final services = AppServices.inMemory();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(BudgetApp(engine: engine, services: services));
    await tester.pumpAndSettle();

    expect((services.drive as InMemoryDrive).uploads, isEmpty);
  });

  testWidgets('a local edit syncs after the debounce', (tester) async {
    final engine = BudgetEngine(
      log: InMemoryEventLog(),
      deviceId: 'test-device',
      actor: Actor.userMac,
    );
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(1000),
        asOf: today(),
      ),
    );
    final budgetId = engine.state.budget!.id;
    final services = AppServices.inMemory();
    await services.prefs.writeSyncBook(budgetId, const SyncBook(enabled: true));

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(BudgetApp(engine: engine, services: services));
    await tester.pumpAndSettle();

    final drive = services.drive as InMemoryDrive;
    final before = drive.uploads.length;
    final accountId = engine.state.accounts.single.id;
    expect(
      engine.execute(RenameAccount(accountId: accountId, name: 'Checking 2')),
      isA<Accepted>(),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(drive.uploads.length, greaterThan(before));
  });

  testWidgets('a local edit does not sync when sync is off', (tester) async {
    final engine = BudgetEngine(
      log: InMemoryEventLog(),
      deviceId: 'test-device',
      actor: Actor.userMac,
    );
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(1000),
        asOf: today(),
      ),
    );
    final services = AppServices.inMemory();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(BudgetApp(engine: engine, services: services));
    await tester.pumpAndSettle();

    final accountId = engine.state.accounts.single.id;
    expect(
      engine.execute(RenameAccount(accountId: accountId, name: 'Checking 2')),
      isA<Accepted>(),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect((services.drive as InMemoryDrive).uploads, isEmpty);
  });
}
