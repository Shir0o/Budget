import 'dart:convert';
import 'dart:typed_data';

import 'package:budget_cloud/budget_cloud.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_mcp/exchange.dart';
import 'package:budget_mcp/tools.dart';
import 'package:budget_sync/budget_sync.dart' show GzipMcpCodec;
import 'package:budget_sync/core.dart';
import 'package:test/test.dart';

// ADR 0004. A synthetic budget: every name and amount is made up.

final class _Phone {
  _Phone() {
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(100000),
        asOf: CivilDate(2026, 11, 1),
      ),
    );
    engine.execute(const CreateCategoryGroup(name: 'Everyday'));
    engine.execute(
      CreateCategory(
        groupId: engine.state.categoryGroups.single.id,
        name: 'Groceries',
      ),
    );
    engine.execute(
      ImportBankTransactions(
        entries: [
          BankEntry(
            accountId: engine.state.accounts.single.id,
            bankId: 'b-1',
            date: CivilDate(2026, 11, 10),
            amount: const Money(-2550),
            description: 'Corner Market',
          ),
        ],
      ),
    );
  }

  final log = InMemoryEventLog();
  late final engine = BudgetEngine(
    log: log,
    deviceId: 'phone',
    actor: Actor.userAndroid,
  );
  var book = SyncBook.off;

  Future<SyncOutcome> sync(DriveGateway drive, BudgetKey key) async {
    final outcome = await SyncClient(drive: drive)
        .sync(engine: engine, key: key, book: book);
    book = outcome.book;
    return outcome;
  }

  /// What the app does after it syncs: apply the server's requests, then
  /// leave fresh summaries.
  Future<McpExchangeOutcome> exchange(
    DriveGateway drive,
    BudgetKey key, {
    DateTime? now,
  }) => McpExchange(drive: drive, key: key, codec: const GzipMcpCodec()).run(
    engine: engine,
    platform: 'android',
    pushApplied: () => sync(drive, key),
    now: now ?? DateTime(2026, 11, 20, 9),
  );

  String get budgetId => engine.state.budget!.id;
  Transaction get bankLine =>
      engine.state.transactions.singleWhere((t) => t.bankId == 'b-1');
}

