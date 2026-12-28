import 'dart:async';
import 'dart:typed_data';

import 'package:budget/app.dart';
import 'package:budget/services.dart';
import 'package:budget/widgets.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A synthetic budget: Home, Checking at 4,210.55, and Groceries in
/// Everyday.
final class _Seed {
  _Seed() {
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(421055),
        asOf: today(),
      ),
    );
    final group =
        (engine.execute(
              const CreateCategoryGroup(name: 'Everyday'),
            ) as Accepted).events.single.payload['categoryGroupId']
            as String;
    groceries =
        (engine.execute(
              CreateCategory(groupId: group, name: 'Groceries'),
            ) as Accepted).events.single.payload['categoryId']
            as String;
  }

  final log = InMemoryEventLog();
  late final engine = BudgetEngine(
    log: log,
    deviceId: 'test-device',
    actor: Actor.userAndroid,
  );
  late final String groceries;

  /// An outflow to Corner Bistro, returning its id.
  String spend() =>
      (engine.execute(
            CreateTransaction(
              accountId: engine.state.accounts.single.id,
              date: today(),
              amount: const Money(-4820),
              payee: 'Corner Bistro',
              lines: [
                LineInput(
                  amount: const Money(-4820),
                  category: groceries,
                  business: const Personal(),
                ),
              ],
            ),
          ) as Accepted).events.single.payload['transactionId']
          as String;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openSync(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('Settings'));
  await _tap(tester, find.text('Encrypted sync'));
}

/// One hand-written Event, as the other device wrote it.
Event _fromPhone(String type, Map<String, Object?> payload, int wallMs) =>
    Event(
      id: 'phone-$wallMs-$type',
      budgetId: 'phone-budget',
      deviceId: 'phone',
      hlc: Hlc(wallMs, 0, 'phone'),
      actor: const Actor.fromValue('user@android'),
      groupId: 'phone-$wallMs',
      type: type,
      payload: payload,
    );

