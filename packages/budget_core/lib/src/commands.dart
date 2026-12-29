import 'bank_sync.dart';
import 'budget_state.dart';
import 'civil_date.dart';
import 'event.dart';
import 'history.dart';
import 'import_batch.dart';
import 'money.dart';
import 'redact_field.dart';
import 'review.dart';
import 'target.dart';

/// A request to change the budget. Commands are validated against the
/// current [BudgetState] and either produce one Event group or a
/// [Rejection]. They never change state themselves.
sealed class Command {
  const Command();
}

/// Starts a new budget. Only one budget lives in an Event log.
final class CreateBudget extends Command {
  const CreateBudget({required this.name});

  final String name;
}

/// Adds an account. Its [startingBalance] is recorded as a "Starting
/// Balance" transaction. In a cash account it goes to Ready to Assign; in a
/// card or tracking account it doesn't touch the budget, so an existing
/// card balance starts as unfunded debt (ticket 07 example 6). A credit
/// card also gets its Card Payment Category.
final class AddAccount extends Command {
  const AddAccount({
    required this.name,
    required this.type,
    required this.startingBalance,
    required this.asOf,
  });

  final String name;
  final AccountType type;
  final Money startingBalance;
  final CivilDate asOf;
}

/// Records money arriving in an account. It goes to Ready to Assign
/// (ticket 07 example 9).
final class RecordIncome extends Command {
  const RecordIncome({
    required this.accountId,
    required this.amount,
    required this.date,
    this.payee = '',
  });

  final String accountId;
  final Money amount;
  final CivilDate date;
  final String payee;
}

/// One line of a transaction as entered.
final class LineInput {
  const LineInput({
    required this.amount,
    this.category,
    this.business,
    this.memo = '',
    this.recipient,
    this.id,
  });

  /// An existing line's id, kept when its transaction is edited. Null for a
  /// new line.
  final String? id;

  /// Negative for an outflow.
  final Money amount;

  /// A Category id, [readyToAssignCategory] for income, or null to leave
  /// the line uncategorized. Income can only go to Ready to Assign; an
  /// inflow to a Category is a refund (ticket 07).
  final String? category;

  /// Null to leave it unset.
  final BusinessStatus? business;
  final String memo;

  /// Who received a gift line. Null when unset.
  final String? recipient;
}

/// Enters a transaction by hand. Its [lines] must sum to [amount]. When a
/// person enters it, each line that [reviewNeed] finds complete is Reviewed
/// (ticket 09).
final class CreateTransaction extends Command {
  const CreateTransaction({
    required this.accountId,
    required this.date,
    required this.amount,
    required this.lines,
    this.payee = '',
    this.memo = '',
  });

  final String accountId;
  final CivilDate date;

  /// Negative for an outflow.
  final Money amount;
  final List<LineInput> lines;
  final String payee;
  final String memo;
}

/// Changes a transaction. Null fields stay as they are. When [amount] or
/// [lines] is given, the lines (new or current) must sum to the amount (new
/// or current), and the whole line set is replaced. An [amount] without
/// [lines] on a transaction with one line moves that line to the new amount.
final class EditTransaction extends Command {
  const EditTransaction({
    required this.transactionId,
    this.payee,
    this.date,
    this.memo,
    this.cleared,
    this.amount,
    this.lines,
    this.confirmReconciled = false,
  });

  final String transactionId;
  final String? payee;
  final CivilDate? date;
  final String? memo;
  final ClearedStatus? cleared;
  final Money? amount;
  final List<LineInput>? lines;

  /// Editing a Reconciled transaction needs the person's confirmation
  /// (ticket 09).
  final bool confirmReconciled;
}

/// Reconciles [accountId] against [bankBalance], the balance the bank shows
/// on [date] (ticket 09). If the account's cleared balance matches, its
/// cleared transactions become Reconciled. On a mismatch it is rejected with
/// [Rejection.reconcileMismatch], unless [addAdjustment] is set: then an
/// adjustment transaction for the difference is added first. The adjustment
/// is cleared, Unreviewed, and goes to Ready to Assign.
final class Reconcile extends Command {
  const Reconcile({
    required this.accountId,
    required this.date,
    required this.bankBalance,
    this.addAdjustment = false,
  });

