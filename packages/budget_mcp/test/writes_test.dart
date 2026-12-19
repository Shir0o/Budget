import 'package:budget_core/budget_core.dart';
import 'package:budget_mcp/budget_mcp.dart';
import 'package:test/test.dart';

/// A synthetic budget with Checking, Groceries and Dining out, an
/// Unreviewed meal and a Reviewed coffee, and an MCP store in [mode].
final class _Seed {
  _Seed({McpMode mode = McpMode.readWrite}) {
    final person = BudgetEngine(
      log: log,
      deviceId: 'test-device',
      actor: Actor.userAndroid,
    );
    person.execute(const CreateBudget(name: 'Home'));
    checking = _id(
      person,
      AddAccount(
        name: 'Checking',
        type: AccountType.checking,
        startingBalance: const Money(421055),
        asOf: CivilDate(2026, 11, 1),
      ),
      'accountId',
    );
    // An empty account to close, and one already closed.
    spare = _id(
      person,
      AddAccount(
        name: 'Spare',
        type: AccountType.savings,
        startingBalance: Money.zero,
        asOf: CivilDate(2026, 11, 1),
      ),
      'accountId',
    );
    closed = _id(
      person,
      AddAccount(
        name: 'Old savings',
        type: AccountType.savings,
        startingBalance: Money.zero,
        asOf: CivilDate(2026, 11, 1),
      ),
      'accountId',
    );
    person.execute(ArchiveAccount(accountId: closed));
    group = _id(
      person,
      const CreateCategoryGroup(name: 'Everyday'),
      'categoryGroupId',
    );
    groceries = _id(
      person,
      CreateCategory(groupId: group, name: 'Groceries'),
      'categoryId',
    );
    dining = _id(
      person,
      CreateCategory(groupId: group, name: 'Dining out'),
      'categoryId',
    );
    unused = _id(
      person,
      CreateCategory(groupId: group, name: 'Hobbies'),
      'categoryId',
    );
    person.execute(
      SetAssignment(
        categoryId: groceries,
        month: CalendarMonth(2026, 11),
        amount: const Money(30000),
      ),
    );
    // Holds more than its Target needs, for reduce_overfunding.
    final gifts = _id(
      person,
      CreateCategory(groupId: group, name: 'Gifts'),
      'categoryId',
    );
    person.execute(
      SetTarget(
        categoryId: gifts,
        target: const KeepAtLeastTarget(amount: Money(1000)),
      ),
    );
    person.execute(
      SetAssignment(
        categoryId: gifts,
        month: CalendarMonth(2026, 11),
        amount: const Money(5000),
      ),
    );
    person.execute(
      SetTarget(
        categoryId: groceries,
        target: const KeepAtLeastTarget(amount: Money(40000)),
      ),
    );
    schedule = _id(
      person,
      CreateSchedule(
        accountId: checking,
        payee: 'Phone bill',
        amount: const Money(-4500),
        category: dining,
        every: 1,
        interval: TargetInterval.months,
        nextDue: CivilDate(2026, 12, 3),
      ),
      'scheduleId',
    );
    // A bank line nobody has reviewed: no Category, no business status.
    unreviewed = _id(
      person,
      CreateTransaction(
        accountId: checking,
        date: CivilDate(2026, 11, 12),
        amount: const Money(-4820),
        payee: 'Corner Bistro',
        lines: [const LineInput(amount: Money(-4820))],
      ),
      'transactionId',
    );
    // A person's complete line, so it is Reviewed.
    reviewed = _id(
      person,
      CreateTransaction(
        accountId: checking,
        date: CivilDate(2026, 11, 13),
        amount: const Money(-350),
        payee: 'Cafe',
        lines: [
          LineInput(
            amount: const Money(-350),
            category: dining,
            business: const Personal(),
          ),
        ],
      ),
      'transactionId',
    );
    // A line a one-time import brought in Unreviewed, already complete.
    imported = _id(
      BudgetEngine(log: log, deviceId: 'test-device', actor: Actor.imported),
      CreateTransaction(
        accountId: checking,
        date: CivilDate(2026, 10, 2),
        amount: const Money(-2599),
        payee: 'Sample Market',
        lines: [
          LineInput(
            amount: const Money(-2599),
            category: groceries,
            business: const Personal(),
          ),
        ],
      ),
      'transactionId',
    );
    store = InMemoryMcpStore([
      McpBudget(
        id: budgetId,
        name: 'Home',
        store: 'budget-home.db',
        book: McpBook(mode: mode),
        deviceId: 'test-device',
      ),
    ]);
  }

  final log = InMemoryEventLog();
  late final InMemoryMcpStore store;
  late final String checking, spare, closed, schedule;
  late final String group, groceries, dining, unused;
  late final String unreviewed, reviewed, imported;

  BudgetState get state => BudgetState.replay(log.readAll());

  String get budgetId => state.budget!.id;

  BudgetTools get tools {
    final events = _Log(log);
    return BudgetTools(
      store: store,
      events: events,
      writes: events,
      now: () => DateTime(2026, 11, 20, 10, 30),
    );
  }

  Map<String, Object?> args([Map<String, Object?> more = const {}]) => {
    'budgetId': budgetId,
    ...more,
  };

