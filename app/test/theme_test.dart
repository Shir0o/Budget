import 'package:budget/app.dart';
import 'package:budget/theme.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<Palette> paletteFor(WidgetTester tester, Brightness brightness) async {
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final engine = BudgetEngine(
      log: InMemoryEventLog(),
      deviceId: 'test-device',
      actor: Actor.userAndroid,
    );
    engine.execute(const CreateBudget(name: 'Home'));
    await tester.pumpWidget(BudgetApp(engine: engine));
    await tester.pumpAndSettle();
    return tester.element(find.byType(Scaffold).first).palette;
  }

  testWidgets('follows the system into dark mode', (tester) async {
    expect(await paletteFor(tester, Brightness.dark), Palette.dark);
  });

  testWidgets('stays light when the system is light', (tester) async {
    expect(await paletteFor(tester, Brightness.light), Palette.light);
  });
}
