import 'package:budget_core/budget_core.dart';
import 'package:budget_simplefin/budget_simplefin.dart';
import 'package:flutter/material.dart';

import '../flows.dart';
import '../services.dart';
import '../theme.dart';
import '../widgets.dart';
import 'account_register_screen.dart';
import 'add_account_screen.dart';
import 'reconcile_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

/// Accounts (canvas: Accounts): net worth, then budget and tracking
/// accounts with their subtotals. A card's debt that its Card Payment
/// Category doesn't cover shows in orange. When a bank fetch left an
/// account's balance different from the bank's, its row shows a badge that
/// opens Reconcile (ticket 10).
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key, required this.engine});

  final BudgetEngine engine;

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  /// The last fetch's balances, to compare with the app's.
  var _book = const SimpleFinBook();

  /// What bank sync on another device shared, for the same badges.
  var _shared = const SharedBalances();
  var _bookRead = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bookRead) return;
    _bookRead = true;
    _readBook();
  }

  Future<void> _readBook() async {
    final prefs = AppServicesScope.of(context).prefs;
    final budget = widget.engine.state.budget;
    final book = await prefs.readSimpleFinBook();
    final shared = budget == null
        ? const SharedBalances()
        : await prefs.readSharedBankBalances(budget.id);
    if (mounted) {
      setState(() {
        _book = book;
        _shared = shared;
      });
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    await _refresh();
  }

  /// Opens one of the short flows (ticket 60), then rereads the bank's book.
  Future<void> _openFlow(Widget screen) async {
    await openFlow<void>(context, builder: (_) => screen);
    await _refresh();
  }

  Future<void> _openSearch() =>
      _open(TransactionSearchScreen(engine: widget.engine));

  /// A fetch or a reconcile may have changed the budget or the bank's
  /// balance.
  Future<void> _refresh() async {
    if (!mounted) return;
    await _readBook();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final state = engine.state;
    final month = thisMonth();
    final budget = [
      for (final a in state.accounts)
        if (a.type.onBudget && !a.archived) a,
    ];
    final tracking = [
      for (final a in state.accounts)
        if (!a.type.onBudget && !a.archived) a,
    ];
    final archived = [
      for (final a in state.accounts)
        if (a.archived) a,
    ];
    final discrepancies = bankDiscrepancies(state, _book, _shared);

    Widget section(String title, List<Account> accounts) => _Section(
      title: title,
      total: accounts.fold(
        Money.zero,
        (total, a) => total + state.balance(a.id),
      ),
      children: [
        for (final a in accounts)
          _AccountRow(
            name: a.name,
            balance: state.balance(a.id),
            detail: _detail(state, a, month),
            discrepancy: discrepancies[a.id],
            onReconcile: () =>
                _openFlow(ReconcileScreen(engine: engine, accountId: a.id)),
            onTap: () =>
                _open(AccountRegisterScreen(engine: engine, accountId: a.id)),
          ),
      ],
    );

    return Scaffold(
      bottomNavigationBar: MainNav(engine: engine, current: Section.accounts),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 0, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Accounts',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _openSearch,
                        tooltip: 'Search transactions',
                        icon: const Icon(Icons.search),
                        color: context.palette.inkSoft,
                        iconSize: 22,
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                      ),
                      IconButton(
                        onPressed: () => _open(
                          SettingsScreen(
                            engine: engine,
                            services: AppServicesScope.of(context),
                          ),
                        ),
                        tooltip: 'Settings',
                        icon: const Icon(Icons.settings_outlined),
                        color: context.palette.inkSoft,
                        iconSize: 22,
                        constraints: const BoxConstraints.tightFor(
                          width: 44,
                          height: 44,
                        ),
                      ),
                    ],
                  ),
                  Text.rich(
                    TextSpan(
                      text: 'Net worth ',
                      children: [
                        TextSpan(
                          text: state.netWorth.formatDollars(),
                          style: amountStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: context.palette.ink,
                          ),
                        ),
                      ],
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: context.palette.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (budget.isNotEmpty) ...[
              section('Budget accounts', budget),
              const SizedBox(height: 12),
            ],
            if (tracking.isNotEmpty) ...[
              section('Tracking accounts', tracking),
              const SizedBox(height: 12),
            ],
            if (archived.isNotEmpty) ...[
              section('Archived accounts', archived),
              const SizedBox(height: 12),
            ],
            OutlinedButton.icon(
              onPressed: () => _openFlow(AddAccountScreen(engine: engine)),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add account'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line under an account's name.
({String text, bool problem}) _detail(
  BudgetState state,
  Account account,
  CalendarMonth month,
) {
  if (account.archived) return (text: 'Archived', problem: false);
  if (!account.type.onBudget) return (text: 'Net worth only', problem: false);
  final unfunded = state.unfundedDebt(account.id, month);
  if (unfunded.isPositive) {
    return (text: '${unfunded.format()} not funded', problem: true);
  }
  return (
    text: 'Cleared ${state.clearedBalance(account.id).format()}',
    problem: false,
  );
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.total,
    required this.children,
  });

  final String title;
  final Money total;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: context.palette.muted,
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.palette.card,
        border: Border.all(color: context.palette.cardBorder),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: style),
                    ),
                  ),
                  Text(
                    total.format(),
                    style: amountStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.palette.muted,
                    ),
                  ),
                ],
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.name,
    required this.balance,
    required this.detail,
    required this.onTap,
    required this.onReconcile,
    this.discrepancy,
  });

  final String name;
  final Money balance;
  final ({String text, bool problem}) detail;

  /// The last fetch's bank balance, when it differs from the app's
  /// (ticket 10). The badge opens Reconcile.
  final Discrepancy? discrepancy;
  final VoidCallback onReconcile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.divider)),
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontSize: 15)),
                Text(
                  detail.text,
                  style: TextStyle(
                    fontSize: 12,
                    color: detail.problem
                        ? context.palette.problemText
                        : context.palette.muted,
                  ),
                ),
                if (discrepancy case final found?)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _DiscrepancyBadge(
                      difference: found.difference,
                      onTap: onReconcile,
                    ),
                  ),
              ],
            ),
          ),
          Text(balance.format(), style: amountStyle()),
        ],
      ),
    ),
  );
}

/// "Bank differs −$12.34": the last fetch's balance against the app's
/// (ticket 10). Tapping opens Reconcile.
class _DiscrepancyBadge extends StatelessWidget {
  const _DiscrepancyBadge({required this.difference, required this.onTap});

  final Money difference;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Bank balance differs. Reconcile.',
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
      // A transparent Material inside the 48 px target lets the 32 px pill's
      // fill be an Ink decoration, so a tap's ink paints above it.
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('account-discrepancy'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Center(
            widthFactor: 1,
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: context.palette.problemPill,
                borderRadius: BorderRadius.circular(999),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(
                        Icons.sync_problem,
                        size: 14,
                        color: context.palette.problemText,
                      ),
                      Flexible(
                        child: Text(
                          'Bank differs ${formatSigned(difference)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: amountStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: context.palette.problemText,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        size: 14,
                        color: context.palette.problemText,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
