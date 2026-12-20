import 'actor.dart';
import 'asset.dart';
import 'civil_date.dart';
import 'event.dart';
import 'money.dart';
import 'review.dart';
import 'target.dart';

part 'automation.dart';
part 'budget_math.dart';
part 'business.dart';
part 'forecast.dart';
part 'schedules.dart';

/// The kinds of account (ticket 07). All but [tracking] are budget
/// accounts.
enum AccountType {
  checking,
  savings,
  cash,
  creditCard,

  /// Counts toward net worth only, such as a 401k or a mortgage.
  tracking;

  /// Whether money in it affects the budget.
  bool get onBudget => this != tracking;
}

final class Budget {
  const Budget({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is Budget && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

final class Account {
  const Account({
    required this.id,
    required this.name,
    required this.type,
    this.archived = false,
  });

  final String id;
  final String name;
  final AccountType type;

  /// True once the account is archived: hidden from the active lists, its
  /// transactions kept. Only an account whose balance is 0.00 can be
  /// archived.
  final bool archived;

  @override
  bool operator ==(Object other) =>
      other is Account &&
      other.id == id &&
      other.name == name &&
      other.type == type &&
      other.archived == archived;

  @override
  int get hashCode => Object.hash(id, name, type, archived);
}

final class CategoryGroup {
  const CategoryGroup({required this.id, required this.name});

  final String id;
  final String name;
}

final class Category {
  const Category({
    required this.id,
    required this.groupId,
    required this.name,
    this.archived = false,
    this.cardAccountId,
  });

  final String id;
  final String groupId;
  final String name;
  final bool archived;

  /// The credit card account whose Card Payment Category this is, or null
  /// for an ordinary Category.
  final String? cardAccountId;
}

/// Whether a line is a personal or a business expense (ticket 09).
sealed class BusinessStatus {
  const BusinessStatus();

  /// Restores a status from a line's stored `business` and `businessTag`.
  static BusinessStatus? fromJson(Object? business, Object? tag) =>
      switch (business) {
        'personal' => const Personal(),
        'business' => Business(tag as String),
        _ => null,
      };

  /// The line's stored `business` and `businessTag`.
  Map<String, Object?> toJson();
}

final class Personal extends BusinessStatus {
  const Personal();

  @override
  Map<String, Object?> toJson() => {'business': 'personal'};

  @override
  bool operator ==(Object other) => other is Personal;

  @override
  int get hashCode => 0;
}

/// A reportable self-employment expense under a Business Tag.
final class Business extends BusinessStatus {
  const Business(this.tag);

  final String tag;

  @override
  Map<String, Object?> toJson() => {'business': 'business', 'businessTag': tag};

  @override
  bool operator ==(Object other) => other is Business && other.tag == tag;

  @override
  int get hashCode => tag.hashCode;
}

/// A transaction's cleared status (ticket 09).
enum ClearedStatus { uncleared, cleared, reconciled }

/// A bank charge that looks like a line entered by hand or from a schedule
/// (ticket 10, step 4). It waits on the transaction it might be, in
/// [Transaction.pendingMatch], and changes nothing until a person confirms
/// it: neither the amount nor the balance moves.
final class ProposedMatch {
  const ProposedMatch({
    required this.bankId,
    required this.date,
    required this.amount,
    required this.description,
    this.memo = '',
    this.pending = false,
  });

  factory ProposedMatch.fromJson(Map<String, Object?> json) => ProposedMatch(
    bankId: json['bankId'] as String,
    date: CivilDate.parse(json['date'] as String),
    amount: Money(json['amountCents'] as int),
    description: json['description'] as String? ?? '',
    memo: json['memo'] as String? ?? '',
    pending: json['pending'] as bool? ?? false,
  );

  /// The bank's id for the charge, which a confirmed match links.
  final String bankId;

  final CivilDate date;

  /// Negative for an outflow. The line's amount is exactly this, which is
  /// what makes it look like the same charge.
  final Money amount;

  /// What the bank calls the payee.
  final String description;
  final String memo;
  final bool pending;

  Map<String, Object?> toJson() => {
    'bankId': bankId,
    'date': date.toIso(),
    'amountCents': amount.cents,
    'description': description,
    'memo': memo,
    'pending': pending,
  };
}

final class TransactionLine {
  const TransactionLine({
    required this.id,
    required this.amount,
    required this.category,
    this.business,
    this.memo = '',
    this.recipient,
    this.note,
    this.reviewed = false,
  });

  final String id;
  final Money amount;

  /// A Category id, [readyToAssignCategory] for income, or null while
  /// uncategorized.
  final String? category;

  /// Null until set.
  final BusinessStatus? business;
  final String memo;

  /// Who received a gift line (Business Tag [giftsTag]). Null when unset.
  final String? recipient;

  /// Why a bank fetch put the line back in Review, such as
  /// `changed by bank: −$48.20 → −$15.00` (ticket 10). Null otherwise, and
  /// cleared once a person reviews the line again.
  final String? note;

  /// Only a person marks a line Reviewed (ADR 0003).
  /// See [reviewNeed] for what it takes.
  final bool reviewed;
}

/// Marks a [_copyWith] argument that isn't given, so a null can clear a
/// field that is otherwise left alone.
const _unchanged = Object();

final class Transaction {
  const Transaction({
    required this.id,
    required this.accountId,
    required this.date,
    required this.payee,
    required this.amount,
    required this.lines,
    this.memo = '',
    this.cleared = ClearedStatus.uncleared,
    this.transferAccountId,
    this.transferTransactionId,
    this.startingBalance = false,
    this.bankId,
    this.importedCategory,
    this.pendingMatch,
  });

  final String id;
  final String accountId;
  final CivilDate date;
  final String payee;
  final String memo;
  final ClearedStatus cleared;

  /// For one side of a transfer, the other side's account and transaction.
  final String? transferAccountId;
  final String? transferTransactionId;

  /// A card or tracking account's opening balance. Its line has no
  /// Category and doesn't touch the budget (ticket 07 example 6).
  final bool startingBalance;

  /// The SimpleFIN id a bank fetch imported this under, so a later fetch
  /// updates it in place (ticket 10). Null for a transaction someone
  /// entered by hand.
  final String? bankId;

  /// The Actual income category this transaction's income lost when it went
  /// to Ready to Assign (ticket 14). Read-only metadata; null otherwise.
  final String? importedCategory;

  /// A bank charge that looks like this line, waiting on a person to
  /// confirm or reject it (ticket 10, step 4). Nothing merges until they
  /// do, and it changes no amount.
  final ProposedMatch? pendingMatch;

  bool get isTransfer => transferTransactionId != null;

  /// Negative for an outflow. Always the sum of [lines].
  final Money amount;
  final List<TransactionLine> lines;

  /// Whether it has more than one line.
  bool get isSplit => lines.length > 1;

  Transaction _copyWith({
    CivilDate? date,
    String? payee,
    String? memo,
    ClearedStatus? cleared,
    Money? amount,
    List<TransactionLine>? lines,
    Object? bankId = _unchanged,
    Object? pendingMatch = _unchanged,
  }) => Transaction(
    id: id,
    accountId: accountId,
    date: date ?? this.date,
    payee: payee ?? this.payee,
    memo: memo ?? this.memo,
    cleared: cleared ?? this.cleared,
    amount: amount ?? this.amount,
    lines: lines ?? this.lines,
    transferAccountId: transferAccountId,
    transferTransactionId: transferTransactionId,
    startingBalance: startingBalance,
    bankId: identical(bankId, _unchanged) ? this.bankId : bankId as String?,
    importedCategory: importedCategory,
    pendingMatch: identical(pendingMatch, _unchanged)
        ? this.pendingMatch
        : pendingMatch as ProposedMatch?,
  );
}

/// A budget as of some point in its Event log. Every query is a pure
/// function of the Events replayed into it.
final class BudgetState {
  /// Replays [events] in HLC order. Unknown event types are skipped, so an
  /// older app can still read a log written by a newer one.
  ///
  /// Replaying in order makes each transaction field, and each whole line
  /// set, last writer wins, and a delete beats any edit (ticket 06).
  factory BudgetState.replay(Iterable<Event> events) {
    final state = BudgetState._();
    final ordered = events.toList()..sort((a, b) => a.hlc.compareTo(b.hlc));
    for (final event in ordered) {
      state._apply(event);
    }
    state._ledger = _Ledger(state);
    return state;
  }

  BudgetState._();

  /// The id of the transaction, live or deleted, that holds [bankId] in
  /// [accountId], or null.
  String? _holdsBankId(String accountId, String bankId) {
    final id = _bankIds['$accountId/$bankId'];
    if (id == null) return null;
    final holder = _transactions[id] ?? _removedTransactions[id];
    return holder != null &&
            holder.accountId == accountId &&
            holder.bankId == bankId
        ? id
        : null;
  }

  Budget? _budget;
  final _accounts = <String, Account>{};
  final _transactions = <String, Transaction>{};
  final _deleted = <String>{};

  /// Ids of transactions a one-time import created (actor `import`).
  final _imported = <String>{};

  /// The transaction that holds each bank id, by `account/bankId`, live or
  /// deleted, and the ids bank sync itself created: two devices that both
  /// fetch can import the same bank transaction, and only one is kept.
  final _bankIds = <String, String>{};
  final _fetched = <String>{};
  final _groups = <String, CategoryGroup>{};
  final _categories = <String, Category>{};

  /// Deleted entities, kept so a revert can restore them (ticket 11).
  final _removedTransactions = <String, Transaction>{};
  final _removedAccounts = <String, Account>{};
  final _removedGroups = <String, CategoryGroup>{};
  final _removedCategories = <String, Category>{};

  /// Totals by Category id, then month.
  final _assigned = <String, Map<CalendarMonth, Money>>{};

  /// Each Assignment change in the order applied, with the local day it was
  /// made on, for [covered]. Null for an imported one.
  final _assignmentChanges = <_Change>[];

  /// Card Payment Category ids by card account id.
  final _cardPayment = <String, String>{};

  /// The last reconcile of each account (ticket 09).
  final _reconciles = <String, ({CivilDate date, Money bankBalance})>{};

  /// Targets, Automation Modes and the priority order (ticket 08).
  final _targets = <String, Target>{};
  final _modes = <String, AutomationMode>{};
  var _priority = <String>[];

  /// Scheduled Transactions (ticket 10).
  final _schedules = <String, Schedule>{};

  /// Deleted ones, kept so a revert can restore them (ticket 11).
  final _removedSchedules = <String, Schedule>{};

  /// Custom Business Tags by name, and business-use % by tag, then tax year
  /// (ticket 11).
  final _customBusinessTags = <String, BusinessTag>{};
  final _businessUse = <String, Map<int, int>>{};

  /// Assets and their logged uses (ticket 19).
  final _assets = <String, Asset>{};
  final _removedAssets = <String, Asset>{};
  final _assetUses = <String, AssetUse>{};
  final _removedAssetUses = <String, AssetUse>{};

  late final _Ledger _ledger;

  /// Assets, live and in the order they were added.
  List<Asset> get assets => List.unmodifiable(_assets.values);

  Asset? asset(String id) => _assets[id];

  /// The transaction line [lineId], with its transaction, or null.
  ({Transaction transaction, TransactionLine line})? transactionLine(
    String lineId,
  ) {
    for (final transaction in _transactions.values) {
      for (final line in transaction.lines) {
        if (line.id == lineId) return (transaction: transaction, line: line);
      }
    }
    return null;
  }

  /// The Asset's linked upgrade/repair lines, summed as costs. A refund line
  /// linked to the Asset reduces the total.
  Money linkedCost(String assetId) {
    final asset = _assets[assetId];
    if (asset == null) return Money.zero;
    var total = Money.zero;
    for (final lineId in asset.linkedTransactionLineIds) {
      final found = transactionLine(lineId);
      if (found != null) total -= found.line.amount;
    }
    return total;
  }

  /// Uses of [assetId], newest first.
  List<AssetUse> usesForAsset(String assetId) => [
    for (final use in _assetUses.values)
      if (use.assetId == assetId) use,
  ]..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));

  AssetUse? assetUse(String id) => _assetUses[id];

  /// Cost-of-ownership numbers for [asset], as of [today].
  AssetMetrics metricsFor(Asset asset, {CivilDate? today}) => assetMetrics(
    asset,
    linkedCost: linkedCost(asset.id),
    totalUses: usesForAsset(asset.id).length,
    today: today ?? CivilDate.fromDateTime(DateTime.now()),
  );

  /// Null until the budget is created.
  Budget? get budget => _budget;

  /// In the order they were added.
  List<Account> get accounts => List.unmodifiable(_accounts.values);

  /// The accounts the app works with: archived ones are left out of account
  /// lists and pickers but stay in [accounts] for history and net worth.
  List<Account> get activeAccounts => [
    for (final account in _accounts.values)
      if (!account.archived) account,
  ];

  Account? account(String id) => _accounts[id];

  /// Every transaction not deleted, in the order they were added.
  List<Transaction> get transactions => List.unmodifiable(_transactions.values);

  /// Null when it doesn't exist or was deleted.
  Transaction? transaction(String id) => _transactions[id];

  /// Whether a one-time import, such as the Actual wizard, created
  /// transaction [id] (ticket 14).
  bool createdByImport(String id) => _imported.contains(id);

  /// [accountId]'s transactions, newest date first. Same-day ones are
  /// newest added first.
  List<Transaction> register(String accountId) {
    final list = [
      for (final t in _transactions.values)
        if (t.accountId == accountId) t,
    ].reversed.toList();
    // List.sort isn't stable, so break ties on the position added.
    final position = {for (final (i, t) in list.indexed) t.id: i};
    return list..sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      return byDate != 0 ? byDate : position[a.id]! - position[b.id]!;
    });
  }

  /// The sum of [accountId]'s transactions.
  Money balance(String accountId) => _sum(accountId, (_) => true);

  /// The sum of [accountId]'s cleared and reconciled transactions, only
  /// those dated on or before [asOf] when given.
  Money clearedBalance(String accountId, {CivilDate? asOf}) => _sum(
    accountId,
    (t) =>
        t.cleared != ClearedStatus.uncleared &&
        (asOf == null || t.date.compareTo(asOf) <= 0),
  );

  /// [accountId]'s last reconcile: the statement date the person entered and
  /// the bank balance it matched. The latest statement date wins, whatever the
  /// order devices reconciled in. Null until the first one (ticket 09).
  ({CivilDate date, Money bankBalance})? lastReconcile(String accountId) =>
      _reconciles[accountId];

  Money _sum(String accountId, bool Function(Transaction) include) {
    var total = Money.zero;
    for (final t in _transactions.values) {
      if (t.accountId == accountId && include(t)) total += t.amount;
    }
    return total;
  }

  /// Active Categories most recently used on a transaction line, newest
  /// first, at most [limit].
  List<String> recentCategories({int limit = 3}) {
    final recent = <String>{};
    for (final t in _transactions.values.toList().reversed) {
      for (final line in t.lines) {
        final category = _categories[line.category];
        if (category != null && !category.archived) recent.add(category.id);
        if (recent.length == limit) return recent.toList();
      }
    }
    return recent.toList();
  }

  /// In the order they were added.
  List<CategoryGroup> get categoryGroups => List.unmodifiable(_groups.values);

  CategoryGroup? categoryGroup(String id) => _groups[id];

  /// Every Category, archived ones included, in the order they were added.
  List<Category> get categories => List.unmodifiable(_categories.values);

  Category? category(String id) => _categories[id];

  /// The money assigned to [categoryId] for [month].
  Money assigned(String categoryId, CalendarMonth month) =>
      _assigned[categoryId]?[month] ?? Money.zero;

  /// The sum of [categoryId]'s transaction lines in budget accounts dated
  /// in [month] (ticket 07). For a Card Payment Category it is the card
  /// spending moved in, less refunds and payments.
  Money activity(String categoryId, CalendarMonth month) =>
      _ledger.at(categoryId, month)?.activity ?? Money.zero;

  /// Last month's Available when it was 0 or more. A negative Available
  /// doesn't carry; it is overspending (ticket 07).
  Money carry(String categoryId, CalendarMonth month) {
    final previous = available(categoryId, month.previous);
    return previous.isNegative ? Money.zero : previous;
  }

  /// The part of [month]'s Assigned that was made while [categoryId] was
  /// already below zero in [month], up to what brought it back to zero:
  /// money assigned after the fact to cover spending, as opposed to money
  /// assigned ahead. An Assignment counts from the local day it was made;
  /// spending dated that same day comes first. Imported Assignments count
  /// as made ahead.
  Money covered(String categoryId, CalendarMonth month) =>
      _ledger.at(categoryId, month)?.covered ?? Money.zero;

  /// Carry + Assigned + Activity (ticket 07).
  Money available(String categoryId, CalendarMonth month) =>
      _ledger.at(categoryId, month)?.available ?? Money.zero;

  /// The part of a negative Available caused by spending from cash
  /// accounts. It comes out of next month's Ready to Assign.
  Money cashOverspending(String categoryId, CalendarMonth month) =>
      _ledger.at(categoryId, month)?.cashOverspent ?? Money.zero;

  /// The part of a negative Available caused by card spending that wasn't
  /// funded. It stays as unfunded card debt instead.
  Money creditOverspending(String categoryId, CalendarMonth month) =>
      _ledger.at(categoryId, month)?.creditOverspent ?? Money.zero;

  /// The single, global pool as it stands during [month] (ticket 07):
  /// income lines and cash advances in budget accounts, less uncategorized
  /// outflows (ticket 09), all dated in or before [month], less every
  /// Assignment in any month (future ones too), less cash overspending
  /// from months before [month]. Negative means over-assigned.
  Money readyToAssign(CalendarMonth month) {
    var total = Money.zero;
    for (final transaction in _transactions.values) {
      if (_accounts[transaction.accountId]?.type.onBudget == false) continue;
      if (CalendarMonth.of(transaction.date).compareTo(month) > 0) continue;
      // A transfer to a tracking account takes money out of the budget, so
      // with no Category it counts as an uncategorized outflow.
      final counts =
          (!transaction.isTransfer || _isToTracking(transaction)) &&
          !transaction.startingBalance;
      final cashAdvance = _isCashAdvance(transaction);
      final type = _accounts[transaction.accountId]?.type;
      // A cash account's Starting Balance is income even when its line has
      // no Category, as when the account was a card when it was added and
      // has been corrected since. Judged by the account's current type.
      final cashStart =
          transaction.startingBalance &&
          type != null &&
          type != AccountType.creditCard;
      for (final line in transaction.lines) {
        if (line.category == readyToAssignCategory ||
            (cashStart && line.category == null) ||
            (counts && line.category == null && line.amount.isNegative)) {
          total += line.amount;
        } else if (cashAdvance && line.category == null) {
          total -= line.amount;
        }
      }
    }
    for (final byMonth in _assigned.values) {
      for (final amount in byMonth.values) {
        total -= amount;
      }
    }
    return total - _ledger.cashOverspentBefore(month);
  }

  /// Cash that Ready to Assign and the Categories don't account for in
  /// [month]: zero while the budget math holds. The cash in budget accounts
  /// other than cards, dated in or before [month], less money in that has no
  /// Category yet (ticket 09), must equal Ready to Assign plus every
  /// Category's Available, plus its credit overspending (the card owes that,
  /// not the cash), plus Assignments made for months after [month].
  /// Positive means cash is missing from the budget; negative means money is
  /// counted twice, so Ready to Assign is too high.
  Money unaccounted(CalendarMonth month) {
    var cash = Money.zero;
    for (final t in _transactions.values) {
      final type = _accounts[t.accountId]?.type;
      if (type == null || !type.onBudget || type == AccountType.creditCard) {
        continue;
      }
      if (CalendarMonth.of(t.date).compareTo(month) > 0) continue;
      // Money in with no Category, other than a Starting Balance or a
      // transfer between budget accounts, isn't in Ready to Assign until it
      // has one.
      final waits = !t.startingBalance && (!t.isTransfer || _isFromTracking(t));
      for (final line in t.lines) {
        if (waits && line.category == null && line.amount.isPositive) {
          continue;
        }
        cash += line.amount;
      }
    }
    var held = readyToAssign(month);
    for (final id in _categories.keys) {
      held += available(id, month) + creditOverspending(id, month);
    }
    for (final byMonth in _assigned.values) {
      for (final MapEntry(key: later, value: amount) in byMonth.entries) {
        if (later.compareTo(month) > 0) held += amount;
      }
    }
    return cash - held;
  }

  /// Every month any Category has an Assignment in, in order.
  List<CalendarMonth> get assignmentMonths =>
      {for (final byMonth in _assigned.values) ...byMonth.keys}.toList()
        ..sort();

  /// The last month in which [categoryId] has an Assignment or Activity.
  CalendarMonth? lastActiveMonth(String categoryId) {
    final assigned = _assigned[categoryId]?.keys.toList() ?? const [];
    return [?_ledger.lastActive[categoryId], ...assigned].fold<CalendarMonth?>(
      null,
      (last, month) => last == null || month.compareTo(last) > 0 ? month : last,
    );
  }

  /// Whether [t] is the card side of a cash advance: a transfer out of a
  /// card into a budget account that isn't a card. As in YNAB, it adds to
  /// Ready to Assign and leaves the Card Payment Category alone, so the new
  /// debt is unfunded. Both ends are judged by their current type, so a
  /// corrected account type recomputes old transfers with it.
  bool _isCashAdvance(Transaction t) {
    final to = _accounts[t.transferAccountId];
    return t.isTransfer &&
        t.amount.isNegative &&
        _accounts[t.accountId]?.type == AccountType.creditCard &&
        to != null &&
        to.type.onBudget &&
        to.type != AccountType.creditCard;
  }

  /// Whether [t] is the budget side of a transfer out to a tracking
  /// account, judged by the accounts' current types.
  bool _isToTracking(Transaction t) =>
      t.isTransfer &&
      t.amount.isNegative &&
      _accounts[t.transferAccountId]?.type.onBudget == false;

  /// Whether [t] is the budget side of a transfer in from a tracking
  /// account, judged by the accounts' current types.
  bool _isFromTracking(Transaction t) =>
      t.isTransfer &&
      !t.amount.isNegative &&
      _accounts[t.transferAccountId]?.type.onBudget == false;

  /// Whether a live Card Payment Category exists for [accountId], dormant
  /// or not (the account changed away from creditCard and back). A deleted
  /// Category leaves no entry, so a later conversion makes a fresh one.
  bool hasCardPaymentCategory(String accountId) =>
      _categories[_cardPayment[accountId]] != null;

  /// [accountId]'s Card Payment Category, or null while the account isn't a
  /// credit card. A category left behind by a type change stays dormant.
  Category? cardPaymentCategory(String accountId) =>
      _accounts[accountId]?.type == AccountType.creditCard
      ? _categories[_cardPayment[accountId]]
      : null;

  /// How much of a card's debt at the end of [month] its Card Payment
  /// Category doesn't cover (ticket 07 examples 4 and 6). Zero while the
  /// account isn't a credit card.
  Money unfundedDebt(String accountId, CalendarMonth month) {
    if (_accounts[accountId]?.type != AccountType.creditCard) {
      return Money.zero;
    }
    final payment = _cardPayment[accountId];
    if (payment == null) return Money.zero;
    final debt = -_sum(
      accountId,
      (t) => CalendarMonth.of(t.date).compareTo(month) <= 0,
    );
    final paymentAvailable = available(payment, month);
    final funded = paymentAvailable.isPositive ? paymentAvailable : Money.zero;
    final unfunded = debt - funded;
    return unfunded.isPositive ? unfunded : Money.zero;
  }

  /// The sum of every account's balance, tracking accounts included.
  Money get netWorth => _accounts.keys.fold(
    Money.zero,
    (total, accountId) => total + balance(accountId),
  );

  void _add(
    Map<String, Map<CalendarMonth, Money>> totals,
    String categoryId,
    CalendarMonth month,
    Money amount,
  ) {
    final byMonth = totals.putIfAbsent(categoryId, () => {});
    byMonth[month] = (byMonth[month] ?? Money.zero) + amount;
  }

  void _apply(Event event) {
    final p = event.payload;
    switch (event.type) {
      case EventType.budgetCreated:
        _budget = Budget(id: event.budgetId, name: p['name'] as String);
      case EventType.accountCreated:
        final id = p['accountId'] as String;
        _accounts[id] = Account(
          id: id,
          name: p['name'] as String,
          type: AccountType.values.byName(p['accountType'] as String),
        );
      case EventType.accountRenamed:
        final id = p['accountId'] as String;
        for (final accounts in [_accounts, _removedAccounts]) {
          final account = accounts[id];
          if (account == null) continue;
          accounts[id] = Account(
            id: id,
            name: p['name'] as String,
            type: account.type,
            archived: account.archived,
          );
        }
      case EventType.accountTypeSet:
        final id = p['accountId'] as String;
        final type = AccountType.values.byName(p['accountType'] as String);
        for (final accounts in [_accounts, _removedAccounts]) {
          final account = accounts[id];
          if (account == null) continue;
          accounts[id] = Account(
            id: id,
            name: account.name,
            type: type,
            archived: account.archived,
          );
        }
      case EventType.accountArchived || EventType.accountUnarchived:
        final id = p['accountId'] as String;
        for (final accounts in [_accounts, _removedAccounts]) {
          final account = accounts[id];
          if (account == null) continue;
          accounts[id] = Account(
            id: id,
            name: account.name,
            type: account.type,
            archived: event.type == EventType.accountArchived,
          );
        }
      case EventType.transactionCreated:
        final id = p['transactionId'] as String;
        if (_deleted.contains(id)) return;
        final accountId = p['accountId'] as String;
        final bankId = p['bankId'] as String?;
        if (bankId != null && event.actor.kind == ActorKind.bankSync) {
          // Another device's fetch already brought this bank transaction in
          // (or it was matched to one entered by hand): keep that one. This
          // one, and every later change to it, is left out on every device.
          if (_holdsBankId(accountId, bankId) != null) return;
          _fetched.add(id);
        }
        if (bankId != null) _bankIds['$accountId/$bankId'] = id;
        if (event.actor.kind == ActorKind.import) _imported.add(id);
        _transactions[id] = Transaction(
          id: id,
          accountId: accountId,
          date: CivilDate.parse(p['date'] as String),
          payee: p['payee'] as String,
          memo: p['memo'] as String? ?? '',
          cleared: ClearedStatus.values.byName(
            p['cleared'] as String? ?? ClearedStatus.uncleared.name,
          ),
          amount: Money(p['amountCents'] as int),
          lines: _lines(p['lines'] as List),
          transferAccountId: p['transferAccountId'] as String?,
          transferTransactionId: p['transferTransactionId'] as String?,
          startingBalance: p['startingBalance'] as bool? ?? false,
          bankId: p['bankId'] as String?,
          importedCategory: p['importedCategory'] as String?,
        );
      case EventType.transactionFieldsSet:
        final id = p['transactionId'] as String;
        final transaction = _transactions[id];
        if (transaction == null) return;
        final fields = (p['fields'] as Map).cast<String, Object?>();
        if (fields['bankId'] case final String bankId) {
          // A bank transaction matched to this one. If bank sync on another
          // device imported it on its own, this one is kept instead.
          final other = _holdsBankId(transaction.accountId, bankId);
          if (other != null && other != id && _fetched.contains(other)) {
            _transactions.remove(other);
          }
          _bankIds['${transaction.accountId}/$bankId'] = id;
        }
        final date = fields['date'] as String?;
        final cleared = fields['cleared'] as String?;
        _transactions[id] = transaction._copyWith(
          date: date == null ? null : CivilDate.parse(date),
          payee: fields['payee'] as String?,
          memo: fields['memo'] as String?,
          cleared: cleared == null
              ? null
              : ClearedStatus.values.byName(cleared),
          bankId: fields.containsKey('bankId') ? fields['bankId'] : _unchanged,
          pendingMatch: switch (fields['pendingMatch']) {
            final Map match => ProposedMatch.fromJson(
              match.cast<String, Object?>(),
            ),
            _ when fields.containsKey('pendingMatch') => null,
            _ => _unchanged,
          },
        );
      case EventType.transactionSplitSet:
        final id = p['transactionId'] as String;
        final transaction = _transactions[id];
        if (transaction == null) return;
        _transactions[id] = transaction._copyWith(
          amount: Money(p['amountCents'] as int),
          lines: _lines(p['lines'] as List),
        );
      case EventType.reviewSet:
        _applyReviewSet(event);
      case EventType.transactionDeleted:
        final id = p['transactionId'] as String;
        _deleted.add(id);
        _move(_transactions, _removedTransactions, id);
      case EventType.transactionRestored:
        final id = p['transactionId'] as String;
        if (!_removedTransactions.containsKey(id)) return;
        _deleted.remove(id);
        _move(_removedTransactions, _transactions, id);
      case EventType.accountDeleted:
        _move(_accounts, _removedAccounts, p['accountId'] as String);
      case EventType.accountRestored:
        _move(_removedAccounts, _accounts, p['accountId'] as String);
      case EventType.categoryGroupDeleted:
        _move(_groups, _removedGroups, p['categoryGroupId'] as String);
      case EventType.categoryGroupRestored:
        _move(_removedGroups, _groups, p['categoryGroupId'] as String);
      case EventType.categoryDeleted:
        final id = p['categoryId'] as String;
        final category = _categories[id];
        _move(_categories, _removedCategories, id);
        if (category?.cardAccountId case final String card) {
          _cardPayment.remove(card);
        }
      case EventType.categoryRestored:
        final id = p['categoryId'] as String;
        final removed = _removedCategories[id];
        // A Card Payment Category may not come back over a live one: after a
        // redo (revert of a revert) the newer payment Category already owns
        // the mapping, so leave this one deleted rather than map two live
        // Categories to one account.
        if (removed?.cardAccountId case final String card
            when _categories.values.any(
              (category) => category.cardAccountId == card,
            )) {
          break;
        }
        _move(_removedCategories, _categories, id);
        if (_categories[id]?.cardAccountId case final String card) {
          _cardPayment[card] = id;
        }
      case EventType.reconciled:
        // Only lines cleared before it in HLC order and dated on or before
        // its date are locked. One a device clears after it stays cleared.
        final accountId = p['accountId'] as String;
        final date = CivilDate.parse(p['date'] as String);
        final previous = _reconciles[accountId];
        if (previous == null || date.compareTo(previous.date) >= 0) {
          _reconciles[accountId] = (
            date: date,
            bankBalance: Money(p['clearedBalanceCents'] as int),
          );
        }
        for (final t in _transactions.values.toList()) {
          if (t.accountId == accountId &&
              t.cleared == ClearedStatus.cleared &&
              t.date.compareTo(date) <= 0) {
            _transactions[t.id] = t._copyWith(
              cleared: ClearedStatus.reconciled,
            );
          }
        }
      case EventType.categoryGroupCreated:
        final id = p['categoryGroupId'] as String;
        _groups[id] = CategoryGroup(id: id, name: p['name'] as String);
      case EventType.categoryGroupRenamed:
        final id = p['categoryGroupId'] as String;
        for (final groups in [_groups, _removedGroups]) {
          if (groups.containsKey(id)) {
            groups[id] = CategoryGroup(id: id, name: p['name'] as String);
          }
        }
      case EventType.categoryCreated:
        final id = p['categoryId'] as String;
        final card = p['cardAccountId'] as String?;
        _categories[id] = Category(
          id: id,
          groupId: p['categoryGroupId'] as String,
          name: p['name'] as String,
          cardAccountId: card,
        );
        if (card != null) _cardPayment[card] = id;
      case EventType.categoryRenamed:
        final category = _categories[p['categoryId'] as String];
        if (category == null) return;
        _categories[category.id] = Category(
          id: category.id,
          groupId: category.groupId,
          name: p['name'] as String,
          archived: category.archived,
          cardAccountId: category.cardAccountId,
        );
      case EventType.categoryArchived || EventType.categoryUnarchived:
        final category = _categories[p['categoryId'] as String];
        if (category == null) return;
        _categories[category.id] = Category(
          id: category.id,
          groupId: category.groupId,
          name: category.name,
          archived: event.type == EventType.categoryArchived,
          cardAccountId: category.cardAccountId,
        );
      case EventType.assignmentChanged:
        final category = p['category'] as String;
        final month = CalendarMonth.parse(p['month'] as String);
        final delta = Money(p['deltaCents'] as int);
        _add(_assigned, category, month, delta);
        _assignmentChanges.add((
          category: category,
          month: month,
          delta: delta,
          madeOn: event.actor == Actor.imported
              ? null
              : CivilDate.fromDateTime(
                  DateTime.fromMillisecondsSinceEpoch(event.hlc.wallMs),
                ),
        ));
      case EventType.targetSet:
        _targets[p['categoryId'] as String] = Target.fromJson(
          (p['target'] as Map).cast<String, Object?>(),
        );
      case EventType.targetCleared:
        _targets.remove(p['categoryId'] as String);
      case EventType.automationModeSet:
        // A null mode, as a revert writes, goes back to the default.
        final id = p['categoryId'] as String;
        final mode = p['mode'] as String?;
        mode == null
            ? _modes.remove(id)
            : _modes[id] = AutomationMode.values.byName(mode);
      case EventType.prioritySet:
        _priority = (p['categoryIds'] as List).cast<String>();
      case EventType.scheduleCreated:
        final id = p['scheduleId'] as String;
        if (_removedSchedules.containsKey(id)) return;
        _schedules[id] = Schedule.fromJson(id, p);
      case EventType.scheduleFieldsSet:
        final id = p['scheduleId'] as String;
        final schedule = _schedules[id];
        if (schedule == null) return;
        final fields = (p['fields'] as Map).cast<String, Object?>();
        _schedules[id] = schedule._copyWith(
          accountId: fields['accountId'] as String?,
          payee: fields['payee'] as String?,
          memo: fields['memo'] as String?,
          amount: switch (fields['amountCents']) {
            final int cents => Money(cents),
            _ => null,
          },
          category: fields['category'] as String?,
          every: fields['every'] as int?,
          interval: switch (fields['interval']) {
            final String name => TargetInterval.values.byName(name),
            _ => null,
          },
          nextDue: switch (fields['nextDue']) {
            final String iso => CivilDate.parse(iso),
            _ => null,
          },
        );
      case EventType.scheduleDeleted:
        _move(_schedules, _removedSchedules, p['scheduleId'] as String);
      case EventType.scheduleRestored:
        _move(_removedSchedules, _schedules, p['scheduleId'] as String);
      case EventType.businessTagCreated:
        final tag = BusinessTag.fromJson(p);
        _customBusinessTags[tag.name] = tag;
      case EventType.businessUseSet:
        final year = p['year'] as int;
        final byYear = _businessUse.putIfAbsent(p['tag'] as String, () => {});
        switch (p['percent']) {
          case final int percent:
            byYear[year] = percent;
          case null:
            // A revert writes null to unset a percentage it added.
            byYear.remove(year);
        }
      case EventType.assetCreated:
        final asset = Asset.fromJson(p);
        _assets[asset.id] = asset;
      case EventType.assetFieldsSet:
        final id = p['assetId'] as String;
        final asset = _assets[id];
        if (asset == null) return;
        final fields = (p['fields'] as Map).cast<String, Object?>();
        _assets[id] = _assetWithFields(asset, fields);
      case EventType.assetTransactionLinked ||
          EventType.assetTransactionUnlinked:
        final id = p['assetId'] as String;
        final asset = _assets[id];
        if (asset == null) return;
        final linked = (p['linkedTransactionLineIds'] as List?)
            ?.cast<String>()
            .toSet();
        if (linked != null) {
          _assets[id] = asset.copyWith(linkedTransactionLineIds: linked);
        }
      case EventType.assetUseLogged:
        final id = p['assetUseId'] as String;
        if (_removedAssetUses.containsKey(id)) return;
        _assetUses[id] = AssetUse(
          id: id,
          assetId: p['assetId'] as String,
          loggedAt: DateTime.fromMillisecondsSinceEpoch(event.hlc.wallMs),
          note: p['note'] as String? ?? '',
        );
      case EventType.assetUseDeleted:
        _move(_assetUses, _removedAssetUses, p['assetUseId'] as String);
      case EventType.assetUseRestored:
        _move(_removedAssetUses, _assetUses, p['assetUseId'] as String);
      case EventType.assetSold:
        final id = p['assetId'] as String;
        final asset = _assets[id];
        if (asset == null) return;
        _assets[id] = asset.copyWith(
          status: AssetStatus.sold,
          resaleProceeds: Money(p['resaleProceedsCents'] as int),
          retiredDate: CivilDate.parse(p['soldDate'] as String),
        );
      case EventType.assetRetired:
        final id = p['assetId'] as String;
        final asset = _assets[id];
        if (asset == null) return;
        _assets[id] = asset.copyWith(
          status: AssetStatus.retired,
          retiredDate: CivilDate.parse(p['retiredDate'] as String),
        );
      case EventType.assetDeleted:
        _move(_assets, _removedAssets, p['assetId'] as String);
      case EventType.assetRestored:
        _move(_removedAssets, _assets, p['assetId'] as String);
    }
  }

  static Asset _assetWithFields(Asset asset, Map<String, Object?> fields) =>
      asset.copyWith(
        name: fields['name'] as String?,
        status: switch (fields['status']) {
          final String name => AssetStatus.values.byName(name),
          _ => null,
        },
        acquiredDate: switch (fields['acquiredDate']) {
          final String iso => CivilDate.parse(iso),
          _ => null,
        },
        initialCost: switch (fields['initialCostCents']) {
          final int cents => Money(cents),
          _ => null,
        },
        resaleProceeds: switch (fields['resaleProceedsCents']) {
          final int cents => Money(cents),
          _ => null,
        },
        expectedLifespanDays: fields['expectedLifespanDays'] as int?,
        clearExpectedLifespan:
            fields.containsKey('expectedLifespanDays') &&
            fields['expectedLifespanDays'] == null,
        retiredDate: switch (fields['retiredDate']) {
          final String iso => CivilDate.parse(iso),
          _ => null,
        },
        clearRetiredDate:
            fields.containsKey('retiredDate') && fields['retiredDate'] == null,
        memo: fields['memo'] as String?,
        linkedTransactionLineIds: (fields['linkedTransactionLineIds'] as List?)
            ?.cast<String>()
            .toSet(),
        replacementTargetCategoryId:
            fields['replacementTargetCategoryId'] as String?,
        clearReplacementTarget:
            fields.containsKey('replacementTargetCategoryId') &&
            fields['replacementTargetCategoryId'] == null,
      );

  static void _move<T>(Map<String, T> from, Map<String, T> to, String id) {
    final value = from.remove(id);
    if (value != null) to[id] = value;
  }

  static List<TransactionLine> _lines(List<Object?> lines) => [
    for (final line in lines.cast<Map>())
      TransactionLine(
        id: line['lineId'] as String,
        amount: Money(line['amountCents'] as int),
        category: line['category'] as String?,
        business: BusinessStatus.fromJson(
          line['business'],
          line['businessTag'],
        ),
        memo: line['memo'] as String? ?? '',
        recipient: line['recipient'] as String?,
        note: line['note'] as String?,
        reviewed: line['reviewed'] as bool? ?? false,
      ),
  ];

  /// Marks one line Reviewed with a person's values. A ReviewSet from any
  /// other actor is ignored, so a merged log can't bypass ADR 0003.
  void _applyReviewSet(Event event) {
    if (!event.actor.isPerson) return;
    final p = event.payload;
    final transaction = _transactions[p['transactionId'] as String];
    if (transaction == null) return;
    final lineId = p['lineId'] as String;
    _transactions[transaction.id] = transaction._copyWith(
      lines: [
        for (final line in transaction.lines)
          line.id != lineId
              ? line
              : TransactionLine(
                  id: line.id,
                  amount: line.amount,
                  category: p['category'] as String?,
                  business: BusinessStatus.fromJson(
                    p['business'],
                    p['businessTag'],
                  ),
                  memo: line.memo,
                  recipient: p['recipient'] as String?,
                  reviewed: true,
                ),
      ],
    );
  }
}
