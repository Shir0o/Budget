import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../settings_widgets.dart';
import '../theme.dart';
import '../widgets.dart';
import 'asset_detail_screen.dart';
import 'edit_asset_screen.dart';

/// Assets (canvas: Assets): durable things tracked for cost-of-ownership,
/// kept separate from the cash budget.
class AssetsScreen extends StatefulWidget {
  const AssetsScreen({super.key, required this.engine});

  final BudgetEngine engine;

  @override
  State<AssetsScreen> createState() => _AssetsScreenState();
}

class _AssetsScreenState extends State<AssetsScreen> {
  BudgetState get _state => widget.engine.state;

  Future<void> _add() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => EditAssetScreen(engine: widget.engine)),
    );
    if (added == true && mounted) setState(() {});
  }

  Future<void> _open(Asset asset) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AssetDetailScreen(engine: widget.engine, assetId: asset.id),
      ),
    );
    if (mounted) setState(() {});
  }

  void _logUse(Asset asset) {
    final result = widget.engine.execute(LogAssetUse(assetId: asset.id));
    if (result is Rejected && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.reason == Rejection.assetNotActive
                ? 'This asset is no longer active.'
                : 'Could not log a use.',
          ),
        ),
      );
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final assets = _state.assets;
    if (DesktopWindowScope.maybeOf(context) != null) {
      return _DesktopAssets(
        engine: widget.engine,
        state: _state,
        assets: assets,
        onAdd: _add,
        onOpen: _open,
        onUse: _logUse,
      );
    }
    return Scaffold(
      bottomNavigationBar: MainNav(
        engine: widget.engine,
        current: Section.assets,
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BackHeader(title: 'Assets'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Hint(
                      'Assets are durable things you own. They are an '
                      'analytical overlay: recording one never changes your '
                      'accounts, Categories or Ready to Assign.',
                    ),
                  ),
                  if (assets.isEmpty)
                    CardBox(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          const Text(
                            'Nothing tracked yet',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Hint(
                            'Add a camera, laptop, car or tool to see what it '
                            'costs per day and per use.',
                          ),
                        ],
                      ),
                    )
                  else
                    for (final asset in assets)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _AssetCard(
                          asset: asset,
                          metrics: _state.metricsFor(asset),
                          onTap: () => _open(asset),
                          onUse: asset.status == AssetStatus.active
                              ? () => _logUse(asset)
                              : null,
                        ),
                      ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('add-asset'),
                    onPressed: _add,
                    icon: const Icon(Icons.add),
                    label: const Text('Add asset'),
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

class _AssetCard extends StatelessWidget {
  const _AssetCard({
    required this.asset,
    required this.metrics,
    required this.onTap,
    required this.onUse,
  });

  final Asset asset;
  final AssetMetrics metrics;
  final VoidCallback onTap;
  final VoidCallback? onUse;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CardBox(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Text(
                          asset.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${formatDay(asset.acquiredDate)} · '
                          '${metrics.daysActive} days',
                          style: TextStyle(fontSize: 12, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                  _StatusChip(status: asset.status),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: _Figure(
                      label: 'Net cost',
                      value: metrics.netCost.formatDollars(),
                    ),
                  ),
                  Expanded(
                    child: _Figure(
                      label: 'Per day',
                      value: metrics.costPerDay.formatDollars(),
                    ),
                  ),
                  Expanded(
                    child: _Figure(
                      label: 'Per use',
                      value: metrics.costPerUse?.formatDollars() ?? '—',
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${metrics.totalUses} '
                      '${metrics.totalUses == 1 ? 'use' : 'uses'} logged',
                      style: TextStyle(fontSize: 12, color: palette.muted),
                    ),
                  ),
                  TextButton.icon(
                    key: ValueKey('asset-use-${asset.id}'),
                    onPressed: onUse,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('1 use'),
                  ),
                ],
              ),
              if (metrics.lifespanProgress case final int progress)
                LinearProgressIndicator(
                  value: progress / 100,
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(4),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final AssetStatus status;

  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      AssetStatus.active => 'Active',
      AssetStatus.retired => 'Retired',
      AssetStatus.sold => 'Sold',
    };
    final color = switch (status) {
      AssetStatus.active => context.palette.accent,
      AssetStatus.retired => context.palette.muted,
      AssetStatus.sold => context.palette.inkSoft,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, color: color)),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value});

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
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class _DesktopAssets extends StatelessWidget {
  const _DesktopAssets({
    required this.engine,
    required this.state,
    required this.assets,
    required this.onAdd,
    required this.onOpen,
    required this.onUse,
  });

  final BudgetEngine engine;
  final BudgetState state;
  final List<Asset> assets;
  final VoidCallback onAdd;
  final ValueChanged<Asset> onOpen;
  final ValueChanged<Asset> onUse;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget cell(String text, {int flex = 2, bool right = false}) => Expanded(
      flex: flex,
      child: Text(
        text,
        textAlign: right ? TextAlign.right : TextAlign.left,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13),
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BackHeader(title: 'Assets'),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Hint(
                      'Assets are an analytical overlay. They never change '
                      'accounts, Categories or Ready to Assign.',
                    ),
                  ),
                  const SizedBox(width: 16),
                  FilledButton.icon(
                    key: const ValueKey('add-asset-desktop'),
                    onPressed: onAdd,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add asset'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  CardBox(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: palette.divider),
                            ),
                          ),
                          child: Row(
                            children: [
                              cell('Asset'),
                              cell('Acquired'),
                              cell('Net cost', right: true),
                              cell('Per day', right: true),
                              cell('Per use', right: true),
                              cell('Uses', flex: 1, right: true),
                              const SizedBox(width: 56),
                            ],
                          ),
                        ),
                        if (assets.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('No assets tracked yet.'),
                          )
                        else
                          for (final asset in assets)
                            _DesktopAssetRow(
                              asset: asset,
                              metrics: state.metricsFor(asset),
                              onTap: () => onOpen(asset),
                              onUse: asset.status == AssetStatus.active
                                  ? () => onUse(asset)
                                  : null,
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

class _DesktopAssetRow extends StatelessWidget {
  const _DesktopAssetRow({
    required this.asset,
    required this.metrics,
    required this.onTap,
    required this.onUse,
  });

  final Asset asset;
  final AssetMetrics metrics;
  final VoidCallback onTap;
  final VoidCallback? onUse;

  @override
  Widget build(BuildContext context) {
    Widget cell(String text, {int flex = 2, bool right = false}) => Expanded(
      flex: flex,
      child: Text(
        text,
        textAlign: right ? TextAlign.right : TextAlign.left,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13),
      ),
    );
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.palette.divider)),
        ),
        child: Row(
          children: [
            cell(asset.name),
            cell(formatDay(asset.acquiredDate)),
            cell(metrics.netCost.formatDollars(), right: true),
            cell(metrics.costPerDay.formatDollars(), right: true),
            cell(metrics.costPerUse?.formatDollars() ?? '—', right: true),
            cell('${metrics.totalUses}', flex: 1, right: true),
            SizedBox(
              width: 56,
              child: IconButton(
                onPressed: onUse,
                tooltip: 'Log one use',
                icon: const Icon(Icons.add_circle_outline, size: 20),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
