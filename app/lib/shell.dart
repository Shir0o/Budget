import 'dart:async';

import 'package:budget_core/budget_core.dart';
import 'package:budget_simplefin/budget_simplefin.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/foundation.dart';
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

/// The app. The size decides the chrome: a window ([isWindowSize]: past
/// [desktopBreakpoint] in width and [desktopMinHeight] in height) runs the
/// app's screens in a Mac window (ticket 61): a toolbar with the budget name,
/// the month, New transaction and Settings, and a sidebar of sections and
/// accounts beside them. Below it is the phone app, where each screen carries
/// the bottom navigation itself.
///
/// The content area is one Navigator in both layouts, so crossing the
/// breakpoint switches the chrome only: a register, Settings, a flow sheet or
/// half-typed text that was open stays open. A section swaps the content area
/// with no route animation, and the screens push their own routes into that
/// area, so the sidebar is always there.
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

  /// The toolbar's search field. A click, Cmd+F or typing opens the results.
  final _searchFocus = FocusNode();

  /// The toolbar's search, which Cmd+F asks to open the results directly, so
  /// the key still works when the field already has the cursor (ticket 69).
  final _searchKey = GlobalKey<_ToolbarSearchState>();

  /// Whether the window is window-sized ([isWindowSize]) and is the one on
  /// screen: only then do its menu items and keys act (ticket 69).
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

  /// A local command changed the budget. The debounce coalesces a form save
  /// or a quick series of edits into one Drive run, instead of a run per tap.
  var _lastLocalMutationSeq = 0;
  Timer? _autoSyncTimer;
  var _autoSyncing = false;
  var _autoSyncPending = false;
  String? _syncError;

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

  /// Coming back to the app reloads any external local writes (such as
  /// `budget-mcp`) and syncs when the last sync is a while ago, so queued edits
  /// apply without a trip to Settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_library?.current.reloadFromLog() ?? false) {
        _followEngine();
      }
      _syncIfDue();
    }
  }

  Future<void> _syncIfDue() async {
    final engine = _library?.current;
    if (engine == null || !mounted) return;
    final run = await syncIfDue(
      engine: engine,
      services: AppServicesScope.of(context),
    );
    if (run != null && mounted) {
      _syncError = run.sync.error;
      await _readBooks();
    }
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
    _autoSyncTimer?.cancel();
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
    if (switched) {
      engine.onLocalChange = _scheduleAutoSync;
      _lastLocalMutationSeq = engine.localMutationSeq;
    } else if (engine.localMutationSeq != _lastLocalMutationSeq) {
      _lastLocalMutationSeq = engine.localMutationSeq;
      _scheduleAutoSync();
    }
    _engine = engine;
    _state = engine.state;
    setState(() {
      // Another budget opens on its Budget month.
      if (switched) _section = Section.budget;
    });
  }

  void _scheduleAutoSync() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer(const Duration(seconds: 2), _syncAfterMutation);
  }

  /// Uploads a local change without making the person visit Settings. Launch
  /// and resume still use the longer [syncIfDue] window; this path is only for
  /// a command that just changed the budget.
  Future<void> _syncAfterMutation() async {
    if (!mounted) return;
    if (_autoSyncing) {
      // A second edit landed while the first upload was running. Run once more
      // after it finishes, rather than losing the newer change.
      _autoSyncPending = true;
      return;
    }
    final engine = _library?.current;
    final budget = engine?.state.budget;
    if (engine == null || budget == null) return;
    final services = AppServicesScope.of(context);
    if (!services.driveSignIn.available) return;
    final book = await services.prefs.readSyncBook(budget.id);
    if (!book.enabled) return;
    try {
      if (await services.driveSignIn.account() == null) return;
    } on Object {
      if (mounted) setState(() => _syncError = 'Sync needs attention');
      return;
    }
    if (!mounted) return;
    _autoSyncing = true;
    try {
      final run = await syncNow(engine: engine, services: services);
      if (!mounted) return;
      setState(() => _syncError = run.sync.error);
      await _readBooks();
    } on Object {
      if (mounted) setState(() => _syncError = 'Sync needs attention');
    } finally {
      _autoSyncing = false;
      if (_autoSyncPending) {
        _autoSyncPending = false;
        _scheduleAutoSync();
      }
    }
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

  /// A section's screen in the content area, with no route animation. The
  /// page reads the section from [_SectionScope] rather than closing over it,
  /// so the route already open follows a section change and a change of
  /// layout instead of being rebuilt from a new route.
  PageRoute<void> _sectionRoute() => PageRouteBuilder<void>(
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => const _SectionPage(),
  );

  /// Swaps the content area for [section]'s screen, with no route animation.
  /// Whatever was open over the old section (a register, Settings, a sheet)
  /// goes with it, so the section is the only route left in the area. This is
  /// the window's sidebar and the phone's bottom navigation alike, so both
  /// switch sections inside the one content Navigator.
  void _go(Section section) {
    final content = _contentKey.currentState!;
    if (section == _section && !content.canPop()) return;
    content.pushAndRemoveUntil(_sectionRoute(), (_) => false);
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
    _contentKey.currentState?.pushAndRemoveUntil(_sectionRoute(), (_) => false);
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
    if (_syncError != null) return 'Sync needs attention';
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
    // A section or a month is where the person is going, so the search view,
    // a transient surface, does not stay open over it.
    if (_navigates(action) && action != DesktopAction.search) {
      _searchKey.currentState?.dismiss();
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
        // Open the results themselves rather than focus the toolbar's field:
        // the view's own bar takes the cursor, so the arrow keys walk the
        // matches, and the key still opens search when a close has handed the
        // cursor back to a field that would otherwise not change.
        _searchKey.currentState?.openResults();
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
          DesktopAction.sectionAssets ||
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
  /// A phone-sized window, or one a route covers, answers none of them.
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

  /// The actions that only move around the window: search, a section, or a
  /// month. None of them can insert text, so a field being typed in leaves
  /// them to the window. The actions that change something, and Undo, which
  /// rewrites what was typed, stay the field's while it has the cursor.
  bool _navigates(DesktopAction action) =>
      action == DesktopAction.search ||
      action == DesktopAction.goToReview ||
      action == DesktopAction.previousMonth ||
      action == DesktopAction.nextMonth ||
      action.section != null;

  /// Whether the window's search view is open over it. It is the window's own
  /// transient surface, not another route covering the window.
  bool get _searchOpen => _searchKey.currentState?.isOpen ?? false;

  /// Whether the window acts on [action], from its key or its menu item. The
  /// phone layout has none of the window's parts to act on, and a window
  /// another route covers is not the one on screen. A field being typed in
  /// keeps the actions that change something, Undo included, but leaves the
  /// ones that only navigate: they cannot insert text. Search's own view is
  /// the window's surface, so a section or a month still runs while it has the
  /// cursor.
  bool _answers(DesktopAction action) {
    if (!_windowed) return false;
    if (_navigates(action)) return _current || _searchOpen;
    return _current && !_typing;
  }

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
        final windowed = isWindowSize(constraints.biggest);
        _windowed = windowed;
        // The content area is the same Navigator in both layouts, so a route
        // open when the size crosses the breakpoint keeps everything it holds.
        // Only the chrome around it changes: the toolbar and sidebar in a
        // window, the phone's own bottom navigation on the screen itself. A
        // section the phone has no tab for shows the Budget month.
        final section = windowed || _section.inBottomNav
            ? _section
            : Section.budget;
        final content = _SectionScope(
          section: section,
          engine: engine,
          services: services,
          state: engine.state,
          child: Navigator(
            key: _contentKey,
            onGenerateRoute: (_) => _sectionRoute(),
          ),
        );
        return PopScope<void>(
          // The window, not the root route, decides what a system Back means:
          // see [_back].
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            _back();
          },
          child: windowed
              ? _window(engine, library, content)
              : PhoneSectionScope(onSection: _go, child: content),
        );
      },
    );
  }

  /// System Back. The content area is a Navigator of its own, so Back goes to
  /// whatever is open in it (a register, Settings, a sheet). In the window it
  /// then returns to the Budget month, and only there does it close the
  /// window. On the phone a section is a tab, so Back from one closes the
  /// app, as it did before. The stacks are read live rather than from a
  /// build-time `canPop`, because a route pushed into the content area does
  /// not rebuild the shell.
  Future<void> _back() async {
    final content = _contentKey.currentState;
    if (content != null && content.canPop()) {
      await content.maybePop();
      return;
    }
    if (_windowed && _section != Section.budget) {
      _go(Section.budget);
      return;
    }
    // Nothing is left, so Back closes it, as at any root route.
    await SystemNavigator.pop();
  }

  /// The Mac window (ticket 61). Its menu bar is the app's, and its keys run
  /// the same [DesktopAction]s, so a menu item, its shortcut and the button
  /// of that name do one thing (ticket 69). A window another route covers,
  /// as Welcome covers it for a new budget, keeps the keys to itself.
  Widget _window(BudgetEngine engine, BudgetLibrary library, Widget content) {
    _current = ModalRoute.of(context)?.isCurrent ?? true;
    return DesktopWindowScope(
      month: _month,
      onMonthChanged: (month) => setState(() => _month = month),
      state: engine.state,
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Android runs edge to edge, so the window owns the status bar,
            // the cutout and the gesture bar. The toolbar's card surface
            // reaches behind the status bar while its controls start below
            // it, and the sidebar and content stop above the gesture bar.
            // macOS reports no insets, so the window renders as it did.
            ColoredBox(
              color: context.palette.card,
              child: SafeArea(
                bottom: false,
                child: Listener(
                  onPointerDown: (_) => _closeSheet(),
                  child: _Toolbar(
                    key: const ValueKey('toolbar'),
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
                    searchKey: _searchKey,
                  ),
                ),
              ),
            ),
            Expanded(
              child: SafeArea(
                top: false,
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
                      // The content's route paints a modal barrier, and a
                      // barrier blocks the semantics painted before it in the
                      // same boundary. Its own boundary keeps the toolbar, the
                      // sidebar and the accounts reachable to a screen reader.
                      child: Semantics(container: true, child: content),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The content area's one section route. It reads the section, the budget and
/// the state from [_SectionScope], so the route already open follows a section
/// change (the window's sidebar, the phone's bottom navigation) and a change
/// of layout, instead of being replaced and losing what is open over it.
class _SectionPage extends StatelessWidget {
  const _SectionPage();

  @override
  Widget build(BuildContext context) {
    final scope = _SectionScope.of(context);
    return scope.section.screen(scope.engine, scope.services);
  }
}

/// The section the content area shows, with the budget behind it. The state is
/// the one the section was last built from: a new state means an Event changed
/// the budget, so the open section rebuilds with the new numbers even on the
/// phone, where the route is not a child of the shell's own build.
///
/// The window passes the section the sidebar lists; the phone passes the Budget
/// month for a section it has no tab for.
class _SectionScope extends InheritedWidget {
  const _SectionScope({
    required this.section,
    required this.engine,
    required this.services,
    required this.state,
    required super.child,
  });

  final Section section;
  final BudgetEngine engine;
  final AppServices services;
  final BudgetState state;

  static _SectionScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SectionScope>()!;

  @override
  bool updateShouldNotify(_SectionScope old) =>
      section != old.section ||
      !identical(engine, old.engine) ||
      !identical(state, old.state) ||
      services != old.services;
}

/// The budget name and its switcher popover, the month, search, New
/// transaction and Settings.
class _Toolbar extends StatelessWidget {
  const _Toolbar({
    super.key,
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
    required this.searchKey,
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

  /// The toolbar field's own node; the results open on a click or on typing.
  final FocusNode searchFocus;

  /// The window's handle on the search, for Cmd+F to open its results.
  final GlobalKey<_ToolbarSearchState> searchKey;

  @override
  Widget build(BuildContext context) => Container(
    height: 60,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    decoration: BoxDecoration(
      color: context.palette.card,
      border: Border(bottom: BorderSide(color: context.palette.cardBorder)),
    ),
    // A hover's ink paints on this surface; without it the ink would land
    // behind the toolbar's own fill and the pointer would get no response.
    child: Material(
      color: Colors.transparent,
      child: Row(
        spacing: 12,
        children: [
          BudgetSwitcherMenu(
            name: name,
            entries: budgets,
            onOpen: onOpenBudget,
            onNew: onNewBudget,
            onManage: onManageBudgets,
          ),
          // The actions keep their order and their right edge. The search
          // field and the New transaction button are the two that give up
          // width, the field first, so nothing is clipped just above the
          // breakpoint or at large text. The name truncates first, inside the
          // switcher's own 160 px column.
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  MonthSwitcher(month: month, onChanged: onMonthChanged),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240),
                      child: _ToolbarSearch(
                        key: searchKey,
                        state: state,
                        onOpen: onOpenTransaction,
                        focusNode: searchFocus,
                      ),
                    ),
                  ),
                  Flexible(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: onNewTransaction,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text(
                        'New transaction',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onSettings,
                    tooltip: 'Settings',
                    icon: const Icon(Icons.settings_outlined),
                    color: context.palette.inkSoft,
                    iconSize: 22,
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 40,
                    ),
                  ),
                ],
              ),
            ),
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
    super.key,
    required this.state,
    required this.onOpen,
    required this.focusNode,
  });

  final BudgetState state;
  final ValueChanged<Transaction> onOpen;

  /// The field's own node, which the window creates and disposes.
  final FocusNode focusNode;

  @override
  State<_ToolbarSearch> createState() => _ToolbarSearchState();
}

/// How many matches the search view lists. A ledger spanning years can match
/// hundreds; the view builds a row for each, so it stops at a screenful and
/// says how to narrow the rest.
const _maxSearchResults = 50;

class _ToolbarSearchState extends State<_ToolbarSearch> {
  final _controller = SearchController();

  /// The state [_searchIndex] was built from, so typing reuses it and only a
  /// new state rebuilds the searchable text.
  BudgetState? _indexedState;
  TransactionSearchIndex? _searchIndex;

  /// Whether this state has already asked for the view and it has not closed
  /// yet. The view is a route, and openView pushes a second one without this.
  var _opening = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Whether the results view is open over the window.
  bool get isOpen => _controller.isAttached && _controller.isOpen;

  /// Cmd+F opens the results themselves rather than focusing the toolbar's
  /// field: the view's bar keeps the cursor, so the arrow keys walk the matches
  /// and Enter opens one. Opening directly also means the key works when the
  /// field already has the cursor, where gaining focus would change nothing.
  void openResults() => _openResults();

  /// Closes the results without choosing one, as Esc or a click outside does.
  void dismiss() {
    if (isOpen) _controller.closeView(null);
  }

  /// Opens the results view once, whether a click, Cmd+F or typing asked for
  /// it. The view is a route, so opening it twice would stack two copies.
  void _openResults() {
    if (!mounted || _opening || !_controller.isAttached || _controller.isOpen) {
      return;
    }
    _opening = true;
    _controller.openView();
  }

  TransactionSearchIndex _indexFor(BudgetState state) {
    if (!identical(_indexedState, state)) {
      _indexedState = state;
      _searchIndex = TransactionSearchIndex(state);
    }
    return _searchIndex!;
  }

  Iterable<Widget> _suggestions(SearchController controller) {
    final query = controller.text.trim();
    if (query.isEmpty) {
      return const [_SearchNote('Search transactions')];
    }
    final results = _indexFor(widget.state)
        .search(query, limit: _maxSearchResults + 1);
    if (results.isEmpty) {
      return const [_SearchNote('No matching transactions')];
    }
    // One pass over the queue, not one per result.
    final reviewIds = {
      for (final item in widget.state.reviewQueue) item.transaction.id,
    };
    return [
      for (final transaction in results.take(_maxSearchResults))
        _SearchResult(
          transaction: transaction,
          account: widget.state.account(transaction.accountId)?.name ?? '',
          needsReview: reviewIds.contains(transaction.id),
          onTap: () {
            controller.closeView(null);
            // The field starts empty the next time it is opened.
            controller.clear();
            widget.onOpen(transaction);
          },
        ),
      if (results.length > _maxSearchResults)
        const _SearchNote(
          'Showing the first $_maxSearchResults matches. '
          'Refine the search to narrow it.',
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => SearchAnchor(
    searchController: _controller,
    // A floating view beside the window, as a Mac search field behaves.
    isFullScreen: false,
    viewHintText: 'Search transactions',
    viewOnClose: () => _opening = false,
    builder: (context, controller) => SizedBox(
      // The toolbar's 240 px cap; a narrower window gives the field less
      // rather than clipping a neighbour.
      width: 240,
      child: TextField(
        key: const ValueKey('toolbar-search'),
        controller: controller,
        focusNode: widget.focusNode,
        onTap: _openResults,
        // Typing without a click, as after Cmd+F, still opens the results.
        onChanged: (value) {
          if (value.isNotEmpty) _openResults();
        },
        style: const TextStyle(fontSize: 15),
        decoration: InputDecoration(
          hintText: 'Search',
          // Body at the field's own size, muted; the framework default would
          // set the hint a step larger than the text typed over it.
          hintStyle: TextStyle(fontSize: 15, color: context.palette.muted),
          prefixIcon: Icon(
            Icons.search,
            size: 18,
            color: context.palette.muted,
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 34),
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
            Text(
              formatSigned(t.amount),
              style: amountStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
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
    final sizes = _rowSizes();
    final budget = [
      for (final account in state.activeAccounts)
        if (account.type.onBudget) account,
    ];
    final tracking = [
      for (final account in state.activeAccounts)
        if (!account.type.onBudget) account,
    ];
    final archived = [
      for (final account in state.accounts)
        if (account.archived) account,
    ];
    return Container(
      key: const ValueKey('sidebar'),
      width: 240,
      decoration: BoxDecoration(
        color: context.palette.card,
        border: Border(right: BorderSide(color: context.palette.cardBorder)),
      ),
      // The rows' hover ink paints on this surface rather than behind the
      // sidebar's own fill, as the account rows inside the cards do.
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                children: [
                  Column(
                    spacing: sizes.gap,
                    children: [
                      for (final item in Section.values)
                        _SectionRow(
                          section: item,
                          badge: item.badge(state),
                          selected: item == section,
                          onTap: () => onSection(item),
                          sizes: sizes,
                        ),
                    ],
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
                      sizes: sizes,
                    ),
                  ],
                  if (tracking.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _AccountGroup(
                      title: 'Tracking accounts',
                      accounts: tracking,
                      state: state,
                      onAccount: onAccount,
                      sizes: sizes,
                    ),
                  ],
                  if (archived.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _AccountGroup(
                      title: 'Archived accounts',
                      accounts: archived,
                      state: state,
                      onAccount: onAccount,
                      sizes: sizes,
                    ),
                  ],
                  const SizedBox(height: 8),
                  _AddAccountRow(onTap: onAddAccount, sizes: sizes),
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
                style: TextStyle(fontSize: 12, color: context.palette.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The keyboard focus indicator for a sidebar row: 2 px of accent drawn over
/// the row, so it costs no layout. InkWell's own focus is a faint ink wash,
/// too weak to read as focus.
BoxDecoration? _focusRing(BuildContext context, bool focused) => focused
    ? BoxDecoration(
        border: Border.all(color: context.palette.accent, width: 2),
        borderRadius: BorderRadius.circular(8),
      )
    : null;

/// How a sidebar row sizes for the input driving the window.
typedef _RowSizes = ({bool touch, double section, double account, double gap});

/// Android ships to touch hardware, where Material asks for a 48 dp target
/// with 8 dp between neighbours; the Mac's pointer keeps the ledger's dense
/// 32–34 px rows. Width alone still picks the phone or the window, so this
/// changes only a row's target, never which layout runs.
_RowSizes _rowSizes() => defaultTargetPlatform == TargetPlatform.android
    ? (touch: true, section: 48, account: 48, gap: 8)
    : (touch: false, section: 34, account: 32, gap: 0);

/// One section in the sidebar, dark when it is the one on screen.
class _SectionRow extends StatefulWidget {
  const _SectionRow({
    required this.section,
    required this.badge,
    required this.selected,
    required this.onTap,
    required this.sizes,
  });

  final Section section;

  /// A count shown after the label, hidden at 0.
  final int badge;
  final bool selected;
  final VoidCallback onTap;
  final _RowSizes sizes;

  @override
  State<_SectionRow> createState() => _SectionRowState();
}

class _SectionRowState extends State<_SectionRow> {
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final badge = widget.badge;
    final selected = widget.selected;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: badge > 0 ? '${section.label}, $badge to review' : section.label,
      // The InkWell's own semantics are excluded, so the node a screen reader
      // lands on has to carry the tap itself.
      onTap: widget.onTap,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('section-${section.name}'),
        onTap: widget.onTap,
        onFocusChange: (focused) => setState(() => _focused = focused),
        borderRadius: BorderRadius.circular(8),
        // The selected fill alone is 1.33:1 on the card, too quiet to read as
        // selection, so the row also carries a 3 px ink rail (17.6:1 on the
        // card, 13.2:1 on its own fill). It sits over the row's own left
        // padding, so nothing shifts when the selection moves.
        child: Stack(
          children: [
            Container(
              constraints: BoxConstraints(minHeight: widget.sizes.section),
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: widget.sizes.touch ? 8 : 4,
              ),
              decoration: BoxDecoration(
                color: selected ? context.palette.selectedRow : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                spacing: 10,
                children: [
                  Icon(
                    section.icon,
                    size: 18,
                    color: selected
                        ? context.palette.ink
                        : context.palette.muted,
                  ),
                  Expanded(
                    child: Text(
                      section.label,
                      // A label that grows with the text wraps rather than
                      // being clipped by a fixed row height.
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: context.palette.ink,
                      ),
                    ),
                  ),
                  if (badge > 0)
                    Container(
                      key: ValueKey('${section.label}-badge'),
                      constraints: const BoxConstraints(
                        minWidth: 18,
                        minHeight: 18,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: context.palette.problemFill,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      // The pill grows with the text scale, so the count has
                      // to shrink to stay inside it rather than be clipped.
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
            if (selected)
              PositionedDirectional(
                start: 0,
                top: 0,
                bottom: 0,
                child: Container(
                  key: ValueKey('section-${section.name}-rail'),
                  width: 3,
                  decoration: BoxDecoration(
                    color: context.palette.ink,
                    // Follows the row's corner with the fill behind it.
                    borderRadius: const BorderRadiusDirectional.horizontal(
                      start: Radius.circular(8),
                    ),
                  ),
                ),
              ),
            // Above the rail, so a focused row's ring is never broken by it.
            if (_focused)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    foregroundDecoration: _focusRing(context, _focused),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A titled list of accounts, with the total when it is budget money.
class _AccountGroup extends StatelessWidget {
  const _AccountGroup({
    required this.title,
    required this.accounts,
    required this.state,
    required this.onAccount,
    required this.sizes,
    this.total,
  });

  final String title;
  final List<Account> accounts;
  final BudgetState state;
  final ValueChanged<Account> onAccount;
  final _RowSizes sizes;

  /// Shown on the right of the title, for budget accounts only.
  final Money? total;

  @override
  Widget build(BuildContext context) {
    final total = this.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: sizes.gap,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  // At large text the heading wraps to a second line rather
                  // than pushing the total out of the sidebar.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.88,
                    color: context.palette.muted,
                  ),
                ),
              ),
              if (total != null)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      total.format(),
                      key: const ValueKey('budget-accounts-total'),
                      // A total below zero is money owed, as a card's is.
                      style: amountStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: total.isNegative
                            ? context.palette.problemText
                            : context.palette.muted,
                      ),
                    ),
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
            sizes: sizes,
          ),
      ],
    );
  }
}

class _AccountRow extends StatefulWidget {
  const _AccountRow({
    required this.account,
    required this.balance,
    required this.problem,
    required this.onTap,
    required this.sizes,
  });

  final Account account;
  final Money balance;
  final bool problem;
  final VoidCallback onTap;
  final _RowSizes sizes;

  @override
  State<_AccountRow> createState() => _AccountRowState();
}

class _AccountRowState extends State<_AccountRow> {
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final balance = widget.balance;
    final problem = widget.problem;
    final sizes = widget.sizes;
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      // Name and signed amount in one announcement: the sign carries the
      // balance's meaning, and the colour only repeats it.
      label: '${account.name}, ${balance.formatDollars()}',
      onTap: widget.onTap,
      child: InkWell(
        key: ValueKey('account-${account.id}'),
        onTap: widget.onTap,
        onFocusChange: (focused) => setState(() => _focused = focused),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: BoxConstraints(minHeight: sizes.account),
          padding: EdgeInsets.symmetric(
            horizontal: 8,
            vertical: sizes.touch ? 8 : 4,
          ),
          foregroundDecoration: _focusRing(context, _focused),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  account.name,
                  // A name that grows wraps to a second line; a row is never
                  // a fixed height that clips it.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: context.palette.inkSoft,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                // The amount stays on one line and gives way by shrinking, so
                // a long balance never overlaps the name.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    balance.format(),
                    style: amountStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: problem
                          ? context.palette.problemText
                          : context.palette.ink,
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
}

class _AddAccountRow extends StatefulWidget {
  const _AddAccountRow({required this.onTap, required this.sizes});

  final VoidCallback onTap;
  final _RowSizes sizes;

  @override
  State<_AddAccountRow> createState() => _AddAccountRowState();
}

class _AddAccountRowState extends State<_AddAccountRow> {
  var _focused = false;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    excludeSemantics: true,
    label: 'Add account',
    onTap: widget.onTap,
    child: InkWell(
      onTap: widget.onTap,
      onFocusChange: (focused) => setState(() => _focused = focused),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: BoxConstraints(minHeight: widget.sizes.section),
        padding: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: widget.sizes.touch ? 8 : 4,
        ),
        foregroundDecoration: _focusRing(context, _focused),
        child: Row(
          spacing: 10,
          children: [
            Icon(Icons.add, size: 16, color: context.palette.accent),
            Flexible(
              child: Text(
                'Add account',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: context.palette.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
