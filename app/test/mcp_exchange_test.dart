import 'package:budget/services.dart';
import 'package:budget/sync.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter_test/flutter_test.dart';

/// A made-up budget with one outflow to Corner Bistro.
Future<(BudgetEngine, String, AppServices)> _seed() async {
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
      startingBalance: const Money(421055),
      asOf: today(),
    ),
  );
  final id =
      (engine.execute(
            CreateTransaction(
              accountId: engine.state.accounts.single.id,
              date: today(),
              amount: const Money(-4820),
              payee: 'Corner Bistro',
              lines: [
                LineInput(
                  amount: const Money(-4820),
                  business: const Personal(),
                ),
              ],
            ),
          ) as Accepted).events.single.payload['transactionId']
          as String;
  final services = AppServices.inMemory();
  await services.prefs.writeSyncBook(
    engine.state.budget!.id,
    const SyncBook(enabled: true),
  );
  return (engine, id, services);
}

void main() {
  test('a sync applies an edit the cloud server queued and says so', () async {
    final (engine, id, services) = await _seed();
    final budgetId = engine.state.budget!.id;
    await syncNow(engine: engine, services: services);

    final listing = await McpFolder(
      drive: services.drive,
      budgetId: budgetId,
      key: await services.keys.keyFor(budgetId),
      codec: const GzipMcpCodec(),
    ).open(create: true);
    await listing!.writeRequest(
      tool: 'update_transaction',
      arguments: {
        'budgetId': budgetId,
        'transactionId': id,
        'memo': 'Team lunch',
      },
      client: 'Claude',
    );

    expect(lastCloudEdits(services), isNull);
    final run = await syncNow(engine: engine, services: services);
    expect(run.sync.error, isNull);
    expect(run.mcp.error, isNull);
    expect(run.mcp.applied, 1);
    // A later sync with nothing queued still knows what this one did, for
    // the sync screen.
    final again = await syncNow(engine: engine, services: services);
    expect(again.mcp.applied, 0);
    expect(lastCloudEdits(services)?.$1.applied, 1);
    expect(run.mcp.published, isTrue);
    expect(
      engine.state.transactions.firstWhere((t) => t.id == id).memo,
      'Team lunch',
    );
    expect(engine.events.last.actor.value, startsWith('mcp:Claude'));

    // The request is gone and a summary names it applied.
    final after = await McpFolder(
      drive: services.drive,
      budgetId: budgetId,
      key: await services.keys.keyFor(budgetId),
      codec: const GzipMcpCodec(),
    ).open();
    expect(after!.pending, isEmpty);
    final index = await after.readIndex();
    final requests = index!['requests']! as List;
    expect((requests.single as Map)['status'], 'applied');
  });

  test('a budget that never used the cloud server gets no summaries', () async {
    final (engine, _, services) = await _seed();
    final run = await syncNow(engine: engine, services: services);
    expect(run.sync.error, isNull);
    expect(run.mcp.published, isFalse);
  });

  test('syncing on open waits until the last sync is a while ago', () async {
    final (engine, _, services) = await _seed();
    expect(await syncIfDue(engine: engine, services: services), isNotNull);
    expect(await syncIfDue(engine: engine, services: services), isNull);
    expect(
      await syncIfDue(
        engine: engine,
        services: services,
        now: DateTime.now().add(const Duration(minutes: 6)),
      ),
      isNotNull,
    );
  });

  test('two syncs at once run one after the other', () async {
    final (engine, _, services) = await _seed();
    final runs = await Future.wait([
      syncNow(engine: engine, services: services),
      syncNow(engine: engine, services: services),
    ]);
    expect(runs.map((run) => run.sync.error), [null, null]);
    expect(runs.first.sync.pushed, greaterThan(0));
    expect(runs.last.sync.pushed, 0);
  });
}
