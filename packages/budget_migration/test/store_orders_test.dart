import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:budget_core/budget_core.dart';
import 'package:budget_migration/budget_migration.dart';
import 'package:test/test.dart';

// Issue 4. Every order, item and amount here is made up.

/// The columns of Amazon's order history export that matter, plus a few it
/// also has.
const _amazonCsv = '''
"Website","Order ID","Order Date","Currency","Unit Price","Total Owed","Quantity","Order Status","Ship Date","Product Name"
"Amazon.com","111-0000001-0000001","2026-11-02T18:32:10Z","USD","10.00","10.83","1","Closed","2026-11-03T09:00:00Z","Sample Notebook, 3-pack"
"Amazon.com","111-0000001-0000001","2026-11-02T18:32:10Z","USD","5.00","10.83","2","Closed","2026-11-03T09:00:00Z","Blue Pens"
"Amazon.com","111-0000001-0000001","2026-11-02T18:32:10Z","USD","20.00","21.65","1","Closed","2026-11-06T09:00:00Z","Desk Lamp"
"Amazon.com","111-0000002-0000002","2026-11-04T10:00:00Z","USD","8.00","8.66","1","Cancelled","Not Available","Cancelled Thing"
''';

/// Amazon's newer "Your Amazon Orders" export: `Order History.csv`, with a
/// byte order mark, Total Amount (the row's price with tax) and Original
/// Quantity in place of Total Owed and Quantity.
const _amazonOrderHistoryCsv =
    '\uFEFF'
    '''
ASIN,"Order Date","Order ID","Order Status","Original Quantity","Product Name","Ship Date","Total Amount","Unit Price","Unit Price Tax"
B000000001,"2026-11-02T18:32:10Z","111-0000003-0000003","Closed","1","Sample Mug","2026-11-03T09:00:00Z","10.83","10.00","0.83"
B000000002,"2026-11-02T18:32:10Z","111-0000003-0000003","Closed","2","Sample Socks","2026-11-03T09:00:00Z","21.66","10.00","0.83"
B000000003,"2026-11-04T10:00:00Z","111-0000004-0000004","Cancelled","1","Cancelled Thing","Not Available","8.66","8.00","0.66"
''';

/// A simple CSV for any store.
const _simpleCsv = '''
Date,Order,Item,Amount
11/05/2026,W-1,Paper towels,12.48
11/05/2026,W-1,Bananas,1.52
''';

final class _Budget {
  _Budget() {
    engine.execute(const CreateBudget(name: 'Home'));
    engine.execute(
      AddAccount(
        name: 'Card',
        type: AccountType.checking,
        startingBalance: const Money(100000),
        asOf: CivilDate(2026, 11, 1),
      ),
    );
    account = engine.state.accounts.single.id;
  }

  final engine = BudgetEngine(
    log: InMemoryEventLog(),
    deviceId: 'test',
    actor: Actor.userAndroid,
  );
  late final String account;

  void bank(String id, String payee, int cents, int day) => engine.execute(
    ImportBankTransactions(
      entries: [
        BankEntry(
          accountId: account,
          bankId: id,
          date: CivilDate(2026, 11, day),
          amount: Money(cents),
          description: payee,
        ),
      ],
    ),
  );
}

