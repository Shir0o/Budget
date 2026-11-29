import 'dart:convert';

import 'package:budget_core/budget_core.dart';
import 'package:budget_migration/budget_migration.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';

import '../services.dart';
import '../theme.dart';
import '../widgets.dart';

/// Store item names (issue 4): read an Amazon, Walmart or AliExpress order
/// history export, or a Gmail Takeout export of their order emails, on the
/// phone, match its orders to bank lines by store, amount and date, and
/// offer the item names as a memo or as split lines. The file itself is
/// never kept; the orders that still match a bank line (item names, amounts
/// and dates only) stay on this device until the person finishes them or
/// clears the list, so closing the app loses nothing. Nothing is signed in
/// to. Every offer waits for a tap, one at a time or all at once after a
/// confirmation. Names go after a memo already there, so notes stay. A
/// Reviewed line only takes the names in its memo, and split lines stay
/// Unreviewed (ADR 0003).
class StoreOrdersScreen extends StatefulWidget {
  const StoreOrdersScreen({
    super.key,
    required this.engine,
    required this.services,
  });

  final BudgetEngine engine;
  final AppServices services;

  @override
  State<StoreOrdersScreen> createState() => _StoreOrdersScreenState();
}

class _StoreOrdersScreenState extends State<StoreOrdersScreen> {
  var _store = Store.amazon;
  List<StoreCharge>? _charges;
  final _applied = <String>{};
  var _busy = false;
  var _fromGmail = false;
  var _error = '';

