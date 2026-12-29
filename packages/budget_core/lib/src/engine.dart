import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'actor.dart';
import 'asset.dart';
import 'bank_sync.dart';
import 'budget_state.dart';
import 'civil_date.dart';
import 'commands.dart';
import 'event.dart';
import 'event_log.dart';
import 'history.dart';
import 'hlc.dart';
import 'import_batch.dart';
import 'money.dart';
import 'redact_field.dart';
import 'review.dart';
import 'sensitive_numbers.dart';
import 'target.dart';

part 'engine_accounts.dart';
part 'engine_bank_sync.dart';
part 'engine_import.dart';
part 'engine_redact.dart';
part 'engine_schedules.dart';
part 'engine_targets.dart';

const _uuid = Uuid();

/// A new UUIDv7, used for Event, group and entity ids.
String newId() => _uuid.v7();

/// The one write path into a budget. It validates each [Command], appends
/// the resulting Event group to the [EventLog], and answers queries from
/// [state], a replay of the log.
final class BudgetEngine {
  BudgetEngine({
    required EventLog log,
    required this.deviceId,
    required this.actor,
    int Function()? nowMs,
  }) : _log = log,
       _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch),
       _events = log.readAll().toList() {
    _state = BudgetState.replay(_events);
    final latest = _events.isEmpty
        ? null
        : _events.reduce((a, b) => a.hlc.compareTo(b.hlc) >= 0 ? a : b).hlc;
    _clock = HlcClock(deviceId, nowMs: _nowMs, last: latest);
  }

  final String deviceId;
  final Actor actor;
  final EventLog _log;
  final int Function() _nowMs;
  final List<Event> _events;
  late final HlcClock _clock;
  late BudgetState _state;

  /// Counts accepted local Commands and edits. It deliberately ignores
  /// [merge] and [reloadFromLog]: the app uses this to sync after a person's
  /// change, not after the sync itself replays another device's Events.
  int _localMutationSeq = 0;
  int get localMutationSeq => _localMutationSeq;

  /// Called after an accepted local Command or import writes to the log.
  /// [merge] and [reloadFromLog] intentionally do not call it: syncing after
  /// another device's Events would loop.
  void Function()? onLocalChange;

  /// The budget as of the latest Event.
  BudgetState get state => _state;

  /// Every Event in the log, in HLC order.
  List<Event> get events => List.unmodifiable(_events);

  /// Appends Events another device wrote, as sync does, skipping any this
  /// device already has, and returns the ones it added.
  ///
  /// A union replayed in HLC order is the whole merge rule (ticket 06):
  /// [BudgetState.replay] already makes each field last writer wins, adds
  /// Assignments as deltas, lets a delete beat a concurrent edit and takes
  /// a split's lines as one whole set. This device's clock moves past
  /// everything the log now holds, so its next Event sorts after the merge.
  List<Event> merge(Iterable<Event> events) {
    final known = {for (final event in _events) event.id};
    final added = [
      for (final event in events)
        if (known.add(event.id)) event,
    ]..sort((a, b) => a.hlc.compareTo(b.hlc));
    if (added.isEmpty) return const [];
    // Redaction is the one rewrite of the log (ticket 11). Every Redacted
    // Event this device knows, and any arriving now, replaces the values it
    // names before an Event lands, so the old value never sits in this
    // store even for a moment.
    final targets = {
      for (final event in _events)
        if (event.type == EventType.redacted && event.actor.isPerson)
          ...redactTargets(event),
      for (final event in added)
        if (event.type == EventType.redacted && event.actor.isPerson)
          ...redactTargets(event),
    };
    final arrived = [
      for (final event in added) redactedEvent(event, targets) ?? event,
    ]..sort((a, b) => a.hlc.compareTo(b.hlc));
    _log.append(arrived);
    _events
      ..addAll(arrived)
      ..sort((a, b) => a.hlc.compareTo(b.hlc));
    _rewriteRedacted(targets);
    _state = BudgetState.replay(_events);
    _history = null;
    _clock.last = _events.last.hlc;
    return arrived;
  }

  /// Re-reads the underlying [EventLog] to pick up Events written by another
  /// process (such as `budget-mcp` on macOS). Returns true when the log
  /// changed and [state] was replayed.
  bool reloadFromLog() {
    final stored = _log.readAll().toList();
    if (stored.length == _events.length) {
      final known = {for (final event in _events) event.id};
      if (stored.every((event) => known.contains(event.id))) return false;
    }
    stored.sort((a, b) => a.hlc.compareTo(b.hlc));
    _events
      ..clear()
      ..addAll(stored);
    _state = BudgetState.replay(_events);
    _history = null;
    if (_events.isNotEmpty) _clock.last = _events.last.hlc;
    return true;
  }

  /// Replaces every value [targets] name in this log, in memory and in the
  /// store, leaving the rest alone.
  void _rewriteRedacted(Set<RedactTarget> targets) {
    if (targets.isEmpty) return;
    final rewritten = [
      for (final event in _events) ?redactedEvent(event, targets),
    ];
    if (rewritten.isEmpty) return;
    _log.rewrite(rewritten);
    _replaceEvents(rewritten);
  }

  /// Puts already-rewritten Events in place of the ones with the same ids.
  void _replaceEvents(List<Event> events) {
    final byId = {for (final event in events) event.id: event};
    for (var i = 0; i < _events.length; i++) {
      final rewritten = byId[_events[i].id];
      if (rewritten != null) _events[i] = rewritten;
    }
  }

  /// Change History as of the latest Event (ticket 11).
  ChangeHistory get history => _history ??= ChangeHistory.of(_events);
  ChangeHistory? _history;

  /// The budget as it was at the end of [date], read-only (ticket 11).
  BudgetState stateAsOf(CivilDate date) =>
      BudgetState.replay(eventsAsOf(_events, date));

  /// Runs [command]. A [RunAutomation] is recorded with actor
  /// `automation`, and a [CommitImport] with actor `import`. Reviewing an
  /// income line also starts an automation run for the current month, as its
  /// own group (ticket 08).
  ///
  /// [as] stamps this one Command with another Actor than [actor], for a
  /// request an AI app queued through Drive that this device now applies
  /// as `mcp:<client>`.
  ///
  /// [groupId] names the change instead of a fresh id, so a caller that may
  /// run the same request twice, such as an MCP edit request applied again
  /// after a sync stopped halfway, can tell it already went in. It must be
  /// unique to that request.
  CommandResult execute(Command command, {Actor? as, String? groupId}) {
    final before = _state;
    final result = _execute(command, as: as, groupId: groupId);
    if (result is Accepted &&
        command is! RunAutomation &&
        _reviewsIncome(before, result.events)) {
      final now = DateTime.fromMillisecondsSinceEpoch(_nowMs());
      _execute(
        RunAutomation(month: CalendarMonth.of(CivilDate.fromDateTime(now))),
      );
    }
    return result;
  }

  /// Runs [edits], each on a different transaction, as separate changes
  /// that each revert on their own, but replays the budget once instead of
  /// once per edit, so a store import that names hundreds of orders stays
  /// quick. Every edit is decided against the budget as it stood before the
  /// first, which is the same answer as running them one by one because no
  /// two touch the same transaction.
  List<CommandResult> executeEdits(List<EditTransaction> edits) {
    final ids = <String>{};
    for (final edit in edits) {
      if (!ids.add(edit.transactionId)) {
        throw ArgumentError.value(
          edit.transactionId,
          'edits',
          'Two edits change the same transaction',
        );
      }
    }
    final before = _state;
    final results = <CommandResult>[];
    final added = <Event>[];
    for (final edit in edits) {
      final result = _decide(edit, before, _Stamp(this, actor));
      results.add(result);
      if (result is Accepted) {
        _log.append(result.events);
        added.addAll(result.events);
      }
    }
    if (added.isEmpty) return results;
    _localMutationSeq++;
    onLocalChange?.call();
    _events.addAll(added);
    _state = BudgetState.replay(_events);
    _history = null;
    if (_reviewsIncome(before, added)) {
      final now = DateTime.fromMillisecondsSinceEpoch(_nowMs());
      _execute(
        RunAutomation(month: CalendarMonth.of(CivilDate.fromDateTime(now))),
      );
    }
    return results;
  }

  CommandResult _execute(Command command, {Actor? as, String? groupId}) {
    final stamp = _Stamp(this, switch (command) {
      RunAutomation() => Actor.automation,
      ImportBankTransactions() => Actor.bankSync,
      CommitImport() => Actor.imported,
      _ => as ?? actor,
    }, groupId: groupId);
    final result = _decide(command, _state, stamp);
    if (result is Accepted) {
      _localMutationSeq++;
      onLocalChange?.call();
      _log.append(result.events);
      _events.addAll(result.events);
      _state = BudgetState.replay(_events);
      _history = null;
    }
    return result;
  }
}