  final String accountId;
  final CivilDate date;
  final Money bankBalance;
  final bool addAdjustment;
}

final class DeleteTransaction extends Command {
  const DeleteTransaction({required this.transactionId});

  final String transactionId;
}

/// Moves [amount] from one account to another as a pair of linked
/// transactions (ticket 07). Between two budget accounts, or two tracking
/// accounts, it has no [category]. From a budget account to a tracking
/// account it needs a Category, because the money leaves the budget; the
/// other way it needs Ready to Assign or a Category. Paying a card from
/// checking spends the card's Card Payment Category. Transfer lines skip
/// business status (ticket 09).
final class CreateTransfer extends Command {
  const CreateTransfer({
    required this.fromAccountId,
    required this.toAccountId,
    required this.amount,
    required this.date,
    this.category,
    this.memo = '',
  });

  final String fromAccountId;
  final String toAccountId;

  /// Positive.
  final Money amount;
  final CivilDate date;
  final String? category;
  final String memo;
}

/// A person marks one line Reviewed with its Category and business status
/// (ticket 09). Any actor other than a person is rejected (ADR 0003). A
/// transfer line skips [business]; a gift line needs a [recipient].
final class ReviewLine extends Command {
  const ReviewLine({
    required this.transactionId,
    required this.lineId,
    required this.category,
    required this.business,
    this.recipient,
    this.memo,
  });

  final String transactionId;
  final String lineId;

  /// A Category id, or [readyToAssignCategory] for income.
  final String? category;
  final BusinessStatus? business;
  final String? recipient;

  /// The transaction's memo, typed on the Review page. Null keeps it.
  final String? memo;
}

/// Fills one line's Category and business status, and the transaction's
/// memo, without marking it Reviewed (ticket 13): a person's tap in the app
/// is still the only thing that finishes a Review (ADR 0003). Null fields
/// keep the line's own values.
final class SuggestReview extends Command {
  const SuggestReview({
    required this.transactionId,
    required this.lineId,
    this.category,
    this.business,
    this.recipient,
    this.memo,
  });

  final String transactionId;
  final String lineId;

  /// A Category id, or [readyToAssignCategory] for income.
  final String? category;
  final BusinessStatus? business;
  final String? recipient;

  /// The transaction's memo, such as the items bought or what they were
  /// for. Null keeps it.
  final String? memo;
}

/// Changes one line's business status, and a gift's recipient, when the
/// person asks for it outside the app, such as in an AI chat (ADR 0003,
/// amended). Unlike [SuggestReview] it works on a Reviewed line, which
/// stays Reviewed; its Category and Review state never change. A gift on a
/// Reviewed line needs a recipient, unless [recipientNeeded] says the person
/// will name one later: until then the Business report counts it as $0 and
/// lists it to fill in.
final class RetagLine extends Command {
  const RetagLine({
    required this.transactionId,
    required this.lineId,
    required this.business,
    this.recipient,
    this.recipientNeeded = false,
  });

  final String transactionId;
  final String lineId;
  final BusinessStatus business;

  /// For a gift. Null keeps the line's own recipient.
  final String? recipient;

  /// Lets a Reviewed line become a gift with no recipient yet.
  final bool recipientNeeded;
}

/// Moves one line to another Category when the person asks for it outside
/// the app, such as in an AI chat (ADR 0003, amended). Like [RetagLine] it
/// works on a Reviewed line, which stays Reviewed; its business status,
/// recipient, memo and Review state never change. [categoryId] may be
/// [readyToAssignCategory] for income.
final class SetLineCategory extends Command {
  const SetLineCategory({
    required this.transactionId,
    required this.lineId,
    required this.categoryId,
  });

  final String transactionId;
  final String lineId;
  final String categoryId;
}

