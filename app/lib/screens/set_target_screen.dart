import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';
import 'target_parts.dart';

enum _Kind { repeating, byDate, keepAtLeast, schedule, average }

/// Sets or changes a Category's Target (canvas: SetTarget), showing what it
/// needs in [month] as you type. Driven by schedule sums the Category's
/// Scheduled Transactions and Average spending averages what it spent, so
/// neither has an amount of its own.
class SetTargetScreen extends StatefulWidget {
  const SetTargetScreen({
    super.key,
    required this.engine,
    required this.categoryId,
    required this.month,
  });

  final BudgetEngine engine;
  final String categoryId;
  final CalendarMonth month;

  @override
  State<SetTargetScreen> createState() => _SetTargetScreenState();
}

class _SetTargetScreenState extends State<SetTargetScreen> {
  late final Target? _existing = widget.engine.state.target(widget.categoryId);
  late var _kind = switch (_existing) {
    ByDateTarget() => _Kind.byDate,
    KeepAtLeastTarget() => _Kind.keepAtLeast,
    DrivenByScheduleTarget() => _Kind.schedule,
    AverageSpendingTarget() => _Kind.average,
    _ => _Kind.repeating,
  };
  late final _amount = TextEditingController(
    text: switch (_existing) {
      RepeatingTarget(:final amount) ||
      ByDateTarget(:final amount) ||
      KeepAtLeastTarget(:final amount) => amount.format(),
      _ => '',
    },
  );
  late final _every = TextEditingController(
    text:
        '${switch (_existing) {
          RepeatingTarget(:final every) => every,
          _ => 1,
        }}',
  );
  late final _months = TextEditingController(
    text:
        '${switch (_existing) {
          AverageSpendingTarget(:final months) => months,
          _ => 3,
        }}',
  );
  late var _interval = switch (_existing) {
    RepeatingTarget(:final interval) => interval,
    _ => TargetInterval.months,
  };
  late var _date = switch (_existing) {
    RepeatingTarget(:final nextDue) => nextDue,
    ByDateTarget(:final date) => date,
    _ => _firstOfNextMonth(),
  };
  String? _amountError;
  String? _everyError;
  String? _monthsError;

  static CivilDate _firstOfNextMonth() {
    final next = thisMonth().next;
    return CivilDate(next.year, next.month, 1);
  }

  @override
  void dispose() {
    _amount.dispose();
    _every.dispose();
    _months.dispose();
    super.dispose();
  }

  int? get _everyValue => int.tryParse(_every.text.trim());

  int? get _monthsValue => int.tryParse(_months.text.trim());

  /// The Target as entered, or null while a field isn't valid yet.
  Target? get _draft {
    if (_kind == _Kind.schedule) return const DrivenByScheduleTarget();
    if (_kind == _Kind.average) {
      return switch (_monthsValue) {
        final months? when months >= 1 => AverageSpendingTarget(months: months),
        _ => null,
      };
    }
    final amount = Money.tryParse(_amount.text);
    if (amount == null || !amount.isPositive) return null;
    return switch (_kind) {
      _Kind.repeating => switch (_everyValue) {
        final every? when every >= 1 => RepeatingTarget(
          amount: amount,
          every: every,
          interval: _interval,
          nextDue: _date,
        ),
        _ => null,
      },
      _Kind.byDate => ByDateTarget(amount: amount, date: _date),
      _Kind.keepAtLeast => KeepAtLeastTarget(amount: amount),
      // Neither has an amount; both are handled above.
      _Kind.schedule || _Kind.average => null,
    };
  }

  void _save() {
    final draft = _draft;
    if (draft == null) {
      final amount = Money.tryParse(_amount.text);
      final badAmount = amount == null || !amount.isPositive;
      setState(() {
        _amountError = _kind != _Kind.average && badAmount
            ? 'Enter an amount like 600.00'
            : null;
        _everyError = _kind == _Kind.repeating && (_everyValue ?? 0) < 1
            ? 'At least 1'
            : null;
        _monthsError = _kind == _Kind.average && (_monthsValue ?? 0) < 1
            ? 'At least 1'
            : null;
      });
      return;
    }
    final result = widget.engine.execute(
      SetTarget(categoryId: widget.categoryId, target: draft),
    );
    if (result is Accepted ||
        (result is Rejected && result.reason == Rejection.noChange)) {
      Navigator.of(context).pop();
    }
  }

  void _remove() {
    widget.engine.execute(ClearTarget(categoryId: widget.categoryId));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.engine.state;
    final name = state.category(widget.categoryId)!.name;
    final draft = _draft;
    final scheduled = state.schedulesFor(widget.categoryId).length;
    final average = switch (draft) {
      AverageSpendingTarget(:final months) => state.averageSpending(
        widget.categoryId,
        widget.month,
        months,
      ),
      _ => Money.zero,
    };

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 16, 4),
              child: Row(
                spacing: 4,
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Back',
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    icon: Icon(Icons.chevron_left, color: context.palette.ink),
                  ),
                  Expanded(
                    child: Text(
                      'Target · $name',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: _save,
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
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  CardBox(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final (i, (kind, title, hint)) in const [
                          (
                            _Kind.repeating,
                            'Repeating',
                            'An amount every few days, weeks, months or years',
                          ),
                          (
                            _Kind.byDate,
                            'One-time by date',
                            'Save up an amount by a date',
                          ),
                          (
                            _Kind.keepAtLeast,
                            'Keep at least',
                            'Top up to a floor every month',
                          ),
                          (
                            _Kind.schedule,
                            'Driven by schedule',
                            'Sum this Category’s scheduled transactions',
                          ),
                          (
                            _Kind.average,
                            'Average spending',
                            'What it spent on average in the last few months',
                          ),
                        ].indexed)
                          _KindRow(
                            title: title,
                            hint: hint,
                            selected: kind == _kind,
                            divided: i > 0,
                            onTap: () => setState(() => _kind = kind),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  CardBox(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        if (_kind == _Kind.schedule)
                          const Hint(
                            'A Driven-by-schedule Target has no amount of '
                            'its own: it needs whatever the scheduled '
                            'transactions in this Category add up to.',
                          )
                        else if (_kind == _Kind.average)
                          LabeledField(
                            label: 'Months to average',
                            child: TextField(
                              key: const ValueKey('target-months'),
                              controller: _months,
                              keyboardType: TextInputType.number,
                              style: amountStyle(),
                              decoration: InputDecoration(
                                errorText: _monthsError,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          )
                        else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 10,
                            children: [
                              Expanded(
                                child: LabeledField(
                                  label: 'Amount',
                                  child: TextField(
                                    key: const ValueKey('target-amount'),
                                    controller: _amount,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    style: amountStyle(),
                                    decoration: InputDecoration(
                                      hintText: '0.00',
                                      errorText: _amountError,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                              ),
                              if (_kind == _Kind.repeating)
                                Expanded(
                                  child: LabeledField(
                                    label: 'Every',
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      spacing: 6,
                                      children: [
                                        SizedBox(
                                          width: 52,
                                          child: TextField(
                                            key: const ValueKey('target-every'),
                                            controller: _every,
                                            keyboardType: TextInputType.number,
                                            style: amountStyle(),
                                            decoration: InputDecoration(
                                              errorText: _everyError,
                                            ),
                                            onChanged: (_) => setState(() {}),
                                          ),
                                        ),
                                        Expanded(
                                          child: IntervalPicker(
                                            value: _interval,
                                            count: _everyValue ?? 2,
                                            onChanged: (interval) => setState(
                                              () => _interval = interval,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        if (_kind == _Kind.repeating || _kind == _Kind.byDate)
                          LabeledField(
                            label: _kind == _Kind.repeating ? 'Next due' : 'By',
                            child: DateField(
                              value: _date,
                              onChanged: (date) => setState(() => _date = date),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (draft != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      decoration: BoxDecoration(
                        color: context.palette.positivePill,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        spacing: 12,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Needed in ${monthName(widget.month)}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: context.palette.positiveText,
                                  ),
                                ),
                                Text(
                                  neededExplanation(
                                    draft,
                                    widget.month,
                                    state.availableBeforeAssigning(
                                      widget.categoryId,
                                      widget.month,
                                      draft,
                                    ),
                                    scheduled: scheduled,
                                    average: average,
                                  ),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.palette.positiveText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            state
                                .neededFor(
                                  widget.categoryId,
                                  draft,
                                  widget.month,
                                )
                                .format(),
                            style: amountStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: context.palette.positiveText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_existing != null) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _remove,
                      style: TextButton.styleFrom(
                        foregroundColor: context.palette.problemText,
                        minimumSize: const Size.fromHeight(44),
                      ),
                      child: const Text('Remove Target'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KindRow extends StatelessWidget {
  const _KindRow({
    required this.title,
    required this.hint,
    required this.selected,
    required this.divided,
    required this.onTap,
  });

  final String title;
  final String hint;
  final bool selected;
  final bool divided;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          border: divided
              ? Border(top: BorderSide(color: context.palette.divider))
              : null,
        ),
        child: Row(
          spacing: 12,
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 22,
              color: selected ? context.palette.accent : context.palette.muted,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  Hint(hint),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