/// Fills in the Event envelope for one command's group.
final class _Stamp {
  _Stamp(this._engine, this.actor, {String? groupId})
    : budgetId = _engine.state.budget?.id ?? newId(),
      groupId = groupId ?? newId();

  final BudgetEngine _engine;
  final String budgetId;
  final String groupId;
  final Actor actor;

  Event event(String type, Map<String, Object?> payload, {Actor? actor}) =>
      Event(
        id: newId(),
        budgetId: budgetId,
        deviceId: _engine.deviceId,
        hlc: _engine._clock.tick(),
        actor: actor ?? this.actor,
        groupId: groupId,
        type: type,
        payload: payload,
      );
}

CommandResult _decide(Command command, BudgetState state, _Stamp stamp) {
  if (command is! CreateBudget && state.budget == null) {
    return const Rejected(Rejection.noBudget);
  }
  switch (command) {
    case CreateBudget(:final name):
      if (state.budget != null) {
        return const Rejected(Rejection.budgetAlreadyExists);
      }
      if (name.trim().isEmpty) return const Rejected(Rejection.nameRequired);
      if (_checkText([name]) case final rejected?) return rejected;
      return Accepted([
        stamp.event(EventType.budgetCreated, {'name': name.trim()}),
      ]);

    case AddAccount(:final name, :final type, :final startingBalance):
      if (name.trim().isEmpty) return const Rejected(Rejection.nameRequired);
      if (_checkText([name]) case final rejected?) return rejected;
      final accountId = newId();
      return Accepted([
        stamp.event(EventType.accountCreated, {
          'accountId': accountId,
          'name': name.trim(),
          'accountType': type.name,
        }),
        if (type == AccountType.creditCard)
          ..._cardPaymentCategory(state, stamp, accountId, name.trim()),
        if (type == AccountType.creditCard || !type.onBudget)
          _offBudgetStartingBalance(stamp, accountId, command)
        else
          _income(
            stamp,
            accountId: accountId,
            amount: startingBalance,
            date: command.asOf,
            payee: 'Starting Balance',
            // It is the bank's balance on that date.
            cleared: ClearedStatus.cleared,
            startingBalance: true,
          ),
      ]);

    case RecordIncome(:final accountId, :final amount):
      if (_checkAccount(state, accountId) case final rejected?) return rejected;
      if (!amount.isPositive) {
        return const Rejected(Rejection.incomeMustBePositive);
      }
      if (_checkText([command.payee]) case final rejected?) return rejected;
      return Accepted([
        _income(
          stamp,
          accountId: accountId,
          amount: amount,
          date: command.date,
          payee: command.payee.trim(),
        ),
      ]);

    case CreateTransaction(:final accountId, :final amount, :final lines):
      if (_checkAccount(state, accountId) case final rejected?) return rejected;
      if (_checkText([command.payee, command.memo]) case final rejected?) {
        return rejected;
      }
      if (_checkLines(state, amount, lines) case final rejected?) {
        return rejected;
      }
      return Accepted([
        stamp.event(EventType.transactionCreated, {
          'transactionId': newId(),
          'accountId': accountId,
          'date': command.date.toIso(),
          'payee': command.payee.trim(),
          'memo': command.memo.trim(),
          'cleared': ClearedStatus.uncleared.name,
          'amountCents': amount.cents,
          'lines': [for (final line in lines) _lineJson(line, stamp.actor)],
        }),
      ]);

    case Reconcile():
      return _reconcile(command, state, stamp);

    case EditTransaction():
      return _editTransaction(command, state, stamp);

    case CreateTransfer():
      return _createTransfer(command, state, stamp);

    case ReviewLine():
      return _reviewLine(command, state, stamp);

    case SuggestReview():
      return _suggestReview(command, state, stamp);

    case RetagLine():
      return _retagLine(command, state, stamp);
    case SplitLine():
      return _splitLine(command, state, stamp);

    case MarkImportedReviewed():
      return _markImportedReviewed(state, stamp);

    case DeleteTransaction(:final transactionId):
      final transaction = state.transaction(transactionId);
      if (transaction == null) {
        return const Rejected(Rejection.unknownTransaction);
      }
      // Both sides of a transfer go together.
      final pair = transaction.transferTransactionId;
      return Accepted([
        for (final id in [transactionId, ?pair])
          if (state.transaction(id) != null)
            stamp.event(EventType.transactionDeleted, {'transactionId': id}),
      ]);

    case CreateCategoryGroup(:final name):
      if (name.trim().isEmpty) return const Rejected(Rejection.nameRequired);
      if (_checkText([name]) case final rejected?) return rejected;
      return Accepted([
        stamp.event(EventType.categoryGroupCreated, {
          'categoryGroupId': newId(),
          'name': name.trim(),
        }),
      ]);

    case CreateCategory(:final groupId, :final name):
      if (state.categoryGroup(groupId) == null) {
        return const Rejected(Rejection.unknownCategoryGroup);
      }
      if (name.trim().isEmpty) return const Rejected(Rejection.nameRequired);
      if (_checkText([name]) case final rejected?) return rejected;
      return Accepted([
        stamp.event(EventType.categoryCreated, {
          'categoryId': newId(),
          'categoryGroupId': groupId,
          'name': name.trim(),
        }),
      ]);

    case RenameCategory(:final categoryId, :final name):
      // A hidden (archived) Category can be renamed too: nothing else about
      // it changes.
      final category = state.category(categoryId);
      if (category == null) return const Rejected(Rejection.unknownCategory);
      if (_checkName(name, category.name) case final rejected?) {
        return rejected;
      }
      return Accepted([
        stamp.event(EventType.categoryRenamed, {
          'categoryId': categoryId,
          'name': name.trim(),
        }),
      ]);

    case RenameCategoryGroup(:final groupId, :final name):
      final group = state.categoryGroup(groupId);
      if (group == null) return const Rejected(Rejection.unknownCategoryGroup);
      if (_checkName(name, group.name) case final rejected?) return rejected;
      return Accepted([
        stamp.event(EventType.categoryGroupRenamed, {
          'categoryGroupId': groupId,
          'name': name.trim(),
        }),
      ]);

    case RenameAccount(:final accountId, :final name):
      final account = state.account(accountId);
      if (account == null) return const Rejected(Rejection.unknownAccount);
      if (_checkName(name, account.name) case final rejected?) return rejected;
      return Accepted([
        stamp.event(EventType.accountRenamed, {
          'accountId': accountId,
          'name': name.trim(),
        }),
      ]);

    case SetAccountType(:final accountId, :final type):
      final account = state.account(accountId);
      if (account == null) return const Rejected(Rejection.unknownAccount);
      if (account.type == type) return const Rejected(Rejection.noChange);
      return Accepted([
        stamp.event(EventType.accountTypeSet, {
          'accountId': accountId,
          'accountType': type.name,
        }),
        // Converting to creditCard gets its Card Payment Category, reusing
        // the dormant one when the account has been a card before. Changing
        // away never deletes or detaches one; it stays for a later
        // conversion back.
        if (type == AccountType.creditCard &&
            !state.hasCardPaymentCategory(accountId))
          ..._cardPaymentCategory(state, stamp, accountId, account.name),
      ]);

    case ArchiveAccount(:final accountId):
      final account = state.account(accountId);
      if (account == null) return const Rejected(Rejection.unknownAccount);
      if (account.archived) return const Rejected(Rejection.noChange);
      if (state.balance(accountId) != Money.zero) {
        return const Rejected(Rejection.accountHasBalance);
      }
      return Accepted([
        stamp.event(EventType.accountArchived, {'accountId': accountId}),
      ]);

    case UnarchiveAccount(:final accountId):
      final account = state.account(accountId);
      if (account == null) return const Rejected(Rejection.unknownAccount);
      if (!account.archived) return const Rejected(Rejection.noChange);
      return Accepted([
        stamp.event(EventType.accountUnarchived, {'accountId': accountId}),
      ]);

    case SetLineCategory():
      return _setLineCategory(command, state, stamp);

    case SetAssignment(:final categoryId, :final month, :final amount):
      if (_checkActive(state, categoryId) case final rejected?) return rejected;
      final delta = amount - state.assigned(categoryId, month);
      if (delta == Money.zero) return const Rejected(Rejection.noChange);
      // Moving money out of a Category cannot make it negative. Spending can
      // still overspend a Category, but an Assignment must leave Available at
      // or above zero; a savings Category has no floor below zero.
      if (delta.isNegative &&
          _wouldMakeLaterAvailableNegative(state, categoryId, month, delta)) {
        return const Rejected(Rejection.insufficientAvailable);
      }
      return Accepted([_assignment(stamp, categoryId, month, delta)]);

    case MoveMoney(
      :final fromCategoryId,
      :final toCategoryId,
      :final month,
      :final amount,
    ):
      if (_checkActive(state, fromCategoryId) case final rejected?) {
        return rejected;
      }
      final toReadyToAssign = toCategoryId == readyToAssignCategory;
      if (!toReadyToAssign) {
        if (_checkActive(state, toCategoryId) case final rejected?) {
          return rejected;
        }
      }
      if (fromCategoryId == toCategoryId) {
        return const Rejected(Rejection.sameCategory);
      }
      if (!amount.isPositive) {
        return const Rejected(Rejection.amountMustBePositive);
      }
      if (_wouldMakeLaterAvailableNegative(
        state,
        fromCategoryId,
        month,
        -amount,
      )) {
        return const Rejected(Rejection.insufficientAvailable);
      }
      return Accepted([
        _assignment(stamp, fromCategoryId, month, -amount),
        if (!toReadyToAssign) _assignment(stamp, toCategoryId, month, amount),
      ]);

    case ArchiveCategory(:final categoryId, :final month):
      if (_checkActive(state, categoryId) case final rejected?) return rejected;
      // Available rolls over, so check the latest month that has money in
      // it, which may be after [month] when assigning ahead.
      final last = state.lastActiveMonth(categoryId);
      final checked = last != null && last.compareTo(month) > 0 ? last : month;
      if (state.available(categoryId, checked) != Money.zero) {
        return const Rejected(Rejection.categoryHasBalance);
      }
      return Accepted([
        stamp.event(EventType.categoryArchived, {'categoryId': categoryId}),
      ]);

    case AssignAllUnderfunded(:final month, :final categoryIds):
      final events = <Event>[
        for (final (category, amount) in underfundedFill(
          state,
          month,
          categoryIds: categoryIds,
        ))
          _assignment(
            stamp,
            category.id,
            month,
            amount,
            note: 'assigned all underfunded',
          ),
      ];
      if (events.isEmpty) return const Rejected(Rejection.noChange);
      return Accepted(events);

    case ReduceOverfunding(:final month):
      final events = <Event>[];
      for (final category in state.priority) {
        final holding = state.targetHolding(category.id, month);
        if (holding == null) continue;
        final excess = state.available(category.id, month) - holding;
        final safeExcess = _maxSafeReduction(state, category.id, month, excess);
        if (!safeExcess.isPositive) continue;
        events.add(
          _assignment(
            stamp,
            category.id,
            month,
            -safeExcess,
            note: 'reduced overfunding',
          ),
        );
      }
      if (events.isEmpty) return const Rejected(Rejection.noChange);
      return Accepted(events);

    case ReturnExtra(:final month, :final categoryIds):
      final events = <Event>[
        for (final (category, extra) in returnableExtra(state, month))
          if (categoryIds.contains(category.id))
            _assignment(
              stamp,
              category.id,
              month,
              -extra,
              note: 'returned extra',
            ),
      ];
      if (events.isEmpty) return const Rejected(Rejection.noChange);
      return Accepted(events);

    case RevertGroup():
      final compensation = stamp._engine.history.compensate(
        command,
        by: stamp.actor,
      );
      if (compensation.rejection case final reason?) return Rejected(reason);
      return Accepted([
        for (final (type, payload) in compensation.events)
          stamp.event(type, payload, actor: Actor.revert),
      ]);

    case RestoreToDate(:final date):
      final compensation = restoreTo(
        stamp._engine._events,
        date,
        by: stamp.actor,
      );
      if (compensation.rejection case final reason?) return Rejected(reason);
      return Accepted([
        for (final (type, payload) in compensation.events)
          stamp.event(type, payload, actor: Actor.revert),
      ]);
    case RedactField(:final targets):
      return _redact(targets, stamp);
    case SetTarget():
      return _setTarget(command, state, stamp);
    case ClearTarget():
      return _clearTarget(command, state, stamp);
    case SetAutomationMode():
      return _setAutomationMode(command, state, stamp);
    case SetPriority():
      return _setPriority(command, state, stamp);
    case AcceptSuggestions():
      return _acceptSuggestions(command, state, stamp);
    case RunAutomation():
      return _runAutomation(command, state, stamp);
    case CreateSchedule():
      return _createSchedule(command, state, stamp);
    case EditSchedule():
      return _editSchedule(command, state, stamp);
    case DeleteSchedule():
      return _deleteSchedule(command, state, stamp);
    case EnterSchedule():
      return _enterSchedule(command, state, stamp);
    case ImportBankTransactions():
      return _importBankTransactions(command, state, stamp);
    case ConfirmBankMatch():
      return _confirmBankMatch(command, state, stamp);
    case RejectBankMatch():
      return _rejectBankMatch(command, state, stamp);
    case LinkTransfer():
      return _linkTransfer(command, state, stamp);
    case CommitImport():
      return _commitImport(command, state, stamp);
    case CreateBusinessTag(:final name, :final line, :final rule):
      final trimmed = name.trim();
      if (trimmed.isEmpty) return const Rejected(Rejection.nameRequired);
      if (state.businessTags.any(
        (tag) => tag.name.toLowerCase() == trimmed.toLowerCase(),
      )) {
        return const Rejected(Rejection.businessTagExists);
      }
      if (line.trim().isEmpty) {
        return const Rejected(Rejection.businessLineRequired);
      }
      if (rule case PercentDeduction(:final percent)
          when percent < 1 || percent > 100) {
        return const Rejected(Rejection.percentOutOfRange);
      }
      if (rule case PerRecipientCapDeduction(:final cap) when !cap.isPositive) {
        return const Rejected(Rejection.capMustBePositive);
      }
      return Accepted([
        stamp.event(EventType.businessTagCreated, {
          'name': trimmed,
          'line': line.trim(),
          'rule': rule.toJson(),
        }),
      ]);
    case SetBusinessUse(:final tag, :final year, :final percent):
      final existing = state.businessTag(tag);
      if (existing == null) {
        return const Rejected(Rejection.unknownBusinessTag);
      }
      if (percent < 0 || percent > 100) {
        return const Rejected(Rejection.percentOutOfRange);
      }
      if (state.businessUse(existing.name, year) == percent) {
        return const Rejected(Rejection.noChange);
      }
      return Accepted([
        stamp.event(EventType.businessUseSet, {
          'tag': existing.name,
          'year': year,
          'percent': percent,
        }),
      ]);

    case CreateAsset(
      :final name,
      :final acquiredDate,
      :final initialCost,
      :final expectedLifespanDays,
      :final memo,
    ):
      if (name.trim().isEmpty) return const Rejected(Rejection.nameRequired);
      if (_checkText([name, memo]) case final rejected?) return rejected;
      if (initialCost.isNegative) {
        return const Rejected(Rejection.assetAmountMustBeNonNegative);
      }
      if (expectedLifespanDays != null && expectedLifespanDays <= 0) {
        return const Rejected(Rejection.assetDateOrLifespanInvalid);
      }
      return Accepted([
        stamp.event(EventType.assetCreated, {
          'assetId': newId(),
          'name': name.trim(),
          'acquiredDate': acquiredDate.toIso(),
          'initialCostCents': initialCost.cents,
          if (expectedLifespanDays case final int days)
            'expectedLifespanDays': days,
          'memo': memo.trim(),
        }),
      ]);

    case SetAssetFields(
      :final assetId,
      :final name,
      :final acquiredDate,
      :final initialCost,
      :final expectedLifespanDays,
      :final memo,
      :final replacementTargetCategoryId,
    ):
      final asset = state.asset(assetId);
      if (asset == null) return const Rejected(Rejection.unknownAsset);
      if (name.trim().isEmpty) return const Rejected(Rejection.nameRequired);
      if (_checkText([name, memo]) case final rejected?) return rejected;
      if (initialCost.isNegative) {
        return const Rejected(Rejection.assetAmountMustBeNonNegative);
      }
      if (expectedLifespanDays != null && expectedLifespanDays <= 0) {
        return const Rejected(Rejection.assetDateOrLifespanInvalid);
      }
      if (asset.retiredDate case final date?
          when date.compareTo(acquiredDate) < 0) {
        return const Rejected(Rejection.assetDateOrLifespanInvalid);
      }
      if (replacementTargetCategoryId != null &&
          state.category(replacementTargetCategoryId) == null) {
        return const Rejected(Rejection.unknownCategory);
      }
      return Accepted([
        stamp.event(EventType.assetFieldsSet, {
          'assetId': assetId,
          'fields': {
            'name': name.trim(),
            'acquiredDate': acquiredDate.toIso(),
            'initialCostCents': initialCost.cents,
            'expectedLifespanDays': expectedLifespanDays,
            'memo': memo.trim(),
            'replacementTargetCategoryId': replacementTargetCategoryId,
          },
        }),
      ]);

    case LinkAssetCost(:final assetId, :final transactionLineId):
      final asset = state.asset(assetId);
      if (asset == null) return const Rejected(Rejection.unknownAsset);
      final found = state.transactionLine(transactionLineId);
      if (found == null) return const Rejected(Rejection.unknownLine);
      if (found.transaction.transferAccountId != null) {
        return const Rejected(Rejection.notATransferPair);
      }
      if (asset.linkedTransactionLineIds.contains(transactionLineId)) {
        return const Rejected(Rejection.assetNoChange);
      }
      final linked = {
        ...asset.linkedTransactionLineIds,
        transactionLineId,
      }.toList();
      return Accepted([
        stamp.event(EventType.assetTransactionLinked, {
          'assetId': assetId,
          'transactionId': found.transaction.id,
          'transactionLineId': transactionLineId,
          'linkedTransactionLineIds': linked,
        }),
      ]);

    case UnlinkAssetCost(:final assetId, :final transactionLineId):
      final asset = state.asset(assetId);
      if (asset == null) return const Rejected(Rejection.unknownAsset);
      if (!asset.linkedTransactionLineIds.contains(transactionLineId)) {
        return const Rejected(Rejection.assetNoChange);
      }
      final found = state.transactionLine(transactionLineId);
      return Accepted([
        stamp.event(EventType.assetTransactionUnlinked, {
          'assetId': assetId,
          if (found != null) 'transactionId': found.transaction.id,
          'transactionLineId': transactionLineId,
          'linkedTransactionLineIds': [
            for (final id in asset.linkedTransactionLineIds)
              if (id != transactionLineId) id,
          ],
        }),
      ]);

    case LogAssetUse(:final assetId, :final note):
      final asset = state.asset(assetId);
      if (asset == null) return const Rejected(Rejection.unknownAsset);
      if (asset.status != AssetStatus.active) {
        return const Rejected(Rejection.assetNotActive);
      }
      if (_checkText([note]) case final rejected?) return rejected;
      return Accepted([
        stamp.event(EventType.assetUseLogged, {
          'assetUseId': newId(),
          'assetId': assetId,
          'note': note.trim(),
        }),
      ]);

    case DeleteAssetUse(:final assetUseId):
      if (state.assetUse(assetUseId) == null) {
        return const Rejected(Rejection.unknownAssetUse);
      }
      return Accepted([
        stamp.event(EventType.assetUseDeleted, {'assetUseId': assetUseId}),
      ]);

    case RetireAsset(:final assetId, :final date):
      final asset = state.asset(assetId);
      if (asset == null) return const Rejected(Rejection.unknownAsset);
      if (asset.status == AssetStatus.retired) {
        return const Rejected(Rejection.assetNoChange);
      }
      if (date.compareTo(asset.acquiredDate) < 0) {
        return const Rejected(Rejection.assetDateOrLifespanInvalid);
      }
      return Accepted([
        stamp.event(EventType.assetRetired, {
          'assetId': assetId,
          'retiredDate': date.toIso(),
        }),
      ]);

    case SellAsset(:final assetId, :final date, :final proceeds):
      final asset = state.asset(assetId);
      if (asset == null) return const Rejected(Rejection.unknownAsset);
      if (asset.status == AssetStatus.sold) {
        return const Rejected(Rejection.assetNoChange);
      }
      if (proceeds.isNegative) {
        return const Rejected(Rejection.assetAmountMustBeNonNegative);
      }
      if (date.compareTo(asset.acquiredDate) < 0) {
        return const Rejected(Rejection.assetDateOrLifespanInvalid);
      }
      return Accepted([
        stamp.event(EventType.assetSold, {
          'assetId': assetId,
          'soldDate': date.toIso(),
          'resaleProceedsCents': proceeds.cents,
        }),
      ]);

    case DeleteAsset(:final assetId):
      if (state.asset(assetId) == null) {
        return const Rejected(Rejection.unknownAsset);
      }
      return Accepted([
        stamp.event(EventType.assetDeleted, {'assetId': assetId}),
      ]);
  }
}

