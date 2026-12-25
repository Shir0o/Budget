import 'dart:io';

import 'package:budget_mcp/app_store.dart';
import 'package:test/test.dart';

void main() {
  group('KeychainStoreKeys', () {
    test('reads store-key:<budgetId> and accepts a 64-char hex key', () async {
      final valid = List.filled(64, 'a').join();
      String? account;
      final keys = KeychainStoreKeys(
        read: (name) {
          account = name;
          return '  $valid\n';
        },
      );

      expect(await keys.keyHex('budget-1'), valid);
      expect(account, 'store-key:budget-1');
    });

    test('missing or malformed values read as no key', () async {
      expect(
        await KeychainStoreKeys(read: (_) => null).keyHex('budget-1'),
        isNull,
      );
      expect(
        await KeychainStoreKeys(read: (_) => 'not-a-key').keyHex('budget-1'),
        isNull,
      );
      expect(
        await KeychainStoreKeys(read: (_) => List.filled(63, 'a').join())
            .keyHex('budget-1'),
        isNull,
      );
    });

    test(
      'the native reader returns null when the Keychain has no such item',
      () async {
        const keys = KeychainStoreKeys();
        expect(
          await keys.keyHex('missing-${DateTime.now().microsecondsSinceEpoch}'),
          isNull,
        );
      },
      skip: !Platform.isMacOS,
    );
  });
}
