import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import 'screens/accounts_screen.dart';
import 'screens/assets_screen.dart';
import 'screens/budget_screen.dart';
import 'screens/business_report_screen.dart';
import 'screens/forecast_screen.dart';
import 'screens/history_screen.dart';
import 'screens/review_screen.dart';
import 'services.dart';
import 'theme.dart';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// `Nov 1, 2026`
String formatDate(CivilDate date) =>
    '${_months[date.month - 1]} ${date.day}, ${date.year}';

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// `Nov 14`
String formatDay(CivilDate date) => '${_months[date.month - 1]} ${date.day}';

/// `4:12 PM`
String formatTime(DateTime time) {
  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${time.hour < 12 ? 'AM' : 'PM'}';
}

/// `Nov 2026`
String formatMonth(CalendarMonth month) =>
    '${_months[month.month - 1]} ${month.year}';

/// `November`
String monthName(CalendarMonth month) => _monthNames[month.month - 1];

CivilDate today() => CivilDate.fromDateTime(DateTime.now());

CalendarMonth thisMonth() => CalendarMonth.of(today());

/// The five account types as the app shows them (ticket 07), shared by Add
/// account, the import comparison and the account type editor.
const accountTypeLabels = <AccountType, String>{
  AccountType.checking: 'Checking',
  AccountType.savings: 'Savings',
  AccountType.cash: 'Cash',
  AccountType.creditCard: 'Credit card',
  AccountType.tracking: 'Tracking',
};

/// A Category's Available as a pill: teal above zero, grey at zero and
/// orange when overspent.
class AvailablePill extends StatelessWidget {
  const AvailablePill(this.amount, {super.key});

  final Money amount;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = amount.isNegative
        ? (context.palette.problemPill, context.palette.problemText)
        : amount.isPositive
        ? (context.palette.positivePill, context.palette.positiveText)
        : (context.palette.zeroPill, context.palette.inkSoft);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          amount.format(),
          style: amountStyle(
            fontSize: 13,
            fontWeight: amount.isNegative ? FontWeight.w600 : FontWeight.w500,
            color: foreground,
          ),
        ),
      ),
    );
  }
}

/// What the desktop window's toolbar shows and changes, for the screens in its
/// content area: the month, and the budget state the window last saw. Its
/// presence also says the window itself carries the budget name, the month
/// switcher and Settings, so a screen doesn't repeat them. Absent on a phone,
/// where each screen keeps its own month.
class DesktopWindowScope extends InheritedWidget {
  const DesktopWindowScope({
    super.key,
    required this.month,
    required this.onMonthChanged,
    required this.state,
    required super.child,
  });

  final CalendarMonth month;
  final ValueChanged<CalendarMonth> onMonthChanged;

  /// The state the window last replayed. A new one means an Event changed the
  /// budget, so a section opened by the window (the Budget month after a
  /// sheet saved, say) rebuilds with the new numbers.
  final BudgetState state;

  static DesktopWindowScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopWindowScope>();

  @override
  bool updateShouldNotify(DesktopWindowScope old) =>
      month != old.month ||
      !identical(state, old.state) ||
      onMonthChanged != old.onMonthChanged;
}

/// One section of the app. The phone's bottom navigation shows the four with
/// [inBottomNav]; the desktop sidebar (ticket 61) reads the same model and
/// lists the accounts below it, so the two layouts can't drift apart.
enum Section {
  budget('Budget', Icons.table_chart_outlined, inBottomNav: true),
  review('Review', Icons.check, inBottomNav: true),
  accounts('Accounts', Icons.account_balance_outlined, inBottomNav: true),
  history('History', Icons.schedule, inBottomNav: true),
  assets('Assets', Icons.inventory_2_outlined),
  forecast('Forecast', Icons.show_chart),
  businessReport('Business report', Icons.receipt_long_outlined);

  const Section(this.label, this.icon, {this.inBottomNav = false});

  final String label;
  final IconData icon;
  final bool inBottomNav;