/// Rejects a Category that doesn't exist or is archived.
/// Why [name] can't replace [current]: empty, a full account or card
/// number, or no change.
Rejected? _checkName(String name, String current) {
  if (name.trim().isEmpty) return const Rejected(Rejection.nameRequired);
  if (_checkText([name]) case final rejected?) return rejected;
  if (name.trim() == current) return const Rejected(Rejection.noChange);
  return null;
}

Rejected? _checkActive(BudgetState state, String categoryId) {
  final category = state.category(categoryId);
  if (category == null) return const Rejected(Rejection.unknownCategory);
  if (category.archived) return const Rejected(Rejection.categoryArchived);
  return null;
}

/// Rejects an account that doesn't exist or is archived.
Rejected? _checkAccount(BudgetState state, String accountId) {
  final account = state.account(accountId);
  if (account == null) return const Rejected(Rejection.unknownAccount);
  if (account.archived) return const Rejected(Rejection.accountArchived);
  return null;
}

CalendarMonth _latestBudgetMonth(
  BudgetState state,
  String categoryId,
  CalendarMonth month,
) {
  var latest = state.lastActiveMonth(categoryId);
  for (final assigned in state.assignmentMonths) {
    if (latest == null || assigned.compareTo(latest) > 0) latest = assigned;
  }
  return latest == null || latest.compareTo(month) < 0 ? month : latest;
}

