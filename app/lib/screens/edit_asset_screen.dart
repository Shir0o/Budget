import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../settings_widgets.dart';
import '../widgets.dart';

/// Creates an Asset or edits its fields. Assets are an analytical overlay:
/// this screen never asks for a Category or moves money.
class EditAssetScreen extends StatefulWidget {
  const EditAssetScreen({super.key, required this.engine, this.assetId});

  final BudgetEngine engine;
  final String? assetId;

  @override
  State<EditAssetScreen> createState() => _EditAssetScreenState();
}

class _EditAssetScreenState extends State<EditAssetScreen> {
  late final TextEditingController _name;
  late final TextEditingController _cost;
  late final TextEditingController _lifespan;
  late final TextEditingController _memo;
  late CivilDate _acquired;
  String? _problem;

  Asset? get _asset => widget.assetId == null
      ? null
      : widget.engine.state.asset(widget.assetId!);

  @override
  void initState() {
    super.initState();
    final asset = _asset;
    _name = TextEditingController(text: asset?.name ?? '');
    _cost = TextEditingController(
      text: asset == null
          ? ''
          : (asset.initialCost.cents / 100).toStringAsFixed(2),
    );
    _lifespan = TextEditingController(
      text: asset?.expectedLifespanDays?.toString() ?? '',
    );
    _memo = TextEditingController(text: asset?.memo ?? '');
    _acquired = asset?.acquiredDate ?? today();
  }

  @override
  void dispose() {
    _name.dispose();
    _cost.dispose();
    _lifespan.dispose();
    _memo.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_acquired.year, _acquired.month, _acquired.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (picked == null || !mounted) return;
    setState(() => _acquired = CivilDate.fromDateTime(picked));
  }

  void _save() {
    final name = _name.text.trim();
    final cost = Money.tryParse(_cost.text);
    final lifespanText = _lifespan.text.trim();
    final lifespan = lifespanText.isEmpty ? null : int.tryParse(lifespanText);
    if (name.isEmpty) {
      setState(() => _problem = 'Give the asset a name.');
      return;
    }
    if (cost == null || cost.isNegative) {
      setState(() => _problem = 'Enter a cost of zero or more, in dollars.');
      return;
    }
    if (lifespanText.isNotEmpty && (lifespan == null || lifespan <= 0)) {
      setState(() => _problem = 'Lifespan must be a positive number of days.');
      return;
    }
    final result = _asset == null
        ? widget.engine.execute(
            CreateAsset(
              name: name,
              acquiredDate: _acquired,
              initialCost: cost,
              expectedLifespanDays: lifespan,
              memo: _memo.text.trim(),
            ),
          )
        : widget.engine.execute(
            SetAssetFields(
              assetId: _asset!.id,
              name: name,
              acquiredDate: _acquired,
              initialCost: cost,
              expectedLifespanDays: lifespan,
              memo: _memo.text.trim(),
              replacementTargetCategoryId: _asset!.replacementTargetCategoryId,
            ),
          );
    if (result is Rejected) {
      setState(() => _problem = _message(result.reason));
      return;
    }
    Navigator.of(context).pop(true);
  }

  String _message(Rejection reason) => switch (reason) {
    Rejection.nameRequired => 'Give the asset a name.',
    Rejection.assetAmountMustBeNonNegative => 'The cost cannot be negative.',
    Rejection.assetDateOrLifespanInvalid => 'Check the date and lifespan.',
    _ => 'Could not save this asset.',
  };

  @override
  Widget build(BuildContext context) {
    final editing = _asset != null;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BackHeader(title: editing ? 'Edit asset' : 'New asset'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  const InfoNote(
                    'An asset is a record of something you own. It does not '
                    'change your accounts or Categories; it is only a way to '
                    'see what it costs over time and per use.',
                  ),
                  const SizedBox(height: 16),
                  LabeledField(
                    label: 'Name',
                    child: TextField(
                      key: const ValueKey('asset-name'),
                      controller: _name,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Camera, laptop, winter boots…',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  LabeledField(
                    label: 'Initial cost',
                    child: TextField(
                      key: const ValueKey('asset-cost'),
                      controller: _cost,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        prefixText: r'$',
                        hintText: '0.00',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  LabeledField(
                    label: 'Acquired',
                    child: OutlinedButton(
                      key: const ValueKey('asset-date'),
                      onPressed: _pickDate,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(formatDate(_acquired)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  LabeledField(
                    label: 'Expected lifespan in days (optional)',
                    child: TextField(
                      key: const ValueKey('asset-lifespan'),
                      controller: _lifespan,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        hintText: 'For example, 1095 for three years',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  LabeledField(
                    label: 'Memo (optional)',
                    child: TextField(
                      key: const ValueKey('asset-memo'),
                      controller: _memo,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        hintText: 'Model, serial-free notes, why you bought it',
                      ),
                    ),
                  ),
                  if (_problem != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _problem!,
                      key: const ValueKey('asset-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    key: const ValueKey('save-asset'),
                    onPressed: _save,
                    child: Text(editing ? 'Save changes' : 'Add asset'),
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
