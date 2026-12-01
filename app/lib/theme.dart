import 'package:flutter/material.dart';

/// The app's colors: [light] is the "original" canvas style, [dark] is true
/// black with a blue accent. Widgets read the one for the current theme with
/// `context.palette`.
@immutable
final class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.background,
    required this.card,
    required this.cardBorder,
    required this.divider,
    required this.fieldBorder,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.problemText,
    required this.problemFill,
    required this.hero,
    required this.onHero,
    required this.heroLabel,
    required this.problemOnDark,
    required this.onDarkAccent,
    required this.positivePill,
    required this.positiveText,
    required this.zeroPill,
    required this.problemPill,
    required this.mcpPill,
    required this.mcpText,
    required this.bankPill,
    required this.bankText,
    required this.problemBorder,
    required this.summary,
    required this.heroAccent,
    required this.onHeroAccent,
    required this.subtle,
    required this.selectedRow,
    required this.outline,
    required this.warmText,
    required this.problemOutline,
    required this.disabledFill,
    required this.disabledText,
  });

  static const light = Palette(
    background: Color(0xFFF2F3F0),
    card: Color(0xFFFFFFFF),
    cardBorder: Color(0xFFE1E3DE),
    divider: Color(0xFFEEF0EC),
    fieldBorder: Color(0xFFC9CDC6),
    ink: Color(0xFF17191B),
    inkSoft: Color(0xFF3E4348),
    muted: Color(0xFF5B6066),
    accent: Color(0xFF0A6B5C),
    onAccent: Color(0xFFFFFFFF),
    problemText: Color(0xFF8F3F09),
    problemFill: Color(0xFF8F3F09),
    hero: Color(0xFF17191B),
    onHero: Color(0xFFF2F3F0),
    heroLabel: Color(0xFFB9BEB8),
    problemOnDark: Color(0xFFF4B183),
    onDarkAccent: Color(0xFF7FD4C1),
    positivePill: Color(0xFFDDEFEA),
    positiveText: Color(0xFF0A5A4D),
    zeroPill: Color(0xFFECEDEA),
    problemPill: Color(0xFFFBE8DA),
    mcpPill: Color(0xFFE6E1F5),
    mcpText: Color(0xFF4B3A99),
    bankPill: Color(0xFFE3EBF7),
    bankText: Color(0xFF24508F),
    problemBorder: Color(0xFFF3D3BC),
    summary: Color(0xFFE7E9E4),
    heroAccent: Color(0xFF7FD4C1),
    onHeroAccent: Color(0xFF0B2B25),
    subtle: Color(0xFFF7F8F5),
    selectedRow: Color(0xFFDDE0DA),
    outline: Color(0xFF8C928A),
    warmText: Color(0xFF5B4A3E),
    problemOutline: Color(0xFFA84B0C),
    disabledFill: Color(0xFFD5D8D2),
    disabledText: Color(0xFF4A4F54),
  );

  static const dark = Palette(
    background: Color(0xFF000000),
    card: Color(0xFF111214),
    cardBorder: Color(0xFF1F2226),
    divider: Color(0xFF1A1C1F),
    fieldBorder: Color(0xFF33373C),
    ink: Color(0xFFECEEEA),
    inkSoft: Color(0xFFC4C8C3),
    muted: Color(0xFF9AA09B),
    accent: Color(0xFF6CB4FF),
    onAccent: Color(0xFF031A33),
    problemText: Color(0xFFF4B183),
    problemFill: Color(0xFFF4B183),
    hero: Color(0xFF0A1626),
    onHero: Color(0xFFECEEEA),
    heroLabel: Color(0xFF9DB3CC),
    problemOnDark: Color(0xFFF4B183),
    onDarkAccent: Color(0xFF6CB4FF),
    positivePill: Color(0xFF0D2340),
    positiveText: Color(0xFF8CC4FF),
    zeroPill: Color(0xFF1C1E21),
    problemPill: Color(0xFF3A2416),
    mcpPill: Color(0xFF241E3D),
    mcpText: Color(0xFFC7B8F5),
    bankPill: Color(0xFF0F1E33),
    bankText: Color(0xFF8CB8F2),
    problemBorder: Color(0xFF5A3820),
    summary: Color(0xFF1A1C1F),
    heroAccent: Color(0xFF6CB4FF),
    onHeroAccent: Color(0xFF031A33),
    subtle: Color(0xFF0A0A0B),
    selectedRow: Color(0xFF292D32),
    outline: Color(0xFF6B716C),
    warmText: Color(0xFFD9C2AE),
    problemOutline: Color(0xFFC07A4A),
    disabledFill: Color(0xFF1C1E21),
    disabledText: Color(0xFF8A908B),
  );

  final Color background;
  final Color card;
  final Color cardBorder;
  final Color divider;
  final Color fieldBorder;
  final Color ink;
  final Color inkSoft;
  final Color muted;

  /// The brand color: teal in light, blue in dark.
  final Color accent;

  /// Text and icons on [accent].
  final Color onAccent;

  /// Problem orange as text, and the [error] the framework draws.
  final Color problemText;

  /// Problem orange as a fill: the Review count badge, whose text is [card].
  /// Kept apart from [problemText] so a text role is never used as a surface.
  final Color problemFill;

  /// The hero card behind Ready to Assign and the Go back to a date bar.
  final Color hero;

  /// Text on [hero].
  final Color onHero;
  final Color heroLabel;

  /// A light orange that reads on [hero], for problems on the hero card.
  final Color problemOnDark;

  /// A light accent that reads on [hero], for the Go back to a date bar.
  final Color onDarkAccent;

  /// Available pills: positive, zero and negative.
  final Color positivePill;
  final Color positiveText;
  final Color zeroPill;
  final Color problemPill;

  /// Actor badges in Change History. Each also has its own icon.
  final Color mcpPill;
  final Color mcpText;
  final Color bankPill;
  final Color bankText;

  /// The border of the orange "depends on" box on Revert conflicts.
  final Color problemBorder;

  /// The grey "after" summary card on Move money.
  final Color summary;

  /// The light accent on the hero card: the Assign button and the
  /// "after this batch" amount.
  final Color heroAccent;
  final Color onHeroAccent;

  /// A faint fill for quiet rows and chips.
  final Color subtle;

  /// The selected sidebar row: one quiet step between [zeroPill] and
  /// [fieldBorder], so selection reads as selection without becoming a second
  /// accent. Text on it stays [ink].
  final Color selectedRow;

  /// Enabled field borders, drag handles and chip outlines. It is the one
  /// neutral boundary that clears 3:1 on [card] in both themes.
  final Color outline;

  /// Brown hint text under the Assign batch.
  final Color warmText;

  /// The border of orange outlined buttons.
  final Color problemOutline;

  /// Disabled filled buttons.
  final Color disabledFill;

  /// Text on [disabledFill].
  final Color disabledText;

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