/// Whether [delta] would take [categoryId] below zero in [month] or any later
/// month that inherits the change through carry-forward.
bool _wouldMakeLaterAvailableNegative(
  BudgetState state,
  String categoryId,
  CalendarMonth month,
  Money delta,
) {
  if (!delta.isNegative) return false;
  final latest = _latestBudgetMonth(state, categoryId, month);
  var checking = month;
  while (checking.compareTo(latest) <= 0) {
    if ((state.available(categoryId, checking) + delta).isNegative) {
      return true;
    }
    checking = checking.next;
  }
  return false;
}

/// What [AssignAllUnderfunded] would assign in [month], Category by Category
/// in priority order: each one's Underfunded until Ready to Assign reaches
/// 0.00, so the last may get only part of what it lacks. Only the Categories
/// in [categoryIds] when it is given.
List<(Category, Money)> underfundedFill(
  BudgetState state,
  CalendarMonth month, {
  Set<String>? categoryIds,
}) {
  final fill = <(Category, Money)>[];
  var remaining = state.readyToAssign(month);
  for (final category in state.priority) {
    if (!remaining.isPositive) break;
    if (categoryIds != null && !categoryIds.contains(category.id)) continue;
    final gap = state.underfunded(category.id, month);
    if (!gap.isPositive) continue;
    final amount = gap.compareTo(remaining) < 0 ? gap : remaining;
    remaining -= amount;
    fill.add((category, amount));
  }
  return fill;
}

