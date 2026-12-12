import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../settings_widgets.dart';
import '../theme.dart';
import '../widgets.dart';
import 'edit_asset_screen.dart';

/// One Asset: its cost-of-ownership numbers, uses, linked costs and the
/// explicit actions that change its life cycle.
class AssetDetailScreen extends StatefulWidget {
  const AssetDetailScreen({
    super.key,
    required this.engine,
    required this.assetId,
  });

  final BudgetEngine engine;
  final String assetId;

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  BudgetState get _state => widget.engine.state;

  Asset? get _asset => _state.asset(widget.assetId);

  void _run(Command command) {
    final result = widget.engine.execute(command);
    if (result is Rejected && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_message(result.reason))));
    }
    setState(() {});
  }

  String _message(Rejection reason) => switch (reason) {
    Rejection.assetNotActive => 'This asset is no longer active.',
    Rejection.assetNoChange => 'Nothing would change.',
    Rejection.assetDateOrLifespanInvalid => 'Check the date.',
    Rejection.unknownAsset => 'This asset was deleted.',
    Rejection.unknownLine => 'That transaction line is gone.',
    _ => 'Could not make that change.',
  };

  Future<void> _edit() async {
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) =>
            EditAssetScreen(engine: widget.engine, assetId: widget.assetId),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _logUse() async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => const _NoteDialog(title: 'Log a use'),
    );
    if (note == null) return;
    _run(LogAssetUse(assetId: widget.assetId, note: note));
  }

  Future<void> _linkCost() async {
    final line = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CostPicker(state: _state, asset: _asset!),
    );
    if (line == null) return;
    _run(LinkAssetCost(assetId: widget.assetId, transactionLineId: line));
  }

  Future<void> _retire() async {
    final date = await _pickDate(today(), 'Retire on');
    if (date == null) return;
    _run(RetireAsset(assetId: widget.assetId, date: date));
  }

  Future<void> _sell() async {
    final asset = _asset;
    if (asset == null) return;
    final plan = await showDialog<({CivilDate date, Money proceeds})>(
      context: context,
      builder: (_) => _SellDialog(asset: asset),
    );
    if (plan == null) return;
    _run(
      SellAsset(
        assetId: widget.assetId,
        date: plan.date,
        proceeds: plan.proceeds,
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this asset?'),
        content: const Text(
          'It disappears from the list. Its uses and history stay in Change '
          'History, and a revert can bring it back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    widget.engine.execute(DeleteAsset(assetId: widget.assetId));
    Navigator.of(context).pop();
  }

  Future<CivilDate?> _pickDate(CivilDate initial, String title) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      helpText: title,
    );
    return picked == null ? null : CivilDate.fromDateTime(picked);
  }

  Future<void> _replacementTarget() async {
    final asset = _asset;
    if (asset == null) return;
    final categories = [
      for (final category in _state.categories)
        if (!category.archived && category.cardAccountId == null) category,
    ];
    if (categories.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Create a Category first.')));
      return;
    }
    final metrics = _state.metricsFor(asset);
    final fallbackDate = asset.expectedLifespanDays == null
        ? today().addDays(365)
        : asset.acquiredDate.addDays(asset.expectedLifespanDays!);
    final plan =
        await showDialog<({String categoryId, Money amount, CivilDate date})>(
          context: context,
          builder: (_) => _ReplacementDialog(
            categories: categories,
            initialAmount: metrics.totalCost.isPositive
                ? metrics.totalCost
                : asset.initialCost,
            initialDate: fallbackDate,
          ),
        );
    if (plan == null) return;
    final target = widget.engine.execute(
      SetTarget(
        categoryId: plan.categoryId,
        target: ByDateTarget(amount: plan.amount, date: plan.date),
      ),
    );
    if (target is Rejected) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_message(target.reason))));
      }
      return;
    }
    _run(
      SetAssetFields(
        assetId: asset.id,
        name: asset.name,
        acquiredDate: asset.acquiredDate,
        initialCost: asset.initialCost,
        expectedLifespanDays: asset.expectedLifespanDays,
        memo: asset.memo,
        replacementTargetCategoryId: plan.categoryId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final asset = _asset;
    if (asset == null) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              const BackHeader(title: 'Asset'),
              const Expanded(
                child: Center(child: Text('This asset was deleted.')),
              ),
            ],
          ),
        ),
      );
    }
    final metrics = _state.metricsFor(asset);
    final uses = _state.usesForAsset(asset.id);
    final linked = [
      for (final id in asset.linkedTransactionLineIds)
        ?_state.transactionLine(id),
    ];
    final active = asset.status == AssetStatus.active;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BackHeader(title: asset.name),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  CardBox(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 14,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Cost of ownership',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: context.palette.muted,
                                ),
                              ),
                            ),
                            TextButton(
                              key: const ValueKey('edit-asset'),
                              onPressed: _edit,
                              child: const Text('Edit'),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: _Metric(
                                label: 'Net cost',
                                value: metrics.netCost.formatDollars(),
                              ),
                            ),
                            Expanded(
                              child: _Metric(
                                label: 'Total cost',
                                value: metrics.totalCost.formatDollars(),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: _Metric(
                                label: 'Days active',
                                value: '${metrics.daysActive}',
                              ),
                            ),
                            Expanded(
                              child: _Metric(
                                label: 'Per day',
                                value: metrics.costPerDay.formatDollars(),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: _Metric(
                                label: 'Per month',
                                value: metrics.costPerMonth.formatDollars(),
                              ),
                            ),
                            Expanded(
                              child: _Metric(
                                label: 'Per use',
                                value:
                                    metrics.costPerUse?.formatDollars() ?? '—',
                              ),
                            ),
                          ],
                        ),
                        if (metrics.lifespanProgress case final int progress)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 5,
                            children: [
                              Text(
                                'Lifespan $progress%',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.palette.muted,
                                ),
                              ),
                              LinearProgressIndicator(
                                value: progress / 100,
                                minHeight: 6,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ],
                          ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: const ValueKey('log-asset-use'),
                              onPressed: active ? _logUse : null,
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Log use'),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('link-asset-cost'),
                              onPressed: _linkCost,
                              icon: const Icon(Icons.link, size: 18),
                              label: const Text('Link cost'),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('asset-replacement'),
                              onPressed: _replacementTarget,
                              icon: const Icon(
                                Icons.savings_outlined,
                                size: 18,
                              ),
                              label: const Text('Replacement Target'),
                            ),
                            if (active) ...[
                              OutlinedButton(
                                key: const ValueKey('retire-asset'),
                                onPressed: _retire,
                                child: const Text('Retire'),
                              ),
                              OutlinedButton(
                                key: const ValueKey('sell-asset'),
                                onPressed: _sell,
                                child: const Text('Sold'),
                              ),
                            ],
                            TextButton(
                              key: const ValueKey('delete-asset'),
                              onPressed: _delete,
                              child: Text(
                                'Delete',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _Section(
                    title: 'Uses',
                    empty: 'No uses logged yet.',
                    children: [
                      for (final use in uses)
                        _UseRow(
                          use: use,
                          onDelete: () =>
                              _run(DeleteAssetUse(assetUseId: use.id)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _Section(
                    title: 'Linked costs',
                    empty: 'Link an upgrade or repair to include it.',
                    children: [
                      for (final found in linked)
                        _CostRow(
                          transaction: found.transaction,
                          line: found.line,
                          onUnlink: () => _run(
                            UnlinkAssetCost(
                              assetId: asset.id,
                              transactionLineId: found.line.id,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (asset.memo.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    CardBox(child: Text(asset.memo)),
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

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 2,
    children: [
      Text(label, style: TextStyle(fontSize: 11, color: context.palette.muted)),
      Text(
        value,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.empty,
    required this.children,
  });

  final String title;
  final String empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CardBox(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
        if (children.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Hint(empty),
          )
        else
          ...children,
      ],
    ),
  );
}

class _UseRow extends StatelessWidget {
  const _UseRow({required this.use, required this.onDelete});

  final AssetUse use;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay.fromDateTime(use.loggedAt);
    final timeText = MaterialLocalizations.of(context).formatTimeOfDay(time);
    return ListTile(
      dense: true,
      title: Text(use.note.isEmpty ? 'Used' : use.note),
      subtitle: Text(
        '${formatDate(CivilDate.fromDateTime(use.loggedAt))} · $timeText',
      ),
      trailing: IconButton(
        onPressed: onDelete,
        tooltip: 'Delete use',
        icon: const Icon(Icons.delete_outline, size: 20),
      ),
    );
  }
}

class _CostRow extends StatelessWidget {
  const _CostRow({
    required this.transaction,
    required this.line,
    required this.onUnlink,
  });

  final Transaction transaction;
  final TransactionLine line;
  final VoidCallback onUnlink;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    title: Text(transaction.payee.isEmpty ? 'Cost' : transaction.payee),
    subtitle: Text(
      '${formatDay(transaction.date)} · ${line.memo.isEmpty ? 'Linked line' : line.memo}',
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text((-line.amount).formatDollars()),
        IconButton(
          onPressed: onUnlink,
          tooltip: 'Unlink',
          icon: const Icon(Icons.link_off, size: 20),
        ),
      ],
    ),
  );
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.title});

  final String title;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: const ValueKey('asset-use-note'),
      controller: _note,
      autofocus: true,
      decoration: const InputDecoration(hintText: 'What did you use it for?'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _note.text.trim()),
        child: const Text('Log use'),
      ),
    ],
  );
}

class _SellDialog extends StatefulWidget {
  const _SellDialog({required this.asset});

  final Asset asset;

  @override
  State<_SellDialog> createState() => _SellDialogState();
}

class _SellDialogState extends State<_SellDialog> {
  final _proceeds = TextEditingController();
  late CivilDate _date = today();

  @override
  void dispose() {
    _proceeds.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (picked != null && mounted) {
      setState(() => _date = CivilDate.fromDateTime(picked));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Sell this asset?'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        TextField(
          key: const ValueKey('asset-resale'),
          controller: _proceeds,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Resale proceeds',
            prefixText: r'$',
          ),
        ),
        OutlinedButton(
          onPressed: _pickDate,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Sold on ${formatDate(_date)}'),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final proceeds = Money.tryParse(_proceeds.text);
          if (proceeds == null || proceeds.isNegative) return;
          Navigator.pop(context, (date: _date, proceeds: proceeds));
        },
        child: const Text('Mark sold'),
      ),
    ],
  );
}