void main() {
  testWidgets('Turn on sync writes sealed files and then shows the state', (
    tester,
  ) async {
    final seed = _Seed();
    seed.spend();
    final services = AppServices.inMemory();
    await tester.pumpWidget(BudgetApp(engine: seed.engine, services: services));

    await _openSync(tester);
    expect(find.text('Turn on sync'), findsWidgets);
    expect(find.text('Sync now'), findsNothing);

    await _tap(tester, find.byKey(const ValueKey('turn-on-sync')));

    // The phrase is shown once now, before anything else (ticket 12).
    expect(find.text('Recovery phrase'), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-words')), findsOneWidget);
    final shown = [
      for (final element
          in find
              .descendant(
                of: find.byKey(const ValueKey('recovery-words')),
                matching: find.byType(Text),
              )
              .evaluate())
        (element.widget as Text).data!,
    ].where((text) => !RegExp(r'^\d+$').hasMatch(text)).toList();
    expect(shown, hasLength(24));
    expect(
      (await RecoveryPhrase.parse(shown)).key.toHex(),
      (await services.keys.keyFor(seed.engine.state.budget!.id)).toHex(),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    // The screen switched to the on state and synced once.
    expect(find.text('Sync now'), findsOneWidget);
    expect(find.text('This device only'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('from this one'),
      120,
      scrollable: find.byType(Scrollable),
    );
    expect(find.textContaining('from this one'), findsOneWidget);

    // Every file went into this device's folder, named by an id only.
    final drive = services.drive as InMemoryDrive;
    expect(drive.uploads, isNotEmpty);
    for (final upload in drive.uploads) {
      expect(
        upload.name == DeviceManifest.fileName ||
            upload.name.startsWith('seg-'),
        isTrue,
        reason: '${upload.name} should reveal only an id',
      );
    }
    final book = await services.prefs.readSyncBook(
      seed.engine.state.budget!.id,
    );
    expect(book.enabled, isTrue);

    // Settings shows it on.
    await _tap(tester, find.byTooltip('Back'));
    expect(find.text('On'), findsOneWidget);
  });

  testWidgets('the sync note qualifies the Cloud MCP Worker key copy', (
    tester,
  ) async {
    final seed = _Seed();
    await tester.pumpWidget(BudgetApp(engine: seed.engine));
    await _openSync(tester);

    expect(find.textContaining('Cloud MCP Worker'), findsWidgets);
  });

  testWidgets('turning sync off stops this device and leaves the budget', (
    tester,
  ) async {
    final seed = _Seed();
    final services = AppServices.inMemory();
    await tester.pumpWidget(BudgetApp(engine: seed.engine, services: services));
    await _openSync(tester);
    await _tap(tester, find.byKey(const ValueKey('turn-on-sync')));
    await tester.pageBack();
    await tester.pumpAndSettle();

    await _tap(tester, find.byKey(const ValueKey('turn-off-sync')));
    await _tap(tester, find.text('Turn off'));

    expect(find.text('Turn on sync'), findsWidgets);
    expect(find.text('Sync is off on this device.'), findsOneWidget);
    expect(seed.engine.state.budget, isNotNull);
    final book = await services.prefs.readSyncBook(
      seed.engine.state.budget!.id,
    );
    expect(book.enabled, isFalse);
  });

  testWidgets('a merge that breaks an invariant is a Review item', (
    tester,
  ) async {
    final seed = _Seed();
    seed.engine.merge([
      _fromPhone(EventType.transactionCreated, {
        'transactionId': 'broken-split',
        'accountId': seed.engine.state.accounts.single.id,
        'date': '2026-11-12',
        'payee': 'Hardware',
        'amountCents': -3000,
        'lines': [
          {'lineId': 'line-1', 'amountCents': -2000, 'category': null},
        ],
      }, DateTime.now().millisecondsSinceEpoch + 1000),
    ]);
    await tester.pumpWidget(BudgetApp(engine: seed.engine));

    await _tap(tester, find.text('Review'));
    expect(
      find.byKey(const ValueKey('review-needs-attention')),
      findsOneWidget,
    );
    expect(find.text('Needs attention'), findsOneWidget);
    expect(
      find.text('The lines of “Hardware” don’t add up to its amount.'),
      findsOneWidget,
    );
    // The transaction itself is kept, not dropped.
    expect(seed.engine.state.transaction('broken-split'), isNotNull);
  });

  testWidgets('History says a losing value was overwritten by sync', (
    tester,
  ) async {
    final seed = _Seed();
    final id = seed.spend();
    seed.engine.execute(EditTransaction(transactionId: id, payee: 'Bistro'));
    seed.engine.merge([
      _fromPhone(EventType.transactionFieldsSet, {
        'transactionId': id,
        'fields': {'payee': 'Cafe Bistro'},
      }, DateTime.now().millisecondsSinceEpoch + 1000),
    ]);
    await tester.pumpWidget(BudgetApp(engine: seed.engine));

    await _tap(tester, find.text('History'));
    expect(find.textContaining('overwritten by sync'), findsOneWidget);
    expect(find.textContaining('Cafe Bistro'), findsWidgets);
    expect(seed.engine.state.transaction(id)!.payee, 'Cafe Bistro');
  });

  testWidgets('the device list marks this device and can disconnect another', (
    tester,
  ) async {
    final seed = _Seed();
    final services = AppServices.inMemory();
    final budgetId = seed.engine.state.budget!.id;
    // Another device's folder, as the Mac would have left it.
    await SyncClient(drive: services.drive).push(
      budgetId: budgetId,
      deviceId: 'mac-device',
      events: const [],
      afterSeq: 0,
      eventCount: 0,
      key: await services.keys.keyFor(budgetId),
      platform: 'mac',
    );

    await tester.pumpWidget(BudgetApp(engine: seed.engine, services: services));
    await _openSync(tester);
    await _tap(tester, find.byKey(const ValueKey('turn-on-sync')));
    await tester.pageBack();
    await tester.pumpAndSettle();

    // This Android is listed first and marked; the Mac is a row of its own.
    expect(find.text('This Android'), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Mac'), findsOneWidget);
    expect(find.text('2 devices'), findsOneWidget);

    await _tap(tester, find.byKey(const ValueKey('disconnect-mac-device')));
    expect(find.text('Disconnect the Mac?'), findsOneWidget);
    await _tap(tester, find.text('Disconnect'));

    // The row and its folder are gone; this device stays.
    expect(find.text('Mac'), findsNothing);
    expect(find.text('This Android'), findsOneWidget);
    expect(find.text('This device only'), findsOneWidget);
    expect(
      (services.drive as InMemoryDrive).folderAt([budgetId, 'mac-device']),
      isNull,
    );
    await tester.scrollUntilVisible(
      find.textContaining('is disconnected'),
      200,
      scrollable: find.byType(Scrollable),
    );
    expect(
      find.text('The Mac is disconnected. Its changes stay in the budget.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'opening Encrypted sync lists Drive devices before sync finishes',
    (tester) async {
      final seed = _Seed();
      seed.spend();
      final inner = InMemoryDrive();
      final drive = _BlockingUploadDrive(inner);
      final services = AppServices(
        keys: InMemoryBudgetKeyStore(),
        prefs: InMemoryDevicePrefs(),
        saver: InMemoryFileSaver(),
        authenticator: FakeAuthenticator(),
        drive: drive,
      );
      final budgetId = seed.engine.state.budget!.id;
      await tester.pumpWidget(
        BudgetApp(engine: seed.engine, services: services),
      );
      await _openSync(tester);
      await _tap(tester, find.byKey(const ValueKey('turn-on-sync')));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Another device syncs after this one, and this device has a new change,
      // so the next automatic sync stops on its first upload.
      await SyncClient(drive: inner).push(
        budgetId: budgetId,
        deviceId: 'mac-device',
        events: const [],
        afterSeq: 0,
        eventCount: 0,
        key: await services.keys.keyFor(budgetId),
        platform: 'mac',
      );
      seed.spend();
      drive.block = true;

      await tester.tap(find.text('Encrypted sync'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Devices come from Drive before the auto-sync waits for an upload.
      expect(find.text('Syncing changes…'), findsOneWidget);
      expect(find.text('Mac'), findsOneWidget);
      expect(find.text('2 devices'), findsOneWidget);

      drive.release();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'an unexpected sync error stops the spinner and shows a message',
    (tester) async {
      final seed = _Seed();
      seed.spend();
      final drive = _BlockingUploadDrive(InMemoryDrive());
      final services = AppServices(
        keys: InMemoryBudgetKeyStore(),
        prefs: InMemoryDevicePrefs(),
        saver: InMemoryFileSaver(),
        authenticator: FakeAuthenticator(),
        drive: drive,
      );
      await tester.pumpWidget(
        BudgetApp(engine: seed.engine, services: services),
      );
      await _openSync(tester);
      await _tap(tester, find.byKey(const ValueKey('turn-on-sync')));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      // The next sync writes the book, then an unexpected error escapes the
      // sync call. The screen must still leave its busy state.
      seed.spend();
      drive.uploadError = StateError('unexpected upload failure');
      await tester.tap(find.text('Encrypted sync'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('Syncing changes…'), findsNothing);
      expect(find.text('Couldn’t finish syncing. Try again.'), findsOneWidget);
      expect(find.byKey(const ValueKey('sync-now')), findsOneWidget);

      drive.uploadError = null;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a running sync turns the sync mark', (tester) async {
    final seed = _Seed();
    final drive = _BlockingDrive(InMemoryDrive());
    final services = AppServices(
      keys: InMemoryBudgetKeyStore(),
      prefs: InMemoryDevicePrefs(),
      saver: InMemoryFileSaver(),
      authenticator: FakeAuthenticator(),
      drive: drive,
    );
    await tester.pumpWidget(BudgetApp(engine: seed.engine, services: services));
    await _openSync(tester);
    await _tap(tester, find.byKey(const ValueKey('turn-on-sync')));
    await tester.pageBack();
    await tester.pumpAndSettle();

    drive.block = true;
    await tester.tap(find.byKey(const ValueKey('sync-now')));
    await tester.pump();

    final progress = find.byKey(const ValueKey('sync-progress'));
    expect(progress, findsOneWidget);
    expect(find.text('Syncing changes…'), findsOneWidget);
    expect(
      find.descendant(of: progress, matching: find.byType(RotationTransition)),
      findsOneWidget,
    );

    drive
      ..block = false
      ..release();
    await tester.pumpAndSettle();
    expect(progress, findsNothing);
    expect(find.byKey(const ValueKey('sync-now')), findsOneWidget);
  });

  testWidgets('sync reloads external local EventLog writes before syncing', (
    tester,
  ) async {
    final seed = _Seed();
    final drive = InMemoryDrive();
    final services = AppServices(
      keys: InMemoryBudgetKeyStore(),
      prefs: InMemoryDevicePrefs(),
      saver: InMemoryFileSaver(),
      authenticator: FakeAuthenticator(),
      drive: drive,
    );
    await tester.pumpWidget(BudgetApp(engine: seed.engine, services: services));
    await _openSync(tester);
    await _tap(tester, find.byKey(const ValueKey('turn-on-sync')));

    // Another process (such as local budget-mcp) writes to the same log.
    final mcp = BudgetEngine(
      log: seed.log,
      deviceId: seed.engine.deviceId,
      actor: const Actor.fromValue('mcp:audit'),
    );
    mcp.execute(
      RecordIncome(
        accountId: seed.engine.state.accounts.single.id,
        amount: const Money(2500),
        date: today(),
      ),
    );
    expect(seed.engine.state.readyToAssign(thisMonth()), const Money(421055));

    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('sync-now')));

    expect(seed.engine.state.readyToAssign(thisMonth()), const Money(423555));
  });
}

/// A Drive that can hold every upload until [release], so a test can look at
/// the screen while an automatic sync is still pushing its own changes.
final class _BlockingUploadDrive implements DriveGateway {
  _BlockingUploadDrive(this._drive);

  final DriveGateway _drive;
  var block = false;
  Object? uploadError;
  final _gate = Completer<void>();

  Future<void> _wait() => block ? _gate.future : Future<void>.value();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<List<DriveFile>> list(String? folderId) => _drive.list(folderId);

  @override
  Future<String> createFolder(String name, {String? folderId}) =>
      _drive.createFolder(name, folderId: folderId);

  @override
  Future<void> upload({
    required String name,
    required String folderId,
    required Uint8List bytes,
  }) async {
    if (uploadError != null) throw uploadError!;
    await _wait();
    return _drive.upload(name: name, folderId: folderId, bytes: bytes);
  }

  @override
  Future<Uint8List> download(String fileId) => _drive.download(fileId);

  @override
  Future<void> delete(String fileId) => _drive.delete(fileId);
}

/// A Drive that can hold every read until [release], so a test can look at
/// the screen while a sync is running.
final class _BlockingDrive implements DriveGateway {
  _BlockingDrive(this._drive);

  final DriveGateway _drive;
  var block = false;
  final _gate = Completer<void>();

  Future<void> _wait() => block ? _gate.future : Future<void>.value();

  void release() => _gate.complete();

  @override
  Future<List<DriveFile>> list(String? folderId) async {
    await _wait();
    return _drive.list(folderId);
  }

  @override
  Future<String> createFolder(String name, {String? folderId}) {
    return _drive.createFolder(name, folderId: folderId);
  }

  @override
  Future<void> upload({
    required String name,
    required String folderId,
    required Uint8List bytes,
  }) {
    return _drive.upload(name: name, folderId: folderId, bytes: bytes);
  }

  @override
  Future<Uint8List> download(String fileId) => _drive.download(fileId);

  @override
  Future<void> delete(String fileId) => _drive.delete(fileId);
}