/// What [ReturnExtra] would take back in [month], Category by Category in
/// priority order: the Available above what a Target holds, above what the
/// card owes for a Card Payment Category, or all of the Available when there
/// is no Target. The ones with a Target or a card are what
/// [ReduceOverfunding] takes. A Target with no fixed amount to hold (a passed
/// By-date, a Driven-by-schedule) is left out. Each amount is capped so no
/// later month of the Category goes below zero.
List<(Category, Money)> returnableExtra(
  BudgetState state,
  CalendarMonth month,
) {
  final extra = <(Category, Money)>[];
  for (final category in state.priority) {
    final Money holding;
    if (category.cardAccountId == null && state.target(category.id) == null) {
      holding = Money.zero;
    } else if (state.targetHolding(category.id, month) case final held?) {
      holding = held;
    } else {
      continue;
    }
    final excess = state.available(category.id, month) - holding;
    final safe = _maxSafeReduction(state, category.id, month, excess);
    if (safe.isPositive) extra.add((category, safe));
  }
  return extra;
}

/// Caps [excess] so reducing [categoryId] in [month] never drives its
/// Available negative in [month] or any later month that inherits the change.
Money _maxSafeReduction(
  BudgetState state,
  String categoryId,
  CalendarMonth month,
  Money excess,
) {
  if (!excess.isPositive) return Money.zero;
  final latest = _latestBudgetMonth(state, categoryId, month);
  var maxReduction = excess;
  var checking = month;
  while (checking.compareTo(latest) <= 0) {
    final available = state.available(categoryId, checking);
    if (!available.isPositive) return Money.zero;
    if (available.compareTo(maxReduction) < 0) maxReduction = available;
    checking = checking.next;
  }
  return maxReduction;
}

