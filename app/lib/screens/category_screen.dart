import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../flows.dart';
import '../theme.dart';
import '../widgets.dart';
import 'category_history_screen.dart';
import 'category_picker.dart';
import 'history_screen.dart';
import 'move_money_screen.dart';
import 'set_target_screen.dart';
import 'target_parts.dart';
import 'transaction_screen.dart';

/// Category detail for one month (canvas: Category): Carry + Assigned +
/// Activity = Available, its Target and Automation Mode, and the month's
/// transactions.
class CategoryScreen extends StatefulWidget {
  const CategoryScreen({
    super.key,
    required this.engine,
    required this.categoryId,
    required this.month,
  });

  final BudgetEngine engine;
  final String categoryId;
  final CalendarMonth month;

  @override
  State<CategoryScreen> createState() => _CategoryScreenState();
}

/// `+ 300.00` or `− 280.00`.
String _signed(Money amount) =>
    '${amount.isNegative ? '−' : '+'} ${Money(amount.cents.abs()).format()}';

class _CategoryScreenState extends State<CategoryScreen> {
  BudgetState get _state => widget.engine.state;

  Future<void> _assign() async {
    await showAssignSheet(
      context,
      engine: widget.engine,
      categoryId: widget.categoryId,
      month: widget.month,
    );
    setState(() {});
  }

  Future<void> _editTarget() async {
    await openFlow<void>(
      context,
      builder: (_) => SetTargetScreen(
        engine: widget.engine,
        categoryId: widget.categoryId,
        month: widget.month,
      ),
    );
    setState(() {});
  }

  Future<void> _moveMoney() async {
    await openFlow<void>(
      context,
      builder: (_) => MoveMoneyScreen(
        engine: widget.engine,
        fromCategoryId: widget.categoryId,
        month: widget.month,
      ),
    );
    setState(() {});
  }