class _ReplacementDialog extends StatefulWidget {
  const _ReplacementDialog({
    required this.categories,
    required this.initialAmount,
    required this.initialDate,
  });

  final List<Category> categories;
  final Money initialAmount;
  final CivilDate initialDate;

  @override
  State<_ReplacementDialog> createState() => _ReplacementDialogState();
}

class _ReplacementDialogState extends State<_ReplacementDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: (widget.initialAmount.cents / 100).toStringAsFixed(2),
  );
  late String _category = widget.categories.first.id;
  late CivilDate _date = widget.initialDate;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (picked != null && mounted) {
      setState(() => _date = CivilDate.fromDateTime(picked));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Create Replacement Target'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final category in widget.categories)
                DropdownMenuItem(
                  value: category.id,
                  child: Text(category.name),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _category = value);
            },
          ),
          TextField(
            key: const ValueKey('replacement-amount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Target amount',
              prefixText: r'$',
            ),
          ),
          OutlinedButton(
            onPressed: _pickDate,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Save by ${formatDate(_date)}'),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final amount = Money.tryParse(_amount.text);
          if (amount == null || !amount.isPositive) return;
          Navigator.pop(context, (
            categoryId: _category,
            amount: amount,
            date: _date,
          ));
        },
        child: const Text('Create Target'),
      ),
    ],
  );
}