Event _assignment(
  _Stamp stamp,
  String categoryId,
  CalendarMonth month,
  Money delta, {
  String? note,
}) => stamp.event(EventType.assignmentChanged, {
  'category': categoryId,
  'month': month.toIso(),
  'deltaCents': delta.cents,
  'note': ?note,
});

/// A one-line transaction whose money goes to Ready to Assign.
Event _income(
  _Stamp stamp, {
  required String accountId,
  required Money amount,
  required CivilDate date,
  required String payee,
  ClearedStatus cleared = ClearedStatus.uncleared,
  bool startingBalance = false,
}) => stamp.event(EventType.transactionCreated, {
  'transactionId': newId(),
  'accountId': accountId,
  'date': date.toIso(),
  'payee': payee,
  'memo': '',
  'cleared': cleared.name,
  'amountCents': amount.cents,
  'lines': [
    {
      ..._lineJson(
        LineInput(amount: amount, category: readyToAssignCategory),
        stamp.actor,
      ),
      // A Starting Balance is neither spending nor income, so it has no
      // business status to choose. The person adding the account has
      // already confirmed it, so it never enters the Review queue.
      if (startingBalance) 'reviewed': stamp.actor.isPerson,
    },
  ],
});

const _accountNumber = Rejected(Rejection.accountNumberNotAllowed);

/// Rejects payees and memos that look like a card or account number
/// (ticket 09).
Rejected? _checkText(Iterable<String?> texts) =>
    texts.any((t) => t != null && containsSensitiveNumber(t))
    ? _accountNumber
    : null;

/// Checks a transaction's [lines] against its [amount]. A line may keep a
/// Category in [kept] even if it has since been archived.
Rejected? _checkLines(
  BudgetState state,
  Money amount,
  List<LineInput> lines, {
  Set<String?> kept = const {},
}) {
  if (amount == Money.zero) return const Rejected(Rejection.zeroAmount);
  if (lines.isEmpty) return const Rejected(Rejection.noLines);
  final sum = lines.fold(Money.zero, (total, line) => total + line.amount);
  if (sum != amount) return const Rejected(Rejection.splitDoesNotSum);
  for (final line in lines) {
    final category = line.category;
    if (category != null &&
        category != readyToAssignCategory &&
        !kept.contains(category)) {
      if (_checkActive(state, category) case final rejected?) return rejected;
    }
    if (line.business case Business(:final tag) when tag.trim().isEmpty) {
      return const Rejected(Rejection.businessTagRequired);
    }
  }
  return _checkText(lines.expand((line) => [line.memo, line.recipient]));
}

/// A stored line. It is Reviewed when a person set everything
/// [reviewNeed] asks for (ticket 09, ADR 0003).
///
/// An edit of an existing [prior] line keeps its Reviewed value unless the
/// person changed its Category, business status or recipient. Values an
/// import or an app filled in aren't the person's choice just because they
/// saved the transaction around them.
Map<String, Object?> _lineJson(
  LineInput line,
  Actor actor, {
  TransactionLine? prior,
}) {
  final business = switch (line.business) {
    Business(:final tag) => Business(tag.trim()),
    final other => other,
  };
  final recipient = switch (line.recipient?.trim()) {
    '' => null,
    final recipient => recipient,
  };
  final chosen =
      prior == null ||
      line.category != prior.category ||
      business != prior.business ||
      recipient != prior.recipient;
  return {
    'lineId': line.id ?? newId(),
    'amountCents': line.amount.cents,
    'category': line.category,
    ...?business?.toJson(),
    'memo': line.memo.trim(),
    'recipient': ?recipient,
    'reviewed':
        actor.isPerson &&
        (chosen
            ? reviewNeed(
                    category: line.category,
                    business: business,
                    recipient: recipient,
                  ) ==
                  null
            : prior.reviewed),
  };
}

/// [line] as an edit would resubmit it.
LineInput _asInput(TransactionLine line) => LineInput(
  id: line.id,
  amount: line.amount,
  category: line.category,
  business: line.business,
  memo: line.memo,
  recipient: line.recipient,
);

/// [line] with a new [amount] and everything else kept.
LineInput _withAmount(LineInput line, Money amount) => LineInput(
  id: line.id,
  amount: amount,
  category: line.category,
  business: line.business,
  memo: line.memo,
  recipient: line.recipient,
);

/// The stored form of a projected line, to tell whether an edit changed it.
Map<String, Object?> _storedLine(TransactionLine line) => {
  'lineId': line.id,
  'amountCents': line.amount.cents,
  'category': line.category,
  ...?line.business?.toJson(),
  'memo': line.memo,
  'recipient': ?line.recipient,
  'reviewed': line.reviewed,
};

CommandResult _reviewLine(ReviewLine command, BudgetState state, _Stamp stamp) {
  if (!stamp.actor.isPerson) return const Rejected(Rejection.personRequired);
  final transaction = state.transaction(command.transactionId);
  if (transaction == null) {
    return const Rejected(Rejection.unknownTransaction);
  }
  final line = transaction.lines
      .where((line) => line.id == command.lineId)
      .firstOrNull;
  if (line == null) return const Rejected(Rejection.unknownLine);
  // A transfer line keeps its Category, which only an edit that checks the
  // transfer rules may change, and has no business status.
  final category = transaction.isTransfer ? line.category : command.category;
  final business = transaction.isTransfer
      ? null
      : switch (command.business) {
          Business(:final tag) => Business(tag.trim()),
          final other => other,
        };
  final recipient = business == const Business(giftsTag)
      ? command.recipient?.trim()
      : null;
  switch (reviewNeed(
    category: category,
    business: business,
    recipient: recipient,
    transfer: transaction.isTransfer,
  )) {
    case ReviewNeed.category:
      return const Rejected(Rejection.categoryRequired);
    case ReviewNeed.businessStatus:
      return const Rejected(Rejection.businessStatusRequired);
    case ReviewNeed.businessTag:
      return const Rejected(Rejection.businessTagRequired);
    case ReviewNeed.recipient:
      return const Rejected(Rejection.recipientRequired);
    case null:
  }
  if (category != readyToAssignCategory && category != line.category) {
    if (_checkActive(state, category!) case final rejected?) return rejected;
  }
  final memo = _changedMemo(command.memo, transaction);
  if (memo != null && transaction.cleared == ClearedStatus.reconciled) {
    return const Rejected(Rejection.reconciledNeedsConfirmation);
  }
  if (_checkText([recipient, memo]) case final rejected?) return rejected;
  if (line.reviewed &&
      line.category == category &&
      line.business == business &&
      line.recipient == recipient &&
      memo == null) {
    return const Rejected(Rejection.noChange);
  }
  return Accepted([
    ?_memoEvent(stamp, transaction, memo),
    stamp.event(EventType.reviewSet, {
      'transactionId': transaction.id,
      'lineId': line.id,
      'category': category,
      ...?business?.toJson(),
      'recipient': ?recipient,
    }),
  ]);
}

