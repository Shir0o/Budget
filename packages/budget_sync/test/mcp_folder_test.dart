import 'dart:convert';

import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/core.dart';
import 'package:test/test.dart';

// The cloud MCP folder's summaries. Every value here is made up.
void main() {
  const budgetId = 'budget-1';
  final key = BudgetKey.generate();
  final drive = InMemoryDrive();

  Future<McpListing> listingWithIndex(String text) async {
    final budgetFolder =
        drive.folderAt([budgetId]) ?? await drive.createFolder(budgetId);
    final mcpFolder =
        drive.folderAt([budgetId, McpFolder.folderName]) ??
        await drive.createFolder(McpFolder.folderName, folderId: budgetFolder);
    final sealed = await SealedFile.sealBytes(
      name: '$budgetId/${McpFolder.folderName}/index-1.bin',
      bytes: utf8.encode(text),
      key: key,
    );
    await drive.upload(name: 'index-1.bin', folderId: mcpFolder, bytes: sealed);
    final opened = await McpFolder(
      drive: drive,
      budgetId: budgetId,
      key: key,
    ).open();
    return opened!;
  }

  test(
    'a malformed decrypted summary fails without repeating its text',
    () async {
      const sensitive = '{"secret":"synthetic-budget-value"';
      final listing = await listingWithIndex(sensitive);

      await expectLater(
        listing.readIndex(),
        throwsA(
          isA<SyncException>().having(
            (error) => error.toString(),
            'message',
            isNot(contains('synthetic-budget-value')),
          ),
        ),
      );
    },
  );

  test('a summary that is not a JSON object fails as unreadable', () async {
    final listing = await listingWithIndex('[]');

    await expectLater(listing.readIndex(), throwsA(isA<SyncException>()));
  });
}
