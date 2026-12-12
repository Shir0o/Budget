import 'actor.dart';
import 'hlc.dart';

/// One immutable, attributed change to a budget (ticket 06, ADR 0001).
final class Event {
  const Event({
    required this.id,
    required this.budgetId,
    required this.deviceId,
    required this.hlc,
    required this.actor,
    required this.groupId,
    required this.type,
    required this.payload,
  });

  factory Event.fromJson(Map<String, Object?> json) => Event(
    id: json['id'] as String,
    budgetId: json['budgetId'] as String,
    deviceId: json['deviceId'] as String,
    hlc: Hlc.parse(json['hlc'] as String),
    actor: Actor.fromValue(json['actor'] as String),
    groupId: json['groupId'] as String,
    type: json['type'] as String,
    payload: (json['payload'] as Map).cast<String, Object?>(),
  );

  /// UUIDv7.
  final String id;
  final String budgetId;

  /// Random id created once per install.
  final String deviceId;
  final Hlc hlc;
  final Actor actor;

  /// Shared by every Event from one user action, automation run, import or
  /// MCP tool call. Revert works per group.
  final String groupId;

  /// One of [EventType].
  final String type;

  /// JSON-compatible values only. Money is stored as int cents.
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => {
    'id': id,
    'budgetId': budgetId,
    'deviceId': deviceId,
    'hlc': hlc.toString(),
    'actor': actor.value,
    'groupId': groupId,
    'type': type,
    'payload': payload,
  };

  /// The same Event with [payload], as a redaction rewrites it (ticket 11).
  /// Everything that orders or attributes it stays as it was.
  Event withPayload(Map<String, Object?> payload) => Event(
    id: id,
    budgetId: budgetId,
    deviceId: deviceId,
    hlc: hlc,
    actor: actor,
    groupId: groupId,
    type: type,
    payload: payload,
  );
}

/// Event types. More arrive with later tickets (see ticket 06 for the list).
abstract final class EventType {
  /// `{name}`
  static const budgetCreated = 'BudgetCreated';

  /// `{accountId, name, accountType}`
  static const accountCreated = 'AccountCreated';

  /// `{accountId, name}`. An account's new name; its type, transactions and
  /// balances stay.
  static const accountRenamed = 'AccountRenamed';

  /// `{accountId, accountType}`. An account's new type (ticket 07); its
  /// name, archived state, transactions and balances stay. Changing to
  /// creditCard goes with the [EventType.categoryCreated] that makes its
  /// Card Payment Category in the same group, and every card behavior is
  /// judged by the account's current type, so historical card spending
  /// recomputes with the change.
  static const accountTypeSet = 'AccountTypeSet';

  /// `{accountId}`. An account at a 0.00 balance is hidden from the active
  /// lists; its transactions and history stay.
  static const accountArchived = 'AccountArchived';

  /// `{accountId}`
  static const accountUnarchived = 'AccountUnarchived';

  /// `{transactionId, accountId, date, payee, memo, cleared, amountCents,
  /// lines}`. Each line is `{lineId, amountCents, category, business,
  /// businessTag, memo, recipient?, note?, reviewed}`, where `category` is
  /// [readyToAssignCategory] for income and null while uncategorized,
  /// `business` is `personal`, `business` (with `businessTag`) or null, and
  /// `note` is why bank sync put the line back in Review (ticket 10).
  /// Events written before ticket 03 lack memo, cleared and the line's
  /// business, memo and reviewed. One side of a transfer also has
  /// `transferAccountId` and `transferTransactionId`, and a card or
  /// tracking account's Starting Balance has `startingBalance: true`. A
  /// bank fetch also has `bankId`, the SimpleFIN id it updates in place. An
  /// import also has `importedCategory`, the Actual income category name an
  /// income line lost when it went to Ready to Assign (ticket 14).
  static const transactionCreated = 'TransactionCreated';

  /// `{transactionId, fields: {payee?, date?, memo?, cleared?}}`. Each field
  /// is last writer wins on its own.
  static const transactionFieldsSet = 'TransactionFieldsSet';

