import 'dart:async';

import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../settings_widgets.dart';
import '../theme.dart';
import '../widgets.dart';
import 'transaction_parts.dart';
import 'transaction_screen.dart';

/// Search across every transaction: payee, memo, Category, account, Business
/// Tag, recipient, amount and date. Each keystroke filters a prebuilt index,
/// so the ledger's size doesn't turn typing into a rebuild.
class TransactionSearchScreen extends StatefulWidget {
  const TransactionSearchScreen({super.key, required this.engine});

  final BudgetEngine engine;

  @override
  State<TransactionSearchScreen> createState() =>
      _TransactionSearchScreenState();
}

class _TransactionSearchScreenState extends State<TransactionSearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  late TransactionSearchIndex _index;
  var _query = '';
  var _results = const <Transaction>[];

  BudgetState get _state => widget.engine.state;

  @override
  void initState() {
    super.initState();
    _index = TransactionSearchIndex(_state);
    _results = _index.recent(limit: 30);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() => _query = value);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 90), _run);
  }

  void _run() {
    if (!mounted) return;
    setState(() {
      _results = _query.trim().isEmpty
          ? _index.recent(limit: 30)
          : _index.search(_query);
    });
  }

  Future<void> _open(Transaction transaction) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransactionScreen(
          engine: widget.engine,
          transactionId: transaction.id,
        ),
      ),
    );
    if (!mounted) return;
    // The transaction may have changed; rebuild before showing it again.
    _index = TransactionSearchIndex(_state);
    _run();
  }

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BackHeader(title: 'Search transactions'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                key: const ValueKey('transaction-search-field'),
                controller: _controller,
                autofocus: true,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Payee, memo, Category, account, amount, date',
                  prefixIcon: Icon(
                    Icons.search,
                    size: 20,
                    color: context.palette.muted,
                  ),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _controller.clear();
                            _onChanged('');
                          },
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                searching
                    ? '${_results.length} match'
                          '${_results.length == 1 ? '' : 'es'} · '
                          'Try “coffee >20” or category:dining'
                    : 'Recent transactions · Try “coffee >20”',
                style: TextStyle(fontSize: 12, color: context.palette.muted),
              ),
            ),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Hint(
                          searching
                              ? 'No transactions match “$_query”.'
                              : 'No transactions yet.',
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: _results.length,
                      itemBuilder: (context, i) => _ResultRow(
                        state: _state,
                        transaction: _results[i],
                        first: i == 0,
                        onTap: () => _open(_results[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.state,
    required this.transaction,
    required this.first,
    required this.onTap,
  });

  final BudgetState state;
  final Transaction transaction;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = transaction;
    final category = t.isTransfer
        ? 'Transfer'
        : t.isSplit
        ? 'Split · ${t.lines.length}'
        : categoryName(state, t.lines.single.category);
    final unreviewed = t.lines.any((line) => !line.reviewed);
    return InkWell(
      key: ValueKey('transaction-search-result-${t.id}'),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: context.palette.card,
          border: Border(
            top: first
                ? BorderSide.none
                : BorderSide(color: context.palette.divider),
            left: BorderSide(color: context.palette.cardBorder),
            right: BorderSide(color: context.palette.cardBorder),
            bottom: BorderSide(color: context.palette.cardBorder),
          ),
        ),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    t.payee.isEmpty ? 'No payee' : t.payee,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15),
                  ),
                  Text(
                    [
                      formatDay(t.date),
                      state.account(t.accountId)?.name ?? '',
                      category,
                      if (unreviewed) 'To review',
                    ].where((value) => value.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: unreviewed
                          ? context.palette.problemText
                          : context.palette.muted,
                    ),
                  ),
                ],
              ),
            ),
            Text(formatSigned(t.amount), style: amountStyle()),
          ],
        ),
      ),
    );
  }
}