void main() {
  late InMemoryDrive drive;
  late BudgetKey key;
  late _Phone phone;
  final now = DateTime(2026, 11, 20, 9);

  setUp(() async {
    drive = InMemoryDrive();
    key = BudgetKey.generate();
    phone = _Phone();
    expect((await phone.sync(drive, key)).error, isNull);
  });

  CloudMcp cloud({
    McpMode mode = McpMode.readWrite,
    Set<String>? writeTools,
    bool all = false,
    BudgetKey? withKey,
    DriveGateway? via,
  }) => CloudMcp(
    drive: via ?? drive,
    config: CloudConfig(
      pairing: PairingPayload(budgetId: phone.budgetId, key: withKey ?? key),
      mode: mode,
      writeTools: writeTools,
      allWriteTools: all,
    ),
    codec: const GzipMcpCodec(),
    now: () => now,
  );

  Map<String, Object?> body(ToolResult result) =>
      (jsonDecode(result.text) as Map).cast<String, Object?>();

  test('before the app leaves a summary, a read says to open it', () async {
    final result = await cloud(mode: McpMode.readOnly)
        .call('list_accounts', {'budgetId': phone.budgetId});

    expect(result.isError, isTrue);
    expect(body(result)['error'], McpViewReads.noSummaries);
    // The empty folder tells the app the server is in use.
    expect(await _folders(drive, phone.budgetId), ['mcp', 'phone']);
    expect((await phone.exchange(drive, key)).published, isTrue);
  });

  test('a budget that never used the server gets no summary', () async {
    final outcome = await phone.exchange(drive, key);
    expect(outcome.published, isFalse);
    expect(await _folders(drive, phone.budgetId), ['phone']);
  });

  group('with a summary', () {
    setUp(() async {
      await cloud().call('list_budgets', {});
      expect((await phone.exchange(drive, key)).published, isTrue);
    });

    test('reads what the phone summarized', () async {
      final server = cloud(mode: McpMode.readOnly);
      final budgets = body(await server.call('list_budgets', {}));
      expect((budgets['budgets'] as List).single, {
        'id': phone.budgetId,
        'name': 'Home',
        'mode': 'Read-only',
      });

      final accounts = body(
        await server.call('list_accounts', {'budgetId': phone.budgetId}),
      );
      expect((accounts['accounts'] as List).single['balanceCents'], 97450);
      expect(accounts['asOf'], now.toUtc().toIso8601String());

      final month = body(
        await server.call('get_month', {
          'budgetId': phone.budgetId,
          'month': '2026-11',
        }),
      );
      expect(month['month'], '2026-11');
      expect(month['categories'], hasLength(1));

      final search = body(
        await server.call('search_transactions', {
          'budgetId': phone.budgetId,
          'payee': 'corner',
        }),
      );
      expect(search['total'], 1);
      final id = (search['transactions'] as List).single['id'];
      final one = body(
        await server.call('get_transaction', {
          'budgetId': phone.budgetId,
          'transactionId': id,
        }),
      );
      expect((one['transaction'] as Map)['payee'], 'Corner Market');

      final unreviewed = body(
        await server.call('list_unreviewed', {'budgetId': phone.budgetId}),
      );
      expect(unreviewed['total'], 1);
    });

    test('answers the same as the app’s own tools', () async {
      final local = BudgetTools(
        store: InMemoryMcpStore([
          McpBudget(
            id: phone.budgetId,
            name: 'Home',
            store: 'x',
            book: McpBook(mode: McpMode.readOnly),
          ),
        ]),
        events: InMemoryEventSource({phone.budgetId: phone.engine.events}),
        writes: InMemoryBudgetWrites(),
        now: () => now,
      );
      final groceries = phone.engine.state.categories.single.id;
      for (final (name, arguments) in [
        ('get_month', {'month': '2026-11'}),
        ('list_categories', <String, Object?>{}),
        ('list_accounts', <String, Object?>{}),
        ('search_transactions', {'from': '2026-11-01', 'to': '2026-11-30'}),
        ('search_transactions', {'payee': 'market', 'reviewed': false}),
        ('list_unreviewed', <String, Object?>{}),
        ('list_targets', <String, Object?>{}),
        ('get_forecast', {'months': 3}),
        ('get_business_report', {'year': 2026}),
        ('get_change_history', {'limit': 5}),
        ('get_category_history', {'categoryId': groceries, 'months': 3}),
      ]) {
        final request = {'budgetId': phone.budgetId, ...arguments};
        final expected = body(await local.call(ToolRequest(name, request)));
        final actual = body(
          await cloud(mode: McpMode.readOnly).call(name, request),
        )..remove('asOf');
        expect(actual, expected, reason: name);
      }
    });

    test('a write is saved as a request and the app applies it', () async {
      final line = phone.bankLine;
      final groceries = phone.engine.state.categories.single.id;

      final result = await cloud().call('suggest_review', {
        'budgetId': phone.budgetId,
        'transactionId': line.id,
        'lineId': line.lines.single.id,
        'categoryId': groceries,
        'business': 'personal',
      }, client: 'Claude');

      expect(result.isError, isFalse, reason: result.text);
      expect(body(result)['status'], 'pending');
      final requests = body(
        await cloud().call('list_requests', {'budgetId': phone.budgetId}),
      );
      expect((requests['pending'] as List).single['tool'], 'suggest_review');
      // Nothing in the budget changed yet.
      expect(phone.bankLine.lines.single.category, isNull);

      final outcome = await phone.exchange(drive, key);
      expect(outcome.applied, 1);
      final synced = phone.bankLine.lines.single;
      expect(synced.category, groceries);
      expect(synced.reviewed, isFalse);
      expect(phone.engine.history.entries().first.actor.value, 'mcp:Claude');

      final after = body(
        await cloud().call('list_requests', {'budgetId': phone.budgetId}),
      );
      expect(after['pending'], isEmpty);
      final done = (after['done'] as List).single as Map;
      expect(done['status'], 'applied');
      expect(done['client'], 'Claude');
      expect(done['groupId'], isNotNull);

      // The summary already shows it.
      final unreviewed = body(
        await cloud().call('list_unreviewed', {'budgetId': phone.budgetId}),
      );
      expect(
        ((unreviewed['lines'] as List).single as Map)['needs'],
        isNot('category'),
      );

      // A revert is a request too, and undoes it.
      await cloud().call('revert_change', {
        'budgetId': phone.budgetId,
        'groupId': done['groupId'],
      });
      expect((await phone.exchange(drive, key)).applied, 1);
      expect(phone.bankLine.lines.single.category, isNull);
    });

    test('a request the app can’t apply is refused with why', () async {
      await cloud().call('update_transaction', {
        'budgetId': phone.budgetId,
        'transactionId': 'no-such-transaction',
        'memo': 'Weekly shop',
      });
      final outcome = await phone.exchange(drive, key);
      expect(outcome.refused, 1);
      final done =
          (body(
                        await cloud().call('list_requests', {
                          'budgetId': phone.budgetId,
                        }),
                      )['done']
                      as List)
                  .single
              as Map;
      expect(done['status'], 'refused');
      expect(done['message'], isNotEmpty);
    });

    test('a request applied before a sync stopped is reported as applied, '
        'not refused, the next time', () async {
      await cloud().call('update_transaction', {
        'budgetId': phone.budgetId,
        'transactionId': phone.bankLine.id,
        'memo': 'Weekly shop',
      }, client: 'Claude');

      // The edit goes in, then Drive fails before the outcome is saved, as
      // when the app closes halfway through.
      final stopped =
          await McpExchange(
            drive: drive,
            key: key,
            codec: const GzipMcpCodec(),
          ).run(
            engine: phone.engine,
            platform: 'android',
            pushApplied: () async =>
                throw const DriveException('The connection dropped.'),
            now: now,
          );
      expect(stopped.error, isNotNull);
      expect(phone.bankLine.memo, 'Weekly shop');
      expect(
        (body(
                  await cloud().call('list_requests', {
                    'budgetId': phone.budgetId,
                  }),
                )['pending']
                as List)
            .length,
        1,
      );

      final again = await phone.exchange(drive, key);
      expect(again.applied, 1);
      expect(again.refused, 0);
      final done =
          (body(
                        await cloud().call('list_requests', {
                          'budgetId': phone.budgetId,
                        }),
                      )['done']
                      as List)
                  .single
              as Map;
      expect(done['status'], 'applied');
      expect(done['groupId'], startsWith('mcp-'));
      expect(done['appliedBy'], 'android');
      // Only one change went in.
      expect(
        phone.engine.history.entries().where(
          (entry) => entry.groupId == done['groupId'],
        ),
        hasLength(1),
      );
    });

    test(
      'a retried request redacts a legacy card number in its summary',
      () async {
        // A legacy Event may carry a full number from before the write checks.
        final clock = HlcClock(
          'phone',
          nowMs: () => now.millisecondsSinceEpoch,
          last: phone.engine.events.last.hlc,
        );
        final legacy = newId();
        phone.log.append([
          Event(
            id: newId(),
            budgetId: phone.budgetId,
            deviceId: 'phone',
            hlc: clock.tick(),
            actor: Actor.userAndroid,
            groupId: newId(),
            type: EventType.transactionCreated,
            payload: {
              'transactionId': legacy,
              'accountId': phone.engine.state.accounts.single.id,
              'date': '2026-11-11',
              'payee': 'Wire 4111 1111 1111 1111',
              'memo': '',
              'cleared': 'uncleared',
              'amountCents': -1234,
              'lines': [
                {
                  'lineId': newId(),
                  'amountCents': -1234,
                  'category': null,
                  'memo': '',
                  'reviewed': false,
                },
              ],
            },
          ),
        ]);
        phone.engine.reloadFromLog();

        final queued = await cloud().call('update_transaction', {
          'budgetId': phone.budgetId,
          'transactionId': legacy,
          'memo': 'Weekly shop',
        }, client: 'Claude');
        expect(queued.isError, isFalse, reason: queued.text);

        final stopped =
            await McpExchange(
              drive: drive,
              key: key,
              codec: const GzipMcpCodec(),
            ).run(
              engine: phone.engine,
              platform: 'android',
              pushApplied: () async =>
                  throw const DriveException('The connection dropped.'),
              now: now,
            );
        expect(stopped.error, isNotNull);
        expect(phone.engine.state.transaction(legacy)!.memo, 'Weekly shop');

        final again = await phone.exchange(drive, key);
        expect(again.applied, 1);
        expect(again.refused, 0);
        final done =
            (body(
                          await cloud().call('list_requests', {
                            'budgetId': phone.budgetId,
                          }),
                        )['done']
                        as List)
                    .single
                as Map;
        final summary = done['summary'] as String;
        expect(summary, contains('Wire [card ••1111]'));
        expect(summary, isNot(contains('4111 1111 1111 1111')));
        expect(
          summary.replaceAll(' ', ''),
          isNot(contains('4111111111111111')),
        );
      },
    );

    test('a rename asked for in a chat is applied by the app', () async {
      final account = phone.engine.state.accounts.single;
      final group = phone.engine.state.categoryGroups.single;
      for (final (tool, arguments) in [
        ('rename_account', {'accountId': account.id, 'name': 'Everyday'}),
        ('rename_category_group', {'groupId': group.id, 'name': 'Monthly'}),
      ]) {
        final result = await cloud(writeTools: {tool})
            .call(tool, {'budgetId': phone.budgetId, ...arguments});
        expect(result.isError, isFalse, reason: result.text);
      }
      expect((await phone.exchange(drive, key)).applied, 2);
      expect(phone.engine.state.account(account.id)!.name, 'Everyday');
      expect(phone.engine.state.categoryGroup(group.id)!.name, 'Monthly');
    });

    test('a transaction added in a chat is applied, Unreviewed', () async {
      final account = phone.engine.state.accounts.single;
      final groceries = phone.engine.state.categories.single.id;
      final server = cloud(writeTools: {'create_transaction'});
      final result = await server.call('create_transaction', {
        'budgetId': phone.budgetId,
        'accountId': account.id,
        'date': '2026-11-18',
        'amountCents': -500,
        'payee': 'Cash tip',
        'lines': [
          {
            'amountCents': -500,
            'categoryId': groceries,
            'business': 'personal',
          },
        ],
      }, client: 'Claude');
      expect(result.isError, isFalse, reason: result.text);
      expect(body(result)['status'], 'pending');

      expect((await phone.exchange(drive, key)).applied, 1);
      final added = phone.engine.state.transactions.singleWhere(
        (t) => t.payee == 'Cash tip',
      );
      expect(added.amount, const Money(-500));
      expect(added.lines.single.category, groceries);
      // A person's tap is still the only thing that marks it Reviewed.
      expect(added.lines.single.reviewed, isFalse);
    });

    test('the Mac leaves a new request to the phone', () async {
      await cloud().call('update_transaction', {
        'budgetId': phone.budgetId,
        'transactionId': phone.bankLine.id,
        'memo': 'Weekly shop',
      });
      final mac = BudgetEngine(
        log: InMemoryEventLog()..append(phone.engine.events),
        deviceId: 'mac',
        actor: Actor.userMac,
      );
      final outcome =
          await McpExchange(
            drive: drive,
            key: key,
            codec: const GzipMcpCodec(),
          ).run(
            engine: mac,
            platform: 'mac',
            phoneSyncs: true,
            now: now.add(const Duration(minutes: 1)),
          );
      expect(outcome.waiting, 1);
      expect(outcome.applied, 0);
      final later =
          await McpExchange(
            drive: drive,
            key: key,
            codec: const GzipMcpCodec(),
          ).run(
            engine: mac,
            platform: 'mac',
            phoneSyncs: true,
            now: now.add(const Duration(minutes: 11)),
          );
      expect(later.applied, 1);
    });

    test('a call stays well under 50 Drive requests', () async {
      final counting = _CountingDrive(drive);
      final server = cloud(via: counting);
      for (final (name, arguments) in [
        ('list_accounts', <String, Object?>{}),
        ('get_month', <String, Object?>{}),
        ('search_transactions', <String, Object?>{'payee': 'market'}),
        ('get_transaction', {'transactionId': phone.bankLine.id}),
        ('get_business_report', <String, Object?>{}),
        (
          'update_transaction',
          {'transactionId': phone.bankLine.id, 'memo': 'Weekly shop'},
        ),
        ('list_requests', <String, Object?>{}),
      ]) {
        counting.calls = 0;
        final result = await server.call(name, {
          'budgetId': phone.budgetId,
          ...arguments,
        });
        expect(result.isError, isFalse, reason: '$name ${result.text}');
        expect(counting.calls, lessThanOrEqualTo(6), reason: name);
      }
    });
  });

  test('folds the server’s old segments into one snapshot', () async {
    // The segments an older server wrote, one per change.
    final server = BudgetEngine(
      log: InMemoryEventLog()..append(phone.engine.events),
      deviceId: 'cloud-mcp',
      actor: Actor.fromValue('mcp:Claude'),
    );
    for (final memo in ['One', 'Two', 'Three']) {
      final before = server.events.length;
      server.execute(
        EditTransaction(transactionId: phone.bankLine.id, memo: memo),
      );
      final error = await SyncClient(drive: drive, snapshotEvery: 0).push(
        budgetId: phone.budgetId,
        deviceId: 'cloud-mcp',
        events: server.events.sublist(before),
        afterSeq: memo == 'One' ? 0 : (memo == 'Two' ? 1 : 2),
        eventCount: server.events.length,
        key: key,
        platform: 'cloud',
      );
      expect(error, isNull);
    }
    expect(
      (await _files(
        drive,
        phone.budgetId,
        'cloud-mcp',
      )).where((n) => n.startsWith('seg-')),
      hasLength(3),
    );

    await phone.sync(drive, key);
    expect(phone.bankLine.memo, 'Three');
    final files = await _files(drive, phone.budgetId, 'cloud-mcp');
    expect(files.where((n) => n.startsWith('seg-')), isEmpty);
    expect(files.where((n) => n.startsWith('snap-')), hasLength(1));

    // A device joining later still gets every change.
    final joined = await SyncClient(drive: drive)
        .join(budgetId: phone.budgetId, key: key);
    expect(joined.events.where((e) => e.deviceId == 'cloud-mcp'), hasLength(3));
  });

  test('read-write lists only the allowed write tools', () {
    final names = {for (final tool in cloud().toolList) tool['name']};
    expect(names, containsAll(CloudConfig.defaultWriteTools));
    expect(names, contains('list_requests'));
    expect(names, isNot(contains('create_transaction')));
    expect(names.where((n) => '$n'.startsWith('delete')), isEmpty);
    expect(names, isNot(contains('mark_imported_reviewed')));
    final readOnly = {
      for (final tool in cloud(mode: McpMode.readOnly).toolList) tool['name'],
    };
    expect(readOnly, contains('get_month'));
    expect(readOnly, isNot(contains('suggest_review')));
    expect(readOnly, isNot(contains('list_requests')));
  });

  test('“all” offers every write tool; deletes are marked destructive', () {
    final listed = cloud(all: true).toolList;
    final names = {for (final tool in listed) tool['name']};
    expect(names, containsAll(BudgetTools.writeToolNames));
    expect(names.intersection(BudgetTools.neverToolNames), isEmpty);
    final destructive = {
      for (final tool in listed)
        if ((tool['annotations'] as Map)['destructiveHint'] == true)
          tool['name'],
    };
    expect(destructive, {'delete_transaction', 'delete_schedule'});
  });

  test('a delete asked for in a chat is applied and can be reverted', () async {
    await cloud().call('list_budgets', {});
    await phone.exchange(drive, key);
    final transaction = phone.engine.state.transactions.singleWhere(
      (t) => t.payee == 'Corner Market',
    );
    final server = cloud(all: true);
    final asked = await server.call('delete_transaction', {
      'budgetId': phone.budgetId,
      'transactionId': transaction.id,
    }, client: 'Claude');
    expect(asked.isError, isFalse, reason: asked.text);
    expect((await phone.exchange(drive, key)).applied, 1);
    expect(phone.engine.state.transaction(transaction.id), isNull);

    final done =
        (body(
                  await server.call('list_requests', {
                    'budgetId': phone.budgetId,
                  }),
                )['done']
                as List)
            .cast<Map>()
            .single;
    await server.call('revert_change', {
      'budgetId': phone.budgetId,
      'groupId': done['groupId'],
    });
    expect((await phone.exchange(drive, key)).applied, 1);
    expect(phone.engine.state.transaction(transaction.id), isNotNull);
  });

  test('“all” offers a write tool the app added after this build', () async {
    await cloud().call('list_budgets', {});
    await phone.exchange(drive, key);
    // A newer app lists one more write tool in its summary.
    final listing = (await McpFolder(
      drive: drive,
      budgetId: phone.budgetId,
      key: key,
      codec: const GzipMcpCodec(),
    ).open())!;
    final index = (await listing.readIndex())!;
    const future = ToolSpec(
      name: 'future_tool',
      description: 'A tool from a newer app.',
      arguments: {
        'budgetId': {'type': 'string'},
        'note': {'type': 'string'},
      },
      required: ['budgetId', 'note'],
      writes: true,
      destructive: true,
    );
    await listing.publish(
      index: {
        ...index,
        'writeTools': [...index['writeTools']! as List, future.toJson()],
      },
      files: const {},
      previous: index,
      now: now.add(const Duration(minutes: 1)),
    );

    final listed = await cloud(all: true).listTools();
    final tool = listed.singleWhere((tool) => tool['name'] == 'future_tool');
    expect((tool['annotations'] as Map)['destructiveHint'], isTrue);
    expect(
      (await cloud().listTools()).map((tool) => tool['name']),
      isNot(contains('future_tool')),
    );

    final missing = await cloud(all: true)
        .call('future_tool', {'budgetId': phone.budgetId});
    expect(body(missing)['error'], '“note” is required.');
    final readOnly = await cloud(all: true).call('future_tool', {
      'budgetId': phone.budgetId,
      'note': 'hi',
    }, canWrite: false);
    expect(body(readOnly)['error'], 'This connection was approved read-only.');
    final saved = await cloud(all: true)
        .call('future_tool', {'budgetId': phone.budgetId, 'note': 'hi'});
    expect(body(saved)['status'], 'pending');
    final notOffered = await cloud().call('future_tool', {
      'budgetId': phone.budgetId,
      'note': 'hi',
    });
    expect(notOffered.isError, isTrue);
  });

  test('refuses writes when read-only, and tools it doesn’t offer', () async {
    final readOnly = await cloud(mode: McpMode.readOnly)
        .call('suggest_review', {'budgetId': phone.budgetId});
    expect(body(readOnly)['error'], 'This server is read-only.');

    final notOffered = await cloud().call('assign', {
      'budgetId': phone.budgetId,
      'categoryId': 'x',
      'amountCents': 100,
    });
    expect(body(notOffered)['error'], 'This server doesn’t offer “assign”.');

    final never = await cloud().call('mark_reviewed', {});
    expect('${body(never)['error']}', contains('can’t mark lines Reviewed'));

    final number = await cloud().call('update_transaction', {
      'budgetId': phone.budgetId,
      'transactionId': 't',
      'memo': 'card 4111 1111 1111 1111',
    });
    expect(number.isError, isTrue);
    expect(await _folders(drive, phone.budgetId), ['phone']);
  });

  test('a wrong Budget Key reads nothing', () async {
    await cloud().call('list_budgets', {});
    await phone.exchange(drive, key);
    final result = await cloud(withKey: BudgetKey.generate())
        .call('list_accounts', {'budgetId': phone.budgetId});
    expect(result.isError, isTrue);
  });

  test('parses the Worker settings', () {
    final code = PairingPayload(budgetId: 'b-1', key: key).code;
    final config = CloudConfig.parse(
      pairingCode: code,
      mode: 'read-write',
      writeTools: 'suggest_review, revert_change',
    );
    expect(config.mode, McpMode.readWrite);
    expect(config.writeTools, {'suggest_review', 'revert_change'});
    expect(config.allWriteTools, isFalse);
    final all = CloudConfig.parse(pairingCode: code, writeTools: 'all');
    expect(all.allWriteTools, isTrue);
    expect(all.offers('delete_schedule'), isTrue);
    expect(config.deviceId, 'cloud-mcp');
    expect(CloudConfig.parse(pairingCode: code).mode, McpMode.readOnly);
    expect(
      () => CloudConfig.parse(pairingCode: code, mode: 'admin'),
      throwsArgumentError,
    );
    expect(
      () => CloudConfig.parse(pairingCode: 'nope'),
      throwsA(isA<SyncException>()),
    );
  });
}