  /// The count shown on the section's icon, hidden at 0. Review shows how many
  /// lines still need Review.
  int badge(BudgetState state) => switch (this) {
    Section.review => state.reviewQueue.length,
    _ => 0,
  };

  /// This section's screen. On a phone each screen carries the bottom
  /// navigation itself.
  Widget screen(BudgetEngine engine, AppServices services) => switch (this) {
    Section.budget => BudgetScreen(engine: engine),
    Section.review => ReviewScreen(engine: engine),
    Section.accounts => AccountsScreen(engine: engine),
    Section.history => HistoryScreen(engine: engine),
    Section.assets => AssetsScreen(engine: engine),
    Section.forecast => ForecastScreen(engine: engine),
    Section.businessReport => BusinessReportScreen(
      engine: engine,
      services: services,
    ),
  };
}

/// Lets the phone's bottom navigation switch the section the app window shows
/// in place, rather than replacing the window's route, so the window is still
/// there when it widens past the desktop breakpoint.
class PhoneSectionScope extends InheritedWidget {
  const PhoneSectionScope({
    super.key,
    required this.onSection,
    required super.child,
  });

  final ValueChanged<Section> onSection;

  static PhoneSectionScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PhoneSectionScope>();

  @override
  bool updateShouldNotify(PhoneSectionScope old) => onSection != old.onSection;
}

/// The bottom navigation. Review shows a badge with the Unreviewed count.
class MainNav extends StatelessWidget {
  const MainNav({super.key, required this.engine, required this.current});

  final BudgetEngine engine;
  final Section current;

  /// The sections a phone's bottom navigation shows.
  static final _tabs = [
    for (final section in Section.values)
      if (section.inBottomNav) section,
  ];

