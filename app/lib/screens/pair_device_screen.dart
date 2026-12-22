import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services.dart';
import '../settings_widgets.dart';
import '../theme.dart';
import '../widgets.dart';

/// Shows the QR code that adds the other device to this budget (ticket 12).
/// The code carries the Budget Key and the Drive budget id, and goes straight
/// from this screen to that camera, so no server or account is involved.
class PairDeviceScreen extends StatefulWidget {
  const PairDeviceScreen({
    super.key,
    required this.engine,
    required this.services,
    this.requiresConfirmation = true,
  });

  final BudgetEngine engine;
  final AppServices services;

  /// False only right after sync is turned on or the key is rotated, when
  /// the person has just acted and no check is needed.
  final bool requiresConfirmation;

  @override
  State<PairDeviceScreen> createState() => _PairDeviceScreenState();
}

class _PairDeviceScreenState extends State<PairDeviceScreen> {
  PairingPayload? _payload;
  String? _problem;

  @override
  void initState() {
    super.initState();
    if (widget.requiresConfirmation) {
      _confirm();
    } else {
      _load();
    }
  }

  /// The code is shown only after the fingerprint or screen lock says it is
  /// you, so a phone left unlocked doesn't hand out the budget's key.
  Future<void> _confirm() async {
    final services = widget.services;
    setState(() {
      _problem = null;
    });
    final supported = await services.authenticator.isSupported();
    final ok =
        supported &&
        await services.keepUnlocked(
          () => services.authenticator.authenticate(
            reason: 'Show the pairing code',
            biometricOnly: true,
          ),
        );
    if (!mounted) return;
    if (ok) {
      await _load();
    } else if (mounted) {
      setState(
        () => _problem = supported
            ? 'The pairing code is only shown after your fingerprint '
                  'confirms it is you.'
            : 'Set up a fingerprint or screen lock in your phone’s settings '
                  'first.',
      );
    }
  }

  Future<void> _load() async {
    final budget = widget.engine.state.budget;
    if (budget == null) return;
    final payload = PairingPayload(
      budgetId: budget.id,
      key: await widget.services.keys.keyFor(budget.id),
    );
    if (mounted) setState(() => _payload = payload);
  }

  @override
  Widget build(BuildContext context) {
    final payload = _payload;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BackHeader(title: 'Pair a device'),
            Expanded(
              child: payload != null
                  ? ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      children: [
                        CardBox(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 14,
                            children: [
                              const Text(
                                'Scan this on your other device',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Center(child: PairingQr(payload: payload)),
                              const Hint(
                                'Open Budget on the other device, choose '
                                'Settings → Join a device’s budget, and paste '
                                'this code if it can’t scan the square.',
                              ),
                              SelectableText(
                                payload.code,
                                key: const ValueKey('pairing-code'),
                                style: TextStyle(
                                  fontFamily: 'IBMPlexMono',
                                  fontSize: 11,
                                  color: context.palette.muted,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        const InfoNote(
                          'The code holds the Budget Key and the Drive id of '
                          'this budget, and nothing else. Don’t show it to '
                          'anyone, photograph it or send it: anyone who has it '
                          'can read the budget. The recovery phrase is the '
                          'other way to bring a device in.',
                        ),
                      ],
                    )
                  : _problem == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      children: [
                        InfoNote(_problem ?? ''),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          key: const ValueKey('show-pairing-code'),
                          onPressed: _confirm,
                          child: const Text('Try again'),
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

/// The pairing code as a square. It keeps the [payload] it was given and
/// draws its [PairingPayload.code], so there is one thing on screen.
class PairingQr extends StatelessWidget {
  const PairingQr({super.key, required this.payload, this.size = 220});

  final PairingPayload payload;
  final double size;

  @override
  Widget build(BuildContext context) => QrImageView(
    data: payload.code,
    version: QrVersions.auto,
    size: size,
    backgroundColor: Palette.light.card,
    // QR codes stay dark on light so cameras can read them.
    eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.square, color: Palette.light.ink),
    dataModuleStyle: QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.square,
      color: Palette.light.ink,
    ),
  );
}
