import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import 'target_parts.dart';

// The two lists behind the Budget month's tiles: goals that are short, and
// money above a goal. They read as one design: tick what to move, see what
// Ready to Assign becomes, then confirm. Nothing moves until then.

/// Whether [category]'s extra is above something it needs, a Target or what
/// its card owes, rather than money without a goal. Only these count as
/// overfunded; Reduce overfunding takes the same ones.
bool hasGoal(BudgetState state, Category category) =>
    category.cardAccountId != null || state.target(category.id) != null;

/// Asks which short goals to fund from Ready to Assign. Pops the Category ids
/// to fill, or null when the person backs out.
Future<Set<String>?> showFundShortSheet(
  BuildContext context, {
  required BudgetState state,
  required CalendarMonth month,
  required Map<String, Money> short,
}) => _show(
  context,
  _MoveSheet(
    title: 'Fund short goals',
    detail: 'Comes out of Ready to Assign.',
    action: 'Assign',
    readyToAssign: state.readyToAssign(month),
    sections: [
      (
        title: 'Short this month',
        note: null,
        ticked: true,
        lines: [
          for (final category in state.priority)
            if (short[category.id] case final gap?)
              (
                id: category.id,
                name: category.name,
                detail: describeTarget(
                  state.target(category.id)!,
                  scheduled: state.schedulesFor(category.id).length,
                ),
                amount: gap,
              ),
        ],
      ),
    ],
    // Ready to Assign may not reach every goal, so the total is what would
    // really be assigned.
    moves: (ids) => underfundedFill(
      state,
      month,
      categoryIds: ids,
    ).fold(Money.zero, (sum, line) => sum + line.$2),
    outOfReadyToAssign: true,
  ),
);

/// Asks which of [extra] to return to Ready to Assign. What is above a goal
/// starts ticked; money in a Category without one is left alone unless the
/// person ticks it. Pops the Category ids to reduce, or null when they back
/// out.
Future<Set<String>?> showReduceSheet(
  BuildContext context, {
  required BudgetState state,
  required CalendarMonth month,
  required List<(Category, Money)> extra,
}) {
  String detail(Category category) {
    final holds =
        'holds ${state.available(category.id, month).formatDollars()}';
    final needs = state.targetHolding(category.id, month);
    if (!hasGoal(state, category) || needs == null) {
      return 'H${holds.substring(1)}';
    }
    return category.cardAccountId != null
        ? 'Card owes ${needs.formatDollars()} · $holds'
        : 'Goal ${needs.formatDollars()} · $holds';
  }

  List<_Line> lines({required bool goal}) => [
    for (final (category, amount) in extra)
      if (hasGoal(state, category) == goal)
        (
          id: category.id,
          name: category.name,
          detail: detail(category),
          amount: amount,
        ),
  ];

  return _show(
    context,
    _MoveSheet(
      title: 'Reduce overfunded',
      detail: 'Moves the extra to Ready to Assign.',
      action: 'Move',
      readyToAssign: state.readyToAssign(month),
      sections: [
        (
          title: 'Above their goal',
          note: null,
          ticked: true,
          lines: lines(goal: true),
        ),
        (
          title: 'No goal',
          note: 'Left alone unless you tick one.',
          ticked: false,
          lines: lines(goal: false),
        ),
      ],
      moves: (ids) => extra
          .where((line) => ids.contains(line.$1.id))
          .fold(Money.zero, (sum, line) => sum + line.$2),
      outOfReadyToAssign: false,
    ),
  );
}

Future<Set<String>?> _show(BuildContext context, Widget sheet) =>
    showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.palette.card,
      builder: (_) => sheet,
    );

typedef _Line = ({String id, String name, String detail, Money amount});
typedef _Section = ({
  String title,
  String? note,
  bool ticked,
  List<_Line> lines,
});

class _MoveSheet extends StatefulWidget {
  const _MoveSheet({
    required this.title,
    required this.detail,
    required this.action,
    required this.readyToAssign,
    required this.sections,
    required this.moves,
    required this.outOfReadyToAssign,
  });

  final String title;
  final String detail;