  /// `{transactionId, amountCents, lines}`, lines as in
  /// [transactionCreated]. Replaces the whole line set, so lines from two
  /// devices are never mixed (ticket 06).
  static const transactionSplitSet = 'TransactionSplitSet';

  /// `{transactionId, lineId, category, business, businessTag, recipient}`,
  /// with `business` and `businessTag` as on a line (null for a transfer
  /// line) and `recipient` for a gift line. A person's values for one line,
  /// which mark it Reviewed. Only a person may emit it (ADR 0003); replay
  /// ignores it from any other actor.
  static const reviewSet = 'ReviewSet';

  /// `{transactionId}`. Beats any concurrent edit (ticket 06).
  static const transactionDeleted = 'TransactionDeleted';

  /// `{categoryGroupId, name}`
  static const categoryGroupCreated = 'CategoryGroupCreated';

  /// `{categoryGroupId, name}`. A category group's new name; its Categories
  /// stay.
  static const categoryGroupRenamed = 'CategoryGroupRenamed';

  /// `{categoryId, categoryGroupId, name, cardAccountId?}`. A Card Payment
  /// Category has the card's `cardAccountId`.
  static const categoryCreated = 'CategoryCreated';

  /// `{categoryId, name}`. A Category's new name; everything else about it
  /// stays.
  static const categoryRenamed = 'CategoryRenamed';

  /// `{categoryId}`
  static const categoryArchived = 'CategoryArchived';

  /// `{accountId, date, clearedBalanceCents}`. Every cleared transaction in
  /// the account at that point, dated on or before `date`, becomes
  /// Reconciled (ticket 09).
  static const reconciled = 'Reconciled';

  /// `{category, month, deltaCents, note?}`, where `month` is `YYYY-MM`. A
  /// delta, so concurrent Assignments from two devices add up (ticket 06).
  /// An accepted Suggestion Batch has the note "accepted automation
  /// suggestion".
  static const assignmentChanged = 'AssignmentChanged';

  // Lifecycle Events that reverts emit (ticket 11). Restoring brings an
  // entity back as it was when it was deleted.

  /// `{transactionId}`
  static const transactionRestored = 'TransactionRestored';

  /// `{accountId}`
  static const accountDeleted = 'AccountDeleted';

  /// `{accountId}`
  static const accountRestored = 'AccountRestored';

  /// `{categoryGroupId}`
  static const categoryGroupDeleted = 'CategoryGroupDeleted';

  /// `{categoryGroupId}`
  static const categoryGroupRestored = 'CategoryGroupRestored';

  /// `{categoryId}`
  static const categoryUnarchived = 'CategoryUnarchived';

  /// `{categoryId}`
  static const categoryDeleted = 'CategoryDeleted';

  /// `{categoryId}`
  static const categoryRestored = 'CategoryRestored';

  /// `{groupIds, by}`: the first Event of a revert group. `groupIds` are the
  /// groups it reverts, the one chosen first, then any later ones that
  /// depended on it. `by` is the Actor who asked for the revert. It changes
  /// no state.
  static const groupReverted = 'GroupReverted';

  /// `{date, by}`: the first Event of a Restore to a date group (ticket 11).
  /// `date` is the `YYYY-MM-DD` restored to, as of its end, and `by` is the
  /// Actor who asked. It changes no state.
  static const restoredToDate = 'RestoredToDate';

  /// `{targets, eventIds, by}`: a redaction, the one exception to
  /// immutability (ticket 11). Each target is `{entity, id, field}` with
  /// `lineId` for a line memo, and `eventIds` are the Events whose values
  /// were replaced with `[redacted]` in this log. `by` is the person who
  /// asked. It records no value, changes no state, and can't be reverted.
  static const redacted = 'Redacted';

  // Targets and automation (ticket 08).

  /// `{categoryId, target}`, where `target` is a Target's stored form. Last
  /// writer wins.
  static const targetSet = 'TargetSet';

