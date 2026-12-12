import 'dart:typed_data';

import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/budget_sync.dart';
import 'package:flutter/material.dart';

import '../budget_library.dart';
import '../services.dart';
import '../settings_widgets.dart';
import '../shell.dart';
import '../theme.dart';
import '../widgets.dart';

/// Restores a `.budgetbackup` made by Export & backup. The archive is opened
/// with the 24-word recovery phrase, checked, and only then added to this
/// device; a failure never replaces the current budget.
class RestoreBackupScreen extends StatefulWidget {
  const RestoreBackupScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<RestoreBackupScreen> createState() => _RestoreBackupScreenState();
}

class _RestoreBackupScreenState extends State<RestoreBackupScreen> {
  final _phrase = TextEditingController();
  Uint8List? _bytes;
  String? _problem;
  var _busy = false;

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await widget.services.loader.pick(
        extensions: const ['budgetbackup'],
      );
      if (!mounted || bytes == null) return;
      setState(() {
        _bytes = bytes;
        _problem = null;
      });
    } on Exception {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not read that file.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final bytes = _bytes;
    final words = _phrase.text.trim().split(RegExp(r'\s+'));
    if (bytes == null) {
      setState(() => _problem = 'Choose a .budgetbackup file first.');
      return;
    }
    if (words.length != RecoveryPhrase.wordCount) {
      setState(() => _problem = 'Enter all 24 words of the recovery phrase.');
      return;
    }
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final library = BudgetLibraryScope.of(context);
    try {
      final phrase = await RecoveryPhrase.parse(words);
      final events = await Backup.open(bytes, phrase.key);
      if (events.isEmpty) {
        throw const BackupException('The backup contains no budget events.');
      }
      final budgetId = events.first.budgetId;
      if (events.any((event) => event.budgetId != budgetId)) {
        throw const BackupException(
          'The backup contains more than one budget.',
        );
      }
      final restored = BudgetState.replay(events);
      if (restored.budget == null || restored.budget!.id != budgetId) {
        throw const BackupException('The backup has no valid budget.');
      }

      final exists = library.entries.any((entry) => entry.id == budgetId);
      if (!mounted) return;
      if (exists) {
        final merge = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Budget already on this device'),
            content: Text(
              'This backup belongs to “${restored.budget!.name}”, which is '
              'already here. Restore will merge its history into this budget '
              'and use the backup’s key. Nothing is deleted.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Merge'),
              ),
            ],
          ),
        );
        if (merge != true) return;
      }

      await widget.services.keys.writeKey(budgetId, phrase.key);
      await library.join(id: budgetId, events: events);
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const DesktopShell()),
        (_) => false,
      );
    } on SyncException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } on BackupException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not restore that backup.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BackHeader(title: 'Restore backup'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                children: [
                  const InfoNote(
                    'Choose a .budgetbackup file and enter the 24-word recovery '
                    'phrase that belongs to it. The backup is checked before '
                    'anything on this device changes.',
                  ),
                  const SizedBox(height: 16),
                  CardBox(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('restore-pick-file'),
                          onPressed: _busy ? null : _pick,
                          icon: const Icon(Icons.folder_open_outlined),
                          label: Text(
                            bytes == null
                                ? 'Choose backup file'
                                : 'Choose another file',
                          ),
                        ),
                        if (bytes != null)
                          Text(
                            '${(bytes.length / 1024).ceil()} KB backup ready',
                            style: TextStyle(
                              color: context.palette.inkSoft,
                              fontSize: 13,
                            ),
                          ),
                        LabeledField(
                          label: 'Recovery phrase',
                          child: TextField(
                            key: const ValueKey('restore-phrase'),
                            controller: _phrase,
                            autocorrect: false,
                            enableSuggestions: false,
                            textCapitalization: TextCapitalization.none,
                            minLines: 1,
                            maxLines: 3,
                            style: const TextStyle(fontSize: 15),
                            decoration: const InputDecoration(
                              hintText: '24 words, separated by spaces',
                            ),
                          ),
                        ),
                        if (_problem != null)
                          Text(
                            _problem!,
                            key: const ValueKey('restore-error'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontSize: 13,
                            ),
                          ),
                        FilledButton(
                          key: const ValueKey('restore-submit'),
                          onPressed: _busy ? null : _restore,
                          child: Text(_busy ? 'Restoring…' : 'Restore budget'),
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
