import 'dart:convert';

import 'package:budget/app.dart';
import 'package:budget/platform_services.dart';
import 'package:budget/services.dart';
import 'package:budget/widgets.dart';
import 'package:budget/budget_library.dart';
import 'package:budget_mcp/budget_mcp.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A synthetic budget: Home, with a checking account that starts at 4,210.55.
(BudgetEngine, InMemoryEventLog) _home() {
  final log = InMemoryEventLog();
  final engine = BudgetEngine(
    log: log,
    deviceId: 'test-device',
    actor: Actor.userAndroid,
  );
  engine.execute(const CreateBudget(name: 'Home'));
  engine.execute(
    AddAccount(
      name: 'Checking',
      type: AccountType.checking,
      startingBalance: const Money(421055),
      asOf: CivilDate(2026, 11, 1),
    ),
  );
  return (engine, log);
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Settings'));
  await tester.pumpAndSettle();
}

Future<void> _openExport(WidgetTester tester) async {
  await _openSettings(tester);
  await tester.ensureVisible(find.text('Export & backup'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Export & backup'));
  await tester.pumpAndSettle();
}

Future<void> _openAppLock(WidgetTester tester) async {
  await _openSettings(tester);
  await tester.ensureVisible(find.text('App lock'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('App lock'));
  await tester.pumpAndSettle();
}

InMemoryFileSaver _saver(AppServices services) =>
    services.saver as InMemoryFileSaver;

FakeAuthenticator _auth(AppServices services) =>
    services.authenticator as FakeAuthenticator;

void main() {
  group('Settings', () {
    testWidgets('opens from the Budget screen and lists what exists today', (
      tester,
    ) async {
      final (engine, _) = _home();
      await tester.pumpWidget(BudgetApp(engine: engine));
      await _openSettings(tester);

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Export & backup'), findsOneWidget);
      expect(find.text('App lock'), findsOneWidget);
      // App lock, Encrypted sync and AI apps (MCP) are all off on a fresh
      // install.
      expect(find.text('Off'), findsNWidgets(3));
      expect(find.text('Category priority'), findsOneWidget);
      expect(find.text('Scheduled transactions'), findsOneWidget);
      expect(find.text('Forecast'), findsOneWidget);
      expect(find.text('Business tags'), findsOneWidget);
      expect(find.text('Business report'), findsOneWidget);
      expect(find.text('Bank sync'), findsOneWidget);
      expect(find.text('SimpleFIN'), findsOneWidget);
      expect(find.text('Encrypted sync'), findsOneWidget);
      expect(find.text('AI apps (MCP)'), findsOneWidget);
      expect(find.text('Import from Actual'), findsOneWidget);
      expect(find.text('Import & compare'), findsOneWidget);
    });
  });

  group('Delete all local data', () {
    testWidgets('asks first, clears the device and returns to Welcome', (
      tester,
    ) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      final library = BudgetLibrary.single(engine, prefs: services.prefs);
      final id = engine.state.budget!.id;
      await services.keys.keyFor(id);
      await services.mcp!.write([
        McpBudget(id: id, name: 'Home', store: 'x', book: McpBook.off),
      ]);
      await tester.pumpWidget(BudgetApp(library: library, services: services));
      await _openSettings(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -900));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Delete all local data'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete all local data'));
      await tester.pumpAndSettle();
      expect(find.text('Delete all local data?'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('delete-local-data-confirm')));
      await tester.pumpAndSettle();

      expect(find.text('Give every dollar a job'), findsOneWidget);
      expect(await services.keys.existingKey(id), isNull);
      expect(await services.mcp!.read(), isEmpty);
      expect(await services.driveSignIn.account(), isNull);
    });
  });

  group('Join a device', () {
    testWidgets('its note qualifies the Cloud MCP Worker key copy', (
      tester,
    ) async {
      final (engine, _) = _home();
      await tester.pumpWidget(BudgetApp(engine: engine));
      await _openSettings(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Join a device’s budget'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Join a device’s budget'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Cloud MCP Worker'), findsWidgets);
    });
  });

  group('Export & backup', () {
    testWidgets('saves the transactions CSV from the core', (tester) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openExport(tester);

      await tester.tap(find.byKey(const ValueKey('export-transactions')));
      await tester.pumpAndSettle();

      final file = _saver(services).saved.entries.single;
      expect(file.key, startsWith('budget-transactions-'));
      expect(file.key, endsWith('.csv'));
      expect(utf8.decode(file.value), transactionsCsv(engine.state));
      expect(find.text('Saved ${file.key}'), findsOneWidget);
    });

    testWidgets('saves the assignments CSV and the JSON state', (tester) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openExport(tester);

      await tester.tap(find.byKey(const ValueKey('export-assignments')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('export-json')));
      await tester.pumpAndSettle();

      final saved = _saver(services).saved;
      final csv = saved.keys.singleWhere((n) => n.contains('assignments'));
      final json = saved.keys.singleWhere((n) => n.endsWith('.json'));
      expect(utf8.decode(saved[csv]!), assignmentsCsv(engine.state));
      expect(
        utf8.decode(saved[json]!),
        stateJson(engine.state, month: thisMonth()),
      );
    });

    testWidgets('seals the backup with the Budget Key, kept out of the log', (
      tester,
    ) async {
      final (engine, log) = _home();
      final services = AppServices.inMemory();
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openExport(tester);
      expect(find.text('No backup yet'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('export-backup')));
      await tester.pumpAndSettle();

      final file = _saver(services).saved.entries.single;
      expect(file.key, endsWith('.budgetbackup'));

      // Only the budget's own key opens it, and it restores every Event.
      final key = await services.keys.keyFor(engine.state.budget!.id);
      final restored = await Backup.open(file.value, key);
      expect(
        restored.map((e) => e.toJson()),
        engine.events.map((e) => e.toJson()),
      );
      await expectLater(
        Backup.open(file.value, BudgetKey.generate()),
        throwsA(isA<BackupException>()),
      );

      // The key never entered the Event log.
      final logText = jsonEncode([for (final e in log.readAll()) e.toJson()]);
      expect(logText, isNot(contains(key.toHex())));

      // The screen and the saved date both note the backup.
      expect(find.textContaining('Last backup: '), findsOneWidget);
      expect(await services.prefs.readLastBackup(), isNotNull);
    });

    testWidgets('backing out of the file dialog is not a backup', (
      tester,
    ) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      _saver(services).accepts = false;
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openExport(tester);

      await tester.tap(find.byKey(const ValueKey('export-backup')));
      await tester.pumpAndSettle();

      expect(find.text('No backup yet'), findsOneWidget);
      expect(await services.prefs.readLastBackup(), isNull);
    });
  });

  group('Recovery phrase', () {
    testWidgets('viewing it with no key does not create one', (tester) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openSettings(tester);

      await tester.drag(find.byType(ListView).last, const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recovery phrase'));
      // The note is a SnackBar; settling would wait for it to time out.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('No recovery phrase yet'), findsOneWidget);
      expect(await services.keys.existingKey(engine.state.budget!.id), isNull);
    });
  });

  group('User actor', () {
    test('Mac edits are not recorded as Android', () {
      expect(userActorFor('macos'), Actor.userMac);
      expect(userActorFor('android'), Actor.userAndroid);
    });
  });

  group('App lock', () {
    testWidgets('is off by default and the app opens straight in', (
      tester,
    ) async {
      final (engine, _) = _home();
      await tester.pumpWidget(BudgetApp(engine: engine));

      expect(find.text('Budget is locked'), findsNothing);
      expect(find.text('READY TO ASSIGN'), findsOneWidget);
    });

    testWidgets('turns on after the phone confirms it is you', (tester) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openAppLock(tester);

      await tester.tap(find.byKey(const ValueKey('app-lock-switch')));
      await tester.pumpAndSettle();

      // The screen lock counts as well as the fingerprint.
      expect(_auth(services).calls, [false]);
      expect(services.appLockEnabled.value, isTrue);
      expect(await services.prefs.readAppLockEnabled(), isTrue);
      // Turning it on doesn't lock the app you are using.
      expect(find.text('Budget is locked'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('On'), findsOneWidget);
    });

    testWidgets('stays off if the check fails', (tester) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      _auth(services).succeeds = false;
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openAppLock(tester);

      await tester.tap(find.byKey(const ValueKey('app-lock-switch')));
      await tester.pumpAndSettle();

      expect(services.appLockEnabled.value, isFalse);
      expect(await services.prefs.readAppLockEnabled(), isFalse);
    });

    testWidgets('asks to set up a screen lock when the phone has none', (
      tester,
    ) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      _auth(services).supported = false;
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openAppLock(tester);

      await tester.tap(find.byKey(const ValueKey('app-lock-switch')));
      await tester.pumpAndSettle();

      expect(services.appLockEnabled.value, isFalse);
      expect(
        find.textContaining('Set up a fingerprint or screen lock'),
        findsOneWidget,
      );
    });

    testWidgets('launches locked and unlocks with the fingerprint', (
      tester,
    ) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory()..appLockEnabled.value = true;
      final auth = _auth(services)..succeeds = false;
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await tester.pumpAndSettle();

      // The budget is covered, not shown behind the lock.
      expect(find.text('Budget is locked'), findsOneWidget);
      expect(find.text('READY TO ASSIGN'), findsNothing);

      auth.succeeds = true;
      await tester.tap(find.byIcon(Icons.fingerprint));
      await tester.pumpAndSettle();

      expect(auth.calls.last, isTrue); // fingerprint only
      expect(find.text('Budget is locked'), findsNothing);
      expect(find.text('READY TO ASSIGN'), findsOneWidget);
    });

    testWidgets('"Use screen lock" accepts the phone\'s screen lock', (
      tester,
    ) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory()..appLockEnabled.value = true;
      final auth = _auth(services)..succeeds = false;
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await tester.pumpAndSettle();

      auth.succeeds = true;
      await tester.tap(find.text('Use screen lock'));
      await tester.pumpAndSettle();

      expect(auth.calls.last, isFalse);
      expect(find.text('READY TO ASSIGN'), findsOneWidget);
    });

    testWidgets('changes how long it stays unlocked after leaving the app', (
      tester,
    ) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await _openAppLock(tester);

      expect(find.text('5 minutes'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lock-timeout')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 minutes'));
      await tester.pumpAndSettle();

      expect(services.lockTimeoutMinutes.value, 15);
      expect(await services.prefs.readLockTimeoutMinutes(), 15);
      expect(find.text('15 minutes'), findsOneWidget);
    });

    testWidgets('locks after the chosen time away, not before', (tester) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory()..appLockEnabled.value = true;
      final auth = _auth(services)..succeeds = true;

      // A long grace period: leaving and returning changes nothing.
      await services.setLockTimeout(60);
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      await tester.pumpAndSettle();
      expect(find.text('Budget is locked'), findsNothing);
      auth.calls.clear(); // The launch unlock is done.

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(find.text('Budget is locked'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Budget is locked'), findsNothing);
      expect(auth.calls, isEmpty);

      // Immediately: the next return asks for the phone's check.
      auth.succeeds = false;
      await services.setLockTimeout(0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Budget is locked'), findsOneWidget);

      auth.succeeds = true;
      await tester.tap(find.text('Use screen lock'));
      await tester.pumpAndSettle();
      expect(find.text('Budget is locked'), findsNothing);
    });

    testWidgets('does not lock while the file dialog is open', (tester) async {
      final (engine, _) = _home();
      final services = AppServices.inMemory();
      await services.setLockTimeout(0);
      await tester.pumpWidget(BudgetApp(engine: engine, services: services));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      services.appLockEnabled.value = true;

      await services.keepUnlocked(() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      });

      expect(find.text('Budget is locked'), findsNothing);
    });
  });
}