  /// `{categoryId}`
  static const targetCleared = 'TargetCleared';

  /// `{categoryId, mode}`, where `mode` is `off`, `suggest` or `auto`, or
  /// null for the default, as a revert writes.
  static const automationModeSet = 'AutomationModeSet';

  /// `{categoryIds}`: the whole priority order, replaced as a whole.
  static const prioritySet = 'PrioritySet';

  // Scheduled Transactions (ticket 10).

  /// `{scheduleId, accountId, payee, memo, amountCents, category, every,
  /// interval, nextDue}`, where `amountCents` is negative for an outflow and
  /// positive for income, `category` is a Category id or
  /// [readyToAssignCategory], and `interval` is days, weeks, months or
  /// years. It counts in nothing until a Transaction is entered.
  static const scheduleCreated = 'ScheduleCreated';

  /// `{scheduleId, fields}`, one field of a Scheduled Transaction at a time
  /// and last writer wins on each: `accountId`, `payee`, `memo`,
  /// `amountCents`, `category`, `every`, `interval` or `nextDue`.
  static const scheduleFieldsSet = 'ScheduleFieldsSet';

  /// `{scheduleId}`
  static const scheduleDeleted = 'ScheduleDeleted';

  /// `{scheduleId}`
  static const scheduleRestored = 'ScheduleRestored';

  // Business Tags and the business report (ticket 11).

  /// `{name, line, rule}`, where `rule` is a DeductionRule's stored form
  /// (`{kind: full}`, `{kind: percent, percent}`, `{kind: businessUse}` or
  /// `{kind: perRecipientCap, capCents}`). Custom tags only: the 19 presets
  /// ship with the app.
  static const businessTagCreated = 'BusinessTagCreated';

  /// `{tag, year, percent}`: a Business Tag's business-use % for one tax
  /// year, 0 to 100. Last writer wins. A null percent, as a revert writes,
  /// unsets it.
  static const businessUseSet = 'BusinessUseSet';

  // Asset tracking (ticket 19). Assets are an analytical overlay: none of
  // these Events changes cash, an envelope or Ready to Assign.

  /// `{assetId, name, acquiredDate, initialCostCents, expectedLifespanDays?,
  /// memo?}`
  static const assetCreated = 'AssetCreated';

  /// `{assetId, fields}`. Asset fields set one at a time, last writer wins:
  /// `name`, `acquiredDate`, `initialCostCents`, `expectedLifespanDays`,
  /// `memo`, `replacementTargetCategoryId`, `status`, `resaleProceedsCents`,
  /// `retiredDate` or `linkedTransactionLineIds`.
  static const assetFieldsSet = 'AssetFieldsSet';

  /// `{assetId, transactionId, transactionLineId, linkedTransactionLineIds}`.
  /// The whole linked set is stored so a revert can put it back.
  static const assetTransactionLinked = 'AssetTransactionLinked';

  /// `{assetId, transactionId, transactionLineId, linkedTransactionLineIds}`.
  static const assetTransactionUnlinked = 'AssetTransactionUnlinked';

  /// `{assetUseId, assetId, note?}`. The use date is the Event's HLC time.
  static const assetUseLogged = 'AssetUseLogged';

  /// `{assetUseId}`
  static const assetUseDeleted = 'AssetUseDeleted';

  /// `{assetUseId}`, written by a revert.
  static const assetUseRestored = 'AssetUseRestored';

  /// `{assetId, soldDate, resaleProceedsCents}`. Sets status to sold.
  static const assetSold = 'AssetSold';

  /// `{assetId, retiredDate}`. Sets status to retired.
  static const assetRetired = 'AssetRetired';

  /// `{assetId}`
  static const assetDeleted = 'AssetDeleted';

  /// `{assetId}`, written by a revert.
  static const assetRestored = 'AssetRestored';
}

/// The `category` value of a transaction line whose money goes to
/// Ready to Assign.
const readyToAssignCategory = 'readyToAssign';
