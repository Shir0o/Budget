# Design follow-ups

The design system is documented in [DESIGN.md](../DESIGN.md); its hand-built gallery
lives in [.impeccable/design.json](../.impeccable/design.json). A final native audit
scored the desktop window and the phone surface **16/20 (Good)**, with **no P0 or P1
items** left. This file records the remaining P2/P3 work so it does not get lost.

Nothing here is a prerequisite for using the app. Each item names the file to start
in and the Impeccable command that fits it.

## P2 — next pass

1. **One owner for the month.** The window toolbar and the phone header each keep
   their own month, so crossing the 900 × 600 breakpoint can silently show a
   different month's rows. Lift the month into the shared section scope and have
   both switchers write to it. Start in `app/lib/shell.dart` and
   `app/lib/screens/budget_screen.dart`. Command: `/impeccable adapt`.
2. **Truthful window commands.** Menu items and shortcuts no-op while a pushed
   register or Settings screen is open, while the same actions work from the
   sidebar. Narrow the guard to transient (popup) routes or disable the menu
   items. Start in `app/lib/shell.dart` and `app/lib/desktop_menu.dart`. Command:
   `/impeccable harden`.
3. **Month switcher on the smallest phone.** At 320 dp and 200% text the back
   chevron is partly off-screen. Let the label break at its space or shrink the
   chevrons at that size. Start in `app/lib/widgets.dart` (`MonthSwitcher`).
   Command: `/impeccable adapt`.
4. **Budget row semantics.** A Category row announces two bare figures. Give the
   row one label covering the name, Assigned and Available, mirroring the sidebar
   account rows. Start in `app/lib/screens/budget_screen.dart`. Command:
   `/impeccable harden`.

## P3 — polish

- Toolbar budget switcher and search field are below 48 dp on Android touch;
  extend the sidebar's input-kind sizing to the toolbar (`shell.dart`).
- Predictive Back has no preview (deliberate `PopScope(canPop: false)`); either
  derive it from the live content stack or document the trade-off (`shell.dart`).
- A flow keeps the presentation it opened with when crossing the breakpoint;
  either re-present it or document that only the chrome changes (`flows.dart`).
- Search sorts every match before applying the 50-row cap; keep the index
  newest-first so typing is a scan and a take (`shell.dart`).
- `Palette.lerp` snaps at the midpoint of a theme change; interpolate the fields
  or set `themeAnimationDuration: Duration.zero` (`theme.dart`).
- The possible-transfers row still paints its ink under the card fill
  (`possible_transfer_screen.dart`).
- Accounts is a phone list stretched across the window; cap the reading column
  or add an aligned balance column (`accounts_screen.dart`).
- Type roles live in DESIGN.md but not in `ThemeData.textTheme`; tokenise them and
  settle the 1.3× large-text threshold (`theme.dart`, screens).
- Bottom-nav tabs expose "button" rather than tab roles; the budget switcher's
  label omits the open budget; the focus ring loses contrast where it crosses the
  selected rail; tag chips have no vertical `runSpacing`; a few controls still use
  `fieldBorder` as a boundary; disabled fields have no `disabledBorder`; a chosen
  search result opens the section rather than the line (`widgets.dart`,
  `shell.dart`, `budget_screen.dart`, `review_screen.dart`, `theme.dart`).
- Foldable hinge awareness is not implemented (`shell.dart`, `desktop.dart`).

## Verification baseline

- `flutter analyze` clean.
- The 91 widget tests covering the window, phone navigation, search, Review,
  Accounts, the Budget month, and theme contrast pass.