extension PaletteOf on BuildContext {
  /// The [Palette] of the current theme ([Palette.light] when none is set).
  Palette get palette => Theme.of(this).extension<Palette>() ?? Palette.light;
}

const sansFamily = 'IBMPlexSans';
const monoFamily = 'IBMPlexMono';

/// IBM Plex Mono with tabular figures, for amounts.
TextStyle amountStyle({
  double fontSize = 15,
  FontWeight fontWeight = FontWeight.w400,
  Color? color,
}) => TextStyle(
  fontFamily: monoFamily,
  fontFeatures: const [FontFeature.tabularFigures()],
  fontSize: fontSize,
  fontWeight: fontWeight,
  color: color,
);

/// The Material colour roles the framework's own surfaces read. The app draws
/// its custom surfaces from [Palette] directly; menus, search, dialogs, date
/// pickers, bottom sheets and snackbars are Material's. Every role they read is
/// mapped here, so none falls back to Material's default lavender.
ColorScheme _colorScheme(Palette palette, Brightness brightness) {
  final base = brightness == Brightness.dark
      ? ColorScheme.dark()
      : ColorScheme.light();
  return base.copyWith(
    primary: palette.accent,
    onPrimary: palette.onAccent,
    // A dialog's default icon is [secondary]; the app has one accent, so the
    // secondary role is that accent rather than a second hue.
    secondary: palette.accent,
    onSecondary: palette.onAccent,
    error: palette.problemText,
    onError: palette.card,
    surface: palette.card,
    onSurface: palette.ink,
    // Menu icons, search hints and a date picker's header.
    onSurfaceVariant: palette.muted,
    // The page recess, a bottom sheet, a menu, a search view, a filled field.
    surfaceContainerLowest: palette.background,
    surfaceContainerLow: palette.card,
    surfaceContainer: palette.zeroPill,
    surfaceContainerHigh: palette.card,
    surfaceContainerHighest: palette.summary,
    // Search-view divider and framework hairlines.
    outline: palette.outline,
    outlineVariant: palette.fieldBorder,
    // Every framework surface above draws its tint transparent; the role is
    // still the accent, as Material defines it.
    surfaceTint: palette.accent,
    // A snackbar is the app's inverted surface, as the hero card is.
    inverseSurface: palette.hero,
    onInverseSurface: palette.onHero,
    inversePrimary: palette.heroAccent,
    // secondaryContainer and tertiary* are left at Material's tinted defaults
    // on purpose: no widget the app builds reads them (its filled buttons,
    // chips and segmented controls are drawn from [Palette]), and mapping a
    // role nothing reads would invent colour.
  );
}