  /// What the confirm button does, before its amount: `Assign` or `Move`.
  final String action;
  final Money readyToAssign;

  /// Sections without lines are left out.
  final List<_Section> sections;

  /// The money that moves when the ticked Category ids are confirmed.
  final Money Function(Set<String> ids) moves;

  /// Whether the money leaves Ready to Assign, or goes back to it.
  final bool outOfReadyToAssign;

  @override
  State<_MoveSheet> createState() => _MoveSheetState();
}

class _MoveSheetState extends State<_MoveSheet> {
  late final _ticked = {
    for (final section in widget.sections)
      if (section.ticked)
        for (final line in section.lines) line.id,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final heading = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: palette.muted,
    );
    final caption = TextStyle(fontSize: 12, color: palette.muted);
    final total = widget.moves(_ticked);
    final wanted = [
      for (final section in widget.sections)
        for (final line in section.lines)
          if (_ticked.contains(line.id)) line.amount,
    ].fold(Money.zero, (sum, amount) => sum + amount);
    final after = widget.outOfReadyToAssign
        ? widget.readyToAssign - total
        : widget.readyToAssign + total;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      widget.detail,
                      style: TextStyle(fontSize: 13, color: palette.muted),
                    ),
                  ],
                ),
              ),
              for (final section in widget.sections)
                if (section.lines.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(section.title, style: heading),
                        if (section.note case final note?)
                          Text(note, style: caption),
                      ],
                    ),
                  ),
                  for (final line in section.lines)
                    CheckboxListTile(
                      key: ValueKey('tick-${line.id}'),
                      contentPadding: const EdgeInsets.fromLTRB(8, 0, 20, 0),
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: palette.accent,
                      checkColor: palette.onAccent,
                      value: _ticked.contains(line.id),
                      onChanged: (checked) => setState(
                        () => checked == true
                            ? _ticked.add(line.id)
                            : _ticked.remove(line.id),
                      ),
                      title: Text(
                        line.name,
                        style: const TextStyle(fontSize: 15),
                      ),
                      subtitle: Text(line.detail, style: caption),
                      secondary: Text(
                        line.amount.format(),
                        style: amountStyle(
                          fontSize: 15,
                          color: _ticked.contains(line.id)
                              ? palette.ink
                              : palette.muted,
                        ),
                      ),
                    ),
                ],
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: palette.subtle,
            border: Border.symmetric(
              horizontal: BorderSide(color: palette.cardBorder),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              // Wraps the figures under the label at large text.
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  const Text(
                    'Ready to Assign after',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  Text.rich(
                    key: const ValueKey('sheet-after'),
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${widget.readyToAssign.formatDollars()} → ',
                          style: amountStyle(
                            fontSize: 13,
                            color: palette.muted,
                          ),
                        ),
                        TextSpan(
                          text: after.formatDollars(),
                          style: amountStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: after.isNegative
                                ? palette.problemText
                                : palette.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (total.compareTo(wanted) < 0)
                Text(
                  total.isPositive
                      ? 'Covers ${total.formatDollars()} of '
                            '${wanted.formatDollars()}, in priority order.'
                      : 'Nothing in Ready to Assign to fund these.',
                  key: const ValueKey('sheet-partial'),
                  style: TextStyle(fontSize: 12, color: palette.problemText),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final stacked =
                    constraints.maxWidth < 300 ||
                    MediaQuery.textScalerOf(context).scale(15) / 15 > 1.2;
                final confirm = FilledButton(
                  key: const ValueKey('sheet-confirm'),
                  onPressed: total.isPositive
                      ? () => Navigator.of(context).pop(Set.of(_ticked))
                      : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                  ),
                  child: Text(
                    '${widget.action} ${total.formatDollars()}',
                    textAlign: TextAlign.center,
                  ),
                );
                final cancel = OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    minimumSize: stacked
                        ? const Size.fromHeight(48)
                        : const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                  ),
                  child: const Text('Cancel'),
                );
                if (stacked) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [confirm, cancel],
                  );
                }
                return Row(
                  spacing: 8,
                  children: [
                    cancel,
                    Expanded(child: confirm),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
