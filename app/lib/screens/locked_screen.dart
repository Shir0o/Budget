import 'package:flutter/material.dart';

import '../theme.dart';

/// The lock screen (canvas: AppLock).
class LockedScreen extends StatelessWidget {
  const LockedScreen({
    super.key,
    required this.onFingerprint,
    required this.onScreenLock,
  });

  final VoidCallback onFingerprint;
  final VoidCallback onScreenLock;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 16,
              children: [
                Icon(Icons.lock_outline, size: 44, color: context.palette.ink),
                const Text(
                  'Budget is locked',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                ),
                Text(
                  'Unlock with your fingerprint or the phone’s screen lock.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: context.palette.muted),
                ),
                const SizedBox(height: 16),
                Semantics(
                  button: true,
                  label: 'Unlock with fingerprint',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: onFingerprint,
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: context.palette.card,
                        shape: BoxShape.circle,
                        border: Border.all(color: context.palette.fieldBorder),
                      ),
                      child: Icon(
                        Icons.fingerprint,
                        size: 40,
                        color: context.palette.accent,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: context.palette.card,
            border: Border(top: BorderSide(color: context.palette.cardBorder)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: SafeArea(
            top: false,
            child: OutlinedButton(
              onPressed: onScreenLock,
              child: const Text('Use screen lock'),
            ),
          ),
        ),
      ],
    ),
  );
}