void main() {
  group('readStoreOrders', () {
    test('groups Amazon rows by order and shipment, skipping cancelled', () {
      final charges = readStoreOrders(utf8.encode(_amazonCsv), Store.amazon);

      // Two shipments plus the whole order.
      expect(charges, hasLength(3));
      expect(charges[0].date, CivilDate(2026, 11, 3));
      expect(charges[0].total, const Money(2166));
      expect(
        [for (final item in charges[0].items) item.name],
        ['Sample Notebook, 3-pack', 'Blue Pens ×2'],
      );
      expect(charges[1].date, CivilDate(2026, 11, 6));
      expect(charges[1].total, const Money(2165));
      expect(charges[2].date, CivilDate(2026, 11, 2));
      expect(charges[2].total, const Money(4331));
    });

    test('reads the CSV inside Amazon’s zip', () {
      final archive = Archive()
        ..add(
          ArchiveFile.bytes(
            'Retail.OrderHistory.1/Retail.OrderHistory.1.csv',
            utf8.encode(_amazonCsv),
          ),
        );
      final zip = ZipEncoder().encodeBytes(archive);

      expect(readStoreOrders(zip, Store.amazon), hasLength(3));
    });

    test('reads Amazon’s newer Order History.csv', () {
      final charges = readStoreOrders(
        utf8.encode(_amazonOrderHistoryCsv),
        Store.amazon,
      );

      expect(charges, hasLength(1));
      expect(charges.single.date, CivilDate(2026, 11, 3));
      expect(charges.single.total, const Money(3249));
      expect(
        [for (final item in charges.single.items) item.name],
        ['Sample Mug', 'Sample Socks ×2'],
      );
    });

    test('reads a simple date, order, item, amount CSV', () {
      final charges = readStoreOrders(utf8.encode(_simpleCsv), Store.walmart);

      expect(charges, hasLength(1));
      expect(charges.single.total, const Money(1400));
      expect(charges.single.date, CivilDate(2026, 11, 5));
    });

    test('refuses a file without the columns it needs', () {
      expect(
        () => readStoreOrders(utf8.encode('a,b\n1,2\n'), Store.amazon),
        throwsA(isA<StoreOrdersException>()),
      );
    });
  });

  group('matchStoreOrders', () {
    test('matches each shipment to the bank line with its amount', () {
      final budget = _Budget()
        ..bank('b-1', 'AMZN Mktp US*2K4AB', -2166, 4)
        ..bank('b-2', 'Amazon.com*9ZZ11', -2165, 8)
        ..bank('b-3', 'Corner Bistro', -2166, 4);
      final charges = readStoreOrders(utf8.encode(_amazonCsv), Store.amazon);

      final matches = matchStoreOrders(budget.engine.state, charges);

      expect(matches, hasLength(2));
      final byBank = {for (final m in matches) m.transaction.bankId: m};
      expect(byBank['b-1']!.memo(), 'Sample Notebook, 3-pack; Blue Pens ×2');
      expect(byBank['b-2']!.memo(), 'Desk Lamp');
    });

    test('same price on the same day goes by the words in the memo', () {
      const csv = '''
Date,Order,Item,Amount
11/05/2026,W-1,Sample Foam Earplugs 10 pair,14.19
11/05/2026,W-2,Sample Clip-on Sunglasses,14.19
''';
      final budget = _Budget()
        ..bank('b-1', 'WALMART.COM', -1419, 6)
        ..bank('b-2', 'WALMART.COM', -1419, 6);
      String id(String bankId) => budget.engine.state.transactions
          .firstWhere((t) => t.bankId == bankId)
          .id;
      budget.engine
        ..execute(EditTransaction(transactionId: id('b-1'), memo: 'Sunglasses'))
        ..execute(
          EditTransaction(transactionId: id('b-2'), memo: 'Earplug #home'),
        );
      final charges = readStoreOrders(utf8.encode(csv), Store.walmart);

      final matches = matchStoreOrders(budget.engine.state, charges);

      final byBank = {for (final m in matches) m.transaction.bankId: m};
      expect(byBank['b-1']!.memo(), 'Sample Clip-on Sunglasses');
      expect(byBank['b-2']!.memo(), 'Sample Foam Earplugs 10 pair');
    });

    test('a closer date still wins over memo words', () {
      const csv = '''
Date,Order,Item,Amount
11/05/2026,W-1,Sample Earplugs,14.19
''';
      final budget = _Budget()
        ..bank('b-1', 'WALMART.COM', -1419, 5)
        ..bank('b-2', 'WALMART.COM', -1419, 7);
      final far = budget.engine.state.transactions
          .firstWhere((t) => t.bankId == 'b-2')
          .id;
      budget.engine.execute(
        EditTransaction(transactionId: far, memo: 'Earplugs'),
      );
      final charges = readStoreOrders(utf8.encode(csv), Store.walmart);

      final match = matchStoreOrders(budget.engine.state, charges).single;

      expect(match.transaction.bankId, 'b-1');
    });

    test('leaves out a line outside the date window', () {
      final budget = _Budget()..bank('b-1', 'AMZN Mktp US', -2165, 20);
      final charges = readStoreOrders(utf8.encode(_amazonCsv), Store.amazon);

      expect(matchStoreOrders(budget.engine.state, charges), isEmpty);
    });

    test('split lines sum to the bank line and stay Unreviewed', () {
      final budget = _Budget()..bank('b-1', 'WALMART.COM 800-555', -1400, 6);
      final charges = readStoreOrders(utf8.encode(_simpleCsv), Store.walmart);
      final match = matchStoreOrders(budget.engine.state, charges).single;

      final result = budget.engine.execute(
        EditTransaction(
          transactionId: match.transaction.id,
          memo: match.memo(),
          lines: match.splitLines(),
        ),
      );

      expect(result, isA<Accepted>());
      final edited = budget.engine.state.transaction(match.transaction.id)!;
      expect(edited.memo, 'Paper towels; Bananas');
      expect(edited.lines, hasLength(2));
      expect(edited.lines.map((line) => line.memo), [
        'Paper towels',
        'Bananas',
      ]);
      expect(edited.lines.every((line) => !line.reviewed), isTrue);
      expect(budget.engine.state.reviewQueue, hasLength(2));
    });

    test('a split order is not offered again, and a line note stays', () {
      final budget = _Budget()..bank('b-1', 'WALMART.COM 800-555', -1400, 6);
      final charges = readStoreOrders(utf8.encode(_simpleCsv), Store.walmart);
      final line = budget.engine.state.transactions
          .firstWhere((t) => t.bankId == 'b-1')
          .lines
          .single;
      budget.engine.execute(
        EditTransaction(
          transactionId: budget.engine.state.transactions
              .firstWhere((t) => t.bankId == 'b-1')
              .id,
          lines: [
            LineInput(id: line.id, amount: line.amount, memo: 'Sample note'),
          ],
        ),
      );
      final match = matchStoreOrders(budget.engine.state, charges).single;

      budget.engine.execute(
        EditTransaction(
          transactionId: match.transaction.id,
          lines: match.splitLines(),
        ),
      );

      final edited = budget.engine.state.transaction(match.transaction.id)!;
      expect(edited.memo, isEmpty);
      expect(edited.lines.map((line) => line.memo), [
        'Sample note; Paper towels',
        'Bananas',
      ]);
      expect(matchStoreOrders(budget.engine.state, charges), isEmpty);
    });
  });
}