  void _go(BuildContext context, Section section) {
    if (section == current) return;
    // In the app window, the window switches the section itself.
    if (PhoneSectionScope.maybeOf(context) case final scope?) {
      scope.onSection(section);
      return;
    }
    final services = AppServicesScope.of(context);
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => section.screen(engine, services),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The desktop window's sidebar replaces the phone's bottom navigation.
    if (DesktopWindowScope.maybeOf(context) != null) {
      return const SizedBox.shrink();
    }
    final state = engine.state;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.palette.card,
        border: Border(top: BorderSide(color: context.palette.cardBorder)),
      ),
      // The tabs' press and hover ink paints on this surface rather than
      // behind the bar's own fill.
      child: Material(
        color: Colors.transparent,
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 80,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  for (final section in _tabs)
                    Expanded(
                      child: _NavTab(
                        label: section.label,
                        icon: section.icon,
                        badge: section.badge(state),
                        selected: section == current,
                        onTap: () => _go(context, section),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavTab extends StatelessWidget {
  const _NavTab({
    required this.label,
    required this.icon,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;

  /// A count shown on the icon, hidden at 0.
  final int badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    label: badge > 0 ? '$label, $badge to review' : label,
    // The InkWell's own semantics are excluded, so the node a screen reader
    // lands on has to carry the tap itself.
    onTap: onTap,
    excludeSemantics: true,
    child: InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 4,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 56,
                height: 30,
                decoration: BoxDecoration(
                  color: selected ? context.palette.positivePill : null,
                  // The pill fill alone is only 1.19:1 against the bar, so the
                  // selected capsule carries an ink hairline. Unselected tabs
                  // stay undecorated.
                  border: selected
                      ? Border.all(color: context.palette.positiveText)
                      : null,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Icon(
                  icon,
                  size: 22,
                  color: selected
                      ? context.palette.positiveText
                      : context.palette.muted,
                ),
              ),
              if (badge > 0)
                Positioned(
                  right: 6,
                  top: -2,
                  child: Container(
                    key: ValueKey('$label-badge'),
                    constraints: const BoxConstraints(
                      minWidth: 18,
                      minHeight: 18,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: context.palette.problemFill,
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
                ),
            ],
          ),
          SizedBox(
            width: double.infinity,
            // 4 px a side (spacing.xs) so adjacent labels keep 8 px
            // (spacing.sm) between them once the label is scaled down: at 1.6x
            // text on a 320 px phone a tab is 80 px, and an unpadded
            // 'Accounts' would reach the next tab's label.
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected
                        ? context.palette.ink
                        : context.palette.muted,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Previous month, the month, next month. The phone's Budget screen and the
/// desktop window's toolbar both show it.
class MonthSwitcher extends StatelessWidget {
  const MonthSwitcher({
    super.key,
    required this.month,
    required this.onChanged,
  });

  final CalendarMonth month;
  final ValueChanged<CalendarMonth> onChanged;

  @override
  Widget build(BuildContext context) {
    const size = BoxConstraints.tightFor(width: 44, height: 44);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        IconButton(
          onPressed: () => onChanged(month.previous),
          tooltip: 'Previous month',
          constraints: size,
          icon: Icon(Icons.chevron_left, color: context.palette.muted),
        ),
        // The label takes its intrinsic width at the current text scale, so a
        // scaled-up month keeps both ends instead of being clipped by a fixed
        // column. 96 px is the 1x width; the compact phone header gives the
        // switcher a line of its own, so it has the width to grow into.
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 96),
          child: Text(
            formatMonth(month),
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          onPressed: () => onChanged(month.next),
          tooltip: 'Next month',
          constraints: size,
          icon: Icon(Icons.chevron_right, color: context.palette.muted),
        ),
      ],
    );
  }
}

/// A white card with the canvas border.
class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding ?? const EdgeInsets.fromLTRB(16, 14, 16, 14),
    decoration: BoxDecoration(
      color: context.palette.card,
      border: Border.all(color: context.palette.cardBorder),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: context.palette.inkSoft,
    ),
  );
}

class Hint extends StatelessWidget {
  const Hint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 12, color: context.palette.muted, height: 1.4),
  );
}

/// A label above its field, 6 px apart.
class LabeledField extends StatelessWidget {
  const LabeledField({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [FieldLabel(label), child],
  );
}

/// A choice chip in the canvas style: dark when selected. The tap target is
/// 48 px even though the pill is 36.
class SelectChip extends StatelessWidget {
  const SelectChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
      // A transparent Material inside the 48 px target lets the pill's own
      // fill be an Ink decoration, so a tap's ink paints above it. The tap
      // target stays 48 even though the pill is 36.
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Center(
            widthFactor: 1,
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: selected ? context.palette.ink : context.palette.card,
                border: Border.all(
                  color: selected
                      ? context.palette.ink
                      : context.palette.outline,
                ),
                borderRadius: BorderRadius.circular(999),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                // Sized to the label, so a chip in a Wrap doesn't fill the
                // row.
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                      color: selected
                          ? context.palette.background
                          : context.palette.ink,
                    ),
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

/// Close, title and a dark Save pill, as on the canvas's form screens.
class FormHeader extends StatelessWidget {
  const FormHeader({
    super.key,
    required this.title,
    required this.onClose,
    required this.onSave,
    this.actions = const [],
  });

  final String title;
  final VoidCallback onClose;

  /// Null disables Save.
  final VoidCallback? onSave;

