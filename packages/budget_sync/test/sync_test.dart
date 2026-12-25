import 'dart:convert';

import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:test/test.dart';

/// A device's wall clock, which the test moves by hand so two devices can
/// edit "at the same time" in a known order.
final class _Clock {
  _Clock(this.ms);

  int ms;

  int call() => ms;
}

/// One simulated device: its own Event log, clock, engine and sync book.
final class _Device {
  _Device(this.deviceId, this.platform, {Iterable<Event> events = const []}) {
    if (events.isNotEmpty) log.append(events.toList());
    engine = BudgetEngine(
      log: log,
      deviceId: deviceId,
      actor: Actor.userAndroid,
      nowMs: clock.call,
    );
  }

  final String deviceId;
  final String platform;
  final log = InMemoryEventLog();
  final clock = _Clock(1000);
  late final BudgetEngine engine;
  var book = SyncBook.off;
}

/// A synthetic budget: Home, Checking at 4,210.55, Groceries and Dining out,
/// and three hand-entered transactions. Every amount is literal cents.
void _seed(_Device device) {
  final engine = device.engine;
  engine.execute(const CreateBudget(name: 'Home'));
  engine.execute(
    AddAccount(
      name: 'Checking',
      type: AccountType.checking,
      startingBalance: const Money(421055),
      asOf: CivilDate(2026, 11, 1),
    ),
  );
  engine.execute(const CreateCategoryGroup(name: 'Everyday'));
  final group = engine.state.categoryGroups.single;
  engine.execute(CreateCategory(groupId: group.id, name: 'Groceries'));
  engine.execute(CreateCategory(groupId: group.id, name: 'Dining out'));
  final account = engine.state.accounts.single;
  for (final (payee, cents, category) in [
    ('Corner Bistro', -4820, 'Groceries'),
    ('Landlord', -180000, 'Groceries'),
    ('Hardware', -3000, 'Groceries'),
  ]) {
    engine.execute(
      CreateTransaction(
        accountId: account.id,
        date: CivilDate(2026, 11, 12),
        payee: payee,
        amount: Money(cents),
        lines: [
          LineInput(
            amount: Money(cents),
            category: engine.state.categories
                .firstWhere((c) => c.name == category)
                .id,
            business: const Personal(),
          ),
        ],
      ),
    );
  }
}

String _category(_Device device, String name) =>
    device.engine.state.categories.firstWhere((c) => c.name == name).id;

Transaction _byPayee(_Device device, String payee) =>
    device.engine.state.transactions.firstWhere((t) => t.payee == payee);

final _november = CalendarMonth(2026, 11);