/// Counts every Drive request a call makes.
final class _CountingDrive implements DriveGateway {
  _CountingDrive(this._drive);

  final DriveGateway _drive;
  var calls = 0;

  @override
  Future<List<DriveFile>> list(String? folderId) {
    calls++;
    return _drive.list(folderId);
  }

  @override
  Future<String> createFolder(String name, {String? folderId}) {
    calls++;
    return _drive.createFolder(name, folderId: folderId);
  }

  @override
  Future<void> upload({
    required String name,
    required String folderId,
    required Uint8List bytes,
  }) {
    calls++;
    return _drive.upload(name: name, folderId: folderId, bytes: bytes);
  }

  @override
  Future<Uint8List> download(String fileId) {
    calls++;
    return _drive.download(fileId);
  }

  @override
  Future<void> delete(String fileId) {
    calls++;
    return _drive.delete(fileId);
  }
}

Future<List<String>> _folders(DriveGateway drive, String budgetId) async {
  final budget = (await drive.list(null))
      .singleWhere((f) => f.name == budgetId);
  return [for (final f in await drive.list(budget.id)) f.name]..sort();
}

Future<List<String>> _files(
  DriveGateway drive,
  String budgetId,
  String device,
) async {
  final budget = (await drive.list(null))
      .singleWhere((f) => f.name == budgetId);
  final folder = (await drive.list(budget.id))
      .singleWhere((f) => f.name == device);
  return [for (final f in await drive.list(folder.id)) f.name]..sort();
}