/// One part of a [SplitLine].
final class LinePart {
  const LinePart({
    required this.amount,
    required this.business,
    this.recipient,
    this.memo,
    this.recipientNeeded = false,
  });

  /// Same sign as the line, and not 0.00.
  final Money amount;
  final BusinessStatus business;

  /// For a gift part.
  final String? recipient;

  /// Null keeps the line's memo.
  final String? memo;

  /// Lets a gift part of a Reviewed line have no recipient yet, as
  /// [RetagLine.recipientNeeded] does.
  final bool recipientNeeded;
}

/// Splits one line into [parts] when the person asks for it outside the
/// app, such as in an AI chat (ADR 0003, amended). Every part keeps the
/// line's Category and Review state, and the first keeps its id. The parts
/// must add up to the line's amount. On a Reviewed line each gift part needs
/// a recipient, unless its [LinePart.recipientNeeded] is set.
final class SplitLine extends Command {
  const SplitLine({
    required this.transactionId,
    required this.lineId,
    required this.parts,
  });

  final String transactionId;
  final String lineId;

  /// Two or more.
  final List<LinePart> parts;
}

/// Marks Reviewed, as one change, every Unreviewed line that a one-time
/// import brought in and that needs nothing more: a line in the Review
/// queue whose `reviewNeed` is null, and any transfer or tracking-account
/// line, which never enters Review. For a budget imported before imports arrived
/// Reviewed (ADR 0003, amended): the person said everything they imported
/// was already reviewed. Lines that still need a Category, Personal or
/// Business, a Business Tag or a gift's recipient stay Unreviewed. A person
/// or MCP may run it; any other actor is rejected.
final class MarkImportedReviewed extends Command {
  const MarkImportedReviewed();
}

/// Adds a category group, such as Bills or Everyday.
final class CreateCategoryGroup extends Command {
  const CreateCategoryGroup({required this.name});

  final String name;
}

/// Adds a Category to an existing group.
final class CreateCategory extends Command {
  const CreateCategory({required this.groupId, required this.name});

  final String groupId;
  final String name;
}

/// Renames a Category. Its group, Target, Assignments and lines stay.
final class RenameCategory extends Command {
  const RenameCategory({required this.categoryId, required this.name});

  final String categoryId;
  final String name;
}

/// Renames a category group. Its Categories stay.
final class RenameCategoryGroup extends Command {
  const RenameCategoryGroup({required this.groupId, required this.name});

  final String groupId;
  final String name;
}

/// Renames an account. Its type, transactions and balances stay.
final class RenameAccount extends Command {
  const RenameAccount({required this.accountId, required this.name});

  final String accountId;
  final String name;
}

/// Changes an account's type. Changing to [AccountType.creditCard] gives the
/// account its Card Payment Category (reusing a dormant one from an earlier
/// card period); changing away never deletes or detaches one, it stays
/// dormant. Every card behavior is judged by the account's current type, so
/// historical card spending recomputes with the change.
final class SetAccountType extends Command {
  const SetAccountType({required this.accountId, required this.type});

  final String accountId;
  final AccountType type;
}

/// Archives an account whose balance is 0.00. It leaves the active lists
/// but its transactions, history and balance stay.
final class ArchiveAccount extends Command {
  const ArchiveAccount({required this.accountId});

  final String accountId;
}

/// Brings an archived account back to the active lists.
final class UnarchiveAccount extends Command {
  const UnarchiveAccount({required this.accountId});

  final String accountId;
}

/// Sets a Category's Assignment for [month] to [amount]. Any month may be
/// assigned, including future ones (ticket 07). The change is recorded as
/// a delta.
final class SetAssignment extends Command {
  const SetAssignment({
    required this.categoryId,
    required this.month,
    required this.amount,
  });

  final String categoryId;
  final CalendarMonth month;
  final Money amount;
}