class _CostPicker extends StatelessWidget {
  const _CostPicker({required this.state, required this.asset});

  final BudgetState state;
  final Asset asset;

  @override
  Widget build(BuildContext context) {
    final linked = asset.linkedTransactionLineIds;
    final candidates = <({Transaction transaction, TransactionLine line})>[];
    for (final transaction in state.transactions) {
      if (transaction.transferAccountId != null) continue;
      for (final line in transaction.lines) {
        if (line.amount.isNegative && !linked.contains(line.id)) {
          candidates.add((transaction: transaction, line: line));
        }
      }
    }
    candidates.sort((a, b) => b.transaction.date.compareTo(a.transaction.date));
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.65,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                'Link an upgrade or repair',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Hint(
                'The initial purchase is already the initial cost. Link only '
                'later costs so they are not counted twice.',
              ),
            ),
            Expanded(
              child: candidates.isEmpty
                  ? const Center(child: Text('No unlinked transaction lines.'))
                  : ListView.builder(
                      itemCount: candidates.length > 100
                          ? 100
                          : candidates.length,
                      itemBuilder: (context, index) {
                        final candidate = candidates[index];
                        return ListTile(
                          title: Text(
                            candidate.transaction.payee.isEmpty
                                ? 'Cost'
                                : candidate.transaction.payee,
                          ),
                          subtitle: Text(
                            '${formatDay(candidate.transaction.date)} · '
                            '${candidate.line.memo.isEmpty ? 'No memo' : candidate.line.memo}',
                          ),
                          trailing: Text(
                            (-candidate.line.amount).formatDollars(),
                          ),
                          onTap: () =>
                              Navigator.pop(context, candidate.line.id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
