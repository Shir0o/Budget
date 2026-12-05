import 'dart:convert';

import 'package:budget_core/budget_core.dart';

import 'book.dart';
import 'budgets.dart';
import 'page.dart';

part 'tools_views.dart';
part 'tools_writes.dart';

/// One tool call: its name and arguments, as a client sent them.
final class ToolRequest {
  const ToolRequest(this.name, [this.arguments = const {}]);

  final String name;
  final Map<String, Object?> arguments;

  /// [key] as a non-empty string, or a refusal.
  String requireString(String key) {
    final value = arguments[key];
    if (value is String && value.isNotEmpty) return value;
    throw _Refusal('“$key” is required.');
  }

  String? string(String key) => switch (arguments[key]) {
    final String value when value.isNotEmpty => value,
    _ => null,
  };

  /// [key] as a string with empty allowed, or null when it isn't given.
  String? text(String key) => switch (arguments[key]) {
    final String value => value,
    _ => null,
  };

  int? integer(String key) => switch (arguments[key]) {
    final int value => value,
    // A whole-number double (JSON may decode 1250.0 so) is fine; a
    // fraction is refused, never truncated.
    final double value =>
      value.isFinite && value == value.truncateToDouble()
          ? value.toInt()
          : throw _Refusal('“$key” must be a whole number.'),
    final String value => int.tryParse(value),
    _ => null,
  };

  bool? boolean(String key) => switch (arguments[key]) {
    final bool value => value,
    _ => null,
  };

  /// [key] inside [min]..[max], or [fallback] when it isn't given.
  int intIn(
    String key, {
    required int min,
    required int max,
    required int fallback,
  }) {
    final value = integer(key);
    if (value == null) return fallback;
    return value < min ? min : (value > max ? max : value);
  }

  /// A `YYYY-MM` argument, or [fallback].
  CalendarMonth month(String key, CalendarMonth fallback) {
    final value = string(key);
    if (value == null) return fallback;
    try {
      return CalendarMonth.parse(value);
    } on FormatException {
      throw _Refusal('“$key” must read YYYY-MM.');
    }
  }

  /// A `YYYY-MM-DD` argument, or null.
  CivilDate? date(String key) {
    final value = string(key);
    if (value == null) return null;
    try {
      return CivilDate.parse(value);
    } on FormatException {
      throw _Refusal('“$key” must read YYYY-MM-DD.');
    }
  }

  /// [key] as an int of cents, or a refusal.
  int requireInt(String key) {
    final value = integer(key);
    if (value == null) throw _Refusal('“$key” must be a whole number.');
    return value;
  }

  /// [key] as a required `YYYY-MM-DD`.
  CivilDate requireDate(String key) =>
      date(key) ?? (throw _Refusal('“$key” is required.'));

  /// One of [values] for [key], or a refusal.
  String requireOneOf(String key, Iterable<String> values) {
    final value = requireString(key);
    if (!values.contains(value)) {
      throw _Refusal('“$key” must be one of ${values.join(', ')}.');
    }
    return value;
  }
}

/// One tool's answer: the JSON object the client receives, with every string
/// redacted (ticket 13).
final class ToolResult {
  ToolResult(this.content, {this.isError = false});

  ToolResult.error(String message) : this({'error': message}, isError: true);

  final Map<String, Object?> content;
  final bool isError;

  String get text => jsonEncode(content);
}

/// One tool as the server lists it.
final class ToolSpec {
  const ToolSpec({
    required this.name,
    required this.description,
    this.arguments = const {},
    this.required = const [],
    this.writes = false,
    this.destructive = false,
  });

  final String name;
  final String description;

  /// Whether a call removes something. Each removal is still one change
  /// that `revert_change` brings back.
  final bool destructive;

  /// The JSON Schema properties of its arguments.
  final Map<String, Object?> arguments;
  final List<String> required;

  /// Whether the call changes the budget. The server marks the rest
  /// read-only (ticket 13).
  final bool writes;