/// Moves [amount] of [month]'s Available from one Category to another, or
/// back to Ready to Assign when [toCategoryId] is [readyToAssignCategory].
/// A move between Categories leaves Ready to Assign unchanged.
final class MoveMoney extends Command {
  const MoveMoney({
    required this.fromCategoryId,
    required this.toCategoryId,
    required this.month,
    required this.amount,
  });

  final String fromCategoryId;
  final String toCategoryId;
  final CalendarMonth month;
  final Money amount;
}

/// Archives a Category. Blocked while it has a non-zero Available in
/// [month] or any later month it has money in (ticket 07 example 8).
final class ArchiveCategory extends Command {
  const ArchiveCategory({required this.categoryId, required this.month});

  final String categoryId;
  final CalendarMonth month;
}

/// Reverts an Event group by appending compensating Events with actor
/// `revert` in a new group (ticket 11). Nothing is erased, and reverting a
/// revert redoes it. Run [ChangeHistory.planRevert] first: a field set again
/// later is reverted anyway unless it is in [skipFields], and later groups
/// that depend on what this one created are reverted too only with
/// [includeDependents].
final class RevertGroup extends Command {
  const RevertGroup({
    required this.groupId,
    this.skipFields = const {},
    this.includeDependents = false,
  });

  final String groupId;
  final Set<FieldRef> skipFields;
  final bool includeDependents;
}

/// Restores the budget to how it was at the end of [date] (ticket 11): one
/// group of compensating Events, with actor `revert`, for the full
/// difference, so the restore can itself be reverted. Nothing is erased.
final class RestoreToDate extends Command {
  const RestoreToDate(this.date);

  final CivilDate date;
}

/// Replaces each [targets] value with `[redacted]` in every past Event and
/// snapshot, then appends one [EventType.redacted] Event recording who,
/// when and which Events, but never the value (ticket 11). The one
/// permitted rewrite of the log, so it is not revertable and it syncs to
/// the other device. Only a person may do it.
final class RedactField extends Command {
  const RedactField({required this.targets});

  final List<RedactTarget> targets;
}

// Targets and automation (ticket 08).

/// Gives [categoryId] [target], replacing any it had.
final class SetTarget extends Command {
  const SetTarget({required this.categoryId, required this.target});

  final String categoryId;
  final Target target;
}

final class ClearTarget extends Command {
  const ClearTarget({required this.categoryId});

  final String categoryId;
}

final class SetAutomationMode extends Command {
  const SetAutomationMode({required this.categoryId, required this.mode});

  final String categoryId;
  final AutomationMode mode;
}

/// Sets the order automation fills Targets in. Categories left out follow,
/// in their order on screen.
final class SetPriority extends Command {
  const SetPriority({required this.categoryIds});

  final List<String> categoryIds;
}

/// Accepts the lines of [month]'s Suggestion Batch for [categoryIds], all
/// at once or some of them, as one group with the note "accepted
/// automation suggestion". The amounts are the batch's.
final class AcceptSuggestions extends Command {
  const AcceptSuggestions({required this.month, required this.categoryIds});

  final CalendarMonth month;
  final List<String> categoryIds;
}

/// An automation run for [month], which should be the current month:
/// assigns the auto-mode Categories' lines as one group with actor
/// `automation`. Suggest-mode lines are left for the person to accept.
final class RunAutomation extends Command {
  const RunAutomation({required this.month});

  final CalendarMonth month;
}

/// The note on an accepted Suggestion Batch's Assignments.
const acceptedSuggestionNote = 'accepted automation suggestion';

/// Fills every active Category that has a Target and is short in [month],
/// in priority order, from Ready to Assign until it reaches 0.00. This is
/// the person's own one-tap action, so it fills a Category whatever its
/// Automation Mode says. `underfundedFill` lists what that is for [month];
/// [categoryIds] fills only the Categories it names.
final class AssignAllUnderfunded extends Command {
  const AssignAllUnderfunded({required this.month, this.categoryIds});

  final CalendarMonth month;
  final Set<String>? categoryIds;
}

/// Takes the amount above what its Target needs in [month] out of each
/// Category that has a Target, and returns it to Ready to Assign. Categories
/// without a Target are left alone.
final class ReduceOverfunding extends Command {
  const ReduceOverfunding({required this.month});

