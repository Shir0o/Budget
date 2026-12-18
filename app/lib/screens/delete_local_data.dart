import 'package:flutter/material.dart';

import '../budget_library.dart';
import '../services.dart';

/// Asks for confirmation, then erases every local budget, key, setting,
/// sign-in and MCP registry entry on this device.
Future<void> deleteAllLocalData(
  BuildContext context,
  BudgetLibrary library,
  AppServices services,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete all local data?'),
      content: const Text(
        'This erases every budget, key and setting on this device, and '
        'disconnects Google Drive. Synced files in Google Drive and the '
        'Cloud MCP Worker are not touched. This can’t be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const ValueKey('delete-local-data-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Delete all'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await library.deleteAll(services);
}