  /// Shown before Save.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 16, 16, 4),
    child: Row(
      spacing: 4,
      children: [
        IconButton(
          onPressed: onClose,
          tooltip: 'Close',
          icon: Icon(Icons.close, size: 22, color: context.palette.ink),
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        ),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
        ),
        ...actions,
        FilledButton(
          onPressed: onSave,
          style: FilledButton.styleFrom(
            backgroundColor: context.palette.ink,
            foregroundColor: context.palette.background,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 18),
          ),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

/// A date shown like a text field; tapping opens the date picker.
class DateField extends StatelessWidget {
  const DateField({super.key, required this.value, required this.onChanged});

  final CivilDate value;
  final ValueChanged<CivilDate> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    // The card behind the field is not a Material, so the ripple would be
    // painted under it. A transparent Material gives the InkWell a layer above
    // the card, and the field leaves its fill to that card so the ink stays
    // visible.
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () async {
          final picked = await pickDate(context, value);
          if (picked != null) onChanged(picked);
        },
        // The field keeps its own height at 1x; the extra height is a
        // transparent tap strip around it, so the target reaches 48.
        child: Align(
          alignment: Alignment.center,
          child: InputDecorator(
            decoration: const InputDecoration(filled: false),
            child: Text(
              formatDate(value),
              style: const TextStyle(fontSize: 15),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Opens the date picker at [value]. Null when dismissed.
Future<CivilDate?> pickDate(BuildContext context, CivilDate value) async {
  final picked = await showDatePicker(
    context: context,
    initialDate: DateTime(value.year, value.month, value.day),
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );
  return picked == null ? null : CivilDate.fromDateTime(picked);
}

/// The canvas's warning for payees and memos (ticket 09).
const accountNumberMessage = 'Don’t store account numbers here.';

/// `+1,500.00` or `−12.50`, as in the register.
String formatSigned(Money amount) =>
    '${amount.isPositive ? '+' : ''}${amount.format()}';

/// The canvas's segmented control. [selected] may be null when nothing is
/// chosen yet.
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final List<(T, String)> options;
  final T? selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: context.palette.zeroPill,
      border: Border.all(color: context.palette.outline),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      spacing: 3,
      children: [
        for (final (value, label) in options)
          Expanded(
            child: Semantics(
              button: true,
              selected: value == selected,
              label: label,
              // The InkWell's own semantics are excluded, so the node a
              // screen reader lands on has to carry the tap itself.
              onTap: () => onChanged(value),
              excludeSemantics: true,
              child: Material(
                color: value == selected
                    ? context.palette.ink
                    : context.palette.card,
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  excludeFromSemantics: true,
                  onTap: () => onChanged(value),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: value == selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: value == selected
                            ? context.palette.background
                            : context.palette.inkSoft,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// A gift's recipient: pick a name already used from the drop-down, or type
/// a new one. Picking keeps one spelling per person, so the $25 cap counts
/// their gifts together.
class RecipientField extends StatefulWidget {
  const RecipientField({
    super.key,
    required this.controller,
    required this.names,
    this.fieldKey,
    this.decoration = const InputDecoration(),
    this.style,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;

  /// The recipients to offer, from [BusinessQueries.giftRecipients].
  final List<String> names;

  /// The text field's own key, for tests.
  final Key? fieldKey;
  final InputDecoration decoration;
  final TextStyle? style;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<RecipientField> createState() => _RecipientFieldState();
}

class _RecipientFieldState extends State<RecipientField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Every name that contains what's typed, all of them when nothing is.
  Iterable<String> _options(TextEditingValue value) {
    final typed = value.text.trim().toLowerCase();
    return widget.names.where((name) {
      final lower = name.toLowerCase();
      return lower.contains(typed) && lower != typed;
    });
  }

  @override
  Widget build(BuildContext context) => RawAutocomplete<String>(
    textEditingController: widget.controller,
    focusNode: _focus,
    optionsBuilder: _options,
    onSelected: (name) => widget.onChanged?.call(name),
    fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) =>
        TextField(
          key: widget.fieldKey,
          controller: controller,
          focusNode: focusNode,
          autofocus: widget.autofocus,
          textCapitalization: TextCapitalization.words,
          style: widget.style,
          onChanged: widget.onChanged,
          onSubmitted: (value) {
            onFieldSubmitted();
            widget.onSubmitted?.call(value);
          },
          decoration: widget.decoration.copyWith(
            suffixIcon: widget.names.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey('recipient-drop-down'),
                    tooltip: 'Pick a recipient',
                    icon: const Icon(Icons.arrow_drop_down),
                    onPressed: focusNode.requestFocus,
                  ),
          ),
        ),
    optionsViewBuilder: (context, onSelected, options) => Align(
      alignment: AlignmentDirectional.topStart,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
          child: ListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            children: [
              for (final name in options)
                ListTile(
                  key: ValueKey('recipient-option-$name'),
                  dense: true,
                  title: Text(name),
                  onTap: () => onSelected(name),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