  final CalendarMonth month;
}

/// Returns the extra in each Category named in [categoryIds] to Ready to
/// Assign: what it holds above its Target, above what the card owes for a
/// Card Payment Category, or all of its Available when it has no Target.
/// `returnableExtra` lists what that is for [month]; a named Category with
/// nothing extra, or one with a Target but no fixed amount to hold, is left
/// alone.
final class ReturnExtra extends Command {
  const ReturnExtra({required this.month, required this.categoryIds});

  final CalendarMonth month;
  final Set<String> categoryIds;
}

// Scheduled Transactions (ticket 10).

/// Adds a future or repeating transaction. It counts in nothing until
/// [EnterSchedule] enters it as a real Transaction.
///
/// [category] is a Category id for an outflow and [readyToAssignCategory]
/// for income, which is why [amount]'s sign decides what [category] may be.
final class CreateSchedule extends Command {
  const CreateSchedule({
    required this.accountId,
    required this.payee,
    required this.amount,
    required this.category,
    required this.every,
    required this.interval,
    required this.nextDue,
    this.memo = '',
  });

  final String accountId;
  final String payee;

  /// Negative for an outflow, positive for income.
  final Money amount;
  final String category;

  /// 1 or more.
  final int every;
  final TargetInterval interval;
  final CivilDate nextDue;
  final String memo;
}

/// Changes a Scheduled Transaction. Null fields stay as they are. The whole
/// change is one Event group, and each field is last writer wins on its own.
final class EditSchedule extends Command {
  const EditSchedule({
    required this.scheduleId,
    this.accountId,
    this.payee,
    this.amount,
    this.category,
    this.every,
    this.interval,
    this.nextDue,
    this.memo,
  });

  final String scheduleId;
  final String? accountId;
  final String? payee;
  final Money? amount;
  final String? category;
  final int? every;
  final TargetInterval? interval;
  final CivilDate? nextDue;
  final String? memo;
}

final class DeleteSchedule extends Command {
  const DeleteSchedule({required this.scheduleId});

  final String scheduleId;
}

/// Enters [scheduleId] as a real, Unreviewed Transaction dated its next due
/// date, and moves the schedule on by one interval (ticket 08). The line has
/// no business status, so Review asks the person for one: nothing is
/// categorized for them.
final class EnterSchedule extends Command {
  const EnterSchedule({required this.scheduleId});

  final String scheduleId;
}

/// Applies one bank fetch (ticket 10) as one Event group with actor
/// `bank-sync`: a same SimpleFIN id updates its transaction in place, a
/// pending charge posted under a new id replaces it, a line entered by hand
/// that looks like the charge waits on [ConfirmBankMatch] or
/// [RejectBankMatch], a pending charge the feed no longer has after
/// [bankDropAfterDays] is dropped, and anything new becomes an Unreviewed
/// line. A Reviewed line whose amount changed returns to Review with the
/// note [bankChangeNote].
final class ImportBankTransactions extends Command {
  const ImportBankTransactions({
    required this.entries,
    this.fetchedAccounts = const [],
  });

  final List<BankEntry> entries;

  /// The app accounts this fetch covered. Only their pending charges can be
  /// dropped when the feed no longer has them (ticket 10, step 3).
  final List<String> fetchedAccounts;
}

/// A person confirms that a bank charge is a line they entered by hand
/// (ticket 10, step 4). The line keeps its Category, business status, memo
/// and amount, and takes the bank's id, date and cleared state so later
/// fetches update it in place.
final class ConfirmBankMatch extends Command {
  const ConfirmBankMatch({required this.transactionId});

  /// The transaction [Transaction.pendingMatch] sits on.
  final String transactionId;
}