  Future<void> _history() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EntityHistoryScreen(
          engine: widget.engine,
          entity: EntityRef.category(widget.categoryId),
          name: _state.category(widget.categoryId)!.name,
        ),
      ),
    );
    if (!mounted) return;
    // A revert may have removed the Category.
    if (_state.category(widget.categoryId) == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {});
    }
  }

  Future<void> _openTransaction(String transactionId) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransactionScreen(
          engine: widget.engine,
          transactionId: transactionId,
        ),
      ),
    );
    // The edit may have moved the line to another Category.
    if (mounted) setState(() {});
  }

  Future<void> _allMonths() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CategoryHistoryScreen(
          engine: widget.engine,
          categoryId: widget.categoryId,
          through: widget.month,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _archive() async {
    final result = widget.engine.execute(
      ArchiveCategory(categoryId: widget.categoryId, month: widget.month),
    );
    if (result is Accepted) {
      final engine = widget.engine;
      final groupId = result.events.first.groupId;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Category archived.'),
            duration: const Duration(seconds: 6),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () {
                final undo = engine.execute(RevertGroup(groupId: groupId));
                if (undo is Rejected) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Could not undo the archive. Restore it from Change History.',
                      ),
                    ),
                  );
                }
              },
            ),
          ),
        );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move its money first'),
        content: const Text(
          'A Category can only be archived once its Available is 0.00. '
          'Move it to another Category or back to Ready to Assign.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final id = widget.categoryId;
    final month = widget.month;
    final category = state.category(id)!;
    final available = state.available(id, month);
    final lines = [
      for (final transaction in state.transactions.reversed)
        if (CalendarMonth.of(transaction.date) == month)
          for (final line in transaction.lines)
            if (line.category == id) (transaction, line),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
              child: Row(
                spacing: 4,
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Back to budget',
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    icon: Icon(Icons.chevron_left, color: context.palette.ink),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${state.categoryGroup(category.groupId)?.name} · '
                          '${formatMonth(month)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.palette.muted,
                          ),
                        ),
                        Text(
                          category.name,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<VoidCallback>(
                    tooltip: 'Category options',
                    icon: Icon(Icons.more_vert, color: context.palette.muted),
                    onSelected: (action) => action(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _history,
                        child: const Text('Change History'),
                      ),
                      PopupMenuItem(
                        value: _archive,
                        child: const Text('Archive category'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  CardBox(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 14,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            Text(
                              'AVAILABLE',
                              style: TextStyle(
                                fontSize: 12,
                                letterSpacing: 0.96,
                                color: context.palette.muted,
                              ),
                            ),
                            Text(
                              available.formatDollars(),
                              style: amountStyle(
                                fontSize: 36,
                                fontWeight: FontWeight.w600,
                                color: available.isNegative
                                    ? context.palette.problemText
                                    : available.isPositive
                                    ? context.palette.positiveText
                                    : context.palette.ink,
                              ).copyWith(letterSpacing: -0.72),
                            ),
                          ],
                        ),
                        _Breakdown(
                          rows: [
                            (
                              'Carried from ${monthName(month.previous)}',
                              state.carry(id, month).format(),
                            ),
                            if (state.covered(id, month) case final covered
                                when covered.isPositive) ...[
                              (
                                'Assigned to cover overspending',
                                _signed(covered),
                              ),
                              (
                                'Assigned ahead',
                                _signed(state.assigned(id, month) - covered),
                              ),
                            ] else
                              (
                                'Assigned this month',
                                _signed(state.assigned(id, month)),
                              ),
                            ('Activity', _signed(state.activity(id, month))),
                          ],
                          total: available.format(),
                        ),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            // A narrow card, or large text, leaves too little
                            // width for both labels: each action takes its own
                            // full-width line instead of wrapping.
                            final stacked =
                                constraints.maxWidth < 300 ||
                                MediaQuery.textScalerOf(context).scale(15) /
                                        15 >
                                    1.2;
                            final assign = FilledButton(
                              onPressed: _assign,
                              style: FilledButton.styleFrom(
                                backgroundColor: context.palette.ink,
                                foregroundColor: context.palette.background,
                                minimumSize: const Size.fromHeight(48),
                              ),
                              child: const Text('Assign'),
                            );
                            final moveMoney = OutlinedButton(
                              onPressed: _moveMoney,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              child: const Text('Move money'),
                            );
                            if (!stacked) {
                              return Row(
                                spacing: 8,
                                children: [
                                  Expanded(child: assign),
                                  Expanded(child: moveMoney),
                                ],
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 8,
                              children: [assign, moveMoney],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TargetSection(
                    state: state,
                    categoryId: id,
                    month: month,
                    onEdit: _editTarget,
                    onMode: (mode) {
                      widget.engine.execute(
                        SetAutomationMode(categoryId: id, mode: mode),
                      );
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  CardBox(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 6, 8, 2),
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Activity',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _allMonths,
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                child: const Text('All months'),
                              ),
                            ],
                          ),
                        ),
                        for (final (transaction, line) in lines)
                          _ActivityRow(
                            payee: transaction.payee,
                            detail:
                                '${formatDay(transaction.date)} · '
                                '${state.account(transaction.accountId)?.name} · '
                                '${line.reviewed ? 'Reviewed' : 'Unreviewed'}',
                            amount: line.amount,
                            onTap: () => _openTransaction(transaction.id),
                          ),
                        if (lines.isEmpty)
                          const Padding(
                            padding: EdgeInsets.fromLTRB(18, 0, 18, 16),
                            child: Hint('No transactions this month.'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Breakdown extends StatelessWidget {
  const _Breakdown({required this.rows, required this.total});

  final List<(String, String)> rows;
  final String total;

  @override
  Widget build(BuildContext context) {
    final label = TextStyle(fontSize: 14, color: context.palette.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final (name, value) in rows)
          Row(
            spacing: 12,
            children: [
              Expanded(child: Text(name, style: label)),
              Text(value, style: amountStyle(fontSize: 14)),
            ],
          ),
        Container(
          padding: const EdgeInsets.only(top: 8),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.palette.cardBorder)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Available',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              Text(
                total,
                style: amountStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.payee,
    required this.detail,
    required this.amount,
    required this.onTap,
  });

  final String payee;
  final String detail;
  final Money amount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.divider)),
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(payee, style: const TextStyle(fontSize: 15)),
                Text(
                  detail,
                  style: TextStyle(fontSize: 12, color: context.palette.muted),
                ),
              ],
            ),
          ),
          Text(amount.format(), style: amountStyle(fontSize: 14)),
          Icon(Icons.chevron_right, size: 18, color: context.palette.muted),
        ],
      ),
    ),
  );
}