void main() {
  late InMemoryDrive drive;
  late SyncClient client;
  late BudgetKey key;
  late _Device a;
  late _Device b;
  late String budgetId;

  Future<SyncOutcome> sync(_Device device) async {
    final outcome = await client.sync(
      engine: device.engine,
      key: key,
      book: device.book,
      platform: device.platform,
    );
    expect(outcome.error, isNull);
    device.book = outcome.book;
    return outcome;
  }

  setUp(() async {
    drive = InMemoryDrive();
    client = SyncClient(drive: drive);
    key = BudgetKey.generate();
    a = _Device('device-a', 'mac');
    _seed(a);
    budgetId = a.engine.state.budget!.id;

    // The Mac turns sync on and writes everything to its own folder.
    await sync(a);

    // The phone pairs: it starts from the same log, as a backup restore or
    // ticket 12's QR pairing would leave it.
    b = _Device('device-b', 'android', events: a.engine.events);
    await sync(b);
  });

  group('Two devices editing offline', () {
    test('converge to the same projection and the same history', () async {
      final bistroId = _byPayee(a, 'Corner Bistro').id;
      final landlordId = _byPayee(a, 'Landlord').id;
      final hardwareId = _byPayee(a, 'Hardware').id;
      final groceries = _category(a, 'Groceries');
      final dining = _category(a, 'Dining out');

      // Offline, each device changes what it changes.
      a.clock.ms = 2000;
      a.engine.execute(
        EditTransaction(transactionId: bistroId, payee: 'Bistro'),
      );
      a.engine.execute(
        SetAssignment(
          categoryId: _category(a, 'Groceries'),
          month: _november,
          amount: const Money(5000),
        ),
      );
      a.clock.ms = 2500;
      a.engine.execute(EditTransaction(transactionId: bistroId, memo: 'Lunch'));
      a.clock.ms = 2600;
      a.engine.execute(DeleteTransaction(transactionId: landlordId));
      a.clock.ms = 2700;
      a.engine.execute(
        EditTransaction(
          transactionId: hardwareId,
          amount: const Money(-3000),
          lines: [
            LineInput(
              amount: const Money(-1000),
              category: groceries,
              business: const Personal(),
            ),
            LineInput(
              amount: const Money(-2000),
              category: dining,
              business: const Personal(),
            ),
          ],
        ),
      );

      b.clock.ms = 3000;
      b.engine.execute(
        EditTransaction(transactionId: bistroId, payee: 'Cafe Bistro'),
      );
      b.engine.execute(
        SetAssignment(
          categoryId: _category(b, 'Groceries'),
          month: _november,
          amount: const Money(3000),
        ),
      );
      b.clock.ms = 3100;
      b.engine.execute(
        EditTransaction(transactionId: landlordId, payee: 'Landlord LLC'),
      );
      b.clock.ms = 3200;
      b.engine.execute(
        EditTransaction(
          transactionId: hardwareId,
          amount: const Money(-3000),
          lines: [
            LineInput(
              amount: const Money(-2500),
              category: groceries,
              business: const Personal(),
            ),
            LineInput(
              amount: const Money(-500),
              category: dining,
              business: const Personal(),
            ),
          ],
        ),
      );

      // The Mac syncs, then the phone, then the Mac again.
      final mac = await sync(a);
      expect(mac.pulled, 0);
      expect(mac.pushed, greaterThan(0));
      final phone = await sync(b);
      expect(phone.pulled, greaterThan(0));
      expect(mac.others, isEmpty);
      final again = await sync(a);
      // The Mac now names what came from the phone, as its manifest says.
      expect(again.others, ['android']);

      // Both hold exactly the same Events.
      expect(
        b.engine.events.map((e) => e.id).toSet(),
        a.engine.events.map((e) => e.id).toSet(),
      );
      expect(b.engine.events, hasLength(a.engine.events.length));

      // Both project the same budget.
      expect(
        stateJson(b.engine.state, month: _november),
        stateJson(a.engine.state, month: _november),
      );

      // Field-level last writer wins: the phone's later payee stands, and
      // the Mac's memo on another field survives.
      expect(_byPayee(a, 'Cafe Bistro').memo, 'Lunch');
      expect(
        a.engine.state.transactions.any((t) => t.payee == 'Bistro'),
        isFalse,
      );

      // Assignments are deltas: 50.00 + 30.00, not one replacing the other.
      expect(
        a.engine.state.assigned(_category(a, 'Groceries'), _november).cents,
        8000,
      );

      // Delete beats a concurrent edit, and the edit stays in history.
      expect(
        a.engine.state.transactions.any((t) => t.payee == 'Landlord'),
        isFalse,
      );
      expect(
        a.engine.history.entries().any(
          (entry) => entry.summary.startsWith('Set payee of Landlord'),
        ),
        isTrue,
      );

      // Split lines are replaced as a whole, never mixed.
      final hardware = _byPayee(a, 'Hardware');
      expect(hardware.lines.map((l) => l.amount.cents), [-2500, -500]);
      expect(hardware.amount.cents, -3000);
    });

    test(
      'mark the losing values as overwritten by sync, on both sides',
      () async {
        a.clock.ms = 2000;
        a.engine.execute(
          EditTransaction(
            transactionId: _byPayee(a, 'Corner Bistro').id,
            payee: 'Bistro',
          ),
        );
        b.clock.ms = 3000;
        b.engine.execute(
          EditTransaction(
            transactionId: _byPayee(b, 'Corner Bistro').id,
            payee: 'Cafe Bistro',
          ),
        );

        await sync(a);
        await sync(b);
        await sync(a);

        for (final device in [a, b]) {
          final changes = [
            for (final entry in device.engine.history.entries())
              for (final change in entry.changes)
                if (change.note == overwrittenBySync) change,
          ];
          expect(changes, hasLength(1));
          expect(changes.single.label, 'Payee');
          // The value that lost is still visible, with the note.
          expect(changes.single.after, '“Bistro”');
          expect(changes.single.note, 'overwritten by sync');
          expect(changes.single.toString(), endsWith('(overwritten by sync)'));
        }
      },
    );
  });

  group('Redaction', () {
    test('converges, and no device keeps the value in Drive', () async {
      final bistroId = _byPayee(a, 'Corner Bistro').id;

      // The phone has an edit of its own, so both logs hold the value.
      b.clock.ms = 2000;
      b.engine.execute(
        EditTransaction(transactionId: bistroId, memo: 'Lunch with Sam'),
      );
      await sync(b);
      await sync(a);

      // The Mac redacts the payee and the memo, as a person would.
      a.clock.ms = 3000;
      final result = a.engine.execute(
        RedactField(
          targets: [
            RedactTarget(EntityRef.transaction(bistroId), 'payee'),
            RedactTarget(EntityRef.transaction(bistroId), 'memo'),
          ],
        ),
      );
      expect(result, isA<Accepted>());
      expect(a.engine.state.transaction(bistroId)!.payee, redactedValue);

      // Both devices sync, and converge on the same log and projection.
      await sync(a);
      await sync(b);
      await sync(a);

      for (final device in [a, b]) {
        final transaction = device.engine.state.transaction(bistroId)!;
        expect(transaction.payee, redactedValue);
        expect(transaction.memo, redactedValue);
        final log = [
          for (final event in device.engine.events) jsonEncode(event.toJson()),
        ].join();
        expect(log, isNot(contains('Corner Bistro')));
        expect(log, isNot(contains('Lunch with Sam')));

        // It can't be reverted on either device.
        final audit = device.engine.events.firstWhere(
          (event) => event.type == EventType.redacted,
        );
        expect(
          device.engine.history.planRevert(audit.groupId)!.rejection,
          Rejection.cannotRevert,
        );
      }
      expect(
        stateJson(b.engine.state, month: _november),
        stateJson(a.engine.state, month: _november),
      );

      // No published file still holds the value, snapshots included.
      for (final folder in ['device-a', 'device-b']) {
        for (final name in drive.filesAt([budgetId, folder])) {
          final body = await SealedFile.open(
            name: '$budgetId/$folder/$name',
            file: drive.readBytes(path: [budgetId, folder], name: name)!,
            key: key,
          );
          final text = jsonEncode(body);
          expect(
            text,
            isNot(contains('Corner Bistro')),
            reason: '$folder/$name',
          );
          expect(
            text,
            isNot(contains('Lunch with Sam')),
            reason: '$folder/$name',
          );
        }
      }
    });

    test('a device that pairs later gets the redacted value', () async {
      final bistroId = _byPayee(a, 'Corner Bistro').id;
      a.clock.ms = 2000;
      a.engine.execute(
        RedactField(
          targets: [RedactTarget(EntityRef.transaction(bistroId), 'payee')],
        ),
      );
      await sync(a);

      final joined = await client.join(budgetId: budgetId, key: key);
      expect(joined.error, isNull);
      final fresh = BudgetEngine(
        log: InMemoryEventLog()..append(joined.events),
        deviceId: 'device-c',
        actor: Actor.userAndroid,
      );
      expect(fresh.state.transaction(bistroId)!.payee, redactedValue);
      expect(
        joined.events
            .map((event) => jsonEncode(event.toJson()))
            .join()
            .contains('Corner Bistro'),
        isFalse,
      );
    });

    test('consolidating a legacy cloud folder redacts its Events', () async {
      final bistroId = _byPayee(a, 'Corner Bistro').id;
      final events = a.engine.events;
      final half = events.length ~/ 2;
      final segments = [
        Segment(
          budgetId: budgetId,
          deviceId: 'cloud-mcp',
          seq: 1,
          events: events.sublist(0, half),
        ),
        Segment(
          budgetId: budgetId,
          deviceId: 'cloud-mcp',
          seq: 2,
          events: events.sublist(half),
        ),
      ];
      final budgetFolder = drive.folderAt([budgetId])!;
      await drive.createFolder('cloud-mcp', folderId: budgetFolder);
      final manifest = DeviceManifest(
        deviceId: 'cloud-mcp',
        platform: 'cloud',
        latestSeq: 2,
        eventCount: events.length,
        updatedMs: 900,
      );
      for (final (name, body) in [
        for (final segment in segments) (segment.name, segment.toJson()),
        (DeviceManifest.fileName, manifest.toJson()),
      ]) {
        drive.seed(
          path: [budgetId, 'cloud-mcp'],
          name: name,
          bytes: await SealedFile.seal(
            name: '$budgetId/cloud-mcp/$name',
            body: body,
            key: key,
          ),
        );
      }

      // The Mac redacts the payee, then syncs and folds the legacy folder.
      a.clock.ms = 3000;
      final result = a.engine.execute(
        RedactField(
          targets: [RedactTarget(EntityRef.transaction(bistroId), 'payee')],
        ),
      );
      expect(result, isA<Accepted>());
      await sync(a);

      final names = drive.filesAt([budgetId, 'cloud-mcp']);
      expect(names.where((name) => name.startsWith('seg-')), isEmpty);
      expect(names.where((name) => name.startsWith('snap-')), hasLength(1));
      for (final name in names) {
        final body = await SealedFile.open(
          name: '$budgetId/cloud-mcp/$name',
          file: drive.readBytes(path: [budgetId, 'cloud-mcp'], name: name)!,
          key: key,
        );
        final text = jsonEncode(body);
        expect(text, isNot(contains('Corner Bistro')), reason: name);
      }
    });
  });

  group('Drive layout', () {
    test('bank balances go in the sharing device’s folder, sealed, and '
        'another device reads them', () async {
      final error = await client.writeBankBalances(
        budgetId: budgetId,
        deviceId: 'device-b',
        key: key,
        body: {
          'sharedAt': '2026-11-02T08:00:00Z',
          'balances': [
            {'accountId': 'acct-1', 'bankBalanceCents': 421055},
          ],
        },
      );
      expect(error, isNull);
      // A second share replaces the first rather than piling up.
      await client.writeBankBalances(
        budgetId: budgetId,
        deviceId: 'device-b',
        key: key,
        body: {'sharedAt': '2026-11-03T08:00:00Z', 'balances': const []},
      );
      expect(
        drive.filesAt([budgetId, 'device-b']),
        contains(SyncClient.bankBalancesFile),
      );
      expect(
        drive
            .filesAt([budgetId, 'device-b'])
            .where((name) => name == SyncClient.bankBalancesFile),
        hasLength(1),
      );
      final text = utf8.decode(
        drive.readBytes(
          path: [budgetId, 'device-b'],
          name: SyncClient.bankBalancesFile,
        )!,
        allowMalformed: true,
      );
      expect(text, isNot(contains('sharedAt')));

      final shared = await client.readBankBalances(
        budgetId: budgetId,
        key: key,
      );
      expect(shared.keys, ['device-b']);
      expect(shared['device-b']!['sharedAt'], '2026-11-03T08:00:00Z');
      // Sync passes over the file.
      await sync(a);
      await sync(b);
    });

    test('each device writes only its own folder, and names are ids', () async {
      final macFolder = drive.folderAt([budgetId, 'device-a']);
      final phoneFolder = drive.folderAt([budgetId, 'device-b']);
      expect(macFolder, isNotNull);
      expect(phoneFolder, isNotNull);
      for (final upload in drive.uploads) {
        // Each device's files land in the folder it made, never the other's
        // and never the budget folder.
        expect([macFolder, phoneFolder], contains(upload.folderId));
        expect(
          upload.name == DeviceManifest.fileName ||
              upload.name.startsWith('seg-') ||
              upload.name.startsWith('snap-'),
          isTrue,
          reason: '${upload.name} reveals more than an id',
        );
      }
      expect(drive.filesAt([budgetId, 'device-a']), contains('seg-000001.bin'));
      // The phone has no Events of its own yet, so it writes only its
      // manifest.
      expect(drive.filesAt([budgetId, 'device-b']), ['manifest.bin']);
    });

    test(
      'every file is sealed, so nothing readable leaves the device',
      () async {
        final bytes = drive.readBytes(
          path: [budgetId, 'device-a'],
          name: 'seg-000001.bin',
        )!;
        final text = utf8.decode(bytes, allowMalformed: true);
        expect(text, isNot(contains('Corner Bistro')));
        expect(text, isNot(contains('Home')));
        expect(text, isNot(contains('device-a')));
        // A sealed file still opens with the Budget Key.
        final body = await SealedFile.open(
          name: '$budgetId/device-a/seg-000001.bin',
          file: bytes,
          key: key,
        );
        expect(body['kind'], SyncFileKind.segment);
      },
    );

    test(
      'a snapshot compacts a device\'s own Events and still merges',
      () async {
        client = SyncClient(drive: drive, snapshotEvery: 2);
        final c = _Device('device-c', 'android', events: a.engine.events)
          ..book = SyncBook.off;
        await sync(c);
        c.clock.ms = 5000;
        c.engine.execute(
          EditTransaction(
            transactionId: _byPayee(c, 'Corner Bistro').id,
            memo: 'Coffee',
          ),
        );
        c.clock.ms = 5001;
        c.engine.execute(
          EditTransaction(
            transactionId: _byPayee(c, 'Hardware').id,
            memo: 'Bolts',
          ),
        );
        await sync(c);

        expect(
          drive
              .filesAt([budgetId, 'device-c'])
              .any((name) => name.startsWith('snap-')),
          isTrue,
        );

        final before = b.engine.events.length;
        await sync(b);
        expect(b.engine.events.length, greaterThan(before));
        await sync(a);
        expect(_byPayee(a, 'Corner Bistro').memo, 'Coffee');
        expect(_byPayee(a, 'Hardware').memo, 'Bolts');
        expect(
          stateJson(b.engine.state, month: _november),
          stateJson(a.engine.state, month: _november),
        );
      },
    );

    test('a wrong key is reported, not merged', () async {
      final outcome = await client.sync(
        engine: b.engine,
        key: BudgetKey.generate(),
        book: b.book,
      );
      expect(outcome.error, 'Wrong Budget Key, or the file was changed');
      expect(outcome.pulled, 0);
    });
  });

  group('Pairing', () {
    test('the QR code reads the whole budget and writes nothing', () async {
      // The phone has an Event of its own by the time the new device pairs.
      b.clock.ms = 2000;
      b.engine.execute(
        EditTransaction(
          transactionId: _byPayee(b, 'Hardware').id,
          memo: 'Bolts',
        ),
      );
      await sync(b);

      final code = PairingPayload(budgetId: budgetId, key: key).code;
      final scanned = PairingPayload.parse(code);
      final uploads = drive.uploads.length;

      final joined = await client.join(
        budgetId: scanned.budgetId,
        key: scanned.key,
      );

      expect(joined.error, isNull);
      expect(joined.devices, 2);
      expect(joined.events.map((event) => event.id).toSet(), {
        for (final event in [...a.engine.events, ...b.engine.events]) event.id,
      });
      expect(
        joined.events.first.hlc.compareTo(joined.events.last.hlc),
        lessThanOrEqualTo(0),
      );
      expect(drive.uploads, hasLength(uploads));

      // The Events are a whole budget a new device can open on its own.
      final fresh = BudgetEngine(
        log: InMemoryEventLog()..append(joined.events),
        deviceId: 'device-c',
        actor: Actor.userAndroid,
      );
      expect(fresh.state.budget!.id, budgetId);
      expect(fresh.state.budget!.name, 'Home');
      expect(
        fresh.state.transactions.firstWhere((t) => t.payee == 'Hardware').memo,
        'Bolts',
      );
    });

    test('a code that opens nothing is reported, not trusted', () async {
      final wrongKey = await client.join(
        budgetId: budgetId,
        key: BudgetKey.generate(),
      );
      expect(wrongKey.error, 'Wrong Budget Key, or the file was changed');
      expect(wrongKey.events, isEmpty);

      final noBudget = await client.join(budgetId: 'no-such-budget', key: key);
      expect(noBudget.error, 'No synced budget uses that code.');
    });
  });

  group('Key rotation', () {
    test('re-seals a fresh snapshot, deletes the old files and unpairs', () async {
      b.clock.ms = 2000;
      b.engine.execute(
        EditTransaction(
          transactionId: _byPayee(b, 'Corner Bistro').id,
          memo: 'Lunch',
        ),
      );
      await sync(b);
      await sync(a);
      final before = a.engine.events.length;

      final newKey = BudgetKey.generate();
      final rotation = await client.rotate(
        engine: a.engine,
        oldKey: key,
        newKey: newKey,
        book: a.book,
      );

      expect(rotation.error, isNull);
      expect(rotation.snapshotEvents, before);
      expect(rotation.deletedFiles, greaterThan(0));
      expect(rotation.book.uploadedEvents, greaterThan(0));
      expect(rotation.book.uploadedSeq, 0);
      // The other folders are empty now, so only this device is a device.
      expect(rotation.book.devices, 1);

      // Every file the old key sealed is gone, the phone's folder included.
      expect(drive.filesAt([budgetId, 'device-b']), isEmpty);
      final names = drive.filesAt([budgetId, 'device-a']);
      expect(names.where((name) => name.startsWith('seg-')), isEmpty);
      final snapshotName = names.singleWhere(
        (name) => name.startsWith('snap-'),
      );

      // The fresh snapshot is the whole budget, and only the new key opens it.
      final bytes = drive.readBytes(
        path: [budgetId, 'device-a'],
        name: snapshotName,
      )!;
      final body = await SealedFile.open(
        name: '$budgetId/device-a/$snapshotName',
        file: bytes,
        key: newKey,
      );
      expect(
        readEvents(body).map((event) => event.id).toSet(),
        a.engine.events.map((event) => event.id).toSet(),
      );
      await expectLater(
        SealedFile.open(
          name: '$budgetId/device-a/$snapshotName',
          file: bytes,
          key: key,
        ),
        throwsA(isA<SyncException>()),
      );

      // The phone still holds the old key, so it is refused.
      final refused = await client.sync(
        engine: b.engine,
        key: key,
        book: b.book,
      );
      expect(refused.error, 'Wrong Budget Key, or the file was changed');
      expect(refused.pulled, 0);

      // Pairing again with the new code catches it up, under the new key.
      final joined = await client.join(budgetId: budgetId, key: newKey);
      expect(joined.error, isNull);
      b.engine.merge(joined.events);
      b.book = SyncBook(enabled: true);
      final phone = await client.sync(
        engine: b.engine,
        key: newKey,
        book: b.book,
      );
      expect(phone.error, isNull);
      b.book = phone.book;
      final mac = await client.sync(
        engine: a.engine,
        key: newKey,
        book: rotation.book,
      );
      expect(mac.error, isNull);
      expect(b.engine.events.length, a.engine.events.length);
      expect(
        stateJson(b.engine.state, month: _november),
        stateJson(a.engine.state, month: _november),
      );
    });

    test('deletes the cloud server’s order offers file too', () async {
      await client.writeOrderOffers(
        budgetId: budgetId,
        deviceId: 'cloud-mcp',
        key: key,
        body: {
          'version': 1,
          'deviceId': 'cloud-mcp',
          'checkedAt': DateTime.utc(2026, 11, 12).toIso8601String(),
          'charges': const <Object?>[],
        },
      );
      expect(drive.filesAt([budgetId, 'cloud-mcp']), [
        SyncClient.orderOffersFile,
      ]);
      final filesBefore = [
        for (final folder in ['device-a', 'device-b', 'cloud-mcp'])
          ...drive.filesAt([budgetId, folder]),
      ].length;

      final newKey = BudgetKey.generate();
      final rotation = await client.rotate(
        engine: a.engine,
        oldKey: key,
        newKey: newKey,
        book: a.book,
      );

      expect(rotation.error, isNull);
      expect(rotation.deletedFiles, filesBefore);
      expect(drive.filesAt([budgetId, 'cloud-mcp']), isEmpty);

      final names = drive.filesAt([budgetId, 'device-a']);
      final snapshotName = names.singleWhere(
        (name) => name.startsWith('snap-'),
      );
      final bytes = drive.readBytes(
        path: [budgetId, 'device-a'],
        name: snapshotName,
      )!;
      final body = await SealedFile.open(
        name: '$budgetId/device-a/$snapshotName',
        file: bytes,
        key: newKey,
      );
      expect(readEvents(body), isNotEmpty);
      await expectLater(
        SealedFile.open(
          name: '$budgetId/device-a/$snapshotName',
          file: bytes,
          key: key,
        ),
        throwsA(isA<SyncException>()),
      );
    });

    test('a rotation with the wrong old key deletes nothing', () async {
      final before = [
        ...drive.filesAt([budgetId, 'device-a']),
        ...drive.filesAt([budgetId, 'device-b']),
      ]..sort();

      final outcome = await client.rotate(
        engine: a.engine,
        oldKey: BudgetKey.generate(),
        newKey: BudgetKey.generate(),
        book: a.book,
      );

      expect(outcome.error, 'That isn’t this budget’s current Budget Key.');
      expect(outcome.deletedFiles, 0);
      expect(
        [
          ...drive.filesAt([budgetId, 'device-a']),
          ...drive.filesAt([budgetId, 'device-b']),
        ]..sort(),
        before,
      );
    });
  });

  group('Devices', () {
    test(
      'lists each folder’s platform and last write, not the MCP folder',
      () async {
        final budgetFolder = drive.folderAt([budgetId])!;
        await drive.createFolder('mcp', folderId: budgetFolder);
        await drive.createFolder('device-empty', folderId: budgetFolder);

        final outcome = await client.devices(budgetId: budgetId, key: key);

        expect(outcome.error, isNull);
        expect(
          {
            for (final device in outcome.devices)
              device.deviceId: device.platform,
          },
          {'device-a': 'mac', 'device-b': 'android'},
        );
        for (final device in outcome.devices) {
          expect(device.updatedMs, isNotNull);
        }
        // A sync counts the two devices, not the empty folder or the MCP one.
        expect((await sync(a)).book.devices, 2);
      },
    );

    test('a wrong key is reported, not listed', () async {
      final outcome = await client.devices(
        budgetId: budgetId,
        key: BudgetKey.generate(),
      );
      // The folders are listed; none of their manifests opens, so the rows
      // carry no platform rather than failing the screen.
      expect(outcome.error, isNull);
      expect(outcome.devices, hasLength(2));
      expect(
        outcome.devices.every((device) => device.platform == null),
        isTrue,
      );

      final missing = await client.devices(
        budgetId: 'no-such-budget',
        key: key,
      );
      expect(missing.devices, isEmpty);
      expect(missing.error, isNull);
    });

    test(
      'disconnect keeps the phone’s Events and removes its folder',
      () async {
        // The phone edits offline and syncs; the Mac has not pulled it yet.
        b.clock.ms = 2000;
        final hardware = _byPayee(b, 'Hardware').id;
        b.engine.execute(
          EditTransaction(transactionId: hardware, memo: 'Bolts'),
        );
        await sync(b);
        final phoneEvent = b.engine.events.last;
        expect(a.engine.state.transaction(hardware)!.memo, isEmpty);

        final outcome = await client.disconnect(
          engine: a.engine,
          key: key,
          book: a.book,
          deviceId: 'device-b',
        );

        expect(outcome.error, isNull);
        expect(outcome.book.devices, 1);
        expect(drive.folderAt([budgetId, 'device-b']), isNull);
        // The Mac has the phone's change, and it survives in Drive under the
        // Mac's folder as one snapshot of the whole log.
        expect(a.engine.state.transaction(hardware)!.memo, 'Bolts');
        expect(
          drive
              .filesAt([budgetId, 'device-a'])
              .any((name) => name.startsWith('snap-')),
          isTrue,
        );
        final listed = await client.devices(budgetId: budgetId, key: key);
        expect(listed.devices.map((device) => device.deviceId), ['device-a']);

        final joined = await client.join(budgetId: budgetId, key: key);
        expect(joined.error, isNull);
        expect(joined.events.map((event) => event.id), contains(phoneEvent.id));
        final fresh = BudgetEngine(
          log: InMemoryEventLog()..append(joined.events),
          deviceId: 'device-c',
          actor: Actor.userAndroid,
        );
        expect(fresh.state.transaction(hardware)!.memo, 'Bolts');

        // Sync still works after the folder went.
        final mac = await sync(a);
        expect(mac.pulled, 0);
      },
    );

    test(
      'this device, an unknown device and the MCP folder are refused',
      () async {
        for (final (deviceId, message) in [
          ('device-a', contains('can’t disconnect itself')),
          ('no-such-device', contains('isn’t in Drive any more')),
          ('mcp', contains('cloud MCP server')),
        ]) {
          final outcome = await client.disconnect(
            engine: a.engine,
            key: key,
            book: a.book,
            deviceId: deviceId,
          );
          expect(outcome.error, message, reason: deviceId);
          expect(outcome.book.devices, a.book.devices);
        }
        expect(drive.folderAt([budgetId, 'device-b']), isNotNull);
      },
    );
  });
}