/// A person says two lines in different accounts are the two sides of one
/// transfer, such as a card payment that left checking and arrived on the
/// card (issue 3). Both lines are replaced by a linked transfer pair that
/// keeps each side's date, payee, memo, cleared state and bank id, so later
/// fetches still update them in place. Only a person links (ADR 0003): it
/// takes both lines out of Review. [category] follows [CreateTransfer]'s
/// rules: none between two budget accounts, and the budget side's Category
/// between a budget and a tracking account.
final class LinkTransfer extends Command {
  const LinkTransfer({
    required this.outflowId,
    required this.inflowId,
    this.category,
  });

  /// The line money left, with a negative amount.
  final String outflowId;

  /// The line money arrived on, for the same amount, positive.
  final String inflowId;
  final String? category;
}

/// A person says a bank charge is not the line it looked like (ticket 10,
/// step 4). The transaction stays as it is, and the charge becomes a new
/// Unreviewed transaction.
final class RejectBankMatch extends Command {
  const RejectBankMatch({required this.transactionId});

  /// The transaction [Transaction.pendingMatch] sits on.
  final String transactionId;
}

// Migration (ticket 14).

/// Writes a whole import as one Event group with actor `import`: accounts,
/// Category groups and Categories, Assignments, Targets, Scheduled
/// Transactions and Transactions. It is checked as a whole and refused as a
/// whole: in particular, every account's transactions must add up to
/// Actual's balance for it, to the cent. Rules are never imported and only a
/// person marks a current-year line Reviewed (ADR 0003).
final class CommitImport extends Command {
  const CommitImport(this.batch);

  final ImportBatch batch;
}

// Business Tags (ticket 11).

/// Adds a custom Business Tag (ticket 04). Its name must not be a preset or
/// another custom tag.
final class CreateBusinessTag extends Command {
  const CreateBusinessTag({
    required this.name,
    required this.line,
    required this.rule,
  });

  final String name;

  /// One of [scheduleCLines].
  final String line;
  final DeductionRule rule;
}

/// Sets [tag]'s business-use % for tax [year], which is one calendar year.
final class SetBusinessUse extends Command {
  const SetBusinessUse({
    required this.tag,
    required this.year,
    required this.percent,
  });

  final String tag;
  final int year;

  /// 0 to 100.
  final int percent;
}

/// Why a command was refused.
/// Creates an Asset, an analytical overlay that never changes cash or an
/// envelope (ticket 19).
final class CreateAsset extends Command {
  const CreateAsset({
    required this.name,
    required this.acquiredDate,
    required this.initialCost,
    this.expectedLifespanDays,
    this.memo = '',
  });

  final String name;
  final CivilDate acquiredDate;
  final Money initialCost;
  final int? expectedLifespanDays;
  final String memo;
}

/// Replaces an Asset's editable fields. Null optional values clear them.
final class SetAssetFields extends Command {
  const SetAssetFields({
    required this.assetId,
    required this.name,
    required this.acquiredDate,
    required this.initialCost,
    this.expectedLifespanDays,
    this.memo = '',
    this.replacementTargetCategoryId,
  });

  final String assetId;
  final String name;
  final CivilDate acquiredDate;
  final Money initialCost;
  final int? expectedLifespanDays;
  final String memo;
  final String? replacementTargetCategoryId;
}

/// Links one transaction line as an upgrade or repair cost of an Asset. The
/// initial purchase is represented by [CreateAsset.initialCost], not a link.
final class LinkAssetCost extends Command {
  const LinkAssetCost({required this.assetId, required this.transactionLineId});

  final String assetId;
  final String transactionLineId;
}

final class UnlinkAssetCost extends Command {
  const UnlinkAssetCost({
    required this.assetId,
    required this.transactionLineId,
  });

  final String assetId;
  final String transactionLineId;
}

/// Logs one use of an Asset, for cost-per-use.
final class LogAssetUse extends Command {
  const LogAssetUse({required this.assetId, this.note = ''});

  final String assetId;
  final String note;
}

final class DeleteAssetUse extends Command {
  const DeleteAssetUse({required this.assetUseId});

  final String assetUseId;
}

/// Marks an Asset retired or discarded on [date].
final class RetireAsset extends Command {
  const RetireAsset({required this.assetId, required this.date});