ThemeData buildTheme(Palette palette, Brightness brightness) {
  const pill = StadiumBorder();
  const buttonText = TextStyle(
    fontFamily: sansFamily,
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );
  OutlineInputBorder fieldBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: color),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    extensions: [palette],
    fontFamily: sansFamily,
    scaffoldBackgroundColor: palette.background,
    // The app's Rule role, so a framework separator is the same hairline as
    // the 1 px rules inside a card.
    dividerColor: palette.divider,
    dividerTheme: DividerThemeData(color: palette.divider),
    colorScheme: _colorScheme(palette, brightness),
    textTheme: ThemeData(brightness: brightness).textTheme.apply(
      fontFamily: sansFamily,
      bodyColor: palette.ink,
      displayColor: palette.ink,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        // The documented disabled pair, not Material's 38% wash: a caller that
        // overrides only the enabled colours still inherits it, so a form
        // header's Save stays readable when it is disabled.
        disabledBackgroundColor: palette.disabledFill,
        disabledForegroundColor: palette.disabledText,
        minimumSize: const Size.fromHeight(48),
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: palette.card,
        foregroundColor: palette.ink,
        disabledForegroundColor: palette.disabledText,
        minimumSize: const Size.fromHeight(48),
        // A control boundary, so it takes [outline] rather than the inner
        // rule's [fieldBorder].
        side: BorderSide(color: palette.outline),
        shape: pill,
        textStyle: buttonText.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        // Text buttons have no fill, so only the label is remapped; the
        // framework's default disabled state is an opacity wash.
        disabledForegroundColor: palette.disabledText,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.card,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      // A boundary has to read as a boundary: [fieldBorder] is 1.6:1 on card,
      // [outline] is 3.2:1 light and 3.8:1 night. [fieldBorder] stays for
      // inner rules such as a chip's edge.
      enabledBorder: fieldBorder(palette.outline),
      focusedBorder: fieldBorder(palette.accent),
      errorBorder: fieldBorder(palette.problemText),
      focusedErrorBorder: fieldBorder(palette.problemText),
      errorStyle: TextStyle(color: palette.problemText, fontSize: 12),
    ),
  );
}