/// Marks the imported lines that need nothing more Reviewed, one
/// TransactionSplitSet per transaction, so Change History can revert the
/// whole change at once (ADR 0003, amended).
CommandResult _markImportedReviewed(BudgetState state, _Stamp stamp) {
  final kind = stamp.actor.kind;
  if (kind != ActorKind.person && kind != ActorKind.mcp) {
    return const Rejected(Rejection.personRequired);
  }
  final ready = <String, Set<String>>{};
  for (final transaction in state.transactions) {
    if (!state.createdByImport(transaction.id)) continue;
    if (transaction.pendingMatch != null) continue;
    for (final line in transaction.lines) {
      if (line.reviewed) continue;
      // Transfer and tracking-account lines never enter Review, so they
      // need nothing more.
      if (state.inReview(transaction) &&
          reviewNeed(
                category: line.category,
                business: line.business,
                recipient: line.recipient,
              ) !=
              null) {
        continue;
      }
      ready.putIfAbsent(transaction.id, () => {}).add(line.id);
    }
  }
  if (ready.isEmpty) return const Rejected(Rejection.noChange);
  Map<String, Object?> stored(TransactionLine line, {required bool reviewed}) =>
      {..._storedLine(line), 'note': ?line.note, 'reviewed': reviewed};
  return Accepted([
    for (final MapEntry(key: id, value: lineIds) in ready.entries)
      if (state.transaction(id) case final transaction?)
        stamp.event(EventType.transactionSplitSet, {
          'transactionId': transaction.id,
          'amountCents': transaction.amount.cents,
          'lines': [
            for (final line in transaction.lines)
              stored(
                line,
                reviewed: line.reviewed || lineIds.contains(line.id),
              ),
          ],
        }),
  ]);
}

/// Fills a line's values without finishing its Review (ticket 13). The line
/// stays Unreviewed, and Reviewed stays a person's tap (ADR 0003).
CommandResult _suggestReview(
  SuggestReview command,
  BudgetState state,
  _Stamp stamp,
) {
  final transaction = state.transaction(command.transactionId);
  if (transaction == null) {
    return const Rejected(Rejection.unknownTransaction);
  }
  if (transaction.isTransfer) {
    return const Rejected(Rejection.transferNotReviewable);
  }
  final line = transaction.lines
      .where((line) => line.id == command.lineId)
      .firstOrNull;
  if (line == null) return const Rejected(Rejection.unknownLine);
  if (line.reviewed) return const Rejected(Rejection.alreadyReviewed);
  final category = command.category ?? line.category;
  final business = switch (command.business) {
    Business(:final tag) => Business(tag.trim()),
    final given => given ?? line.business,
  };
  final recipient = command.recipient == null
      ? line.recipient
      : switch (command.recipient!.trim()) {
          '' => null,
          final recipient => recipient,
        };
  if (category != null &&
      category != readyToAssignCategory &&
      category != line.category) {
    if (_checkActive(state, category) case final rejected?) return rejected;
  }
  if (business case Business(:final tag) when tag.isEmpty) {
    return const Rejected(Rejection.businessTagRequired);
  }
  final memo = _changedMemo(command.memo, transaction);
  if (memo != null && transaction.cleared == ClearedStatus.reconciled) {
    return const Rejected(Rejection.reconciledNeedsConfirmation);
  }
  if (_checkText([recipient, memo]) case final rejected?) return rejected;
  final lineChanged =
      category != line.category ||
      business != line.business ||
      recipient != line.recipient;
  if (!lineChanged && memo == null) return const Rejected(Rejection.noChange);
  final suggested = TransactionLine(
    id: line.id,
    amount: line.amount,
    category: category,
    business: business,
    memo: line.memo,
    recipient: recipient,
    note: line.note,
    reviewed: false,
  );
  Map<String, Object?> stored(TransactionLine line) => {
    ..._storedLine(line),
    'note': ?line.note,
  };
  return Accepted([
    ?_memoEvent(stamp, transaction, memo),
    if (lineChanged)
      stamp.event(EventType.transactionSplitSet, {
        'transactionId': transaction.id,
        'amountCents': transaction.amount.cents,
        'lines': [
          for (final other in transaction.lines)
            stored(other.id == line.id ? suggested : other),
        ],
      }),
  ]);
}

/// [memo] trimmed, or null when it's not given or matches [transaction]'s.
String? _changedMemo(String? memo, Transaction transaction) =>
    switch (memo?.trim()) {
      final memo? when memo != transaction.memo => memo,
      _ => null,
    };

/// The event that sets [transaction]'s memo to [memo], or null for none.
Event? _memoEvent(_Stamp stamp, Transaction transaction, String? memo) =>
    memo == null
    ? null
    : stamp.event(EventType.transactionFieldsSet, {
        'transactionId': transaction.id,
        'fields': {'memo': memo},
      });

/// Changes a line's business status, keeping its Category and Review state
/// (ADR 0003, amended).
CommandResult _retagLine(RetagLine command, BudgetState state, _Stamp stamp) {
  final transaction = state.transaction(command.transactionId);
  if (transaction == null) {
    return const Rejected(Rejection.unknownTransaction);
  }
  if (transaction.isTransfer) {
    return const Rejected(Rejection.transferNotReviewable);
  }
  final line = transaction.lines
      .where((line) => line.id == command.lineId)
      .firstOrNull;
  if (line == null) return const Rejected(Rejection.unknownLine);
  final business = switch (command.business) {
    Business(:final tag) => Business(tag.trim()),
    final other => other,
  };
  if (business case Business(:final tag) when tag.isEmpty) {
    return const Rejected(Rejection.businessTagRequired);
  }
  final recipient = business == const Business(giftsTag)
      ? switch ((command.recipient ?? line.recipient)?.trim()) {
          '' => null,
          final recipient => recipient,
        }
      : null;
  if (line.reviewed &&
      !command.recipientNeeded &&
      reviewNeed(
            category: line.category,
            business: business,
            recipient: recipient,
          ) ==
          ReviewNeed.recipient) {
    return const Rejected(Rejection.recipientRequired);
  }
  if (_checkText([recipient]) case final rejected?) return rejected;
  if (business == line.business && recipient == line.recipient) {
    return const Rejected(Rejection.noChange);
  }
  final retagged = TransactionLine(
    id: line.id,
    amount: line.amount,
    category: line.category,
    business: business,
    memo: line.memo,
    recipient: recipient,
    note: line.note,
    reviewed: line.reviewed,
  );
  Map<String, Object?> stored(TransactionLine line) => {
    ..._storedLine(line),
    'note': ?line.note,
  };
  return Accepted([
    stamp.event(EventType.transactionSplitSet, {
      'transactionId': transaction.id,
      'amountCents': transaction.amount.cents,
      'lines': [
        for (final other in transaction.lines)
          stored(other.id == line.id ? retagged : other),
      ],
    }),
  ]);
}

