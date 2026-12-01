import 'package:budget/app.dart';
import 'package:budget/theme.dart';
import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG relative contrast, 1:1 to 21:1.
double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final hi = first > second ? first : second;
  final lo = first > second ? second : first;
  return (hi + 0.05) / (lo + 0.05);
}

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

  const themes = {'light': Palette.light, 'night': Palette.dark};

  for (final MapEntry(key: name, value: palette) in themes.entries) {
    final brightness = name == 'light' ? Brightness.light : Brightness.dark;
    final scheme = buildTheme(palette, brightness).colorScheme;

    test('$name: the framework surfaces resolve to Palette roles', () {
      expect(scheme.brightness, brightness);
      expect(scheme.primary, palette.accent);
      expect(scheme.onPrimary, palette.onAccent);
      // A dialog's default icon reads secondary; it must not be baseline
      // lavender.
      expect(scheme.secondary, palette.accent);
      expect(scheme.onSecondary, palette.onAccent);
      expect(scheme.error, palette.problemText);
      expect(scheme.onError, palette.card);
      expect(scheme.surface, palette.card);
      expect(scheme.onSurface, palette.ink);
      expect(scheme.onSurfaceVariant, palette.muted);
      expect(scheme.surfaceContainerLowest, palette.background);
      expect(scheme.surfaceContainerLow, palette.card);
      expect(scheme.surfaceContainer, palette.zeroPill);
      expect(scheme.surfaceContainerHigh, palette.card);
      expect(scheme.surfaceContainerHighest, palette.summary);
      expect(scheme.outline, palette.outline);
      expect(scheme.outlineVariant, palette.fieldBorder);
      expect(scheme.surfaceTint, palette.accent);
      expect(scheme.inverseSurface, palette.hero);
      expect(scheme.onInverseSurface, palette.onHero);
      expect(scheme.inversePrimary, palette.heroAccent);
    });

    test('$name: text keeps 4.5:1', () {
      final Map<String, (Color, Color)> pairs = {
        'ink on card': (palette.ink, palette.card),
        'ink on canvas': (palette.ink, palette.background),
        'ink on a menu': (palette.ink, palette.zeroPill),
        'ink on a selected row': (palette.ink, palette.selectedRow),
        'soft ink on card': (palette.inkSoft, palette.card),
        'muted on card': (palette.muted, palette.card),
        'muted on canvas': (palette.muted, palette.background),
        'muted on a menu': (palette.muted, palette.zeroPill),
        'muted on a selected row': (palette.muted, palette.selectedRow),
        'on accent': (palette.onAccent, palette.accent),
        'problem on card': (palette.problemText, palette.card),
        'problem on its pill': (palette.problemText, palette.problemPill),
        'badge count on problemFill': (palette.card, palette.problemFill),
        'positive on its pill': (palette.positiveText, palette.positivePill),
        'MCP on its pill': (palette.mcpText, palette.mcpPill),
        'bank on its pill': (palette.bankText, palette.bankPill),
        'on hero': (palette.onHero, palette.hero),
        'hero label on hero': (palette.heroLabel, palette.hero),
        'disabled text on its fill': (
          palette.disabledText,
          palette.disabledFill,
        ),
        'warm hint on card': (palette.warmText, palette.card),
      };
      for (final MapEntry(key: label, value: (fg, bg)) in pairs.entries) {
        expect(
          _contrast(fg, bg),
          greaterThanOrEqualTo(4.5),
          reason: '$name: $label',
        );
      }
    });

    test('$name: controls and focus keep 3:1', () {
      final Map<String, (Color, Color)> pairs = {
        'focus ring on card': (palette.accent, palette.card),
        'focus ring on canvas': (palette.accent, palette.background),
        'focus ring on a menu': (palette.accent, palette.zeroPill),
        'focus ring on a selected row': (palette.accent, palette.selectedRow),
        'search-view divider on card': (palette.outline, palette.card),
        'snackbar action on hero': (palette.heroAccent, palette.hero),
      };
      for (final MapEntry(key: label, value: (fg, bg)) in pairs.entries) {
        expect(
          _contrast(fg, bg),
          greaterThanOrEqualTo(3),
          reason: '$name: $label',
        );
      }
    });

    test('$name: boundaries, disabled buttons and the tab cue read', () {
      final Map<String, (Color, Color, double)> pairs = {
        'enabled field border on card': (palette.outline, palette.card, 3),
        'selected phone tab on its pill': (
          palette.positiveText,
          palette.positivePill,
          3,
        ),
        'selected phone tab on card': (palette.positiveText, palette.card, 3),
        'disabled text on its fill': (
          palette.disabledText,
          palette.disabledFill,
          4.5,
        ),
      };
      for (final MapEntry(key: label, value: (fg, bg, minimum))
          in pairs.entries) {
        expect(
          _contrast(fg, bg),
          greaterThanOrEqualTo(minimum),
          reason: '$name: $label',
        );
      }
    });

    test('$name: the theme maps boundaries and disabled states', () {
      final theme = buildTheme(palette, brightness);
      const disabled = {WidgetState.disabled};
      final disabledFill = theme.filledButtonTheme.style!.backgroundColor!
          .resolve(disabled);
      final disabledText = theme.filledButtonTheme.style!.foregroundColor!
          .resolve(disabled);
      expect(disabledFill, palette.disabledFill);
      expect(disabledText, palette.disabledText);
      // A caller that only overrides the enabled colours (a form header's
      // Save) resolves null when disabled, so the theme's pair takes over.
      final saveStyle = FilledButton.styleFrom(
        backgroundColor: palette.ink,
        foregroundColor: palette.background,
      );
      expect(saveStyle.backgroundColor!.resolve(disabled), isNull);
      expect(saveStyle.foregroundColor!.resolve(disabled), isNull);
      expect(
        theme.outlinedButtonTheme.style!.foregroundColor!.resolve(disabled),
        palette.disabledText,
      );
      expect(
        theme.textButtonTheme.style!.foregroundColor!.resolve(disabled),
        palette.disabledText,
      );
      final field = theme.inputDecorationTheme.enabledBorder;
      expect(field, isA<OutlineInputBorder>());
      expect((field! as OutlineInputBorder).borderSide.color, palette.outline);
      expect(theme.dividerColor, palette.divider);
      expect(theme.dividerTheme.color, palette.divider);
    });
  }

  test('problemFill is the documented Review badge fill', () {
    expect(Palette.light.problemFill, const Color(0xFF8F3F09));
    expect(Palette.dark.problemFill, const Color(0xFFF4B183));
  });

  test('selectedRow is a stronger step than zeroPill', () {
    for (final palette in [Palette.light, Palette.dark]) {
      expect(
        _contrast(palette.selectedRow, palette.card),
        greaterThan(_contrast(palette.zeroPill, palette.card)),
      );
      expect(
        _contrast(palette.ink, palette.selectedRow),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
}