  /// The Events of the group [result] answered with.
  List<Event> eventsOf(ToolResult result) => [
    for (final event in log.readAll())
      if (event.groupId == result.content['groupId']) event,
  ];

  static String _id(BudgetEngine engine, Command command, String key) {
    for (final event in (engine.execute(command) as Accepted).events) {
      final value = event.payload[key];
      if (value is String) return value;
    }
    throw StateError('No $key in ${command.runtimeType}');
  }
}

/// One budget's log, read and written through the same engine path the app
/// uses, so a test sees its own writes.
final class _Log implements EventSource, BudgetWrites {
  _Log(this.log);

  final EventLog log;

  @override
  Future<List<Event>> events(McpBudget budget) async => log.readAll();

  @override
  Future<CommandResult> write(
    McpBudget budget,
    Command command,
    Actor actor,
  ) async => BudgetEngine(
    log: log,
    deviceId: 'test-device',
    actor: actor,
  ).execute(command);
}

Future<ToolResult> _call(
  _Seed seed,
  String name,
  Map<String, Object?> arguments, {
  String client = 'Claude Desktop',
}) => seed.tools.call(
  ToolRequest(name, {...seed.args(), ...arguments}),
  client: McpClient(client),
);

/// Valid arguments for every write tool, so a loop can prove the shape each
/// one writes.
Map<String, Map<String, Object?>> _examples(_Seed seed) => {
  'create_transaction': {
    'accountId': seed.checking,
    'date': '2026-11-20',
    'amountCents': -1299,
    'payee': 'Corner Bistro',
    'lines': [
      {'amountCents': -1299, 'categoryId': seed.groceries},
    ],
  },
  'update_transaction': {
    'transactionId': seed.unreviewed,
    'payee': 'Bistro',
    'memo': 'lunch',
  },
  'split_transaction': {
    'transactionId': seed.unreviewed,
    'amountCents': -4820,
    'lines': [
      {'amountCents': -3000, 'categoryId': seed.groceries},
      {'amountCents': -1820, 'categoryId': seed.dining},
    ],
  },
  'assign': {
    'categoryId': seed.dining,
    'month': '2026-11',
    'amountCents': 5000,
  },
  'move_money': {
    'fromCategoryId': seed.groceries,
    'toCategoryId': seed.dining,
    'month': '2026-11',
    'amountCents': 1000,
  },
  'create_schedule': {
    'accountId': seed.checking,
    'payee': 'Rent',
    'amountCents': -150000,
    'categoryId': seed.dining,
    'every': 1,
    'interval': 'months',
    'nextDue': '2026-12-01',
  },
  'set_target': {
    'categoryId': seed.dining,
    'kind': 'keepAtLeast',
    'amountCents': 40000,
  },
  'set_average_target': {'categoryId': seed.dining, 'months': 6},
  'clear_target': {'categoryId': seed.groceries},
  'create_category': {'groupId': seed.group, 'name': 'Coffee'},
  'rename_category': {'categoryId': seed.dining, 'name': 'Restaurants'},
  'rename_category_group': {'groupId': seed.group, 'name': 'Day to day'},
  'rename_account': {'accountId': seed.checking, 'name': 'Everyday'},
  'set_account_type': {'accountId': seed.checking, 'type': 'savings'},
  'archive_category': {'categoryId': seed.unused},
  'suggest_review': {
    'transactionId': seed.unreviewed,
    'lineId': seed.state.transaction(seed.unreviewed)!.lines.single.id,
    'categoryId': seed.groceries,
    'business': 'personal',
  },
  'retag_line': {
    'transactionId': seed.reviewed,
    'lineId': seed.state.transaction(seed.reviewed)!.lines.single.id,
    'business': 'business',
    'businessTag': 'Meals',
  },
  'set_line_category': {
    'transactionId': seed.reviewed,
    'lineId': seed.state.transaction(seed.reviewed)!.lines.single.id,
    'categoryId': seed.groceries,
  },
  'split_line': {
    'transactionId': seed.reviewed,
    'lineId': seed.state.transaction(seed.reviewed)!.lines.single.id,
    'parts': [
      {'amountCents': -200, 'business': 'personal'},
      {'amountCents': -150, 'business': 'business', 'businessTag': 'Meals'},
    ],
  },
  'mark_imported_reviewed': <String, Object?>{},
  'update_schedule': {'scheduleId': seed.schedule, 'amountCents': -5000},
  'delete_transaction': {'transactionId': seed.unreviewed},
  'create_transfer': {
    'fromAccountId': seed.checking,
    'toAccountId': seed.spare,
    'amountCents': 2500,
    'date': '2026-11-20',
  },
  'reconcile': {
    'accountId': seed.spare,
    'date': '2026-11-20',
    'bankBalanceCents': 1000,
    'addAdjustment': true,
  },
  'add_account': {
    'name': 'Travel card 1234',
    'type': 'creditCard',
    'startingBalanceCents': -12000,
    'date': '2026-11-20',
  },
  'archive_account': {'accountId': seed.spare},
  'unarchive_account': {'accountId': seed.closed},
  'create_category_group': {'name': 'Giving'},
  'set_automation_mode': {'categoryId': seed.groceries, 'mode': 'auto'},
  'set_priority': {
    'categoryIds': [seed.dining, seed.groceries],
  },
  'assign_all_underfunded': {'month': '2026-11'},
  'reduce_overfunding': {'month': '2026-11'},
  'delete_schedule': {'scheduleId': seed.schedule},
  'enter_schedule': {'scheduleId': seed.schedule},
  'create_business_tag': {
    'name': 'Conference fees',
    'line': '27a (other)',
    'rule': 'full',
  },
  'set_business_use': {'tag': 'Car & truck', 'year': 2026, 'percent': 40},
};

