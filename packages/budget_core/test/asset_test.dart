import 'package:budget_core/budget_core.dart';
import 'package:test/test.dart';

final _nov1 = CivilDate(2026, 11, 1);
final _nov11 = CivilDate(2026, 11, 11);
final _nov = CalendarMonth(2026, 11);

BudgetEngine _engine() => BudgetEngine(
  log: InMemoryEventLog(),
  deviceId: 'device-a',
  actor: Actor.userAndroid,
);

List<Event> _accepted(CommandResult result) {
  expect(result, isA<Accepted>());
  return (result as Accepted).events;
}

Rejection _rejected(CommandResult result) {
  expect(result, isA<Rejected>());
  return (result as Rejected).reason;
}

BudgetEngine _budget() {
  final engine = _engine();
  _accepted(engine.execute(const CreateBudget(name: 'Home')));
  _accepted(
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: Money.zero,
        asOf: _nov1,
      ),
    ),
  );
  return engine;
}

void main() {
  test('creates an asset and computes time and use metrics', () {
    final engine = _budget();
    final before = engine.state.readyToAssign(_nov);
    final created = _accepted(
      engine.execute(
        CreateAsset(
          name: 'Camera',
          acquiredDate: _nov1,
          initialCost: const Money(100000),
          expectedLifespanDays: 100,
          memo: 'Trip camera',
        ),
      ),
    );

    expect(created.single.type, EventType.assetCreated);
    expect(engine.state.readyToAssign(_nov), before);
    final asset = engine.state.assets.single;
    expect(asset.name, 'Camera');

    _accepted(
      engine.execute(LogAssetUse(assetId: asset.id, note: 'Client shoot')),
    );
    _accepted(engine.execute(LogAssetUse(assetId: asset.id)));

    final metrics = engine.state.metricsFor(asset, today: _nov11);
    expect(metrics.totalCost, const Money(100000));
    expect(metrics.netCost, const Money(100000));
    expect(metrics.daysActive, 11);
    expect(metrics.totalUses, 2);
    expect(metrics.costPerUse, const Money(50000));
    expect(metrics.lifespanProgress, 11);
    expect(engine.state.usesForAsset(asset.id), hasLength(2));
  });

  test('links an upgrade line, sells, and stops logging uses', () {
    final engine = _budget();
    final asset = engine.state.assets;
    final added = _accepted(
      engine.execute(
        CreateAsset(
          name: 'Laptop',
          acquiredDate: _nov1,
          initialCost: const Money(200000),
        ),
      ),
    );
    final assetId = added.single.payload['assetId'] as String;
    expect(asset, isEmpty);

    final transaction = _accepted(
      engine.execute(
        CreateTransaction(
          accountId: engine.state.accounts.single.id,
          date: _nov1,
          amount: const Money(-50000),
          lines: const [
            LineInput(amount: Money(-50000), memo: 'Battery replacement'),
          ],
          payee: 'Repair shop',
        ),
      ),
    );
    final lineId =
        (transaction.single.payload['lines'] as List)
                .cast<Map>()
                .single['lineId']
            as String;
    _accepted(
      engine.execute(
        LinkAssetCost(assetId: assetId, transactionLineId: lineId),
      ),
    );

    var current = engine.state.asset(assetId)!;
    expect(current.linkedTransactionLineIds, {lineId});
    expect(engine.state.linkedCost(assetId), const Money(50000));
    expect(
      engine.state.metricsFor(current, today: _nov11).totalCost,
      const Money(250000),
    );

    _accepted(
      engine.execute(
        SellAsset(
          assetId: assetId,
          date: _nov11,
          proceeds: const Money(100000),
        ),
      ),
    );
    current = engine.state.asset(assetId)!;
    expect(current.status, AssetStatus.sold);
    expect(
      engine.state.metricsFor(current, today: _nov11).netCost,
      const Money(150000),
    );
    expect(
      _rejected(engine.execute(LogAssetUse(assetId: assetId))),
      Rejection.assetNotActive,
    );
  });

  test('a use can be undone in Change History', () {
    final engine = _budget();
    final created = _accepted(
      engine.execute(
        CreateAsset(
          name: 'Boots',
          acquiredDate: _nov1,
          initialCost: const Money(12000),
        ),
      ),
    );
    final assetId = created.single.payload['assetId'] as String;
    final use = _accepted(engine.execute(LogAssetUse(assetId: assetId)));
    expect(engine.state.usesForAsset(assetId), hasLength(1));

    _accepted(engine.execute(RevertGroup(groupId: use.single.groupId)));

    expect(engine.state.usesForAsset(assetId), isEmpty);
    expect(engine.state.asset(assetId), isNotNull);
  });

  test('deleting an asset can be reverted', () {
    final engine = _budget();
    final created = _accepted(
      engine.execute(
        CreateAsset(
          name: 'Desk',
          acquiredDate: _nov1,
          initialCost: const Money(40000),
        ),
      ),
    );
    final assetId = created.single.payload['assetId'] as String;
    final deleted = _accepted(engine.execute(DeleteAsset(assetId: assetId)));

    expect(engine.state.asset(assetId), isNull);
    _accepted(engine.execute(RevertGroup(groupId: deleted.single.groupId)));

    expect(engine.state.asset(assetId)?.name, 'Desk');
    expect(
      engine.history.entries().first.summary,
      contains('Undid “Deleted asset Desk”'),
    );
  });

  test('rejects a negative cost and a non-positive lifespan', () {
    final engine = _budget();
    expect(
      _rejected(
        engine.execute(
          CreateAsset(
            name: 'Bad',
            acquiredDate: _nov1,
            initialCost: const Money(-1),
          ),
        ),
      ),
      Rejection.assetAmountMustBeNonNegative,
    );
    expect(
      _rejected(
        engine.execute(
          CreateAsset(
            name: 'Bad',
            acquiredDate: _nov1,
            initialCost: Money.zero,
            expectedLifespanDays: 0,
          ),
        ),
      ),
      Rejection.assetDateOrLifespanInvalid,
    );
  });
}