  /// The spec as a cloud server lists it, and as the app publishes its
  /// write tools for one (ADR 0004, amended).
  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
    if (writes) 'writes': true,
    if (destructive) 'destructive': true,
  };

  /// The spec [json] describes, as [toJson] wrote it, or null when it isn't
  /// one.
  static ToolSpec? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final description = json['description'];
    final schema = json['inputSchema'];
    if (name is! String || description is! String || schema is! Map) {
      return null;
    }
    return ToolSpec(
      name: name,
      description: description,
      arguments: switch (schema['properties']) {
        final Map properties => properties.cast<String, Object?>(),
        _ => const {},
      },
      required: switch (schema['required']) {
        final List names => [
          for (final n in names)
            if (n is String) n,
        ],
        _ => const [],
      },
      writes: json['writes'] == true,
      destructive: json['destructive'] == true,
    );
  }

  Map<String, Object?> get inputSchema => {
    'type': 'object',
    'properties': arguments,
    if (required.isNotEmpty) 'required': required,
    'additionalProperties': false,
  };
}

/// The read tools ticket 13 lists, and the write tools Read-write mode adds.
/// Nothing here deletes a budget, an account or a Category; a deleted
/// transaction or schedule is one revertable change. Only
/// `mark_imported_reviewed` marks
/// lines Reviewed: those a one-time import brought in (ADR 0003, amended).
final class BudgetTools {
  BudgetTools({
    required this.store,
    required this.events,
    required this.writes,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final McpStore store;
  final EventSource events;
  final BudgetWrites writes;
  final DateTime Function() _now;

  static const _budgetId = {
    'type': 'string',
    'description': 'The budget id from list_budgets.',
  };
  static const _page = {
    'type': 'integer',
    'minimum': 1,
    'description': 'Page number, from 1.',
  };
  static const _limit = {
    'type': 'integer',
    'minimum': 1,
    'maximum': maxPageSize,
    'description': 'Results per page, at most $maxPageSize.',
  };

  /// The read tools, in ticket 13's order.
  static const specs = <ToolSpec>[
    ToolSpec(
      name: 'list_budgets',
      description:
          'Every budget this app has, with its MCP mode. Budgets set to Off '
          'are left out.',
    ),
    ToolSpec(
      name: 'get_month',
      description:
          'One month: Ready to Assign, then each Category’s Assigned, '
          'Covered (the part of Assigned made after spending had already '
          'put the Category below zero that month), Activity, Available and '
          'overspending, and what its Target needs.',
      arguments: {
        'budgetId': _budgetId,
        'month': {
          'type': 'string',
          'description': 'YYYY-MM. Defaults to this month.',
        },
      },
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'list_categories',
      description: 'Every Category group and Category, archived ones included.',
      arguments: {'budgetId': _budgetId},
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'list_accounts',
      description:
          'Every account with its balance and cleared balance, and net worth. '
          'Account names carry at most a last-4 suffix.',
      arguments: {'budgetId': _budgetId},
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'search_transactions',
      description:
          'Transactions newest first, filtered, at most $maxPageSize per page.',
      arguments: {
        'budgetId': _budgetId,
        'accountId': {'type': 'string'},
        'categoryId': {'type': 'string'},
        'from': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
        'to': {'type': 'string', 'description': 'YYYY-MM-DD, inclusive.'},
        'payee': {
          'type': 'string',
          'description': 'Case-insensitive contains.',
        },
        'reviewed': {
          'type': 'boolean',
          'description':
              'true: every line Reviewed. false: reviewable (on-budget, '
              'non-transfer) with any line still Unreviewed.',
        },
        'page': _page,
        'limit': _limit,
      },
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'get_transaction',
      description: 'One transaction, with its account and every line.',
      arguments: {
        'budgetId': _budgetId,
        'transactionId': {'type': 'string'},
      },
      required: ['budgetId', 'transactionId'],
    ),
    ToolSpec(
      name: 'list_unreviewed',
      description:
          'Unreviewed lines, newest first, and what each one still needs. '
          'Reading them never marks them Reviewed.',
      arguments: {'budgetId': _budgetId, 'page': _page, 'limit': _limit},
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'list_targets',
      description:
          'Each Category’s Target, Automation Mode and what it still needs '
          'this month.',
      arguments: {
        'budgetId': _budgetId,
        'month': {
          'type': 'string',
          'description': 'YYYY-MM. Defaults to this month.',
        },
      },
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'list_schedules',
      description:
          'Every Scheduled Transaction with its id, account, payee, amount, '
          'Category, how often it repeats and when it is next due.',
      arguments: {'budgetId': _budgetId},
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'get_forecast',
      description:
          'Scheduled Transactions expanded over the next months (at most 12).',
      arguments: {
        'budgetId': _budgetId,
        'months': {'type': 'integer', 'minimum': 1, 'maximum': 12},
        'month': {'type': 'string', 'description': 'YYYY-MM to start at.'},
      },
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'get_business_report',
      description:
          'One tax year’s Business Tags, deductible totals and every tagged '
          'line, at most $maxPageSize lines per page. Records only.',
      arguments: {
        'budgetId': _budgetId,
        'year': {'type': 'integer'},
        'page': _page,
        'limit': _limit,
      },
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'get_change_history',
      description:
          'Change History, newest first: what changed, who or what changed '
          'it, and whether it was reverted.',
      arguments: {
        'budgetId': _budgetId,
        'actor': {
          'type': 'string',
          'enum': [
            'person',
            'bankSync',
            'automation',
            'import',
            'mcp',
            'revert',
          ],
        },
        'page': _page,
        'limit': _limit,
      },
      required: ['budgetId'],
    ),
    ToolSpec(
      name: 'get_category_history',
      description:
          'One Category across months, newest first: each month’s Carry, '
          'Assigned, Activity and Available, and every transaction, '
          'Assignment (who made it, and from or to which Category money '
          'moved) and change in order, each with the Available it left. '
          'A Card Payment Category’s card spending is one row a month.',
      arguments: {
        'budgetId': _budgetId,
        'categoryId': {
          'type': 'string',
          'description': 'The Category id from list_categories.',
        },
        'month': {
          'type': 'string',
          'description': 'YYYY-MM, the newest month. Defaults to this month.',
        },
        'months': {
          'type': 'integer',
          'minimum': 1,
          'maximum': categoryHistoryMaxMonths,
          'description':
              'How many months back from month, at most '
              '$categoryHistoryMaxMonths. Defaults to 6.',
        },
      },
      required: ['budgetId', 'categoryId'],
    ),
  ];

  /// The write tools ticket 13 gives Read-write mode, as here they are.
  static final writeToolNames = {for (final tool in writeTools) tool.name};

  /// The write tools' specs, beside [specs] in the server's list.
  static final writeSpecs = [for (final tool in writeTools) tool.spec];

  /// Tools that never exist here (ticket 13): a line is Reviewed in the
  /// app, and a budget, account or Category is never deleted through MCP.
  /// The deletes MCP has, of a transaction or a Scheduled Transaction, are
  /// each one change that `revert_change` brings back.
  static const neverToolNames = {
    'mark_reviewed',
    'set_reviewed',
    'review_transaction',
    'delete_account',
    'delete_budget',
    'delete_category',
  };

  /// The answer to a [neverToolNames] call.
  static const neverMessage =
      'MCP can’t mark lines Reviewed or delete a budget, account or Category. '
      'Do it in the app.';

  /// Runs [request], [client] being the MCP client that sent it: its name
  /// becomes the Actor on every write, and the last-used line in Settings.
  Future<ToolResult> call(
    ToolRequest request, {
    McpClient client = McpClient.unknown,
  }) async {
    try {
      if (_spec(request.name) case final spec?) {
        return await _read(spec, request, client);
      }
      if (_writeTool(request.name) case final tool?) {
        return await _write(tool, request, client);
      }
      if (neverToolNames.contains(request.name)) {
        return ToolResult.error(neverMessage);
      }
      return ToolResult.error('No tool named “${request.name}”.');
    } on _Refusal catch (refusal) {
      return ToolResult.error(refusal.message);
    } on StateError catch (error) {
      return ToolResult.error(error.message);
    }
  }

  Future<ToolResult> _read(
    ToolSpec spec,
    ToolRequest request,
    McpClient client,
  ) async {
    if (spec.name == 'list_budgets') {
      return ToolResult(
        _redact({
          'budgets': [
            for (final budget in await store.read())
              if (budget.book.mode.allowsRead)
                {
                  'id': budget.id,
                  'name': budget.name,
                  'mode': budget.book.mode.label,
                },
          ],
        }),
      );
    }
    final budget = await _open(request);
    final log = await events.events(budget);
    await store.recordUse(budget.id, client.name, _now());
    final state = BudgetState.replay(log);
    final content = switch (spec.name) {
      'get_month' => _month(state, budget, request),
      'list_categories' => _categories(state, budget),
      'list_accounts' => _accounts(state, budget),
      'search_transactions' => _search(state, budget, request),
      'get_transaction' => _transaction(
        state,
        budget,
        request.requireString('transactionId'),
      ),
      'list_unreviewed' => _unreviewed(state, budget, request),
      'list_targets' => _targets(state, budget, request),
      'list_schedules' => _schedules(state, budget),
      'get_forecast' => _forecast(state, budget, request),
      'get_business_report' => _business(state, budget, request),
      'get_change_history' => _history(log, budget, request),
      'get_category_history' => _categoryHistory(state, log, budget, request),
      _ => throw _Refusal('No tool named “${spec.name}”.'),
    };
    return ToolResult(_redact(content));
  }

  ToolSpec? _spec(String name) {
    for (final spec in specs) {
      if (spec.name == name) return spec;
    }
    return null;
  }

  WriteTool? _writeTool(String name) {
    for (final tool in writeTools) {
      if (tool.name == name) return tool;
    }
    return null;
  }

  /// Whether reverting [command]'s group would turn a line that is
  /// Unreviewed now into a Reviewed one, which only a person may do (ADR
  /// 0003). Lines a revert brings back, such as a deleted transaction's,
  /// come back as they were.
  static bool _revertMarksReviewed(
    List<Event> all,
    RevertGroup command,
    Actor actor,
  ) {
    final log = InMemoryEventLog()..append(all);
    final engine = BudgetEngine(log: log, deviceId: 'mcp-check', actor: actor);
    final unreviewed = {
      for (final transaction in engine.state.transactions)
        for (final line in transaction.lines)
          if (!line.reviewed) line.id,
    };
    if (engine.execute(command) is! Accepted) return false;
    return engine.state.transactions.any(
      (transaction) => transaction.lines.any(
        (line) => line.reviewed && unreviewed.contains(line.id),
      ),
    );
  }

  /// Runs one write tool: Read-write only, one Event group, actor
  /// `mcp:<client>` (ticket 13).
  Future<ToolResult> _write(
    WriteTool tool,
    ToolRequest request,
    McpClient client,
  ) async {
    final budget = await _open(request);
    if (!budget.book.mode.allowsWrite) {
      return ToolResult.error('MCP is read-only for this budget.');
    }
    // A card or account number is refused before it can be stored, rather
    // than redacted afterwards (ticket 13).
    _checkNumbers(request.arguments);
    final command = tool.build(request, _thisMonth());
    if (command is RevertGroup) {
      final all = await events.events(budget);
      final entry = ChangeHistory.of(all).entry(command.groupId);
      if (entry == null) throw const _Refusal('No change with that group id.');
      if (_revertMarksReviewed(all, command, client.actor)) {
        throw const _Refusal(
          'Reverting that change would mark a line Reviewed. Revert it in '
          'the app’s Change History.',
        );
      }
    }
    final result = await writes.write(budget, command, client.actor);
    await store.recordUse(budget.id, client.name, _now());
    switch (result) {
      case Rejected(:final reason):
        return ToolResult.error(_rejection(reason));
      case Accepted(events: final written) when written.isNotEmpty:
        final groupId = written.first.groupId;
        final group = ToolCallGroup(
          budgetId: budget.id,
          id: groupId,
          client: client,
          events: written,
          summary: ChangeHistory.of(await events.events(budget))
              .entry(groupId)
              ?.summary,
        );
        return ToolResult(_redact(group.toJson()));
      case Accepted():
        return ToolResult.error(_noChange);
    }
  }

  /// Refuses [value]'s text if it looks like a card or account number
  /// (ticket 13). Ids are opaque values made here, so they are left out.
  void _checkNumbers(Object? value, {String? key}) {
    switch (value) {
      case final Map<Object?, Object?> map:
        for (final MapEntry(:key, :value) in map.entries) {
          _checkNumbers(value, key: key is String ? key : null);
        }
      case final List<Object?> list:
        for (final item in list) {
          _checkNumbers(item, key: key);
        }
      case final String text
          when (key == null || !_isId(key)) && containsSensitiveNumber(text):
        throw const _Refusal(_sensitiveNumber);
    }
  }

  /// The budget in [request], refusing one whose mode is Off.
  Future<McpBudget> _open(ToolRequest request) async {
    final id = request.requireString('budgetId');
    final budget = await store.budget(id);
    if (budget == null) throw const _Refusal('No budget with that id.');
    if (!budget.book.mode.allowsRead) {
      throw const _Refusal(
        'MCP is off for this budget. Turn it on in Settings → AI apps (MCP).',
      );
    }
    return budget;
  }

  Map<String, Object?> _month(
    BudgetState state,
    McpBudget budget,
    ToolRequest request,
  ) {
    final month = request.month('month', _thisMonth());
    return {
      'budgetId': budget.id,
      'month': month.toIso(),
      'readyToAssignCents': state.readyToAssign(month).cents,
      'categories': [
        for (final category in state.categories)
          {
            'id': category.id,
            'name': category.name,
            'group': state.categoryGroup(category.groupId)?.name ?? '',
            'archived': category.archived,
            'assignedCents': state.assigned(category.id, month).cents,
            'coveredCents': state.covered(category.id, month).cents,
            'activityCents': state.activity(category.id, month).cents,
            'availableCents': state.available(category.id, month).cents,
            'cashOverspentCents': state
                .cashOverspending(category.id, month)
                .cents,
            'creditOverspentCents': state
                .creditOverspending(category.id, month)
                .cents,
            'targetNeededCents': state.needed(category.id, month).cents,
          },
      ],
    };
  }

  Map<String, Object?> _categories(BudgetState state, McpBudget budget) => {
    'budgetId': budget.id,
    'groups': [
      for (final group in state.categoryGroups)
        {'id': group.id, 'name': group.name},
    ],
    'categories': [
      for (final category in state.categories)
        {
          'id': category.id,
          'name': category.name,
          'groupId': category.groupId,
          'archived': category.archived,
          'cardAccountId': category.cardAccountId,
        },
    ],
  };

  Map<String, Object?> _accounts(BudgetState state, McpBudget budget) => {
    'budgetId': budget.id,
    'netWorthCents': state.netWorth.cents,
    'accounts': [
      for (final account in state.accounts)
        {
          'id': account.id,
          'name': redactAccountName(account.name),
          'type': account.type.name,
          'onBudget': account.type.onBudget,
          'archived': account.archived,
          'balanceCents': state.balance(account.id).cents,
          'clearedBalanceCents': state.clearedBalance(account.id).cents,
        },
    ],
  };

  Map<String, Object?> _search(
    BudgetState state,
    McpBudget budget,
    ToolRequest request,
  ) {
    final accountId = request.string('accountId');
    final categoryId = request.string('categoryId');
    final from = request.date('from');
    final to = request.date('to');
    final payee = request.string('payee')?.toLowerCase();
    final reviewed = request.boolean('reviewed');
    final ordered = state.transactions.toList();
    final position = {for (final (i, t) in ordered.indexed) t.id: i};
    final matches =
        <Transaction>[
          for (final transaction in ordered)
            if (accountId == null || transaction.accountId == accountId)
              if (categoryId == null ||
                  transaction.lines.any((line) => line.category == categoryId))
                if (from == null || transaction.date.compareTo(from) >= 0)
                  if (to == null || transaction.date.compareTo(to) <= 0)
                    if (payee == null ||
                        transaction.payee.toLowerCase().contains(payee))
                      if (reviewed == null ||
                          (reviewed
                              ? transaction.lines.every((line) => line.reviewed)
                              : !transaction.isTransfer &&
                                    (state
                                            .account(transaction.accountId)
                                            ?.type
                                            .onBudget ??
                                        true) &&
                                    !transaction.lines.every(
                                      (line) => line.reviewed,
                                    )))
                        transaction,
        ]..sort((a, b) {
          final byDate = b.date.compareTo(a.date);
          return byDate != 0 ? byDate : position[b.id]! - position[a.id]!;
        });
    final page = paginate(
      matches,
      page: request.integer('page') ?? 1,
      limit: request.integer('limit') ?? defaultPageSize,
    );
    return {
      'budgetId': budget.id,
      ..._pageMeta(page),
      'transactions': [
        for (final transaction in page.items)
          _transactionJson(state, transaction),
      ],
    };
  }

  Map<String, Object?> _transaction(
    BudgetState state,
    McpBudget budget,
    String id,
  ) {
    final transaction = state.transaction(id);
    if (transaction == null) {
      throw const _Refusal('No transaction with that id.');
    }
    return {
      'budgetId': budget.id,
      'transaction': _transactionJson(state, transaction),
    };
  }

  Map<String, Object?> _transactionJson(
    BudgetState state,
    Transaction transaction,
  ) => {
    'id': transaction.id,
    'accountId': transaction.accountId,
    'account': _accountName(state, transaction.accountId),
    'date': transaction.date.toIso(),
    'payee': transaction.payee,
    'memo': transaction.memo,
    'amountCents': transaction.amount.cents,
    'cleared': transaction.cleared.name,
    'startingBalance': transaction.startingBalance,
    'transferAccountId': transaction.transferAccountId,
    'lines': [
      for (final line in transaction.lines)
        {
          'id': line.id,
          'amountCents': line.amount.cents,
          'categoryId': line.category,
          'category': _categoryName(state, line.category),
          'business': switch (line.business) {
            Personal() => 'personal',
            Business() => 'business',
            null => null,
          },
          'businessTag': switch (line.business) {
            Business(:final tag) => tag,
            _ => null,
          },
          'recipient': line.recipient,
          'memo': line.memo,
          'reviewed': line.reviewed,
        },
    ],
  };

  Map<String, Object?> _unreviewed(
    BudgetState state,
    McpBudget budget,
    ToolRequest request,
  ) {
    final queue = state.reviewQueue;
    final page = paginate(
      queue,
      page: request.integer('page') ?? 1,
      limit: request.integer('limit') ?? defaultPageSize,
    );
    return {
      'budgetId': budget.id,
      ..._pageMeta(page),
      'lines': [for (final item in page.items) _reviewItemJson(state, item)],
    };
  }

  Map<String, Object?> _reviewItemJson(BudgetState state, ReviewItem item) => {
    'transactionId': item.transaction.id,
    'lineId': item.line.id,
    'date': item.transaction.date.toIso(),
    'payee': item.transaction.payee,
    'account': _accountName(state, item.transaction.accountId),
    'amountCents': item.line.amount.cents,
    'needs': reviewNeed(
      category: item.line.category,
      business: item.line.business,
      recipient: item.line.recipient,
    )?.name,
  };

  Map<String, Object?> _targets(
    BudgetState state,
    McpBudget budget,
    ToolRequest request,
  ) {
    final month = request.month('month', _thisMonth());
    return {
      'budgetId': budget.id,
      'month': month.toIso(),
      'targets': [
        for (final category in state.categories)
          if (state.target(category.id) case final target?)
            {
              'categoryId': category.id,
              'category': category.name,
              'kind': switch (target) {
                RepeatingTarget() => 'repeating',
                ByDateTarget() => 'byDate',
                KeepAtLeastTarget() => 'keepAtLeast',
                DrivenByScheduleTarget() => 'schedule',
                AverageSpendingTarget() => 'average',
              },
              'amountCents': _amountOf(state, category.id, target, month),
              if (target case AverageSpendingTarget(:final months))
                'months': months,
              'automationMode': state.automationMode(category.id).name,
              'assignedCents': state.assigned(category.id, month).cents,
              'neededCents': state.needed(category.id, month).cents,
              'underfundedCents': state.underfunded(category.id, month).cents,
            },
      ],
    };
  }

  /// [target]'s amount in [month], or null for a Driven-by-schedule Target,
  /// which has none. An Average-spending Target's is that month's average.
  static int? _amountOf(
    BudgetState state,
    String categoryId,
    Target target,
    CalendarMonth month,
  ) => switch (target) {
    RepeatingTarget(:final amount) => amount.cents,
    ByDateTarget(:final amount) => amount.cents,
    KeepAtLeastTarget(:final amount) => amount.cents,
    DrivenByScheduleTarget() => null,
    AverageSpendingTarget() => state.targetHolding(categoryId, month)?.cents,
  };

  Map<String, Object?> _schedules(BudgetState state, McpBudget budget) => {
    'budgetId': budget.id,
    'schedules': [
      for (final schedule in state.schedules)
        {
          'id': schedule.id,
          'accountId': schedule.accountId,
          'account': _accountName(state, schedule.accountId),
          'payee': schedule.payee,
          'amountCents': schedule.amount.cents,
          'categoryId': schedule.category,
          'category': _categoryName(state, schedule.category),
          'every': schedule.every,
          'interval': schedule.interval.name,
          'nextDue': schedule.nextDue.toIso(),
          'memo': schedule.memo,
        },
    ],
  };

  Map<String, Object?> _forecast(
    BudgetState state,
    McpBudget budget,
    ToolRequest request,
  ) {
    final months = request.intIn('months', min: 1, max: 12, fallback: 12);
    final start = request.month('month', _thisMonth());
    final forecast = Forecast.of(state, start: start, months: months);
    return {
      'budgetId': budget.id,
      'startMonth': start.toIso(),
      'startingBalanceCents': forecast.startingBalance.cents,
      'months': [
        for (final month in forecast.months)
          {
            'month': month.month.toIso(),
            'inflowCents': month.inflow.cents,
            'outflowCents': month.outflow.cents,
            'balanceCents': month.balance.cents,
            'underfunded': month.isUnderfunded,
          },
      ],
    };
  }

  Map<String, Object?> _business(
    BudgetState state,
    McpBudget budget,
    ToolRequest request,
  ) {
    final year = request.integer('year') ?? _now().year;
    final report = state.businessReport(year);
    final page = paginate(
      report.lines,
      page: request.integer('page') ?? 1,
      limit: request.integer('limit') ?? defaultPageSize,
    );
    final summary = _businessSummary(budget, year, report);
    return {
      for (final entry in summary.entries)
        if (entry.key != 'warnings' && entry.key != 'footer')
          entry.key: entry.value,
      ..._pageMeta(page),
      'lines': [for (final line in page.items) _businessLineJson(line)],
      'warnings': summary['warnings'],
      'footer': summary['footer'],
    };
  }

  /// The report's totals, rows, warnings and footer: everything but its
  /// lines.
  Map<String, Object?> _businessSummary(
    McpBudget budget,
    int year,
    BusinessReport report,
  ) {
    return {
      'budgetId': budget.id,
      'year': year,
      'incomeCents': report.income.cents,
      'deductibleExpensesCents': report.deductibleExpenses.cents,
      'netCents': report.net.cents,
      'rows': [
        for (final row in report.rows)
          {
            'tag': row.tag.name,
            'line': row.tag.line,
            'rule': row.tag.rule.label,
            'grossCents': row.gross.cents,
            'deductibleCents': row.deductible.cents,
          },
      ],
      'warnings': [
        for (final warning in report.warnings) _warning(warning, year),
      ],
      'footer': businessReportFooter,
    };
  }

  Map<String, Object?> _businessLineJson(BusinessLine line) => {
    'date': line.transaction.date.toIso(),
    'payee': line.transaction.payee,
    'account': redactAccountName(line.account),
    'amountCents': line.line.amount.cents,
    'grossCents': line.gross.cents,
    'deductibleCents': line.deductible.cents,
    'tag': line.tag.name,
    'recipient': line.line.recipient,
    'reviewed': line.line.reviewed,
  };

  String _warning(BusinessWarning warning, int year) => switch (warning) {
    UnreviewedLines(:final count) =>
      '$count ${count == 1 ? 'line is' : 'lines are'} still Unreviewed in $year.',
    MissingBusinessUse(:final tag) =>
      'Business use % is not set for ${tag.name} in $year.',
    GiftWithoutRecipient(:final line) =>
      'A ${line.tag.name} line on ${line.transaction.date.toIso()} '
          'has no recipient.',
  };

  Map<String, Object?> _history(
    List<Event> events,
    McpBudget budget,
    ToolRequest request,
  ) {
    final actor = request.string('actor');
    final kind = switch (actor) {
      null => null,
      _ => ActorKind.values.asNameMap()[actor],
    };
    if (actor != null && kind == null) {
      throw const _Refusal('“actor” must name a kind of Actor.');
    }
    final history = ChangeHistory.of(events);
    final entries = history.entries(
      filter: HistoryFilter(actors: kind == null ? null : {kind}),
    );
    final page = paginate(
      entries,
      page: request.integer('page') ?? 1,
      limit: request.integer('limit') ?? defaultPageSize,
    );
    return {
      'budgetId': budget.id,
      ..._pageMeta(page),
      'entries': [for (final entry in page.items) _historyEntryJson(entry)],
    };
  }

  Map<String, Object?> _historyEntryJson(HistoryEntry entry) => {
    'groupId': entry.groupId,
    'time': entry.time.toIso8601String(),
    'actor': entry.actor.value,
    'by': entry.by?.value,
    'summary': entry.summary,
    'revertedBy': entry.revertedBy,
    'changes': [
      for (final change in entry.changes)
        {
          'label': change.label,
          'before': change.before,
          'after': change.after,
          'note': change.note,
        },
    ],
  };

  Map<String, Object?> _categoryHistory(
    BudgetState state,
    List<Event> events,
    McpBudget budget,
    ToolRequest request,
  ) {
    final categoryId = request.requireString('categoryId');
    final category = state.category(categoryId);
    if (category == null) throw const _Refusal('No Category with that id.');
    final history = CategoryHistory.of(
      state,
      ChangeHistory.of(events),
      categoryId,
    );
    return {
      'budgetId': budget.id,
      'categoryId': categoryId,
      'category': category.name,
      ...categoryHistoryWindow(
        [for (final month in history.months) _categoryMonthJson(state, month)],
        request,
        _thisMonth(),
      ),
    };
  }

  Map<String, Object?> _categoryMonthJson(
    BudgetState state,
    CategoryHistoryMonth month,
  ) => {
    'month': month.month.toIso(),
    'carryCents': month.carry.cents,
    'assignedCents': month.assigned.cents,
    'activityCents': month.activity.cents,
    'availableCents': month.available.cents,
    'items': [
      for (final item in month.items)
        {
          'kind': item.kind.name,
          'date': item.date.toIso(),
          'title': item.title,
          'amountCents': item.amount?.cents,
          'availableCents': item.balance?.cents,
          'actor': item.actor?.value,
          'transactionId': item.transactionId,
          'account': switch (item.accountId) {
            final String id => _accountName(state, id),
            null => null,
          },
          'groupId': item.groupId,
          'memo': item.memo,
        },
    ],
  };

  Map<String, Object?> _pageMeta(Page<Object?> page) => {
    'page': page.page,
    'pageSize': page.pageSize,
    'total': page.total,
    'hasMore': page.hasMore,
  };

  String _accountName(BudgetState state, String id) =>
      redactAccountName(state.account(id)?.name ?? 'Unknown account');

  String _categoryName(BudgetState state, String? id) => switch (id) {
    null => 'Uncategorized',
    readyToAssignCategory => 'Ready to Assign',
    final id => state.category(id)?.name ?? 'Unknown Category',
  };

  CalendarMonth _thisMonth() =>
      CalendarMonth.of(CivilDate.fromDateTime(_now()));

  /// [content] with every string redacted (ticket 13).
  /// [content] with every user string redacted (ticket 13). Ids are opaque
  /// values made here, never a card or account number, and a client must get
  /// them back unchanged to call the next tool.
  Map<String, Object?> _redact(Map<String, Object?> content) =>
      redactJson(content, skipKey: _isId)! as Map<String, Object?>;

  static bool _isId(String key) =>
      key == 'id' ||
      key == 'groupId' ||
      key.endsWith('Id') ||
      key.endsWith('Ids');
}

/// A refusal with a message the client sees: a bad argument, an unknown
/// budget, or a mode that doesn't allow the call.
final class _Refusal implements Exception {
  const _Refusal(this.message);

  final String message;
}
