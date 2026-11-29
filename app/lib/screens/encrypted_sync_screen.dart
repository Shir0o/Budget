import 'package:budget_core/budget_core.dart';
import 'package:budget_mcp/exchange.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';

import '../drive_account.dart';
import '../services.dart';
import '../settings_widgets.dart';
import '../sync.dart';
import '../theme.dart';
import '../widgets.dart';
import 'pair_device_screen.dart';
import 'recovery_phrase_screen.dart';

/// Encrypted sync (canvas: Settings → Encrypted sync). While it is off it
/// offers Turn on sync; once on it shows the devices and syncs by hand.
///
/// Everything it writes goes to Google Drive's hidden app data folder and is
/// sealed with the Budget Key, so Google sees random file names, sizes and
/// timing only (ADR 0002). There is no server of ours.
class EncryptedSyncScreen extends StatefulWidget {
  const EncryptedSyncScreen({
    super.key,
    required this.engine,
    required this.services,
  });

  final BudgetEngine engine;
  final AppServices services;

  @override
  State<EncryptedSyncScreen> createState() => _EncryptedSyncScreenState();
}

class _EncryptedSyncScreenState extends State<EncryptedSyncScreen> {
  var _book = SyncBook.off;
  var _loaded = false;
  var _busy = false;
  var _message = <String>[];
  var _errors = <String>[];
  var _attention = <NeedsAttention>[];