  final String assetId;
  final CivilDate date;
}

/// Marks an Asset sold on [date] for [proceeds].
final class SellAsset extends Command {
  const SellAsset({
    required this.assetId,
    required this.date,
    required this.proceeds,
  });

  final String assetId;
  final CivilDate date;
  final Money proceeds;
}

/// Hides an Asset; its uses and history stay for a revert.
final class DeleteAsset extends Command {
  const DeleteAsset({required this.assetId});

  final String assetId;
}

enum Rejection {
  /// [CreateBudget] when the log already holds a budget.
  budgetAlreadyExists,

  /// Any other command before [CreateBudget].
  noBudget,

  /// A blank budget or account name.
  nameRequired,

  /// [RecordIncome], a transaction or a Scheduled Transaction in an account
  /// that doesn't exist.
  unknownAccount,

  /// [RecordIncome], a transaction or a Scheduled Transaction in an archived
  /// account.
  accountArchived,

  /// [RecordIncome] of zero or less.
  incomeMustBePositive,

  /// [CreateCategory] in a group that doesn't exist.
  unknownCategoryGroup,

  /// A Category id that doesn't exist.
  unknownCategory,

  /// Assigning to, moving money with, or archiving an archived Category.
  categoryArchived,

  /// [SetAssignment] to the amount already assigned, a [RevertGroup]
  /// that skips every field, or a [RestoreToDate] with nothing to undo.
  noChange,

  /// [MoveMoney] or [CreateTransfer] of zero or less.
  amountMustBePositive,

  /// [SetAssignment] or [MoveMoney] that would take more than the Category's
  /// Available, making an envelope negative without spending.
  insufficientAvailable,

  /// [MoveMoney] from a Category to itself.
  sameCategory,

  /// [ArchiveCategory] while the Category's Available is not 0.00.
  categoryHasBalance,

  /// [ArchiveAccount] while the account's balance is not 0.00.
  accountHasBalance,

  /// A transaction id that doesn't exist or was deleted.
  unknownTransaction,

  /// A transaction or Scheduled Transaction of 0.00.
  zeroAmount,

  /// A transaction with no lines.
  noLines,

  /// Split lines that don't sum to the transaction's amount.
  splitDoesNotSum,

  /// [Business] with a blank tag.
  businessTagRequired,

  /// A payee or memo that looks like a card or account number
  /// (`containsSensitiveNumber`). "Don't store account numbers here."
  accountNumberNotAllowed,

  /// [CreateTransfer] from an account to itself.
  sameAccount,

  /// A transfer between a budget and a tracking account without a
  /// Category on the budget side (Ready to Assign is allowed only coming
  /// in).
  transferCategoryRequired,

  /// A Category on a transfer between two budget accounts, or two tracking
  /// accounts.
  transferHasNoCategory,

  /// Splitting a transfer into several lines.
  transferCannotSplit,

  /// [RevertGroup] of a group that isn't in the log.
  unknownGroup,

  /// [RevertGroup] of a group a revert is already undoing. Revert that
  /// revert to redo it instead.
  alreadyReverted,

  /// [RevertGroup] of something with no undo, such as creating the budget
  /// or an Event type this version doesn't know. Also a [RestoreToDate]
  /// that would need such an undo, such as a date before the budget.
  cannotRevert,

  /// [RevertGroup] without [RevertGroup.includeDependents] when later
  /// changes depend on what the group created.
  hasDependents,

  /// [ReviewLine] from bank sync, automation, an import, MCP or a revert.
  /// Only a person marks a line Reviewed (ADR 0003). Also
  /// [MarkImportedReviewed] from anyone but a person or MCP.
  personRequired,

  /// [RedactField] of an entity or field this version can't rewrite, or
  /// with no targets.
  cannotRedact,

  /// [ReviewLine] of a line id the transaction doesn't have.
  unknownLine,

  /// [SuggestReview] of a line a person has already Reviewed. Change it in
  /// the app instead.
  alreadyReviewed,

