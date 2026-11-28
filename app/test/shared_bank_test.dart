import 'package:budget/app.dart';
import 'package:budget/services.dart';
import 'package:budget/sync.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_simplefin/budget_simplefin.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Bank sync runs on the phone; the Mac gets the phone's bank balances
// through the encrypted sync folder, so both show the same badges. Every
// name and amount here is made up.

const _accessUrl = 'https://user:pass@bridge.example/simplefin/access/xyz';

/// A phone and a Mac on one budget, one Drive and one Budget Key.
final class _Pair {
  _Pair() {
    phone.execute(const CreateBudget(name: 'Home'));
    phone.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(421055),
        asOf: today(),
      ),
    );
    macLog.append(phone.events.toList());
  }

  final drive = InMemoryDrive();
  final phone = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'phone-device',
    actor: Actor.userAndroid,
  );
  final macLog = InMemoryEventLog();
  late final mac = BudgetEngine(
    log: macLog,
    deviceId: 'mac-device',
    actor: Actor.userMac,
  );
  late final phoneServices = AppServices(
    keys: InMemoryBudgetKeyStore(),
    prefs: InMemoryDevicePrefs(),
    saver: InMemoryFileSaver(),
    authenticator: FakeAuthenticator(),
    drive: drive,
  );
  late final macServices = AppServices(
    keys: InMemoryBudgetKeyStore(),
    prefs: InMemoryDevicePrefs(),
    saver: InMemoryFileSaver(),
    authenticator: FakeAuthenticator(),
    drive: drive,
  );

  String get budgetId => phone.state.budget!.id;
  String get checking => phone.state.accounts.single.id;

  /// Turns sync on for both devices with the same Budget Key.
  Future<void> pair() async {
    final key = await phoneServices.keys.keyFor(budgetId);
    await macServices.keys.writeKey(budgetId, key);
    for (final services in [phoneServices, macServices]) {
      await services.prefs.writeSyncBook(
        budgetId,
        const SyncBook(enabled: true),
      );
    }
  }

  /// The phone's book after a fetch that saw [cents] at the bank.
  Future<void> phoneFetched(int cents) =>
      phoneServices.prefs.writeSimpleFinBook(
        SimpleFinBook(
          accessUrl: _accessUrl,
          links: [
            LinkedAccount(
              simpleFinId: 'acct-1',
              institution: 'Sample Bank',
              name: 'Everyday Checking ...1234',
              linkedFrom: today().addDays(-30),
              accountId: checking,
              bankBalance: Money(cents),
              balanceDate: today(),
            ),
          ],
        ).fetched(today()),
      );
}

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
  test('the phone shares its bank balances and the Mac keeps them', () async {
    final pair = _Pair();
    await pair.pair();
    await pair.phoneFetched(461055);

    expect(
      (await syncNow(
        engine: pair.phone,
        services: pair.phoneServices,
      )).sync.error,
      isNull,
    );
    expect(
      (await syncNow(engine: pair.mac, services: pair.macServices)).sync.error,
      isNull,
    );

    final onMac = await pair.macServices.prefs.readSharedBankBalances(
      pair.budgetId,
    );
    expect(onMac.lastFetch, today());
    expect(onMac.balances.single.accountId, pair.checking);
    expect(onMac.balances.single.bankBalance, const Money(461055));
    // The Mac never gets the access URL: its own book stays empty.
    expect((await pair.macServices.prefs.readSimpleFinBook()).connected, false);
    // And the phone doesn't read its own share back.
    expect(
      (await pair.phoneServices.prefs.readSharedBankBalances(pair.budgetId))
          .isEmpty,
      isTrue,
    );

    // A second sync with nothing new writes no second file.
    final before = pair.drive.uploads.length;
    await syncNow(engine: pair.phone, services: pair.phoneServices);
    expect(
      pair.drive.uploads
          .skip(before)
          .where((upload) => upload.name == SyncClient.bankBalancesFile),
      isEmpty,
    );

    // The phone disconnects: its share empties and the Mac drops it.
    await pair.phoneServices.prefs.writeSimpleFinBook(const SimpleFinBook());
    await syncNow(engine: pair.phone, services: pair.phoneServices);
    await syncNow(engine: pair.mac, services: pair.macServices);
    expect(
      (await pair.macServices.prefs.readSharedBankBalances(pair.budgetId))
          .isEmpty,
      isTrue,
    );
  });

  testWidgets('the Mac shows the phone’s badge without linking SimpleFIN', (
    tester,
  ) async {
    final pair = _Pair();
    await pair.macServices.prefs.writeSharedBankBalances(
      pair.budgetId,
      SharedBalances(
        balances: [
          SharedBalance(
            accountId: pair.checking,
            bankBalance: const Money(425055),
            date: today(),
          ),
        ],
        lastFetch: today(),
      ),
    );
    await _pump(
      tester,
      BudgetApp(engine: pair.mac, services: pair.macServices),
    );
    await _tap(tester, find.text('Accounts'));
    expect(find.text('Bank differs +40.00'), findsOneWidget);
  });

  testWidgets('linking a second device asks first', (tester) async {
    final pair = _Pair();
    await pair.macServices.prefs.writeSharedBankBalances(
      pair.budgetId,
      SharedBalances(lastFetch: today()),
    );
    await _pump(
      tester,
      BudgetApp(engine: pair.mac, services: pair.macServices),
    );
    await _tap(tester, find.text('Accounts'));
    await _tap(tester, find.byTooltip('Settings'));
    await _tap(tester, find.text('Bank sync'));

    expect(find.byKey(const ValueKey('bank-sync-elsewhere')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('setup-token')),
      'aHR0cHM6Ly9icmlkZ2UuZXhhbXBsZS9zaW1wbGVmaW4vY2xhaW0vYWJjMTIz',
    );
    await _tap(tester, find.byKey(const ValueKey('connect-bank')));
    expect(find.byKey(const ValueKey('bank-second-link')), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    // Nothing was claimed.
    expect((await pair.macServices.prefs.readSimpleFinBook()).connected, false);
  });

  testWidgets('the Mac says bank sync belongs on the phone', (tester) async {
    final pair = _Pair();
    await _pump(
      tester,
      BudgetApp(engine: pair.mac, services: pair.macServices),
    );
    await _tap(tester, find.text('Accounts'));
    await _tap(tester, find.byTooltip('Settings'));
    await _tap(tester, find.text('Bank sync'));
    expect(find.byKey(const ValueKey('bank-sync-mac-note')), findsOneWidget);
  });
}
