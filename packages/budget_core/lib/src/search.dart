import 'budget_state.dart';
import 'event.dart';
import 'money.dart';

/// A snapshot of a [BudgetState] prepared for transaction search.
///
/// Build one when the state changes, not on every keystroke: every searchable
/// value is lowered and joined once here, so typing only scans strings.
final class TransactionSearchIndex {
  TransactionSearchIndex(BudgetState state) : _entries = _buildEntries(state);

  final List<_Entry> _entries;

  /// How many transactions the index covers, including archived accounts.
  int get length => _entries.length;

  /// The newest transactions, for an empty search screen.
  List<Transaction> recent({int limit = 20}) => [
    for (final entry in _entries.take(limit)) entry.transaction,
  ];

  /// Transactions matching every whitespace-separated term in [query],
  /// newest first.
  ///
  /// A term matches across payee, memo, Category, Category group, account,
  /// Business Tag, recipient, line memo, date and amount. It can be narrowed
  /// with `payee:`, `memo:`, `category:`, `account:`, `tag:` or `recipient:`,
  /// and accepts `>`, `<`, `>=`, `<=` or `=` before an amount, `before:`,
  /// `after:` and `on:` before `YYYY-MM` or `YYYY-MM-DD`, and `is:` for
  /// `unreviewed`, `reviewed`, `cleared`, `reconciled`, `transfer`, `split`,
  /// `income` or `expense`. Prefix a term with `-` to exclude it.
  List<Transaction> search(String query, {int? limit}) {
    if (limit != null && limit <= 0) return const [];
    final clauses = _parse(query);
    if (clauses.isEmpty) return const [];
    final matches = <Transaction>[];
    for (final entry in _entries) {
      var matched = true;
      for (final clause in clauses) {
        if (!clause.matches(entry)) {
          matched = false;
          break;
        }
      }
      if (!matched) continue;
      matches.add(entry.transaction);
      if (limit != null && matches.length >= limit) break;
    }
    return matches;
  }

  static List<_Entry> _buildEntries(BudgetState state) {
    final entries = <_Entry>[];
    final transactions = state.transactions;
    for (var i = 0; i < transactions.length; i++) {
      entries.add(_Entry(state, transactions[i], i));
    }
    entries.sort((a, b) {
      final byDate = b.transaction.date.compareTo(a.transaction.date);
      return byDate != 0 ? byDate : b.position - a.position;
    });
    return entries;
  }
}

/// One transaction with its searchable values prepared.
final class _Entry {
  _Entry(BudgetState state, this.transaction, this.position) {
    final payee = transaction.payee.trim().toLowerCase();
    final memo = transaction.memo.trim().toLowerCase();
    final account = state.account(transaction.accountId)?.name ?? '';
    final transferAccount = transaction.transferAccountId == null
        ? ''
        : state.account(transaction.transferAccountId!)?.name ?? '';
    final categories = <String>{};
    final lineMemos = <String>[];
    final recipients = <String>[];
    final tags = <String>{};
    final flags = <String>{};

    for (final line in transaction.lines) {
      final category = switch (line.category) {
        null => 'Uncategorized',
        readyToAssignCategory => 'Ready to Assign',
        final id => state.category(id)?.name ?? '',
      };
      if (category.isNotEmpty) categories.add(category);
      final group = line.category == null
          ? null
          : state.category(line.category!)?.groupId;
      final groupName = group == null ? '' : state.categoryGroup(group)?.name;
      if (groupName != null && groupName.isNotEmpty) categories.add(groupName);
      if (line.memo.trim().isNotEmpty) lineMemos.add(line.memo);
      if (line.recipient?.trim().isNotEmpty ?? false) {
        recipients.add(line.recipient!);
      }
      switch (line.business) {
        case Personal():
          tags.add('personal');
        case Business(:final tag):
          tags.add('business');
          if (tag.isNotEmpty) tags.add(tag);
        case null:
          break;
      }
      if (!line.reviewed) flags.add('unreviewed');
    }
    if (transaction.lines.every((line) => line.reviewed)) {
      flags.add('reviewed');
    }
    if (transaction.isTransfer) flags.add('transfer');
    if (transaction.isSplit) flags.add('split');
    if (transaction.pendingMatch != null) flags.add('pending');
    if (transaction.startingBalance) flags.add('starting');
    flags.add(switch (transaction.cleared) {
      ClearedStatus.uncleared => 'uncleared',
      ClearedStatus.cleared => 'cleared',
      ClearedStatus.reconciled => 'reconciled',
    });
    flags.add(transaction.amount.isNegative ? 'expense' : 'income');

    final categoryText = categories.join(' ').toLowerCase();
    final tagText = tags.join(' ').toLowerCase();
    final recipientText = recipients.join(' ').toLowerCase();
    final lineMemoText = lineMemos.join(' ').toLowerCase();
    final date = transaction.date.toIso();
    final month = date.substring(0, 7);
    final magnitude = Money(transaction.amount.cents.abs());
    final amountText = _amountText(transaction.amount);
    final magnitudeText = _amountText(magnitude);

    fields = {
      'payee': payee,
      'memo': memo,
      'account': account.toLowerCase(),
      'transfer': transferAccount.toLowerCase(),
      'category': categoryText,
      'tag': tagText,
      'recipient': recipientText,
      'line': lineMemoText,
    };
    flagsSet = flags;
    this.date = date;
    this.month = month;
    magnitudeCents = magnitude.cents;
    haystack = [
      payee,
      memo,
      account.toLowerCase(),
      transferAccount.toLowerCase(),
      categoryText,
      tagText,
      recipientText,
      lineMemoText,
      date,
      month,
      amountText,
      magnitudeText,
      ...fields.values,
      ...flags,
    ].where((value) => value.isNotEmpty).join(' ').toLowerCase();
  }

