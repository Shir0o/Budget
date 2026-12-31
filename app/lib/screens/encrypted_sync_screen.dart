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
/// sealed with the Budget Key, so Google sees encrypted files with structured
/// file names, sizes and timing only (ADR 0002). There is no server of ours.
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

  /// What the animated strip says while [_busy]: syncing, disconnecting or
  /// rotating.
  var _busyLabel = 'Syncing changes…';
  var _message = <String>[];
  var _errors = <String>[];
  var _attention = <NeedsAttention>[];

  /// The device folders Drive holds, as the last read found them.
  var _devices = <SyncDevice>[];
  String? _devicesError;
  int _devicesRequest = 0;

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
    // Load the Drive device list as the screen opens, before the automatic
    // sync runs. Otherwise a sync that is slow (or fails) leaves the screen
    // claiming this is the only device even when other folders are in Drive.
    if (book.enabled && account != null) {
      await _loadDevices();
      if (!mounted) return;
      await _sync();
    }
  }

  /// Reads every device folder's manifest, so the list can say which platform
  /// each device is and when it last synced. A Drive that can't be read keeps
  /// whatever the last read found.
  Future<void> _loadDevices() async {
    final budget = widget.engine.state.budget;
    if (budget == null) return;
    final request = ++_devicesRequest;
    DevicesOutcome outcome;
    try {
      final key = await widget.services.keys.keyFor(budget.id);
      outcome = await SyncClient(drive: widget.services.drive)
          .devices(budgetId: budget.id, key: key);
    } on Object catch (error) {
      if (!mounted || request != _devicesRequest) return;
      setState(() {
        _devicesError = error is DriveException
            ? error.message
            : 'Couldn’t read the devices in Drive.';
      });
      return;
    }
    if (!mounted || request != _devicesRequest) return;
    setState(() {
      _devices = outcome.devices;
      _devicesError = outcome.error;
    });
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
      if (!enabled) {
        _devicesRequest++;
        _devices = [];
        _devicesError = null;
      }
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
      _busyLabel = 'Syncing changes…';
      _message = [];
    });
    try {
      final run = await syncNow(
        engine: widget.engine,
        services: widget.services,
      );
      if (!mounted) return;
      final outcome = run.sync;
      // Read the folders while the strip is still up, so the list is already
      // current when the sync says it is done.
      if (outcome.error == null) {
        await _loadDevices();
        if (!mounted) return;
      }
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
    } on Object {
      // Never leave the sync mark spinning if something below SyncClient
      // throws after the book has already been written (for example an
      // unexpected response from an optional service).
      if (!mounted) return;
      final budget = widget.engine.state.budget;
      SyncBook? book;
      if (budget != null) {
        try {
          book = await widget.services.prefs.readSyncBook(budget.id);
        } on Object {
          book = null;
        }
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (book != null) _book = book;
        _errors = ['Couldn’t finish syncing. Try again.'];
      });
    }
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
                        'Google sees encrypted files with structured file names, '
                        'sizes and timing, never a payee, an amount or a '
                        'Category. The Budget '
                        'Key stays on your devices unless you configure Cloud '
                        'MCP: then the pairing code containing the Budget Key '
                        'is stored in your Cloudflare Worker secrets so the '
                        'MCP server can read and write synced snapshots.',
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
        'phrase, Drive’s copy can’t be read again: nobody else holds the key '
        'unless you deploy the Cloud MCP Worker (see below).',
      ),
    ],
  );

  Widget _on() {
    final lastSync = _book.lastSync;
    final listedDevices = _listedDevices().length;
    // The local book only refreshes once a sync finishes. While the device
    // list has already been read from Drive, use the newer count.
    final deviceCount = listedDevices > _book.devices
        ? listedDevices
        : _book.devices;
    final rows = [
      SettingsRow(label: 'Status', value: 'On'),
      SettingsRow(
        label: 'Devices',
        value: deviceCount <= 1 ? 'This device only' : '$deviceCount devices',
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
        _devicesCard(),
        CardBox(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (_busy)
                _Syncing(label: _busyLabel)
              else
                FilledButton(
                  key: const ValueKey('sync-now'),
                  onPressed: _driveAccount == null ? null : _sync,
                  child: const Text('Sync now'),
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

  /// The device folders Drive holds, the open one first and marked, each
  /// other one with a disconnect action.
  Widget _devicesCard() {
    final palette = context.palette;
    final devices = _listedDevices();
    final platforms = <String, int>{};
    for (final device in devices) {
      platforms.update(
        device.platform ?? '',
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        border: Border.all(color: palette.cardBorder),
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Text(
              'DEVICES',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.muted,
                letterSpacing: 0.72,
              ),
            ),
          ),
          for (final (index, device) in devices.indexed) ...[
            if (index > 0) Divider(height: 1, color: palette.divider),
            _DeviceRow(
              key: ValueKey('device-${device.deviceId}'),
              device: device,
              title: _deviceTitle(
                device,
                current: device.deviceId == widget.engine.deviceId,
                duplicate: (platforms[device.platform ?? ''] ?? 0) > 1,
              ),
              lastSeen: _lastSeen(device),
              current: device.deviceId == widget.engine.deviceId,
              onDisconnect: _busy ? null : () => _confirmDisconnect(device),
            ),
          ],
          if (_devicesError != null)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Hint(
                'Couldn’t read the devices in Drive. Sync again when you’re '
                'online.',
              ),
            ),
        ],
      ),
    );
  }

  /// Every device folder, plus this device when Drive doesn't know it yet, the
  /// open one first.
  List<SyncDevice> _listedDevices() {
    final current = widget.engine.deviceId;
    final seen = <String>{};
    final devices = <SyncDevice>[
      for (final device in _devices)
        if (seen.add(device.deviceId)) device,
    ];
    if (!seen.contains(current)) {
      devices.add(
        SyncDevice(
          deviceId: current,
          platform: widget.engine.actor.value.split('@').last,
          updatedMs: _book.lastSync?.millisecondsSinceEpoch,
        ),
      );
    }
    devices.sort((a, b) {
      final aCurrent = a.deviceId == current;
      final bCurrent = b.deviceId == current;
      if (aCurrent != bCurrent) return aCurrent ? -1 : 1;
      final platform = (a.platform ?? '').compareTo(b.platform ?? '');
      return platform != 0 ? platform : a.deviceId.compareTo(b.deviceId);
    });
    return devices;
  }

  /// `This Mac`, `This Android`, `Device`, or the platform with the last four
  /// id characters when two devices name the same platform.
  String _deviceTitle(
    SyncDevice device, {
    required bool current,
    required bool duplicate,
  }) {
    final label = switch (device.platform) {
      'android' => 'Android',
      'mac' => 'Mac',
      'cloud' => 'Cloud MCP server',
      _ => 'Device',
    };
    final name = duplicate ? '$label ${_shortId(device.deviceId)}' : label;
    if (!current) return name;
    return device.platform == null ? 'This device' : 'This $name';
  }

  /// `Android`, `Mac`, `cloud MCP server` or `device`, for a sentence.
  static String _deviceNoun(SyncDevice device) => switch (device.platform) {
    'android' => 'Android',
    'mac' => 'Mac',
    'cloud' => 'cloud MCP server',
    _ => 'device',
  };

  static String _shortId(String deviceId) {
    final id = deviceId.toUpperCase();
    return id.length <= 4 ? id : id.substring(id.length - 4);
  }

  /// `Synced just now`, `Synced 12 min ago`, `Synced Nov 21`.
  String _lastSeen(SyncDevice device) {
    final current = device.deviceId == widget.engine.deviceId;
    final ms =
        device.updatedMs ??
        (current ? _book.lastSync?.millisecondsSinceEpoch : null);
    if (ms == null) return 'Not synced yet';
    final at = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return 'Synced just now';
    if (diff.inMinutes < 60) return 'Synced ${diff.inMinutes} min ago';
    if (diff.inHours < 24) {
      return 'Synced ${diff.inHours} '
          '${diff.inHours == 1 ? 'hour' : 'hours'} ago';
    }
    if (diff.inDays == 1) return 'Synced yesterday';
    if (diff.inDays < 7) return 'Synced ${diff.inDays} days ago';
    return 'Synced ${formatDay(CivilDate.fromDateTime(at))}';
  }

  /// Removes another device's folder from Drive (ticket 12). The confirmation
  /// says what that does and does not do: a device that still holds the Budget
  /// Key can come back, so a lost one is locked out by rotating the key.
  Future<void> _confirmDisconnect(SyncDevice device) async {
    final noun = _deviceNoun(device);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Disconnect the $noun?'),
        content: const Text(
          'Its folder is removed from Drive, so sync stops seeing it, and the '
          'changes it made stay in your budget. A device that still has the '
          'Budget Key could sync again: if it’s lost or stolen, rotate the key '
          'after disconnecting.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _busyLabel = 'Disconnecting…';
      _message = [];
      _errors = [];
      _attention = [];
    });
    final outcome = await disconnectDevice(
      engine: widget.engine,
      services: widget.services,
      book: _book,
      deviceId: device.deviceId,
    );
    if (!mounted) return;
    if (outcome.error == null) {
      await _loadDevices();
      if (!mounted) return;
    }
    setState(() {
      _busy = false;
      _book = outcome.book;
      if (outcome.error == null) {
        _attention = needsAttention(widget.engine.state);
        _message = [
          'The $noun is disconnected. Its changes stay in the budget.',
        ];
      } else {
        _errors = [outcome.error!];
      }
    });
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
      _busyLabel = 'Rotating the key…';
      _message = [];
      _errors = [];
    });
    final outcome = await rotateKey(
      engine: widget.engine,
      services: widget.services,
      book: _book,
    );
    if (!mounted) return;
    if (outcome.error == null) {
      await _loadDevices();
      if (!mounted) return;
    }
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