CommandResult _setLineCategory(
  SetLineCategory command,
  BudgetState state,
  _Stamp stamp,
) {
  final transaction = state.transaction(command.transactionId);
  if (transaction == null) {
    return const Rejected(Rejection.unknownTransaction);
  }
  if (transaction.isTransfer) {
    return const Rejected(Rejection.transferNotReviewable);
  }
  final line = transaction.lines
      .where((line) => line.id == command.lineId)
      .firstOrNull;
  if (line == null) return const Rejected(Rejection.unknownLine);
  final category = command.categoryId;
  if (category != readyToAssignCategory) {
    if (_checkActive(state, category) case final rejected?) return rejected;
  }
  if (category == line.category) return const Rejected(Rejection.noChange);
  final moved = TransactionLine(
    id: line.id,
    amount: line.amount,
    category: category,
    business: line.business,
    memo: line.memo,
    recipient: line.recipient,
    note: line.note,
    reviewed: line.reviewed,
  );
  Map<String, Object?> stored(TransactionLine line) => {
    ..._storedLine(line),
    'note': ?line.note,
  };
  return Accepted([
    stamp.event(EventType.transactionSplitSet, {
      'transactionId': transaction.id,
      'amountCents': transaction.amount.cents,
      'lines': [
        for (final other in transaction.lines)
          stored(other.id == line.id ? moved : other),
      ],
    }),
  ]);
}

/// Splits a line into parts, each keeping its Category and Review state
/// (ADR 0003, amended).
CommandResult _splitLine(SplitLine command, BudgetState state, _Stamp stamp) {
  final transaction = state.transaction(command.transactionId);
  if (transaction == null) {
    return const Rejected(Rejection.unknownTransaction);
  }
  if (transaction.isTransfer) {
    return const Rejected(Rejection.transferCannotSplit);
  }
  final line = transaction.lines
      .where((line) => line.id == command.lineId)
      .firstOrNull;
  if (line == null) return const Rejected(Rejection.unknownLine);
  if (command.parts.length < 2) {
    return const Rejected(Rejection.splitNeedsTwoParts);
  }
  final parts = <TransactionLine>[];
  for (final (index, part) in command.parts.indexed) {
    if (part.amount.cents == 0 ||
        part.amount.cents.isNegative != line.amount.cents.isNegative) {
      return const Rejected(Rejection.splitPartSign);
    }
    final business = switch (part.business) {
      Business(:final tag) => Business(tag.trim()),
      final other => other,
    };
    if (business case Business(:final tag) when tag.isEmpty) {
      return const Rejected(Rejection.businessTagRequired);
    }
    final recipient = business == const Business(giftsTag)
        ? switch (part.recipient?.trim()) {
            '' => null,
            final recipient => recipient,
          }
        : null;
    final memo = part.memo?.trim() ?? line.memo;
    if (_checkText([recipient, memo]) case final rejected?) return rejected;
    final need = reviewNeed(
      category: line.category,
      business: business,
      recipient: recipient,
    );
    if (line.reviewed &&
        need != null &&
        !(need == ReviewNeed.recipient && part.recipientNeeded)) {
      return Rejected(
        business == const Business(giftsTag) && recipient == null
            ? Rejection.recipientRequired
            : Rejection.businessStatusRequired,
      );
    }
    parts.add(
      TransactionLine(
        id: index == 0 ? line.id : newId(),
        amount: part.amount,
        category: line.category,
        business: business,
        memo: memo,
        recipient: recipient,
        note: index == 0 ? line.note : null,
        reviewed: line.reviewed,
      ),
    );
  }
  final sum = parts.fold(0, (sum, part) => sum + part.amount.cents);
  if (sum != line.amount.cents) {
    return const Rejected(Rejection.splitDoesNotSum);
  }
  Map<String, Object?> stored(TransactionLine line) => {
    ..._storedLine(line),
    'note': ?line.note,
  };
  return Accepted([
    stamp.event(EventType.transactionSplitSet, {
      'transactionId': transaction.id,
      'amountCents': transaction.amount.cents,
      'lines': [
        for (final other in transaction.lines)
          if (other.id == line.id)
            for (final part in parts) stored(part)
          else
            stored(other),
      ],
    }),
  ]);
}

CommandResult _editTransaction(
  EditTransaction command,
  BudgetState state,
  _Stamp stamp,
) {
  final transaction = state.transaction(command.transactionId);
  if (transaction == null) {
    return const Rejected(Rejection.unknownTransaction);
  }
  if (transaction.cleared == ClearedStatus.reconciled &&
      !command.confirmReconciled) {
    return const Rejected(Rejection.reconciledNeedsConfirmation);
  }
  if (_checkText([command.payee, command.memo]) case final rejected?) {
    return rejected;
  }
  final fields = <String, Object?>{
    if (command.payee?.trim() case final payee? when payee != transaction.payee)
      'payee': payee,
    if (command.date case final date? when date != transaction.date)
      'date': date.toIso(),
    if (command.memo?.trim() case final memo? when memo != transaction.memo)
      'memo': memo,
    if (command.cleared case final cleared? when cleared != transaction.cleared)
      'cleared': cleared.name,
  };
  final events = [
    if (fields.isNotEmpty)
      stamp.event(EventType.transactionFieldsSet, {
        'transactionId': transaction.id,
        'fields': fields,
      }),
  ];
  if (command.amount != null || command.lines != null) {
    final amount = command.amount ?? transaction.amount;
    final current = transaction.lines.map(_asInput).toList();
    final lines =
        command.lines ??
        (current.length == 1 ? [_withAmount(current.single, amount)] : current);
    final kept = {for (final line in transaction.lines) line.category};
    final prior = {for (final line in transaction.lines) line.id: line};
    if (_checkLines(state, amount, lines, kept: kept) case final rejected?) {
      return rejected;
    }
    if (transaction.isTransfer) {
      if (_checkTransferLines(state, transaction, amount, lines)
          case final rejected?) {
        return rejected;
      }
    }
    final stored = [
      for (final line in lines)
        transaction.isTransfer
            ? _transferLine(
                line.amount,
                line.category,
                stamp.actor,
                id: line.id,
              )
            : _lineJson(line, stamp.actor, prior: prior[line.id]),
    ];
    if (amount != transaction.amount ||
        jsonEncode(stored) !=
            jsonEncode(transaction.lines.map(_storedLine).toList())) {
      events.add(
        stamp.event(EventType.transactionSplitSet, {
          'transactionId': transaction.id,
          'amountCents': amount.cents,
          'lines': stored,
        }),
      );
    }
  }
  if (events.isEmpty) return const Rejected(Rejection.noChange);
  if (transaction.isTransfer) {
    events.addAll(_mirrorTransfer(state, stamp, transaction, events));
  }
  return Accepted(events);
}