  /// The Google account sync goes through, or null until one is connected.
  String? _driveAccount;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final budget = widget.engine.state.budget;
    final book = budget == null
        ? SyncBook.off
        : await widget.services.prefs.readSyncBook(budget.id);
    final account = await widget.services.driveSignIn.account();
    if (!mounted) return;
    setState(() {
      _book = book;
      _driveAccount = account;
      _loaded = true;
    });
    // Sync on open, as it does when the app starts (ticket 12).
    if (book.enabled && account != null) await _sync();
  }

  void _driveChanged(String? account) {
    final connectedNow = _driveAccount == null && account != null;
    setState(() => _driveAccount = account);
    // Connecting again after a lapse catches up straight away.
    if (connectedNow && _book.enabled) _sync();
  }

  Future<void> _setEnabled(bool enabled) async {
    final budget = widget.engine.state.budget;
    if (budget == null) return;
    final book = _book.copyWith(enabled: enabled);
    await widget.services.prefs.writeSyncBook(budget.id, book);
    if (!mounted) return;
    setState(() {
      _book = book;
      _message = enabled ? [] : ['Sync is off on this device.'];
      _errors = [];
      _attention = [];
    });
    if (enabled) {
      await _sync();
      if (!mounted) return;
      // The phrase is shown once, right after sync is turned on (ticket 12).
      await _showPhrase(requiresConfirmation: false);
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = [];
    });
    final run = await syncNow(engine: widget.engine, services: widget.services);
    if (!mounted) return;
    final outcome = run.sync;
    setState(() {
      _busy = false;
      _book = outcome.book;
      _attention = outcome.needsAttention;
      _errors = [?outcome.error, ?run.mcp.error];
      if (outcome.error == null) {
        _message = [
          outcome.pulled == 0 && outcome.pushed == 0
              ? 'Everything is up to date.'
              : '${_events(outcome.pulled)} from ${_from(outcome.others)}, '
                    '${_events(outcome.pushed)} from this one.',
          ?_requests(run.mcp) ?? _earlier(),
        ];
      }
    });
  }

  /// What the cloud MCP server's queued edits came to, or null when there
  /// were none.
  static String? _requests(McpExchangeOutcome mcp) {
    final parts = [
      if (mcp.applied > 0)
        mcp.applied == 1
            ? '1 edit from the cloud MCP server applied'
            : '${mcp.applied} edits from the cloud MCP server applied',
      if (mcp.refused > 0) '${mcp.refused} refused',
      if (mcp.waiting > 0) '${mcp.waiting} left for the phone',
    ];
    return parts.isEmpty ? null : '${parts.join(', ')}.';
  }

  /// What an earlier sync since the app opened did with the cloud MCP
  /// server's edits, when this one had none, so edits applied by a sync
  /// that ran on its own still show here.
  String? _earlier() {
    final (mcp, at) = lastCloudEdits(widget.services) ?? (null, null);
    if (mcp == null || at == null) return null;
    final text = _requests(mcp);
    return text == null ? null : 'At ${formatTime(at)}: $text';
  }

  static String _events(int count) =>
      count == 1 ? '1 change' : '$count changes';

  /// `the Mac`, `the Android` or `your other devices`.
  static String _from(List<String> others) {
    if (others.isEmpty) return 'your other devices';
    return others.map((platform) => 'the ${_platform(platform)}').join(' and ');
  }

  static String _platform(String platform) => switch (platform) {
    'android' => 'Android',
    'mac' => 'Mac',
    'cloud' => 'cloud MCP server',
    _ => 'other device',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const BackHeader(title: 'Encrypted sync'),
          Expanded(
            child: !_loaded
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    children: [
                      if (_errors.isNotEmpty) ...[
                        _Banner(
                          key: const ValueKey('sync-errors'),
                          icon: Icons.error_outline,
                          background: context.palette.problemPill,
                          foreground: context.palette.problemText,
                          lines: _errors,
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_book.enabled && _attention.isNotEmpty) ...[
                        _Banner(
                          key: const ValueKey('sync-attention'),
                          icon: Icons.report_outlined,
                          background: context.palette.problemPill,
                          foreground: context.palette.problemText,
                          lines: [
                            'Sync left something to check in Review:',
                            for (final item in _attention) item.message,
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      DriveAccountCard(
                        services: widget.services,
                        onChanged: _driveChanged,
                      ),
                      const SizedBox(height: 12),
                      if (_book.enabled) _on() else _off(),
                      if (_message.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _Banner(
                          key: const ValueKey('sync-message'),
                          icon: Icons.info_outline,
                          background: context.palette.summary,
                          foreground: context.palette.inkSoft,
                          lines: _message,
                        ),
                      ],
                      const SizedBox(height: 12),
                      const InfoNote(
                        'Google sees random file names, sizes and timing, '
                        'never a payee, an amount or a Category. The Budget '
                        'Key stays on your devices; no server of ours is '
                        'involved.',
                      ),
                    ],
                  ),
          ),
        ],
      ),
    ),
  );

  Widget _off() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      CardBox(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            const Text(
              'Turn on sync',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Text(
              'Your budget syncs between your own devices through Google '
              'Drive’s hidden app folder. Every file is sealed with this '
              'budget’s Budget Key before it leaves the device, so it works '
              'offline and catches up later.',
              style: TextStyle(
                fontSize: 14,
                color: context.palette.inkSoft,
                height: 1.45,
              ),
            ),
            FilledButton(
              key: const ValueKey('turn-on-sync'),
              onPressed: _busy || _driveAccount == null
                  ? null
                  : () => _setEnabled(true),
              child: Text(_busy ? 'Turning on…' : 'Turn on sync'),
            ),
          ],
        ),
      ),
      const InfoNote(
        'Sync is off by default. If you lose every device and the recovery '
        'phrase, the copy in Drive can’t be read again. That is deliberate: '
        'nobody else holds the key.',
      ),
    ],
  );

  Widget _on() {
    final lastSync = _book.lastSync;
    final rows = [
      SettingsRow(label: 'Status', value: 'On'),
      SettingsRow(
        label: 'Devices',
        value: _book.devices <= 1
            ? 'This device only'
            : '${_book.devices} devices',
      ),
      SettingsRow(
        label: 'Last sync',
        value: lastSync == null
            ? 'Not yet'
            : '${formatDate(CivilDate.fromDateTime(lastSync))}, '
                  '${formatTime(lastSync)}',
      ),
      SettingsRow(
        label: 'Budget',
        value: widget.engine.state.budget?.name ?? '',
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        SettingsCard(
          section: SettingsSection(title: 'Sync', rows: rows),
        ),
        CardBox(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              FilledButton(
                key: const ValueKey('sync-now'),
                onPressed: _busy || _driveAccount == null ? null : _sync,
                child: Text(_busy ? 'Syncing…' : 'Sync now'),
              ),
              OutlinedButton(
                key: const ValueKey('pair-device'),
                onPressed: _busy ? null : _openPair,
                child: const Text('Pair a device'),
              ),
              OutlinedButton(
                key: const ValueKey('turn-off-sync'),
                onPressed: _busy ? null : () => _confirmOff(),
                child: const Text('Turn off sync'),
              ),
              const Hint(
                'Turning sync off stops this device. Nothing is removed from '
                'the budget or from Drive.',
              ),
            ],
          ),
        ),
        CardBox(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              const Text(
                'Budget Key',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              Text(
                'The 24-word recovery phrase is the way back if you lose every '
                'device. Rotate the key if a device is lost or stolen: the '
                'budget is re-sealed, the old files are deleted, and the other '
                'device has to pair again.',
                style: TextStyle(
                  fontSize: 14,
                  color: context.palette.inkSoft,
                  height: 1.45,
                ),
              ),
              OutlinedButton(
                key: const ValueKey('rotate-key'),
                onPressed: _busy ? null : _rotate,
                child: const Text('Rotate the key'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Pushes the phrase screen. It asks for a fingerprint unless this is the
  /// first showing, right after sync was turned on or the key was rotated.
  Future<void> _showPhrase({bool requiresConfirmation = true}) async {
    final budget = widget.engine.state.budget;
    if (budget == null) return;
    final navigator = Navigator.of(context);
    final key = await widget.services.keys.keyFor(budget.id);
    if (!mounted) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => RecoveryPhraseScreen(
          services: widget.services,
          budgetKey: key,
          requiresConfirmation: requiresConfirmation,
        ),
      ),
    );
  }

  Future<void> _openPair() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          PairDeviceScreen(engine: widget.engine, services: widget.services),
    ),
  );

  /// Rotating makes a new key, seals a fresh snapshot with it, deletes every
  /// file the old key sealed, and leaves the other device unpaired until it
  /// scans the new code (ticket 12).
  Future<void> _rotate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rotate the key?'),
        content: const Text(
          'This makes a new Budget Key, re-seals the budget in Drive with it, '
          'and deletes every file the old key sealed. Your other device '
          'stops syncing until you pair it again with the new code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Rotate'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _message = [];
      _errors = [];
    });
    final outcome = await rotateKey(
      engine: widget.engine,
      services: widget.services,
      book: _book,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _book = outcome.book;
      _attention = const [];
      _errors = [?outcome.error];
      if (outcome.error == null) {
        _message = [
          'A new Budget Key is in place, and ${outcome.deletedFiles} old '
              'files are gone. Your other device must pair again.',
        ];
      }
    });
    if (outcome.error == null) await _showPhrase(requiresConfirmation: false);
  }

  Future<void> _confirmOff() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Turn off sync?'),
        content: const Text(
          'This device stops syncing. Nothing is removed from the budget, '
          'and the other device keeps its copy.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Turn off'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _setEnabled(false);
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.lines,
  });

  final IconData icon;
  final Color background;
  final Color foreground;
  final List<String> lines;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 18, color: foreground),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              for (final line in lines)
                Text(
                  line,
                  style: TextStyle(
                    fontSize: 13,
                    color: foreground,
                    height: 1.4,
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