/// One device in the Devices card: its platform, when it last synced, and a
/// badge when it is the one whose screen this is. Every other row carries a
/// disconnect action.
class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    super.key,
    required this.device,
    required this.title,
    required this.lastSeen,
    required this.current,
    this.onDisconnect,
  });

  final SyncDevice device;
  final String title;
  final String lastSeen;
  final bool current;
  final VoidCallback? onDisconnect;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final icon = switch (device.platform) {
      'mac' => Icons.laptop_mac_outlined,
      'android' => Icons.smartphone,
      'cloud' => Icons.cloud_outlined,
      _ => Icons.devices_other,
    };
    return InkWell(
      onTap: current ? null : onDisconnect,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            spacing: 12,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: palette.zeroPill,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 19, color: palette.inkSoft),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (current) const _ThisDeviceBadge(),
                      ],
                    ),
                    Text(
                      lastSeen,
                      style: TextStyle(fontSize: 12, color: palette.muted),
                    ),
                  ],
                ),
              ),
              if (!current)
                IconButton(
                  key: ValueKey('disconnect-${device.deviceId}'),
                  onPressed: onDisconnect,
                  tooltip: 'Disconnect $title',
                  icon: const Icon(Icons.link_off, size: 20),
                  color: palette.muted,
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The quiet teal pill that marks the device whose screen this is.
class _ThisDeviceBadge extends StatelessWidget {
  const _ThisDeviceBadge();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: palette.positivePill,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'This device',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: palette.positiveText,
        ),
      ),
    );
  }
}

/// The animated stand-in for the Sync now button while a sync, a disconnect or
/// a rotation is running. The sync mark turns while the label says what is
/// happening; with animations off it holds still.
class _Syncing extends StatefulWidget {
  const _Syncing({required this.label});

  final String label;

  @override
  State<_Syncing> createState() => _SyncingState();
}

class _SyncingState extends State<_Syncing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _spin.stop();
      _spin.value = 0;
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      liveRegion: true,
      label: widget.label,
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('sync-progress'),
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: palette.positivePill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: palette.cardBorder),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 10,
          children: [
            RotationTransition(
              turns: _spin,
              child: Icon(Icons.sync_rounded, size: 20, color: palette.accent),
            ),
            Flexible(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: palette.positiveText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