  final Transaction transaction;
  final int position;
  late final Map<String, String> fields;
  late final Set<String> flagsSet;
  late final String haystack;
  late final String date;
  late final String month;
  late final int magnitudeCents;

  String field(String name) => fields[name] ?? '';

  static String _amountText(Money amount) {
    final formatted = amount.format();
    return '$formatted ${formatted.replaceAll('−', '-').replaceAll(',', '')} '
        '${amount.cents.abs() ~/ 100}';
  }
}

sealed class _Clause {
  bool matches(_Entry entry);
}

final class _TextClause implements _Clause {
  _TextClause(this.field, this.needle, {this.negate = false});

  final String field;
  final String needle;
  final bool negate;

  @override
  bool matches(_Entry entry) {
    final value = field == 'all' ? entry.haystack : entry.field(field);
    final found = value.contains(needle);
    return negate ? !found : found;
  }
}

final class _AmountClause implements _Clause {
  _AmountClause(this.operator, this.cents, {this.negate = false});

  final String operator;
  final int cents;
  final bool negate;

  @override
  bool matches(_Entry entry) {
    final value = entry.magnitudeCents;
    final found = switch (operator) {
      '>' => value > cents,
      '>=' => value >= cents,
      '<' => value < cents,
      '<=' => value <= cents,
      _ => value == cents,
    };
    return negate ? !found : found;
  }
}

final class _DateClause implements _Clause {
  _DateClause(
    this.operator,
    this.value, {
    required this.fullDate,
    this.negate = false,
  });

  final String operator;

  /// `YYYY-MM` or `YYYY-MM-DD`.
  final String value;
  final bool fullDate;
  final bool negate;

  @override
  bool matches(_Entry entry) {
    final valueToCompare = fullDate ? entry.date : entry.month;
    final found = switch (operator) {
      'before' => valueToCompare.compareTo(value) < 0,
      'after' => valueToCompare.compareTo(value) > 0,
      _ => valueToCompare == value,
    };
    return negate ? !found : found;
  }
}

final class _FlagClause implements _Clause {
  _FlagClause(this.flag, {this.negate = false});

  final String flag;
  final bool negate;

  @override
  bool matches(_Entry entry) {
    final found = entry.flagsSet.contains(flag);
    return negate ? !found : found;
  }
}

final _tokens = RegExp(r'(-?[a-zA-Z]+):"([^"]*)"|"([^"]*)"|(\S+)');
final _amount = RegExp(
  r'^(?:amount:)?(>=|<=|>|<|=)?\$?(-?\d[\d,]*(?:\.\d{1,2})?)$',
);
final _date = RegExp(r'^(\d{4})-(\d{2})(?:-(\d{2}))?$');

List<_Clause> _parse(String query) {
  final clauses = <_Clause>[];
  for (final match in _tokens.allMatches(query)) {
    final prefixed = match.group(1);
    var token =
        (prefixed != null
                ? '$prefixed:"${match.group(2)}"'
                : match.group(3) ?? match.group(4) ?? '')
            .trim();
    if (token.isEmpty) continue;
    var negate = false;
    if (token.length > 1 && token.startsWith('-')) {
      negate = true;
      token = token.substring(1);
    }
    token = token.toLowerCase();

    final colon = token.indexOf(':');
    final prefix = colon > 0 ? token.substring(0, colon) : '';
    var value = colon > 0 ? token.substring(colon + 1) : token;
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    if (value.isEmpty) continue;

    if (prefix == 'is') {
      final flag = _flag(value);
      if (flag != null) {
        clauses.add(_FlagClause(flag, negate: negate));
        continue;
      }
    }

    if (prefix == 'before' ||
        prefix == 'after' ||
        prefix == 'on' ||
        prefix == 'month') {
      final parsed = _date.firstMatch(value);
      if (parsed != null) {
        final fullDate = parsed.group(3) != null;
        clauses.add(
          _DateClause(
            prefix == 'month' ? 'on' : prefix,
            fullDate ? value : '${parsed.group(1)}-${parsed.group(2)}',
            fullDate: fullDate,
            negate: negate,
          ),
        );
        continue;
      }
    }

    final amount = _amount.firstMatch(value);
    if (amount != null &&
        (prefix.isEmpty || prefix == 'amount') &&
        (prefix == 'amount' ||
            amount.group(1) != null ||
            value.startsWith(r'$'))) {
      final parsed = Money.tryParse(amount.group(2)!);
      if (parsed != null) {
        clauses.add(
          _AmountClause(
            amount.group(1) ?? '=',
            parsed.cents.abs(),
            negate: negate,
          ),
        );
        continue;
      }
    }

    final field = switch (prefix) {
      'payee' => 'payee',
      'memo' => 'memo',
      'account' => 'account',
      'category' => 'category',
      'tag' => 'tag',
      'recipient' => 'recipient',
      _ => 'all',
    };
    clauses.add(_TextClause(field, value, negate: negate));
  }
  return clauses;
}

String? _flag(String value) => switch (value) {
  'unreviewed' || 'review' => 'unreviewed',
  'reviewed' => 'reviewed',
  'cleared' => 'cleared',
  'reconciled' => 'reconciled',
  'uncleared' => 'uncleared',
  'transfer' => 'transfer',
  'split' => 'split',
  'pending' => 'pending',
  'starting' => 'starting',
  'income' => 'income',
  'expense' => 'expense',
  _ => null,
};
