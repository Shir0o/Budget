import 'package:budget_core/budget_core.dart';
import 'package:budget_simplefin/budget_simplefin.dart';
import 'package:test/test.dart';

final _today = CivilDate(2026, 3, 10);

BudgetState _budget(int cents) {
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
      startingBalance: Money(cents),
      asOf: _today,
    ),
  );
  return engine.state;
}

LinkedAccount _link(String accountId, {int? cents, CivilDate? date}) =>
    LinkedAccount(
      simpleFinId: 'sf-1',
      institution: 'Sample Bank',
      name: 'Checking 0000',
      linkedFrom: _today,
      accountId: accountId,
      bankBalance: cents == null ? null : Money(cents),
      balanceDate: date,
    );

void main() {
  test('shares balances and the last fetch, never the access URL', () {
    final book = SimpleFinBook(
      accessUrl: 'https://user:secret@bridge.example/simplefin',
      links: [
        _link('acct-1', cents: 12345, date: _today),
        _link('acct-2'),
      ],
    ).fetched(_today);
    final shared = SharedBalances.fromBook(book);
    final json = shared.toJson();
    expect(json.toString(), isNot(contains('secret')));
    expect(json.toString(), isNot(contains('Checking 0000')));
    final restored = SharedBalances.fromJson(json);
    expect(restored.lastFetch, _today);
    expect(restored.balances.single.accountId, 'acct-1');
    expect(restored.balances.single.bankBalance, const Money(12345));
  });

  test('a device without SimpleFIN shares nothing', () {
    expect(SharedBalances.fromBook(const SimpleFinBook()).isEmpty, isTrue);
  });

  test('merging keeps the newest balance for each account', () {
    final older = SharedBalances(
      balances: [
        SharedBalance(
          accountId: 'acct-1',
          bankBalance: const Money(100),
          date: _today.addDays(-2),
        ),
      ],
      lastFetch: _today.addDays(-2),
    );
    final newer = SharedBalances(
      balances: [
        SharedBalance(
          accountId: 'acct-1',
          bankBalance: const Money(200),
          date: _today,
        ),
      ],
      lastFetch: _today,
    );
    final merged = SharedBalances.merge([newer, older]);
    expect(merged.balances.single.bankBalance, const Money(200));
    expect(merged.lastFetch, _today);
  });

  test('a shared balance shows the same badge without a link here', () {
    final state = _budget(40000);
    final id = state.accounts.single.id;
    final shared = SharedBalances(
      balances: [
        SharedBalance(
          accountId: id,
          bankBalance: const Money(100000),
          date: _today,
        ),
      ],
      lastFetch: _today,
    );
    final found = bankDiscrepancies(state, const SimpleFinBook(), shared);
    expect(found[id]!.difference, const Money(60000));
    expect(latestBankFetch(const SimpleFinBook(), shared), _today);
  });

  test('this device’s own newer fetch wins over a shared balance', () {
    final state = _budget(40000);
    final id = state.accounts.single.id;
    final book = SimpleFinBook(links: [_link(id, cents: 40000, date: _today)]);
    final shared = SharedBalances(
      balances: [
        SharedBalance(
          accountId: id,
          bankBalance: const Money(100000),
          date: _today.addDays(-1),
        ),
      ],
    );
    expect(bankDiscrepancies(state, book, shared), isEmpty);
  });
}
