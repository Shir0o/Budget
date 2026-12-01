import 'package:flutter/material.dart';

import '../services.dart';
import '../settings_widgets.dart';
import '../theme.dart';
import '../widgets.dart';

/// Turns the app lock on or off. It is off by default; the canvas has no
/// separate screen for this, so it follows the Settings card style.
class AppLockScreen extends StatefulWidget {
  const AppLockScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  String? _problem;

  /// The times the person can choose from, in minutes. 0 locks on every
  /// return.
  static const _timeouts = [0, 1, 5, 15, 60];

  static String _timeoutLabel(int minutes) => switch (minutes) {
    0 => 'Immediately',
    1 => '1 minute',
    60 => '1 hour',
    _ => '$minutes minutes',
  };

  Future<void> _pickTimeout() async {
    final services = widget.services;
    final current = services.lockTimeoutMinutes.value;
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Ask again after'),
        children: [
          for (final minutes in _timeouts)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(minutes),
              child: Row(
                spacing: 10,
                children: [
                  Icon(
                    minutes == current ? Icons.check : Icons.circle_outlined,
                    size: 18,
                    color: minutes == current
                        ? context.palette.accent
                        : context.palette.muted,
                  ),
                  Text(_timeoutLabel(minutes)),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await services.setLockTimeout(picked);
    if (mounted) setState(() {});
  }

  /// Changing the lock needs the phone's check to pass first, so a lock can
  /// neither be switched on by someone else nor left on with no way in.
  Future<void> _set(bool enabled) async {
    final services = widget.services;
    if (!await services.authenticator.isSupported()) {
      setState(
        () => _problem = 'Set up a fingerprint or screen lock in your phone’s settings first.',
      );
      return;
    }
    final ok = await services.keepUnlocked(
      () => services.authenticator.authenticate(
        reason: enabled ? 'Turn on app lock' : 'Turn off app lock',
        biometricOnly: false,
      ),
    );
    if (!ok) return;
    await services.setAppLockEnabled(enabled);
    if (mounted) setState(() => _problem = null);
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BackHeader(title: 'App lock'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                children: [
                  CardBox(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: ValueListenableBuilder(
                      valueListenable: widget.services.appLockEnabled,
                      builder: (context, enabled, _) => Row(
                        spacing: 12,
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Lock the app',
                                  style: TextStyle(fontSize: 15),
                                ),
                                Hint('Fingerprint or the phone’s screen lock'),
                              ],
                            ),
                          ),
                          Semantics(
                            label: 'Lock the app',
                            child: Switch(
                              key: const ValueKey('app-lock-switch'),
                              value: enabled,
                              onChanged: _set,
                              activeThumbColor: context.palette.card,
                              activeTrackColor: context.palette.accent,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (problem != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      problem,
                      style: TextStyle(
                        fontSize: 13,
                        color: context.palette.problemText,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  CardBox(
                    padding: EdgeInsets.zero,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const ValueKey('lock-timeout'),
                        onTap: _pickTimeout,
                        borderRadius: BorderRadius.circular(16),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: Row(
                            spacing: 12,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Ask again after',
                                      style: TextStyle(fontSize: 15),
                                    ),
                                    Hint(
                                      'Away from the app, before it locks. It '
                                      'always locks when it opens.',
                                    ),
                                  ],
                                ),
                              ),
                              ValueListenableBuilder<int>(
                                valueListenable:
                                    widget.services.lockTimeoutMinutes,
                                builder: (context, minutes, _) => Text(
                                  _timeoutLabel(minutes),
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: context.palette.muted,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right,
                                size: 20,
                                color: context.palette.muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const InfoNote(
                    'The budget locks when it opens, and again after you have '
                    'been away for as long as you choose. Your data is '
                    'encrypted on this phone whether the lock is on or not.',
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
