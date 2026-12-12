import 'dart:typed_data';

import 'package:budget/budget_library.dart';
import 'package:budget/screens/restore_backup_screen.dart';
import 'package:budget/services.dart';
import 'package:budget/theme.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<(Uint8List, RecoveryPhrase, String)> _backup() async {
  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'source-device',
    actor: Actor.userAndroid,
  );
  engine.execute(const CreateBudget(name: 'Home'));
  engine.execute(
    AddAccount(
      name: 'Checking',
      type: AccountType.checking,
      startingBalance: const Money(12000),
      asOf: CivilDate(2026, 11, 1),
    ),
  );
  final key = BudgetKey.generate();
  final bytes = await Backup.seal(engine.events, key);
  final phrase = await RecoveryPhrase.of(key);
  return (bytes, phrase, engine.state.budget!.id);
}

Future<BudgetLibrary> _emptyLibrary() async {
  final services = AppServices.inMemory();
  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'empty-device',
    actor: Actor.userAndroid,
  );
  return BudgetLibrary.single(engine, prefs: services.prefs);
}

Widget _app({required BudgetLibrary library, required AppServices services}) =>
    MaterialApp(
      theme: buildTheme(Palette.light, Brightness.light),
      builder: (context, child) => BudgetLibraryScope(
        library: library,
        child: AppServicesScope(services: services, child: child!),
      ),
      home: RestoreBackupScreen(services: services),
    );

void main() {
  testWidgets('restores a sealed backup into an empty library', (tester) async {
    final (bytes, phrase, budgetId) = await _backup();
    final library = await _emptyLibrary();
    final services = AppServices.inMemory();
    (services.loader as InMemoryFileLoader).next = bytes;

    await tester.pumpWidget(_app(library: library, services: services));
    await tester.tap(find.byKey(const ValueKey('restore-pick-file')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('restore-phrase')),
      phrase.text,
    );
    await tester.tap(find.byKey(const ValueKey('restore-submit')));
    await tester.pumpAndSettle();

    expect(library.entries.map((entry) => entry.id), contains(budgetId));
    expect(library.current.state.budget?.name, 'Home');
    expect(library.current.state.accounts.single.name, 'Checking');
  });

  testWidgets('a wrong recovery phrase leaves the library untouched', (
    tester,
  ) async {
    final (bytes, phrase, _) = await _backup();
    final library = await _emptyLibrary();
    final services = AppServices.inMemory();
    (services.loader as InMemoryFileLoader).next = bytes;

    await tester.pumpWidget(_app(library: library, services: services));
    await tester.tap(find.byKey(const ValueKey('restore-pick-file')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('restore-phrase')),
      [
        for (final word in phrase.words)
          word == 'abandon' ? 'ability' : 'abandon',
      ].join(' '),
    );
    await tester.tap(find.byKey(const ValueKey('restore-submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('restore-error')), findsOneWidget);
    expect(library.entries, isEmpty);
  });

  testWidgets('an invalid archive is rejected', (tester) async {
    final library = await _emptyLibrary();
    final services = AppServices.inMemory();
    (services.loader as InMemoryFileLoader).next = Uint8List.fromList(
      List<int>.filled(64, 7),
    );

    await tester.pumpWidget(_app(library: library, services: services));
    await tester.tap(find.byKey(const ValueKey('restore-pick-file')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('restore-phrase')),
      List<String>.filled(24, 'abandon').join(' '),
    );
    await tester.tap(find.byKey(const ValueKey('restore-submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('restore-error')), findsOneWidget);
    expect(library.entries, isEmpty);
  });
}
