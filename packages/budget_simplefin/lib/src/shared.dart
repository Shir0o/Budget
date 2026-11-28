import 'package:budget_core/budget_core.dart';

import 'book.dart';

// Bank sync runs on one device, the one that holds the SimpleFIN access URL.
// That device shares what its last fetch said about each linked account's
// balance through the encrypted sync folder, so another device (the Mac)
// shows the same badges without linking SimpleFIN a second time. What is
// shared is the app account id, the bank's balance and its date: never the
// access URL, the bank's account names or anything SimpleFIN could be asked
// with.

/// One account's balance as the bank reported it on another device.
final class SharedBalance {
  const SharedBalance({
    required this.accountId,
    required this.bankBalance,
    required this.date,
  });

  factory SharedBalance.fromJson(Map<String, Object?> json) => SharedBalance(
    accountId: json['accountId'] as String,
    bankBalance: Money(json['bankBalanceCents'] as int),
    date: CivilDate.parse(json['date'] as String),
  );

  /// The app account the bank's balance is for.
  final String accountId;
  final Money bankBalance;

  /// The day [bankBalance] was for.
  final CivilDate date;

  Map<String, Object?> toJson() => {
    'accountId': accountId,
    'bankBalanceCents': bankBalance.cents,
    'date': date.toIso(),
  };
}

/// The balances bank sync on another device last shared, and the day it
/// last fetched. Empty when no other device runs bank sync.
final class SharedBalances {
  const SharedBalances({this.balances = const [], this.lastFetch});

  factory SharedBalances.fromJson(Map<String, Object?> json) => SharedBalances(
    balances: [
      for (final balance in (json['balances'] as List? ?? const []).cast<Map>())
        SharedBalance.fromJson(balance.cast<String, Object?>()),
    ],
    lastFetch: switch (json['lastFetch']) {
      final String iso => CivilDate.parse(iso),
      _ => null,
    },
  );

  /// What [book] has to share: each linked account's last bank balance and
  /// the day of the last fetch. Empty when [book] isn't connected.
  factory SharedBalances.fromBook(SimpleFinBook book) {
    if (!book.connected) return const SharedBalances();
    return SharedBalances(
      balances: [
        for (final link in book.linkedAccounts)
          if ((link.accountId, link.bankBalance, link.balanceDate) case (
            final id?,
            final balance?,
            final date?,
          ))
            SharedBalance(accountId: id, bankBalance: balance, date: date),
      ],
      lastFetch: book.lastFetch,
    );
  }

  /// [shares] from several devices as one: for each account, the balance
  /// with the latest date, and the latest fetch.
  factory SharedBalances.merge(Iterable<SharedBalances> shares) {
    final newest = <String, SharedBalance>{};
    CivilDate? lastFetch;
    for (final share in shares) {
      for (final balance in share.balances) {
        final held = newest[balance.accountId];
        if (held == null || balance.date.compareTo(held.date) > 0) {
          newest[balance.accountId] = balance;
        }
      }
      final fetched = share.lastFetch;
      if (fetched != null &&
          (lastFetch == null || fetched.compareTo(lastFetch) > 0)) {
        lastFetch = fetched;
      }
    }
    return SharedBalances(
      balances: newest.values.toList(),
      lastFetch: lastFetch,
    );
  }

  final List<SharedBalance> balances;

  /// The day the other device last fetched, or null.
  final CivilDate? lastFetch;

  bool get isEmpty => balances.isEmpty && lastFetch == null;

  Map<String, Object?> toJson() => {
    'balances': [for (final balance in balances) balance.toJson()],
    if (lastFetch != null) 'lastFetch': lastFetch!.toIso(),
  };
}

/// Each account whose bank balance differs from the app's, using whichever
/// is newer for it: this device's own fetch in [book] or what another device
/// shared in [shared] (ticket 10's badge).
Map<String, Discrepancy> bankDiscrepancies(
  BudgetState state,
  SimpleFinBook book,
  SharedBalances shared,
) {
  final newest = <String, (Money, CivilDate)>{};
  void offer(String accountId, Money balance, CivilDate date) {
    final held = newest[accountId];
    if (held == null || date.compareTo(held.$2) > 0) {
      newest[accountId] = (balance, date);
    }
  }

  for (final link in book.links) {
    if ((link.accountId, link.bankBalance, link.balanceDate) case (
      final id?,
      final balance?,
      final date?,
    )) {
      offer(id, balance, date);
    }
  }
  for (final balance in shared.balances) {
    // A deleted account has nothing to compare.
    if (state.account(balance.accountId) == null) continue;
    offer(balance.accountId, balance.bankBalance, balance.date);
  }
  return {
    for (final MapEntry(key: accountId, value: (balance, date))
        in newest.entries)
      accountId: ?balanceDiscrepancy(
        state: state,
        accountId: accountId,
        bankBalance: balance,
        date: date,
      ),
  };
}

/// The latest bank fetch this device knows of: its own or another device's.
CivilDate? latestBankFetch(SimpleFinBook book, SharedBalances shared) {
  final own = book.lastFetch;
  final other = shared.lastFetch;
  if (own == null) return other;
  if (other == null) return own;
  return own.compareTo(other) >= 0 ? own : other;
}
