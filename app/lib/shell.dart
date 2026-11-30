import 'package:budget_core/budget_core.dart';
import 'package:budget_simplefin/budget_simplefin.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'budget_library.dart';
import 'desktop.dart';
import 'desktop_menu.dart';
import 'flows.dart';
import 'screens/account_register_screen.dart';
import 'screens/add_account_screen.dart';
import 'screens/budget_switcher.dart';
import 'screens/new_transaction_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/welcome_screen.dart';
import 'services.dart';
import 'sync.dart';
import 'theme.dart';
import 'updater.dart';
import 'widgets.dart';

/// The app window. Below [desktopBreakpoint] it is the phone app, untouched.
/// Above it, the app's screens run in a Mac window instead of one centred
/// column (ticket 61): a toolbar with the budget name, the month, New
/// transaction and Settings, and a sidebar of sections and accounts beside
/// them. A section swaps the content area with no route animation, and the
/// screens push their own routes into that area, so the sidebar is always
/// there.
class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell>
    with WidgetsBindingObserver {
  /// The content area's Navigator: what a section and the screens it opens
  /// run in.
  final _contentKey = GlobalKey<NavigatorState>();

  /// The toolbar's search field, which Cmd+F focuses (ticket 69).
  final _searchFocus = FocusNode();

  /// Whether the window is at desktop width and is the one on screen: only
  /// then do its menu items and keys act (ticket 69).
  var _windowed = false;
  var _current = true;

  /// The app's menu bar, which this window answers while it is showing.
  DesktopCommands? _commands;
  var _section = Section.budget;
  var _month = thisMonth();
  var _syncBook = SyncBook.off;
  var _bankBook = const SimpleFinBook();
  var _sharedBank = const SharedBalances();
  BudgetLibrary? _library;
  BudgetEngine? _engine;
  BudgetState? _state;
  var _booksRead = false;

  @override
  void initState() {
    super.initState();
    // The sidebar's numbers follow every Event. The engine has no change
    // notification and every state change is an Event (ADR 0001), so each
    // frame compares the state object it replayed: a new one means a change.
    _watchNextFrame();
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
  }

  /// Coming back to the app syncs when the last sync is a while ago, so the
  /// cloud MCP server's queued edits apply without a trip to Settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncIfDue();
  }

  Future<void> _syncIfDue() async {
    final engine = _library?.current;
    if (engine == null || !mounted) return;
    final run = await syncIfDue(
      engine: engine,
      services: AppServicesScope.of(context),
    );
    if (run != null && mounted) await _readBooks();
  }

  void _watchNextFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _followEngine();
      _watchNextFrame();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    // A window that another one replaced leaves the menu bar to it.
    if (_commands?.run == _run) _commands!.run = null;
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _library = BudgetLibraryScope.of(context);
    final commands = DesktopCommandsScope.maybeOf(context);
    if (commands != null && commands != _commands) {
      _commands = commands..run = _run;
    }
    if (_booksRead) return;
    _booksRead = true;
    _readBooks().then((_) => _syncIfDue());
  }

  /// A context inside the content area, for the flows the window itself opens.
  BuildContext get _content => _contentKey.currentState!.overlay!.context;

  void _followEngine() {
    final engine = _library?.current;
    if (engine == null || identical(engine.state, _state)) return;
    final switched = !identical(engine, _engine);
    _engine = engine;
    _state = engine.state;
    setState(() {
      // Another budget opens on its Budget month.
      if (switched) _section = Section.budget;
    });
  }

  /// The device's last sync and last bank fetch, which are not Events.
  Future<void> _readBooks() async {
    final services = AppServicesScope.of(context);
    final budget = _library?.current.state.budget;
    final bank = await services.prefs.readSimpleFinBook();
    final sync = budget == null
        ? SyncBook.off
        : await services.prefs.readSyncBook(budget.id);
    final shared = budget == null
        ? const SharedBalances()
        : await services.prefs.readSharedBankBalances(budget.id);
    if (!mounted) return;
    setState(() {
      _bankBook = bank;
      _syncBook = sync;
      _sharedBank = shared;
    });
  }

  PageRoute<void> _sectionRoute(
    BudgetEngine engine,
    AppServices services,
    Section section,
  ) => PageRouteBuilder<void>(
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => section.screen(engine, services),
  );

  /// Swaps the content area for [section]'s screen, with no route animation.
  /// Whatever was open over the old section (a register, Settings, a sheet)
  /// goes with it, so the section is the only route left in the area.
  void _go(Section section) {
    final content = _contentKey.currentState!;
    if (section == _section && !content.canPop()) return;
    content.pushAndRemoveUntil(
      _sectionRoute(_library!.current, AppServicesScope.of(context), section),
      (_) => false,
    );
    setState(() => _section = section);
  }

  /// A click on the toolbar or sidebar is a click outside an open sheet: it
  /// closes the sheet without saving, as Esc does, before the click acts.
  void _closeSheet() =>
      _contentKey.currentState?.popUntil((route) => route is! PopupRoute);

  Future<void> _openAccount(Account account) async {
    await _contentKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => AccountRegisterScreen(
          engine: _library!.current,
          accountId: account.id,
        ),
      ),
    );
    if (mounted) await _readBooks();
  }

  Future<void> _addAccount() async {
    await openFlow<void>(
      _content,
      builder: (_) => AddAccountScreen(engine: _library!.current),
    );
    if (mounted) await _readBooks();
  }

  Future<void> _newTransaction() => openFlow<void>(
    _content,
    builder: (_) => NewTransactionScreen(engine: _library!.current),
  );

  /// Opens another Budget in this window (ticket 68). Its section screens were
  /// built for the old engine, so the content area starts again on the Budget
  /// month of the one chosen.
  Future<void> _openBudget(String id) async {
    final library = _library!;
    if (library.entries.any((entry) => entry.id == id && entry.isOpen)) return;
    final engine = await library.switchTo(id);
    if (!mounted) return;
    _contentKey.currentState?.pushAndRemoveUntil(
      _sectionRoute(engine, AppServicesScope.of(context), Section.budget),
      (_) => false,
    );
    setState(() {
      _engine = engine;
      _state = engine.state;
      _section = Section.budget;
    });
    await _readBooks();
  }

  /// A new Budget is a draft until its first account is saved, which commits
  /// it and opens this window on it (as the Welcome flow already does).
  Future<void> _newBudget() => Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => WelcomeScreen(engine: _library!.startNew()),
    ),
  );

  /// Settings is where Budgets are renamed, archived and made (ticket 66).
  Future<void> _manageBudgets() => _openSettings();

  /// A search result: a line still to Review opens Review, where the person
  /// can finish it; anything else opens its account's register.
  Future<void> _openTransaction(Transaction transaction) async {
    final state = _library!.current.state;
    final needsReview = state.reviewQueue.any(
      (item) => item.transaction.id == transaction.id,
    );
    if (needsReview) {
      _go(Section.review);
      return;
    }
    final account = state.account(transaction.accountId);
    if (account == null) return;
    await _openAccount(account);
  }

  Future<void> _openSettings() async {
    await _contentKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          engine: _library!.current,
          services: AppServicesScope.of(context),
          onOpenBudget: _openBudget,
          onNewBudget: _newBudget,
        ),
      ),
    );
    if (mounted) await _readBooks();
  }

  /// `Synced 4:12 PM · Bank Oct 30`, or what is still off.
  String get _syncText {
    final last = _syncBook.lastSync;
    // The phone's fetch counts too: its balances reach the Mac on each sync.
    final fetched = latestBankFetch(_bankBook, _sharedBank);
    return [
      last == null ? 'Sync off' : 'Synced ${formatTime(last)}',
      fetched == null ? 'No bank fetch' : 'Bank ${formatDay(fetched)}',
    ].join(' · ');
  }

  /// Does what a menu item or its key does: the same action as the toolbar or
  /// sidebar button of that name (ticket 69).
  void _run(DesktopAction action) {
    // Updating the app belongs to the window's menu rather than its content,
    // so a sheet or a route over it does not hold it back.
    if (action == DesktopAction.checkForUpdates) {
      checkForUpdates();
      return;
    }
    if (!_answers(action)) return;
    // A sheet or a screen over the section keeps the window's keys to itself.
    if (action != DesktopAction.search &&
        (_contentKey.currentState?.canPop() ?? false)) {
      return;
    }
    if (action.section case final section?) {
      _go(section);
      return;
    }
    switch (action) {
      case DesktopAction.newBudget:
        _newBudget();
      case DesktopAction.manageBudgets:
        _manageBudgets();
      case DesktopAction.newAccount:
        _addAccount();
      case DesktopAction.settings:
        _openSettings();
      case DesktopAction.undo:
        _undo();
      case DesktopAction.search:
        _searchFocus.requestFocus();
      case DesktopAction.previousMonth:
        setState(() => _month = _month.previous);
      case DesktopAction.nextMonth:
        setState(() => _month = _month.next);
      case DesktopAction.newTransaction:
        _newTransaction();
      case DesktopAction.goToReview:
        _go(Section.review);
      // The updater's item, run above.
      case DesktopAction.checkForUpdates:
        break;
      // The View menu's sections, run above.
      case DesktopAction.sectionBudget ||
          DesktopAction.sectionReview ||
          DesktopAction.sectionAccounts ||
          DesktopAction.sectionHistory ||
          DesktopAction.sectionForecast ||
          DesktopAction.sectionBusinessReport:
        break;
    }
  }

  /// Undo: reverts the person's latest change through Change History, so the
  /// undo is itself an Event (ADR 0001). With nothing of theirs left to
  /// revert it does nothing; a change that was edited again opens Change
  /// History, where reverting it is a choice (ticket 11).
  void _undo() {
    final engine = _library!.current;
    final entry = engine.history
        .entries(filter: const HistoryFilter(actors: {ActorKind.person}))
        // Only this device's own changes: one synced in from another device
        // is not this person's last action here.
        .where((entry) => entry.deviceId == engine.deviceId)
        .where((entry) => !entry.isRevert && entry.canRevert)
        .where((entry) => entry.revertedBy == null)
        .firstOrNull;
    if (entry == null) return;
    if (engine.history.planRevert(entry.groupId)?.appliesRightAway != true) {
      _go(Section.history);
      return;
    }
    engine.execute(RevertGroup(groupId: entry.groupId));
  }

  /// The window's keys (ticket 69): each runs the action its menu item does.
  /// A window at phone width, or one a route covers, answers none of them.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    final action = DesktopAction.values
        .where((action) => action.shortcut?.accepts(event, keyboard) ?? false)
        .firstOrNull;
    if (action == null || !_answers(action)) return false;
    _run(action);
    return true;
  }

  /// Whether the window acts on [action], from its key or its menu item. The
  /// phone layout has none of the window's parts to act on, a window another
  /// route covers is not the one on screen, and a field being typed in keeps
  /// its own keys, Cmd+Z included.
  bool _answers(DesktopAction action) =>
      _windowed && _current && (action == DesktopAction.search || !_typing);

  /// Whether the person is typing in a text field.
  bool get _typing {
    var typing = false;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
      element,
    ) {
      typing = element.widget is EditableText;
      return !typing;
    });
    return typing;
  }

  @override
  Widget build(BuildContext context) {
    final library = BudgetLibraryScope.of(context);
    final engine = library.current;
    final services = AppServicesScope.of(context);
    // Welcome fills the window: there is nothing to navigate yet.
    if (engine.state.budget == null) return WelcomeScreen(engine: engine);
    return LayoutBuilder(
      builder: (context, constraints) {
        _windowed = constraints.maxWidth >= desktopBreakpoint;
        if (_windowed) return _window(engine, services, library);
        // The phone's bottom navigation switches the section here, so this
        // window is still the route when it widens again. A section the
        // phone has no tab for shows the Budget month.
        return PhoneSectionScope(
          onSection: (section) => setState(() => _section = section),
          child: (_section.inBottomNav ? _section : Section.budget).screen(
            engine,
            services,
          ),
        );
      },
    );
  }

  /// The Mac window (ticket 61). Its menu bar is the app's, and its keys run
  /// the same [DesktopAction]s, so a menu item, its shortcut and the button
  /// of that name do one thing (ticket 69). A window another route covers,
  /// as Welcome covers it for a new budget, keeps the keys to itself.
  Widget _window(
    BudgetEngine engine,
    AppServices services,
    BudgetLibrary library,
  ) {
    _current = ModalRoute.of(context)?.isCurrent ?? true;
    return DesktopWindowScope(
      month: _month,
      onMonthChanged: (month) => setState(() => _month = month),
      state: engine.state,
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Listener(
              onPointerDown: (_) => _closeSheet(),
              child: _Toolbar(
                name: engine.state.budget!.name,
                budgets: library.entries,
                state: engine.state,
                month: _month,
                onMonthChanged: (month) => setState(() => _month = month),
                onOpenBudget: _openBudget,
                onNewBudget: _newBudget,
                onManageBudgets: _manageBudgets,
                onOpenTransaction: _openTransaction,
                onNewTransaction: _newTransaction,
                onSettings: _openSettings,
                searchFocus: _searchFocus,
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Listener(
                    onPointerDown: (_) => _closeSheet(),
                    child: _Sidebar(
                      state: engine.state,
                      section: _section,
                      onSection: _go,
                      onAccount: _openAccount,
                      onAddAccount: _addAccount,
                      sync: _syncText,
                    ),
                  ),
                  Expanded(
                    child: Navigator(
                      key: _contentKey,
                      onGenerateRoute: (_) =>
                          _sectionRoute(engine, services, _section),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The budget name and its switcher popover, the month, search, New
/// transaction and Settings.
class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.name,
    required this.budgets,
    required this.state,
    required this.month,
    required this.onMonthChanged,
    required this.onOpenBudget,
    required this.onNewBudget,
    required this.onManageBudgets,
    required this.onOpenTransaction,
    required this.onNewTransaction,
    required this.onSettings,
    required this.searchFocus,
  });

  final String name;
  final List<BudgetEntry> budgets;

  /// The open budget, for search.
  final BudgetState state;
  final CalendarMonth month;
  final ValueChanged<CalendarMonth> onMonthChanged;
  final ValueChanged<String> onOpenBudget;
  final VoidCallback onNewBudget;
  final VoidCallback onManageBudgets;
  final ValueChanged<Transaction> onOpenTransaction;
  final VoidCallback onNewTransaction;
  final VoidCallback onSettings;

  /// Where Cmd+F puts the cursor (ticket 69).
  final FocusNode searchFocus;

  @override
  Widget build(BuildContext context) => Container(
    height: 60,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    decoration: BoxDecoration(
      color: context.palette.card,
      border: Border(bottom: BorderSide(color: context.palette.cardBorder)),
    ),
    // The search field gives up width first, so the toolbar still fits just
    // above the desktop breakpoint.
    child: LayoutBuilder(
      builder: (context, constraints) => Row(
        spacing: 12,
        children: [
          BudgetSwitcherMenu(
            name: name,
            entries: budgets,
            onOpen: onOpenBudget,
            onNew: onNewBudget,
            onManage: onManageBudgets,
          ),
          const Spacer(),
          MonthSwitcher(month: month, onChanged: onMonthChanged),
          _ToolbarSearch(
            state: state,
            onOpen: onOpenTransaction,
            focusNode: searchFocus,
            width: constraints.maxWidth < 1100 ? 160 : 240,
          ),
          FilledButton.icon(
            onPressed: onNewTransaction,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('New transaction'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
          ),
          IconButton(
            onPressed: onSettings,
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            color: context.palette.inkSoft,
            iconSize: 22,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          ),
        ],
      ),
    ),
  );
}

/// The toolbar's search field: every transaction whose payee or memo contains
/// what was typed, newest first. Choosing one opens it (ticket 68).
class _ToolbarSearch extends StatefulWidget {
  const _ToolbarSearch({
    required this.state,
    required this.onOpen,
    required this.focusNode,
    required this.width,
  });

  final BudgetState state;
  final ValueChanged<Transaction> onOpen;

  /// The window's handle on the field, for Cmd+F.
  final FocusNode focusNode;

  /// How wide the field may be; it narrows near the desktop breakpoint.
  final double width;

  @override
  State<_ToolbarSearch> createState() => _ToolbarSearchState();
}

class _ToolbarSearchState extends State<_ToolbarSearch> {
  final _controller = SearchController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Iterable<Widget> _suggestions(SearchController controller) {
    final query = controller.text.trim();
    if (query.isEmpty) {
      return const [_SearchNote('Search payees and memos')];
    }
    final results = _findTransactions(widget.state, query);
    if (results.isEmpty) {
      return const [_SearchNote('No matching transactions')];
    }
    return [
      for (final transaction in results)
        _SearchResult(
          transaction: transaction,
          account: widget.state.account(transaction.accountId)?.name ?? '',
          needsReview: widget.state.reviewQueue.any(
            (item) => item.transaction.id == transaction.id,
          ),
          onTap: () {
            controller.closeView(null);
            // The field starts empty the next time it is opened.
            controller.clear();
            widget.onOpen(transaction);
          },
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => SearchAnchor(
    searchController: _controller,
    // A floating view beside the window, as a Mac search field behaves.
    isFullScreen: false,
    viewHintText: 'Search payees and memos',
    builder: (context, controller) => SizedBox(
      width: widget.width,
      child: TextField(
        key: const ValueKey('toolbar-search'),
        controller: controller,
        focusNode: widget.focusNode,
        onTap: controller.openView,
        style: const TextStyle(fontSize: 14),
        decoration: const InputDecoration(
          hintText: 'Search',
          prefixIcon: Icon(Icons.search, size: 18),
          prefixIconConstraints: BoxConstraints(minWidth: 34),
        ),
      ),
    ),
    suggestionsBuilder: (context, controller) => _suggestions(controller),
  );
}

/// One search result: its payee, the date and account, and its amount.
class _SearchResult extends StatelessWidget {
  const _SearchResult({
    required this.transaction,
    required this.account,
    required this.needsReview,
    required this.onTap,
  });

  final Transaction transaction;
  final String account;
  final bool needsReview;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = transaction;
    return InkWell(
      key: ValueKey('search-${t.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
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
                      account,
                      if (needsReview) 'To review',
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 12,
                      color: context.palette.muted,
                    ),
                  ),
                ],
              ),
            ),
            Text(formatSigned(t.amount), style: amountStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

/// What the search view says when there is nothing to list.
class _SearchNote extends StatelessWidget {
  const _SearchNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, color: context.palette.muted),
    ),
  );
}

/// Every transaction whose payee or memo contains [query], newest first.
List<Transaction> _findTransactions(BudgetState state, String query) {
  final needle = query.toLowerCase();
  bool matches(String value) => value.toLowerCase().contains(needle);
  return [
    for (final transaction in state.transactions)
      if (matches(transaction.payee) ||
          matches(transaction.memo) ||
          transaction.lines.any((line) => matches(line.memo)))
        transaction,
  ]..sort((a, b) => b.date.compareTo(a.date));
}

/// Every section, then the budget accounts with their total, Tracking Accounts
/// apart, Add account and the sync line.
class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.state,
    required this.section,
    required this.onSection,
    required this.onAccount,
    required this.onAddAccount,
    required this.sync,
  });

  final BudgetState state;
  final Section section;
  final ValueChanged<Section> onSection;
  final ValueChanged<Account> onAccount;
  final VoidCallback onAddAccount;
  final String sync;

  @override
  Widget build(BuildContext context) {
    final budget = [
      for (final account in state.accounts)
        if (account.type.onBudget) account,
    ];
    final tracking = [
      for (final account in state.accounts)
        if (!account.type.onBudget) account,
    ];
    return Container(
      key: const ValueKey('sidebar'),
      width: 240,
      decoration: BoxDecoration(
        color: context.palette.card,
        border: Border(right: BorderSide(color: context.palette.cardBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              children: [
                for (final item in Section.values)
                  _SectionRow(
                    section: item,
                    badge: item.badge(state),
                    selected: item == section,
                    onTap: () => onSection(item),
                  ),
                if (budget.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _AccountGroup(
                    title: 'Budget accounts',
                    total: budget.fold<Money>(
                      Money.zero,
                      (sum, account) => sum + state.balance(account.id),
                    ),
                    accounts: budget,
                    state: state,
                    onAccount: onAccount,
                  ),
                ],
                if (tracking.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _AccountGroup(
                    title: 'Tracking accounts',
                    accounts: tracking,
                    state: state,
                    onAccount: onAccount,
                  ),
                ],
                const SizedBox(height: 8),
                _AddAccountRow(onTap: onAddAccount),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.palette.cardBorder),
              ),
            ),
            child: Text(
              sync,
              key: const ValueKey('sync-status'),
              style: TextStyle(fontSize: 11, color: context.palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// One section in the sidebar, dark when it is the one on screen.
class _SectionRow extends StatelessWidget {
  const _SectionRow({
    required this.section,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  final Section section;

  /// A count shown after the label, hidden at 0.
  final int badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: badge > 0 ? '${section.label}, $badge to review' : section.label,
    excludeSemantics: true,
    child: InkWell(
      key: ValueKey('section-${section.name}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? context.palette.zeroPill : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          spacing: 10,
          children: [
            Icon(
              section.icon,
              size: 18,
              color: selected ? context.palette.ink : context.palette.muted,
            ),
            Expanded(
              child: Text(
                section.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: context.palette.ink,
                ),
              ),
            ),
            if (badge > 0)
              Container(
                key: ValueKey('${section.label}-badge'),
                constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.palette.problemText,
                  borderRadius: BorderRadius.circular(999),
                ),
                // The pill grows with the text scale, so the count has to
                // shrink to stay inside it rather than be clipped.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '$badge',
                    style: amountStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: context.palette.card,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// A titled list of accounts, with the total when it is budget money.
class _AccountGroup extends StatelessWidget {
  const _AccountGroup({
    required this.title,
    required this.accounts,
    required this.state,
    required this.onAccount,
    this.total,
  });

  final String title;
  final List<Account> accounts;
  final BudgetState state;
  final ValueChanged<Account> onAccount;

  /// Shown on the right of the title, for budget accounts only.
  final Money? total;

  @override
  Widget build(BuildContext context) {
    final total = this.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.88,
                    color: context.palette.muted,
                  ),
                ),
              ),
              if (total != null)
                Text(
                  total.format(),
                  key: const ValueKey('budget-accounts-total'),
                  style: amountStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: context.palette.muted,
                  ),
                ),
            ],
          ),
        ),
        for (final account in accounts)
          _AccountRow(
            account: account,
            balance: state.balance(account.id),
            // A card's balance owed, or an overdrawn account, is a problem.
            problem:
                account.type.onBudget && state.balance(account.id).isNegative,
            onTap: () => onAccount(account),
          ),
      ],
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.account,
    required this.balance,
    required this.problem,
    required this.onTap,
  });

  final Account account;
  final Money balance;
  final bool problem;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('account-${account.id}'),
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              account.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: context.palette.inkSoft),
            ),
          ),
          Text(
            balance.format(),
            style: amountStyle(
              fontSize: 12,
              color: problem
                  ? context.palette.problemText
                  : context.palette.ink,
            ),
          ),
        ],
      ),
    ),
  );
}

class _AddAccountRow extends StatelessWidget {
  const _AddAccountRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        spacing: 10,
        children: [
          Icon(Icons.add, size: 16, color: context.palette.accent),
          Text(
            'Add account',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: context.palette.accent,
            ),
          ),
        ],
      ),
    ),
  );
}