  BudgetState get _state => widget.engine.state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _loadSaved();
    await _loadGmailOffers();
  }

  /// The orders kept from the last time, so the list picks up where it was.
  Future<void> _loadSaved() async {
    final budget = _state.budget;
    if (budget == null) return;
    try {
      final text = await widget.services.prefs.readStoreOrders(budget.id);
      if (text == null) return;
      final json = jsonDecode(text);
      if (json is! Map) return;
      final charges = [
        for (final charge in json['charges'] as List? ?? const [])
          ?StoreCharge.fromJson(charge),
      ];
      if (charges.isEmpty || !mounted) return;
      setState(() => _charges = _merge(_charges, charges));
    } on Exception {
      // Nothing usable was kept; the file buttons still work.
    }
  }

  /// Keeps what was there and adds the orders it doesn't have yet.
  static List<StoreCharge> _merge(
    List<StoreCharge>? kept,
    List<StoreCharge> added,
  ) {
    final all = [...?kept];
    final seen = {for (final charge in all) _key(charge)};
    for (final charge in added) {
      if (seen.add(_key(charge))) all.add(charge);
    }
    return all;
  }

  static String _key(StoreCharge charge) => jsonEncode(charge.toJson());

  /// Keeps the orders that still wait for a tap, or forgets the list once
  /// none do.
  Future<void> _save() async {
    final budget = _state.budget;
    if (budget == null) return;
    final open = _charges == null ? const <StoreMatch>[] : _matches;
    try {
      await widget.services.prefs.writeStoreOrders(
        budget.id,
        open.isEmpty
            ? null
            : jsonEncode({
                'charges': [for (final match in open) match.charge.toJson()],
              }),
      );
    } on Exception {
      // The list still works; it just won't be there next time.
    }
  }

  Future<void> _clear() async {
    setState(() {
      _charges = null;
      _fromGmail = false;
      _applied.clear();
      _error = '';
    });
    await _save();
  }

  /// Loads the orders the cloud server's daily Gmail check left in Drive,
  /// when this budget syncs. Quietly does nothing otherwise.
  Future<void> _loadGmailOffers() async {
    final budget = _state.budget;
    if (budget == null) return;
    final services = widget.services;
    try {
      if (!(await services.prefs.readSyncBook(budget.id)).enabled) return;
      final bodies = await SyncClient(drive: services.drive).readOrderOffers(
        budgetId: budget.id,
        key: await services.keys.keyFor(budget.id),
      );
      final charges = [
        for (final body in bodies)
          for (final json in body['charges'] as List? ?? const [])
            ?StoreCharge.fromJson(json),
      ];
      if (charges.isEmpty || !mounted) return;
      setState(() {
        _fromGmail = _charges == null;
        _charges = _merge(_charges, charges);
      });
    } on Exception {
      // Drive isn't reachable now; the file buttons still work.
    }
  }

  /// Matching hundreds of orders against thousands of lines is too slow
  /// to repeat on every build, so it runs again only when the budget, the
  /// orders or the finished ones change.
  List<StoreMatch> get _matches {
    final state = _state;
    final charges = _charges;
    final cached = _matchCache;
    if (cached != null &&
        identical(cached.state, state) &&
        identical(cached.charges, charges) &&
        cached.applied == _applied.length) {
      return cached.matches;
    }
    final matches = [
      for (final match in matchStoreOrders(state, charges ?? const []))
        if (!_applied.contains(match.transaction.id)) match,
    ];
    _matchCache = (
      state: state,
      charges: charges,
      applied: _applied.length,
      matches: matches,
    );
    return matches;
  }

  ({
    BudgetState state,
    List<StoreCharge>? charges,
    int applied,
    List<StoreMatch> matches,
  })?
  _matchCache;

  Future<void> _choose() =>
      _read(['csv', 'zip'], (bytes) => readStoreOrders(bytes, _store));

  Future<void> _chooseEmails() => _read(['mbox', 'zip'], readOrderEmails);

  Future<void> _read(
    List<String> extensions,
    List<StoreCharge> Function(List<int> bytes) read,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final bytes = await widget.services.keepUnlocked(
        () => widget.services.loader.pick(extensions: extensions),
      );
      if (bytes == null) return;
      final charges = read(bytes);
      if (mounted) {
        setState(() {
          _charges = _merge(_charges, charges);
          _fromGmail = false;
        });
        await _save();
      }
    } on StoreOrdersException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(() => _error = 'Could not read that file.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Puts the item names in the memo, after any memo already there, so a
  /// note someone wrote stays.
  static EditTransaction _namesCommand(StoreMatch match) {
    final memo = match.transaction.memo.trim();
    final names = match.memo();
    return EditTransaction(
      transactionId: match.transaction.id,
      memo: memo.isEmpty || memo.contains(names) ? names : '$memo; $names',
      // The button says it only adds names to the memo, and the amount and
      // lines stay as they were reconciled.
      confirmReconciled: true,
    );
  }

  /// One line per item, each with its name and no Category yet.
  static EditTransaction _splitCommand(StoreMatch match) => EditTransaction(
    transactionId: match.transaction.id,
    lines: match.splitLines(),
  );

  static bool _splittable(StoreMatch match) =>
      match.canSplit && match.charge.items.length > 1;

  void _addNames(StoreMatch match) => _apply([(match, _namesCommand(match))]);

  void _split(StoreMatch match) => _apply([(match, _splitCommand(match))]);

  Future<void> _addNamesToAll(List<StoreMatch> matches) async {
    final count = matches.length;
    final confirmed = await _confirm(
      key: 'store-add-names-all-dialog',
      title:
          'Add item names to $count ${count == 1 ? 'transaction' : 'transactions'}?',
      body:
          'The names go after any memo already there, so your notes stay. '
          'Amounts, lines and Categories don’t change.',
      action: 'Add names',
    );
    if (!confirmed) return;
    await _apply([for (final match in matches) (match, _namesCommand(match))]);
  }

  Future<void> _splitAll(List<StoreMatch> matches) async {
    final count = matches.length;
    final confirmed = await _confirm(
      key: 'store-split-all-dialog',
      title:
          'Split $count ${count == 1 ? 'transaction' : 'transactions'} by item?',
      body:
          'Each becomes one line per item, with no Category yet, and waits '
          'in Review. Memos and notes stay. Reviewed lines and orders whose '
          'prices don’t add up are left for Add item names.',
      action: 'Split',
    );
    if (!confirmed) return;
    await _apply([for (final match in matches) (match, _splitCommand(match))]);
  }

  Future<bool> _confirm({
    required String key,
    required String title,
    required String body,
    required String action,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: ValueKey(key),
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('store-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return confirmed == true && mounted;
  }

  /// Runs [edits] as one replay of the budget, however many there are, so
  /// naming a whole order history doesn't freeze the phone. Each edit is
  /// still its own change in Change History.
  Future<void> _apply(List<(StoreMatch, EditTransaction)> edits) async {
    if (_busy) return;
    if (edits.length > 1) {
      setState(() => _busy = true);
      // Lets the spinner draw before the work starts.
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (!mounted) return;
    }
    var failed = 0;
    try {
      final results = widget.engine.executeEdits([
        for (final (_, edit) in edits) edit,
      ]);
      for (final (i, (match, _)) in edits.indexed) {
        if (results[i] is Accepted) {
          _applied.add(match.transaction.id);
        } else {
          failed++;
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = switch (failed) {
            0 => '',
            1 when edits.length == 1 => 'Could not change that transaction.',
            _ => 'Could not change $failed of ${edits.length} transactions.',
          };
        });
      }
    }
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final charges = _charges;
    final matches = _matches;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 16, 16, 4),
              child: Row(
                spacing: 4,
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Back',
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    icon: Icon(Icons.chevron_left, color: context.palette.ink),
                  ),
                  const Expanded(
                    child: Text(
                      'Store item names',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  SegmentedButton<Store>(
                    segments: [
                      for (final store in Store.values)
                        ButtonSegment(value: store, label: Text(store.label)),
                    ],
                    selected: {_store},
                    // Only picks which store's file to read next: orders
                    // already read stay in the list.
                    onSelectionChanged: (selected) => setState(() {
                      _store = selected.first;
                      _error = '';
                    }),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const ValueKey('store-choose-file'),
                    onPressed: _busy ? null : _choose,
                    child: Text('Choose ${_store.label} order history'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    key: const ValueKey('store-choose-emails'),
                    onPressed: _busy ? null : _chooseEmails,
                    child: const Text('Choose order emails from Gmail'),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(key: ValueKey('store-busy')),
                  ],
                  if (_error.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error,
                      style: TextStyle(
                        fontSize: 14,
                        color: context.palette.problemText,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (charges == null)
                    Hint(
                      'Download your order history from ${_store.label}'
                      '’s privacy or account page, then choose the CSV or '
                      'zip here. Or label your Amazon, Walmart and '
                      'AliExpress order emails in Gmail, export that label '
                      'with Google Takeout and choose its .mbox or zip. The '
                      'file stays on this phone. Orders that match stay in '
                      'this list until you finish them or clear it.',
                    )
                  else ...[
                    Text(
                      '${_fromGmail ? 'From your daily Gmail check: ' : ''}'
                      '${charges.length} orders read · '
                      '${matches.length} match a bank line',
                      key: const ValueKey('store-summary'),
                      style: TextStyle(
                        fontSize: 13,
                        color: context.palette.muted,
                      ),
                    ),
                    if (matches.length > 1) ...[
                      const SizedBox(height: 12),
                      Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              key: const ValueKey('store-add-names-all'),
                              onPressed: _busy
                                  ? null
                                  : () => _addNamesToAll(matches),
                              child: Text('Add names to all ${matches.length}'),
                            ),
                          ),
                          if (matches.where(_splittable).length > 1)
                            Expanded(
                              child: FilledButton(
                                key: const ValueKey('store-split-all'),
                                onPressed: _busy
                                    ? null
                                    : () => _splitAll([
                                        ...matches.where(_splittable),
                                      ]),
                                child: Text(
                                  'Split all ${matches.where(_splittable).length}',
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    for (final match in matches) ...[
                      const SizedBox(height: 12),
                      _MatchCard(
                        state: _state,
                        match: match,
                        onAddNames: () => _addNames(match),
                        onSplit: _splittable(match)
                            ? () => _split(match)
                            : null,
                      ),
                    ],
                    if (matches.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Hint(
                        'Nothing changes until you tap. Names go after any '
                        'memo already there. A Reviewed line only takes the '
                        'names in its memo. Split lines have no Category yet '
                        'and wait in Review like any other.',
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextButton(
                      key: const ValueKey('store-clear'),
                      onPressed: _clear,
                      child: const Text('Clear this list'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MatchCard extends StatelessWidget {
  const _MatchCard({
    required this.state,
    required this.match,
    required this.onAddNames,
    required this.onSplit,
  });

  static const _shown = 5;

  final BudgetState state;
  final StoreMatch match;
  final VoidCallback onAddNames;
  final VoidCallback? onSplit;

  @override
  Widget build(BuildContext context) {
    final transaction = match.transaction;
    final items = match.charge.items;
    final account = state.account(transaction.accountId)?.name ?? '';
    return CardBox(
      key: ValueKey('store-match-${transaction.id}'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      transaction.payee.isEmpty
                          ? 'No payee'
                          : transaction.payee,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      '${formatDay(transaction.date)} · $account',
                      style: TextStyle(
                        fontSize: 13,
                        color: context.palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                formatSigned(transaction.amount),
                style: amountStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          Divider(height: 1, color: context.palette.divider),
          for (final item in items.take(_shown))
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                if (item.amount.isPositive)
                  Text(
                    formatSigned(-item.amount),
                    style: amountStyle(fontSize: 14),
                  ),
              ],
            ),
          if (items.length > _shown)
            Text(
              'and ${items.length - _shown} more',
              style: TextStyle(fontSize: 13, color: context.palette.muted),
            ),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('store-add-names'),
                  onPressed: onAddNames,
                  child: const Text('Add item names'),
                ),
              ),
              if (onSplit != null)
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('store-split'),
                    onPressed: onSplit,
                    child: const Text('Split by item'),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