void main() {
  group('the write tools (ticket 13)', () {
    test('every tool writes one group as mcp:<client>', () async {
      for (final name in _examples(_Seed()).keys) {
        final seed = _Seed();
        final before = seed.log.readAll().length;
        final result = await _call(seed, name, _examples(seed)[name]!);
        expect(result.isError, isFalse, reason: '$name: ${result.text}');

        final written = seed.log.readAll().skip(before).toList();
        expect(written, isNotEmpty, reason: name);
        expect(written.map((event) => event.groupId).toSet(), {
          result.content['groupId'],
        }, reason: name);
        expect(
          written.every((event) => event.actor.value == 'mcp:Claude Desktop'),
          isTrue,
          reason: name,
        );
        expect(result.content['actor'], 'mcp:Claude Desktop');
        expect(result.content['changes'], written.length);
        expect(
          (await seed.store.read()).single.book.lastUsedBy,
          'Claude Desktop',
        );
      }
    });

    test('create_transaction leaves the line Unreviewed', () async {
      final seed = _Seed();
      final result = await _call(seed, 'create_transaction', {
        'accountId': seed.checking,
        'date': '2026-11-20',
        'amountCents': -1299,
        'payee': 'Corner Bistro',
        'lines': [
          {
            'amountCents': -1299,
            'categoryId': seed.groceries,
            'business': 'business',
            'businessTag': 'Meals',
          },
        ],
      });
      expect(result.isError, isFalse);
      final transactionId =
          seed.eventsOf(result).single.payload['transactionId'] as String;
      final line = seed.state.transaction(transactionId)!.lines.single;
      expect(line.category, seed.groceries);
      expect(line.business, const Business('Meals'));
      // A person's tap is still the only thing that marks it Reviewed.
      expect(line.reviewed, isFalse);
    });

    test('set_average_target averages the 3 months before, and list_targets '
        'shows it', () async {
      final seed = _Seed();
      final result = await _call(seed, 'set_average_target', {
        'categoryId': seed.groceries,
      });
      expect(result.isError, isFalse, reason: result.text);
      expect(seed.state.target(seed.groceries), isA<AverageSpendingTarget>());

      final listed = await _call(seed, 'list_targets', {'month': '2026-11'});
      final target = (listed.content['targets'] as List).cast<Map>().firstWhere(
        (target) => target['categoryId'] == seed.groceries,
      );
      expect(target['kind'], 'average');
      expect(target['months'], 3);
      // October's 25.99 over Aug–Oct, rounded up to the cent.
      expect(target['amountCents'], 867);
      expect(target['neededCents'], 867);

      final refused = await _call(seed, 'set_average_target', {
        'categoryId': seed.groceries,
        'months': 0,
      });
      expect(refused.isError, isTrue);
      expect(refused.content['error'], '“months” must be 1 or more.');
    });

    test(
      'amountCents must be whole cents: 1250.7 is refused, 1250.0 is not',
      () async {
        final seed = _Seed();
        final before = seed.log.readAll().length;
        for (final name in ['assign', 'create_transaction']) {
          final refused = await _call(seed, name, {
            ..._examples(seed)[name]!,
            'amountCents': 1250.7,
          });
          expect(refused.isError, isTrue, reason: name);
          expect(refused.content['error'], contains('whole'), reason: name);
        }
        final lineRefused = await _call(seed, 'create_transaction', {
          ..._examples(seed)['create_transaction']!,
          'lines': [
            {'amountCents': -1299.5, 'categoryId': seed.groceries},
          ],
        });
        expect(lineRefused.isError, isTrue);
        expect(seed.log.readAll(), hasLength(before));

        final whole = await _call(seed, 'assign', {
          'categoryId': seed.dining,
          'month': '2026-11',
          'amountCents': 1250.0,
        });
        expect(whole.isError, isFalse, reason: whole.text);
        expect(
          seed.state.assigned(seed.dining, CalendarMonth(2026, 11)).cents,
          1250,
        );
      },
    );

    test(
      'MCP cannot edit a Reconciled transaction or set Reconciled',
      () async {
        final seed = _Seed();
        final person = BudgetEngine(
          log: seed.log,
          deviceId: 'test-device',
          actor: Actor.userAndroid,
        );
        expect(
          person.execute(
            EditTransaction(
              transactionId: seed.reviewed,
              cleared: ClearedStatus.reconciled,
            ),
          ),
          isA<Accepted>(),
        );
        final before = seed.log.readAll().length;
        final edit = await _call(seed, 'update_transaction', {
          'transactionId': seed.reviewed,
          'memo': 'sneaky',
          'confirmReconciled': true,
        });
        expect(edit.isError, isTrue);
        expect(edit.content['error'], contains('in the app'));

        final set = await _call(seed, 'update_transaction', {
          'transactionId': seed.unreviewed,
          'cleared': 'reconciled',
        });
        expect(set.isError, isTrue);
        expect(set.content['error'], contains('in the app'));
        expect(seed.log.readAll(), hasLength(before));
      },
    );

    test('a group survives a revert and shows in Change History', () async {
      final seed = _Seed();
      final result = await _call(seed, 'assign', {
        'categoryId': seed.dining,
        'month': '2026-11',
        'amountCents': 5000,
      });
      final groupId = result.content['groupId'] as String;
      expect(
        seed.state.assigned(seed.dining, CalendarMonth(2026, 11)).cents,
        5000,
      );
      expect(result.content['summary'], isNotNull);

      final person = BudgetEngine(
        log: seed.log,
        deviceId: 'test-device',
        actor: Actor.userAndroid,
      );
      expect(person.execute(RevertGroup(groupId: groupId)), isA<Accepted>());
      expect(
        seed.state.assigned(seed.dining, CalendarMonth(2026, 11)).cents,
        0,
      );
      expect(person.history.entry(groupId)!.revertedBy, isNotNull);
    });

    test('suggest_review fills the memo in the same change', () async {
      final seed = _Seed();
      final before = seed.log.readAll().length;
      final result = await _call(seed, 'suggest_review', {
        'transactionId': seed.unreviewed,
        'lineId': seed.state.transaction(seed.unreviewed)!.lines.single.id,
        'categoryId': seed.groceries,
        'business': 'personal',
        'memo': 'Paper bowls',
      });
      expect(result.isError, isFalse, reason: result.text);
      final transaction = seed.state.transaction(seed.unreviewed)!;
      expect(transaction.memo, 'Paper bowls');
      expect(transaction.lines.single.reviewed, isFalse);
      final added = seed.log.readAll().skip(before).toList();
      expect(added, hasLength(2));
      expect(added.map((e) => e.groupId).toSet(), hasLength(1));
    });

    test('suggest_review fills values and never marks Reviewed', () async {
      final seed = _Seed();
      final lineId = seed.state.transaction(seed.unreviewed)!.lines.single.id;
      final result = await _call(seed, 'suggest_review', {
        'transactionId': seed.unreviewed,
        'lineId': lineId,
        'categoryId': seed.groceries,
        'business': 'personal',
      });
      expect(result.isError, isFalse);
      final line = seed.state.transaction(seed.unreviewed)!.lines.single;
      expect(line.category, seed.groceries);
      expect(line.business, const Personal());
      expect(line.reviewed, isFalse);
      expect(
        seed.state.reviewQueue.map((item) => item.transaction.id),
        contains(seed.unreviewed),
      );

      // A person's ReviewLine still finishes the job.
      final person = BudgetEngine(
        log: seed.log,
        deviceId: 'test-device',
        actor: Actor.userAndroid,
      );
      person.execute(
        ReviewLine(
          transactionId: seed.unreviewed,
          lineId: lineId,
          category: line.category,
          business: line.business,
        ),
      );
      expect(
        seed.state.transaction(seed.unreviewed)!.lines.single.reviewed,
        isTrue,
      );

      // And on a Reviewed line there is nothing to suggest.
      final reviewed = seed.state.transaction(seed.reviewed)!.lines.single;
      final refused = await _call(seed, 'suggest_review', {
        'transactionId': seed.reviewed,
        'lineId': reviewed.id,
        'categoryId': seed.groceries,
      });
      expect(refused.isError, isTrue);
      expect(refused.content['error'], contains('already Reviewed'));
      expect(
        seed.state.transaction(seed.reviewed)!.lines.single.category,
        seed.dining,
      );
    });

    test('retag_line changes a Reviewed line, which stays Reviewed', () async {
      final seed = _Seed();
      final lineId = seed.state.transaction(seed.reviewed)!.lines.single.id;
      final result = await _call(seed, 'retag_line', {
        'transactionId': seed.reviewed,
        'lineId': lineId,
        'business': 'business',
        'businessTag': 'Meals',
      });
      expect(result.isError, isFalse, reason: result.text);
      var line = seed.state.transaction(seed.reviewed)!.lines.single;
      expect(line.business, const Business('Meals'));
      expect(line.category, seed.dining);
      expect(line.reviewed, isTrue);

      // A gift on a Reviewed line needs a recipient.
      final gift = await _call(seed, 'retag_line', {
        'transactionId': seed.reviewed,
        'lineId': lineId,
        'business': 'business',
        'businessTag': 'Gifts',
      });
      expect(gift.isError, isTrue);
      expect(gift.content['error'], contains('recipient'));
      line = seed.state.transaction(seed.reviewed)!.lines.single;
      expect(line.business, const Business('Meals'));

      final missing = await _call(seed, 'retag_line', {
        'transactionId': seed.reviewed,
        'lineId': lineId,
      });
      expect(missing.isError, isTrue);

      // Unless the person will name the recipient later in the app.
      final waiting = await _call(seed, 'retag_line', {
        'transactionId': seed.reviewed,
        'lineId': lineId,
        'business': 'business',
        'businessTag': 'Gifts',
        'recipientNeeded': true,
      });
      expect(waiting.isError, isFalse, reason: waiting.text);
      line = seed.state.transaction(seed.reviewed)!.lines.single;
      expect(line.business, const Business('Gifts'));
      expect(line.recipient, isNull);
      expect(line.reviewed, isTrue);

      // A client with an older tool list sends the flag as text.
      final personal = await _call(seed, 'retag_line', {
        'transactionId': seed.reviewed,
        'lineId': lineId,
        'business': 'personal',
      });
      expect(personal.isError, isFalse, reason: personal.text);
      final asText = await _call(seed, 'retag_line', {
        'transactionId': seed.reviewed,
        'lineId': lineId,
        'business': 'business',
        'businessTag': 'Gifts',
        'recipientNeeded': 'true',
      });
      expect(asText.isError, isFalse, reason: asText.text);

      final wrongType = await _call(seed, 'retag_line', {
        'transactionId': seed.reviewed,
        'lineId': lineId,
        'business': 'personal',
        'recipientNeeded': 'yes',
      });
      expect(wrongType.isError, isTrue);
    });

    test(
      'split_line splits a Reviewed line, whose parts stay Reviewed',
      () async {
        final seed = _Seed();
        final lineId = seed.state.transaction(seed.reviewed)!.lines.single.id;
        final result = await _call(seed, 'split_line', {
          'transactionId': seed.reviewed,
          'lineId': lineId,
          'parts': [
            {
              'amountCents': -200,
              'business': 'business',
              'businessTag': 'Gifts',
              'recipient': 'Sam',
            },
            {
              'amountCents': -150,
              'business': 'business',
              'businessTag': 'Gifts',
              'recipient': 'Ari',
            },
          ],
        });
        expect(result.isError, isFalse, reason: result.text);
        final lines = seed.state.transaction(seed.reviewed)!.lines;
        expect(lines.map((line) => line.amount.cents), [-200, -150]);
        expect(lines.map((line) => line.recipient), ['Sam', 'Ari']);
        expect(lines.first.id, lineId);
        expect(lines.every((line) => line.category == seed.dining), isTrue);
        expect(lines.every((line) => line.reviewed), isTrue);

        final short = await _call(seed, 'split_line', {
          'transactionId': seed.reviewed,
          'lineId': lineId,
          'parts': [
            {'amountCents': -100, 'business': 'personal'},
            {'amountCents': -50, 'business': 'personal'},
          ],
        });
        expect(short.isError, isTrue);
        expect(short.content['error'], contains('add up'));

        final one = await _call(seed, 'split_line', {
          'transactionId': seed.reviewed,
          'lineId': lineId,
          'parts': [
            {'amountCents': -200, 'business': 'personal'},
          ],
        });
        expect(one.isError, isTrue);
      },
    );

    test('update_transaction changes a one-line amount', () async {
      final seed = _Seed();
      final result = await _call(seed, 'update_transaction', {
        'transactionId': seed.unreviewed,
        'amountCents': -5000,
      });
      expect(result.isError, isFalse, reason: result.text);
      final transaction = seed.state.transaction(seed.unreviewed)!;
      expect(transaction.amount, const Money(-5000));
      expect(transaction.lines.single.amount, const Money(-5000));

      final zero = await _call(seed, 'update_transaction', {
        'transactionId': seed.unreviewed,
        'amountCents': 0,
      });
      expect(zero.isError, isTrue);
      expect(zero.content['error'], contains('delete it in the app'));
    });

    test('a repeated write says it may already have gone through', () async {
      final seed = _Seed();
      final lineId = seed.state.transaction(seed.unreviewed)!.lines.single.id;
      final arguments = {
        'transactionId': seed.unreviewed,
        'lineId': lineId,
        'business': 'personal',
      };
      expect((await _call(seed, 'suggest_review', arguments)).isError, isFalse);

      final again = await _call(seed, 'suggest_review', arguments);
      expect(again.isError, isTrue);
      expect(again.content['error'], contains('already has those values'));
      expect(again.content['error'], contains('get_change_history'));
    });

    test('mark_imported_reviewed marks only imported lines', () async {
      final seed = _Seed();
      final result = await _call(seed, 'mark_imported_reviewed', const {});
      expect(result.isError, isFalse, reason: result.text);
      expect(result.content['changes'], 1);
      expect(result.content['summary'], 'Marked Sample Market −25.99 Reviewed');
      expect(
        seed.state.transaction(seed.imported)!.lines.single.reviewed,
        isTrue,
      );
      // The bank-style line a person never reviewed stays in Review.
      expect(
        seed.state.transaction(seed.unreviewed)!.lines.single.reviewed,
        isFalse,
      );

      final again = await _call(seed, 'mark_imported_reviewed', const {});
      expect(again.isError, isTrue);

      final undo = await _call(seed, 'revert_change', {
        'groupId': result.content['groupId'],
      });
      expect(undo.isError, isFalse, reason: undo.text);
      expect(
        seed.state.transaction(seed.imported)!.lines.single.reviewed,
        isFalse,
      );
    });

    test('rename_category keeps the group, Assignments and lines', () async {
      final seed = _Seed();
      final result = await _call(seed, 'rename_category', {
        'categoryId': seed.groceries,
        'name': 'Food',
      });
      expect(result.isError, isFalse);
      final category = seed.state.category(seed.groceries)!;
      expect(category.name, 'Food');
      expect(category.groupId, seed.group);
      expect(
        seed.state.assigned(seed.groceries, CalendarMonth(2026, 11)).cents,
        30000,
      );
      expect(result.content['summary'], 'Set name of Groceries');
    });

    test('set_line_category keeps a Reviewed line Reviewed', () async {
      final seed = _Seed();
      final before = seed.state.transaction(seed.reviewed)!.lines.single;
      final result = await _call(seed, 'set_line_category', {
        'transactionId': seed.reviewed,
        'lineId': before.id,
        'categoryId': seed.groceries,
      });
      expect(result.isError, isFalse, reason: result.text);
      final line = seed.state.transaction(seed.reviewed)!.lines.single;
      expect(line.category, seed.groceries);
      expect(line.reviewed, isTrue);
      expect(line.business, before.business);
    });

    test('rename_account refuses a full card number', () async {
      final seed = _Seed();
      final result = await _call(seed, 'rename_account', {
        'accountId': seed.checking,
        'name': 'Card 4111 1111 1111 1111',
      });
      expect(result.isError, isTrue);
    });

    test('set_account_type changes the type and its card math', () async {
      final seed = _Seed();
      final result = await _call(seed, 'set_account_type', {
        'accountId': seed.checking,
        'type': 'creditCard',
      });
      expect(result.isError, isFalse, reason: result.text);
      final account = seed.state.account(seed.checking)!;
      expect(account.type, AccountType.creditCard);
      // The name, transactions and balances stay.
      expect(account.name, 'Checking');
      expect(seed.state.balance(seed.checking).cents, 413286);
      // The Card Payment Category was created in the same change, and Change
      // History reads the group.
      expect(
        seed.state.cardPaymentCategory(seed.checking)!.name,
        'Checking Payment',
      );
      final paymentId = seed.state.cardPaymentCategory(seed.checking)!.id;
      // Change History reads the group; the payment category's events ride
      // along in it.
      expect(
        result.content['summary'],
        'Changed the type of Checking and 2 more changes',
      );

      // The type list is closed.
      final bad = await _call(seed, 'set_account_type', {
        'accountId': seed.checking,
        'type': 'loan',
      });
      expect(bad.isError, isTrue);
      expect(bad.content['error'], contains('must be one of'));

      final same = await _call(seed, 'set_account_type', {
        'accountId': seed.checking,
        'type': 'creditCard',
      });
      expect(same.isError, isTrue);

      final unknown = await _call(seed, 'set_account_type', {
        'accountId': 'nope',
        'type': 'cash',
      });
      expect(unknown.isError, isTrue);

      // The change is one revertable group, like every MCP write.
      final undone = await _call(seed, 'revert_change', {
        'groupId': result.content['groupId'],
      });
      expect(undone.isError, isFalse, reason: undone.text);
      expect(seed.state.account(seed.checking)!.type, AccountType.checking);

      // Reverting deleted the payment category, so converting back makes a
      // fresh live one instead of reusing the ghost id.
      final again = await _call(seed, 'set_account_type', {
        'accountId': seed.checking,
        'type': 'creditCard',
      });
      expect(again.isError, isFalse, reason: again.text);
      final payment = seed.state.cardPaymentCategory(seed.checking);
      expect(payment, isNotNull);
      expect(payment!.id, isNot(paymentId));
      expect(seed.state.category(payment.id), isNotNull);

      // The new category takes money, then the person redoes the reverted
      // change: the ghost payment category stays deleted and this one stays
      // the one mapped payment category (the core fix the redo path needs).
      final funded = await _call(seed, 'assign', {
        'categoryId': payment.id,
        'month': '2026-11',
        'amountCents': 4000,
      });
      expect(funded.isError, isFalse, reason: funded.text);

      final person = BudgetEngine(
        log: seed.log,
        deviceId: 'test-device',
        actor: Actor.userAndroid,
      );
      final redo = person.execute(
        RevertGroup(groupId: undone.content['groupId'] as String),
      );
      expect(redo, isA<Accepted>(), reason: redo.toString());
      final state = seed.state;
      expect(
        state.categories
            .where((category) => category.cardAccountId == seed.checking)
            .map((category) => category.id),
        [payment.id],
      );
      expect(state.category(paymentId), isNull);
      expect(state.cardPaymentCategory(seed.checking)!.id, payment.id);
      expect(state.assigned(payment.id, CalendarMonth(2026, 11)).cents, 4000);
      // The seed's −48.20 uncategorized spend rode into the payment
      // category with the conversion, and its 4,210.55 opening balance, which
      // went to Ready to Assign as cash, came back out of it now that the
      // account is a card: 40.00 + 48.20 − 4,210.55.
      expect(
        state.available(payment.id, CalendarMonth(2026, 11)).cents,
        -412235,
      );
    });

    test('revert_change undoes an MCP or a person’s change', () async {
      final seed = _Seed();
      final created = await _call(seed, 'create_category', {
        'groupId': seed.group,
        'name': 'Coffee',
      });
      final groupId = created.content['groupId'] as String;
      expect(
        seed.state.categories.where((category) => category.name == 'Coffee'),
        hasLength(1),
      );

      final reverted = await _call(seed, 'revert_change', {'groupId': groupId});
      expect(reverted.isError, isFalse);
      expect(
        seed.state.categories.where((category) => category.name == 'Coffee'),
        isEmpty,
      );

      // A change made in the app, as Change History lists it.
      final personGroup = seed.log
          .readAll()
          .lastWhere(
            (event) =>
                event.actor.isPerson && event.type == EventType.scheduleCreated,
          )
          .groupId;
      final undone = await _call(seed, 'revert_change', {
        'groupId': personGroup,
      });
      expect(undone.isError, isFalse, reason: undone.text);
      expect(seed.state.schedule(seed.schedule), isNull);

      final unknown = await _call(seed, 'revert_change', {'groupId': 'nope'});
      expect(unknown.content['error'], 'No change with that group id.');
    });
  });

  group('deletes and app tools (asked for in a chat)', () {
    test('delete_transaction is one change that revert brings back', () async {
      final seed = _Seed();
      final deleted = await _call(seed, 'delete_transaction', {
        'transactionId': seed.unreviewed,
      });
      expect(deleted.isError, isFalse, reason: deleted.text);
      expect(seed.state.transaction(seed.unreviewed), isNull);

      final back = await _call(seed, 'revert_change', {
        'groupId': deleted.content['groupId'],
      });
      expect(back.isError, isFalse, reason: back.text);
      expect(seed.state.transaction(seed.unreviewed)!.payee, 'Corner Bistro');
    });

    test('a revert that would mark a line Reviewed is refused', () async {
      final seed = _Seed();
      final line = seed.state.transaction(seed.unreviewed)!.lines.single.id;
      // The person reviews a line in the app, an AI app undoes that, and
      // then is asked to undo the undo.
      BudgetEngine(
        log: seed.log,
        deviceId: 'test-device',
        actor: Actor.userAndroid,
      ).execute(
        ReviewLine(
          transactionId: seed.unreviewed,
          lineId: line,
          category: seed.groceries,
          business: const Personal(),
        ),
      );
      final review = seed.log.readAll().last.groupId;
      final undone = await _call(seed, 'revert_change', {'groupId': review});
      expect(undone.isError, isFalse, reason: undone.text);
      expect(
        seed.state.transaction(seed.unreviewed)!.lines.single.reviewed,
        isFalse,
      );

      final redo = await _call(seed, 'revert_change', {
        'groupId': undone.content['groupId'],
      });
      expect(redo.isError, isTrue);
      expect(redo.content['error'], contains('would mark a line Reviewed'));
      expect(
        seed.state.transaction(seed.unreviewed)!.lines.single.reviewed,
        isFalse,
      );
    });

    test('archive_account refuses an account with money in it', () async {
      final seed = _Seed();
      final result = await _call(seed, 'archive_account', {
        'accountId': seed.checking,
      });
      expect(result.isError, isTrue);
      expect(seed.state.account(seed.checking)!.archived, isFalse);
    });

    test('list_schedules lists them, and the summary does too', () async {
      final seed = _Seed();
      final listed = await _call(seed, 'list_schedules', const {});
      final schedule = (listed.content['schedules'] as List).single as Map;
      expect(schedule['id'], seed.schedule);
      expect(schedule['payee'], 'Phone bill');
      expect(schedule['amountCents'], -4500);
      expect(schedule['nextDue'], '2026-12-03');

      final views = buildMcpViews(
        budgetId: seed.budgetId,
        events: seed.log.readAll(),
        now: DateTime(2026, 11, 20),
        platform: 'test',
      );
      final fromViews = await McpViewReads(
        files: _ViewFiles(views),
        mode: McpMode.readOnly,
        now: DateTime(2026, 11, 20),
      ).call(ToolRequest('list_schedules', seed.args()));
      expect(fromViews.content['schedules'], listed.content['schedules']);

      // The app lists its write tools, so an older cloud server can offer
      // one added since it was built.
      final published = [
        for (final json in views.index['writeTools']! as List)
          ToolSpec.fromJson(json)!,
      ];
      expect(
        published.map((spec) => spec.name),
        BudgetTools.writeSpecs.map((spec) => spec.name),
      );
      final delete = published.singleWhere(
        (spec) => spec.name == 'delete_transaction',
      );
      expect(delete.writes, isTrue);
      expect(delete.destructive, isTrue);
      expect(delete.required, ['budgetId', 'transactionId']);
    });
  });

  group('card and account numbers', () {
    test('a card-like payee is refused, not stored', () async {
      final seed = _Seed();
      final before = seed.log.readAll().length;
      final result = await _call(seed, 'create_transaction', {
        'accountId': seed.checking,
        'date': '2026-11-20',
        'amountCents': -1299,
        'payee': 'Card 4111 1111 1111 1111',
        'lines': [
          {'amountCents': -1299},
        ],
      });
      expect(result.isError, isTrue);
      expect(
        result.content['error'],
        "Account or card numbers can't be stored.",
      );
      expect(seed.log.readAll(), hasLength(before));
    });

    test('a routing or long number in a line or a name is refused', () async {
      final seed = _Seed();
      final routing = await _call(seed, 'create_transaction', {
        'accountId': seed.checking,
        'date': '2026-11-20',
        'amountCents': -1299,
        'lines': [
          {'amountCents': -1299, 'memo': 'routing 123456780'},
        ],
      });
      expect(routing.content['error'], contains("can't be stored"));

      final account = await _call(seed, 'create_category', {
        'groupId': seed.group,
        'name': 'Acct 12345678',
      });
      expect(account.content['error'], contains("can't be stored"));
    });

    test('an id list is never read as a card number', () async {
      // A v7 id can hold all-digit groups, like this one, so a list of ids
      // is left out of the check, as a single id is.
      final seed = _Seed();
      final result = await _call(seed, 'set_priority', {
        'categoryIds': ['01937123-4567-7890-8123-456789012345'],
      });
      expect(result.content['error'], 'No Category with that id.');
    });
  });

  group('the mode gate on writes', () {
    test('Read-only refuses every write tool and writes nothing', () async {
      final seed = _Seed(mode: McpMode.readOnly);
      final before = seed.log.readAll().length;
      for (final name in _examples(seed).keys) {
        final result = await _call(seed, name, _examples(seed)[name]!);
        expect(result.isError, isTrue, reason: name);
        expect(
          result.content['error'],
          'MCP is read-only for this budget.',
          reason: name,
        );
      }
      expect(seed.log.readAll(), hasLength(before));
    });

    test('Off refuses every write tool', () async {
      final seed = _Seed(mode: McpMode.off);
      final before = seed.log.readAll().length;
      for (final name in _examples(seed).keys) {
        final result = await _call(seed, name, _examples(seed)[name]!);
        expect(result.isError, isTrue, reason: name);
        expect(result.content['error'], contains('MCP is off'), reason: name);
      }
      expect(seed.log.readAll(), hasLength(before));
    });
  });

  group('never there', () {
    test(
      'no tool deletes a budget, account or Category, or marks Reviewed',
      () {
        // Only these two delete, and both are revertable.
        expect(
          BudgetTools.writeToolNames.where((name) => name.startsWith('delete')),
          {'delete_transaction', 'delete_schedule'},
        );
        expect(
          {
            for (final spec in BudgetTools.writeSpecs)
              if (spec.destructive) spec.name,
          },
          {'delete_transaction', 'delete_schedule'},
        );
        expect(
          BudgetTools.writeToolNames.intersection(BudgetTools.neverToolNames),
          isEmpty,
        );
        expect(BudgetTools.writeToolNames, isNot(contains('mark_reviewed')));
        expect(
          BudgetTools.writeSpecs.map((spec) => spec.name),
          containsAll([
            'create_transaction',
            'update_transaction',
            'split_transaction',
            'assign',
            'move_money',
            'create_schedule',
            'update_schedule',
            'set_target',
            'set_average_target',
            'clear_target',
            'create_category',
            'rename_category',
            'set_account_type',
            'archive_category',
            'suggest_review',
            'retag_line',
            'split_line',
            'mark_imported_reviewed',
            'revert_change',
            'delete_transaction',
            'create_transfer',
            'reconcile',
            'add_account',
            'archive_account',
            'unarchive_account',
            'create_category_group',
            'set_automation_mode',
            'set_priority',
            'assign_all_underfunded',
            'reduce_overfunding',
            'delete_schedule',
            'enter_schedule',
            'create_business_tag',
            'set_business_use',
          ]),
        );
        expect(BudgetTools.writeSpecs.every((spec) => spec.writes), isTrue);
        expect(BudgetTools.specs.every((spec) => !spec.writes), isTrue);
      },
    );

    test('a delete or Review tool still refuses', () async {
      final seed = _Seed();
      for (final name in [
        'delete_account',
        'delete_category',
        'mark_reviewed',
      ]) {
        final result = await _call(seed, name, const {});
        expect(result.isError, isTrue, reason: name);
        expect(result.content['error'], contains('Do it in the app'));
      }
    });
  });

  group('McpClient', () {
    test('names the Actor mcp:<client>, cleaned', () {
      expect(McpClient('Claude Desktop').actor.value, 'mcp:Claude Desktop');
      expect(McpClient('  Claude   Desktop ').name, 'Claude Desktop');
      expect(McpClient('').name, 'unknown');
      expect(McpClient('mcp:Claude').name, 'Claude');
      expect(McpClient.unknown.actor.value, 'mcp:unknown');
      expect(McpClient('x' * 100).name, hasLength(64));
    });
  });

  group('McpActivity', () {
    test('finds the newest change an AI app made', () async {
      final seed = _Seed();
      expect(McpActivity.latest(seed.log.readAll()), isNull);
      await _call(seed, 'assign', {
        'categoryId': seed.dining,
        'month': '2026-11',
        'amountCents': 5000,
      });
      final activity = McpActivity.latest(seed.log.readAll())!;
      expect(activity.client.name, 'Claude Desktop');
      expect(activity.summary, contains('Dining out'));
    });
  });
}

final class _ViewFiles implements McpViewFiles {
  _ViewFiles(this._views);

  final McpViewSet _views;

  @override
  Map<String, Object?>? get index => _views.index;

  @override
  Future<Map<String, Object?>?> open(String name) async => _views.files[name];
}