  /// [SuggestReview] or [RetagLine] of a transfer line: a transfer isn't
  /// spending, so Review never asks about it.
  transferNotReviewable,

  /// [ConfirmBankMatch] or [RejectBankMatch] of a transaction that isn't
  /// waiting on a possible bank match.
  noProposedMatch,

  /// [ConfirmBankMatch] of a line whose amount someone has changed since the
  /// match was offered, so it is no longer the same money movement.
  matchAmountChanged,

  /// [LinkTransfer] of lines that can't be one transfer: the same account,
  /// amounts that aren't equal and opposite, a line that is already a
  /// transfer, a Starting Balance, a split, or one waiting on a possible bank
  /// match.
  notATransferPair,

  /// [ReviewLine] without a Category.
  categoryRequired,

  /// [ReviewLine] without Personal or Business on a line that isn't a
  /// transfer.
  businessStatusRequired,

  /// [ReviewLine] of a gift line without a recipient.
  recipientRequired,

  /// [SplitLine] into fewer than two parts.
  splitNeedsTwoParts,

  /// A [SplitLine] part of 0.00, or with the opposite sign to its line.
  splitPartSign,

  /// [Reconcile] when the cleared balance differs from the bank's and no
  /// adjustment was asked for.
  reconcileMismatch,

  /// [EditTransaction] of a Reconciled transaction without
  /// `confirmReconciled`.
  reconciledNeedsConfirmation,

  /// A Target of zero or less.
  targetAmountMustBePositive,

  /// A Repeating Target or Scheduled Transaction every 0 or fewer days,
  /// weeks, months or years.
  intervalMustBePositive,

  /// An Average-spending Target over 0 or fewer months.
  averageMonthsMustBePositive,

  /// [SetPriority] listing a Category twice.
  duplicateCategory,

  /// [AcceptSuggestions] for a Category that isn't in the batch.
  notSuggested,

  /// A Scheduled Transaction id that doesn't exist or was deleted.
  unknownSchedule,

  /// [CreateSchedule] or [EditSchedule] of income that isn't to Ready to
  /// Assign, or of an outflow without a Category.
  scheduleCategoryRequired,

  /// [CreateBusinessTag] with a name a preset or custom tag already has.
  businessTagExists,

  /// [CreateBusinessTag] without a Schedule C line.
  businessLineRequired,

  /// [CreateBusinessTag] with a fixed percentage outside 1 to 100, or
  /// [SetBusinessUse] outside 0 to 100.
  percentOutOfRange,

  /// [CreateBusinessTag] with a gift cap of zero or less.
  capMustBePositive,

  /// [SetBusinessUse] for a tag that doesn't exist.
  unknownBusinessTag,

  /// [CommitImport] with an id the log already has, a one-sided transfer, a
  /// line that doesn't sum to its transaction, or a like break of the rules.
  importPlanInvalid,

  /// [CommitImport] where an account's imported transactions don't add up to
  /// Actual's balance for it, to the cent (ticket 14). A parser bug, never a
  /// user problem.
  importBalanceMismatch,

  /// An Asset id that doesn't exist or was deleted.
  unknownAsset,

  /// An Asset use id that doesn't exist or was deleted.
  unknownAssetUse,

  /// A negative initial cost or resale proceeds.
  assetAmountMustBeNonNegative,

  /// A lifespan of zero or fewer days, or a retirement before acquisition.
  assetDateOrLifespanInvalid,

  /// Linking a line that is already linked, unlinking one that is not, or
  /// retiring/selling an Asset already in that state.
  assetNoChange,

  /// Logging a use on an Asset that is retired or sold.
  assetNotActive,
}

/// What a command produced.
sealed class CommandResult {
  const CommandResult();
}

/// The command was valid. [events] is the one group it appended.
final class Accepted extends CommandResult {
  const Accepted(this.events);

  final List<Event> events;
}

final class Rejected extends CommandResult {
  const Rejected(this.reason);

  final Rejection reason;
}