/// Opens the sheet that sets [categoryId]'s Assignment for [month],
/// filled in with [amount], or with the current Assignment.
Future<void> showAssignSheet(
  BuildContext context, {
  required BudgetEngine engine,
  required String categoryId,
  required CalendarMonth month,
  Money? amount,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: context.palette.card,
  builder: (_) => _AssignSheet(
    engine: engine,
    categoryId: categoryId,
    month: month,
    amount: amount,
  ),
);

/// Changes the Category's Assignment for the month. More than Ready to
/// Assign holds isn't assigned until the person picks the Category the rest
/// comes from.
class _AssignSheet extends StatefulWidget {
  const _AssignSheet({
    required this.engine,
    required this.categoryId,
    required this.month,
    this.amount,
  });

  final BudgetEngine engine;
  final String categoryId;
  final CalendarMonth month;
  final Money? amount;

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  late final _amount = TextEditingController(
    text:
        (widget.amount ??
                widget.engine.state.assigned(widget.categoryId, widget.month))
            .format(),
  );
  String? _error;

  /// The Category picked for [_rest].
  String? _source;

  BudgetState get _state => widget.engine.state;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  /// The amount typed, or null while it isn't one.
  Money? get _typed =>
      _amount.text.trim().isEmpty ? Money.zero : Money.tryParse(_amount.text);

  /// What can be assigned: a month ahead may hold less than this month, when
  /// this month's overspending comes out of it.
  Money get _readyToAssign {
    final now = _state.readyToAssign(thisMonth());
    if (widget.month.compareTo(thisMonth()) <= 0) return now;
    final ahead = _state.readyToAssign(widget.month);
    return ahead.compareTo(now) < 0 ? ahead : now;
  }

  /// The part of the change to [amount] that Ready to Assign doesn't hold.
  /// Zero when the Assignment goes down, even if Ready to Assign is negative.
  Money _rest(Money amount) {
    final added = amount - _state.assigned(widget.categoryId, widget.month);
    if (!added.isPositive) return Money.zero;
    final ready = _readyToAssign;
    final rest = ready.isPositive ? added - ready : added;
    return rest.isPositive ? rest : Money.zero;
  }

  /// [_source], while it holds [rest].
  String? _sourceFor(Money rest) => switch (_source) {
    final id? when _state.available(id, widget.month).compareTo(rest) >= 0 =>
      id,
    _ => null,
  };

  Future<void> _pickSource(Money rest) async {
    final picked = await showCategoryPicker(
      context,
      state: _state,
      month: widget.month,
      title: 'Take ${rest.formatDollars()} from',
      excluding: widget.categoryId,
      holding: rest,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _source = picked;
      _error = null;
    });
  }

  Future<void> _save() async {
    final amount = _typed;
    if (amount == null) {
      setState(() => _error = 'Enter an amount like 1,234.56');
      return;
    }
    final rest = _rest(amount);
    if (rest.isPositive) {
      final source = _sourceFor(rest);
      if (source == null) return _pickSource(rest);
      final moved = widget.engine.execute(
        MoveMoney(
          fromCategoryId: source,
          toCategoryId: widget.categoryId,
          month: widget.month,
          amount: rest,
        ),
      );
      if (moved is Rejected) {
        setState(
          () => _error =
              '${_state.category(source)!.name} needs that money in a later '
              'month. Pick another Category.',
        );
        return;
      }
    }
    final result = widget.engine.execute(
      SetAssignment(
        categoryId: widget.categoryId,
        month: widget.month,
        amount: amount,
      ),
    );
    if (result is Accepted ||
        (result is Rejected && result.reason == Rejection.noChange)) {
      Navigator.of(context).pop();
    } else if (result is Rejected &&
        result.reason == Rejection.insufficientAvailable) {
      setState(
        () => _error = 'That Category does not hold that much Available.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = _state.category(widget.categoryId)!.name;
    final typed = _typed;
    final rest = typed == null ? Money.zero : _rest(typed);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        18,
        18,
        18,
        22 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            'Assign to $name',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          LabeledField(
            label: 'Assigned in ${monthName(widget.month)}',
            child: TextField(
              key: const ValueKey('assign-amount'),
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              style: amountStyle(fontSize: 22, fontWeight: FontWeight.w600),
              decoration: InputDecoration(errorText: _error),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(),
            ),
          ),
          Hint('Ready to Assign: ${_readyToAssign.formatDollars()}'),
          if (rest.isPositive)
            _RestFrom(
              rest: rest,
              source: switch (_sourceFor(rest)) {
                final id? => _state.category(id),
                null => null,
              },
              onTap: () => _pickSource(rest),
            ),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

/// Says how far the amount goes past Ready to Assign, and picks the Category
/// that gives the rest.
class _RestFrom extends StatelessWidget {
  const _RestFrom({
    required this.rest,
    required this.source,
    required this.onTap,
  });

  final Money rest;
  final Category? source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
    decoration: BoxDecoration(
      color: context.palette.problemPill,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text(
          'That’s ${rest.formatDollars()} more than Ready to Assign has.',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: context.palette.problemText,
          ),
        ),
        LabeledField(
          label: 'Take the rest from',
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('assign-source'),
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    suffixIcon: Icon(Icons.expand_more, size: 20),
                  ),
                  child: Text(
                    source?.name ?? 'Choose a Category',
                    style: const TextStyle(fontSize: 15),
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
