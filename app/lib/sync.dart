import 'dart:convert';

import 'package:budget_core/budget_core.dart';
import 'package:budget_mcp/exchange.dart';
import 'package:budget_simplefin/budget_simplefin.dart';
import 'package:budget_sync/budget_sync.dart';

import 'budget_library.dart';
import 'services.dart';

/// What one sync did: the Drive merge, then the cloud MCP server's
/// requests and summaries.
final class SyncRun {
  const SyncRun({required this.sync, this.mcp = const McpExchangeOutcome()});

  final SyncOutcome sync;
  final McpExchangeOutcome mcp;
}

/// Syncs run one at a time for a set of services: a sync on open, one from
/// the Sync screen and one after an applied request never overlap, so a
/// request is applied once.
final _lastRun = Expando<Future<void>>('sync');
final _lastEdits = Expando<(McpExchangeOutcome, DateTime)>('cloud edits');

/// The last sync since the app opened that applied or refused edits from
/// the cloud MCP server, and when it ran, so a sync that ran on its own
/// (on opening the app or coming back to it) still shows what it did.
(McpExchangeOutcome, DateTime)? lastCloudEdits(AppServices services) =>
    _lastEdits[services];

/// Runs one sync for the open budget: pulls every other device's folder,
/// merges the Events it finds, pushes this device's new ones into its own
/// folder, and saves this device's book (ticket 12). Then it applies the
/// edits the cloud MCP server left in Drive and leaves fresh summaries for
/// its read tools (ADR 0004, amended), when the server is in use.
///
/// The platform the manifest records is the Actor's, `android` or `mac`, so
/// the other device can name it without a device-name API.
Future<SyncRun> syncNow({
  required BudgetEngine engine,
  required AppServices services,
}) {
  final run = (_lastRun[services] ?? Future<void>.value()).then((_) async {
    final run = await _syncOnce(engine, services);
    if (run.mcp.applied > 0 || run.mcp.refused > 0) {
      _lastEdits[services] = (run.mcp, DateTime.now());
    }
    return run;
  });
  _lastRun[services] = run.then<void>((_) {}, onError: (_) {});
  return run;
}

Future<SyncRun> _syncOnce(BudgetEngine engine, AppServices services) async {
  engine.reloadFromLog();
  final budget = engine.state.budget;
  if (budget == null) {
    return const SyncRun(
      sync: SyncOutcome(
        book: SyncBook.off,
        pulled: 0,
        pushed: 0,
        needsAttention: [],
        error: 'Create the budget before turning on sync.',
      ),
    );
  }
  final key = await services.keys.keyFor(budget.id);
  final platform = engine.actor.value.split('@').last;
  final client = SyncClient(drive: services.drive);
  var book = await services.prefs.readSyncBook(budget.id);
  final outcome = await client.sync(
    engine: engine,
    key: key,
    book: book,
    platform: platform,
  );
  book = outcome.book;
  await services.prefs.writeSyncBook(budget.id, book);
  if (outcome.error != null || !book.enabled) return SyncRun(sync: outcome);
  await _shareBankBalances(
    client: client,
    services: services,
    budgetId: budget.id,
    deviceId: engine.deviceId,
    key: key,
  );

  final mcp =
      await McpExchange(
        drive: services.drive,
        key: key,
        codec: const GzipMcpCodec(),
      ).run(
        engine: engine,
        platform: platform,
        phoneSyncs: platform == 'mac' && outcome.platforms.contains('android'),
        // An applied request is one more change of this device's: it goes up
        // before the summaries, so the other device sees it on its next sync.
        pushApplied: () async {
          final again = await client.sync(
            engine: engine,
            key: key,
            book: book,
            platform: platform,
          );
          if (again.error == null) {
            book = again.book;
            await services.prefs.writeSyncBook(budget.id, book);
          }
        },
      );
  return SyncRun(sync: outcome, mcp: mcp);
}

/// Bank sync runs on the one device that holds the SimpleFIN access URL.
/// That device shares its last fetch's balances (app account ids, amounts
/// and dates, never the access URL) in its own sealed file; every device
/// keeps what the others shared, so the Mac shows the same badges as the
/// phone without linking SimpleFIN again. A device that no longer has a
/// connection empties its file, so its old balances stop showing. A failure
/// here never fails the sync.
Future<void> _shareBankBalances({
  required SyncClient client,
  required AppServices services,
  required String budgetId,
  required String deviceId,
  required BudgetKey key,
}) async {
  try {
    final shares = await client.readBankBalances(budgetId: budgetId, key: key);
    final mine = SharedBalances.fromBook(
      await services.prefs.readSimpleFinBook(),
    ).toJson();
    final held = shares[deviceId];
    final heldJson = held == null
        ? null
        : SharedBalances.fromJson(held).toJson();
    final changed = held == null
        ? (mine['balances'] as List).isNotEmpty || mine['lastFetch'] != null
        : jsonEncode(heldJson) != jsonEncode(mine);
    if (changed) {
      await client.writeBankBalances(
        budgetId: budgetId,
        deviceId: deviceId,
        key: key,
        body: {'sharedAt': DateTime.now().toUtc().toIso8601String(), ...mine},
      );
    }
    await services.prefs.writeSharedBankBalances(
      budgetId,
      SharedBalances.merge([
        for (final MapEntry(key: device, value: body) in shares.entries)
          if (device != deviceId) SharedBalances.fromJson(body),
      ]),
    );
  } on Object {
    // Drive, a file that won't open or one in an older shape: the balances
    // wait for the next sync.
    return;
  }
}

/// Syncs on its own when the app opens or comes back: only when sync is on,
/// Google is connected and the last sync is older than [after]. Returns
/// null when it didn't run.
Future<SyncRun?> syncIfDue({
  required BudgetEngine engine,
  required AppServices services,
  Duration after = const Duration(minutes: 5),
  DateTime? now,
}) async {
  final budget = engine.state.budget;
  if (budget == null || !services.driveSignIn.available) return null;
  final book = await services.prefs.readSyncBook(budget.id);
  if (!book.enabled) return null;
  final last = book.lastSync;
  if (last != null && (now ?? DateTime.now()).difference(last) < after) {
    return null;
  }
  try {
    if (await services.driveSignIn.account() == null) return null;
  } on Object {
    return null;
  }
  return syncNow(engine: engine, services: services);
}

/// Rotates the open budget's Budget Key (ticket 12): seals a fresh snapshot
/// under a new key, deletes the files the old one sealed, and keeps the new
/// key on this device. Every other device is unpaired until it joins again.
Future<RotationOutcome> rotateKey({
  required BudgetEngine engine,
  required AppServices services,
  required SyncBook book,
}) async {
  final budget = engine.state.budget;
  if (budget == null) {
    return RotationOutcome(
      book: book,
      snapshotEvents: 0,
      deletedFiles: 0,
      error: 'Create the budget before turning on sync.',
    );
  }
  final newKey = BudgetKey.generate();
  final outcome = await SyncClient(drive: services.drive).rotate(
    engine: engine,
    oldKey: await services.keys.keyFor(budget.id),
    newKey: newKey,
    book: book,
    platform: engine.actor.value.split('@').last,
  );
  if (outcome.error != null) return outcome;
  // The new key only replaces the old one once Drive is re-sealed, so a
  // failed rotation leaves this device exactly as it was.
  await services.keys.writeKey(budget.id, newKey);
  await services.prefs.writeSyncBook(budget.id, outcome.book);
  return outcome;
}

/// Disconnects one device from the open budget (ticket 12): keeps what its
/// folder holds in this budget, publishes one snapshot of every Event under
/// this device, and deletes the other folder. The key is not rotated, so a
/// lost or stolen device is locked out with [rotateKey] instead.
Future<DisconnectOutcome> disconnectDevice({
  required BudgetEngine engine,
  required AppServices services,
  required SyncBook book,
  required String deviceId,
}) async {
  final budget = engine.state.budget;
  if (budget == null) {
    return DisconnectOutcome(
      book: book,
      error: 'Create the budget before turning on sync.',
    );
  }
  final outcome = await SyncClient(drive: services.drive).disconnect(
    engine: engine,
    key: await services.keys.keyFor(budget.id),
    book: book,
    deviceId: deviceId,
  );
  if (outcome.error == null) {
    await services.prefs.writeSyncBook(budget.id, outcome.book);
  }
  return outcome;
}

/// What a pairing code did, for the Join screen.
final class JoinResult {
  const JoinResult({this.engine, this.error});

  /// The budget the device now holds, or null when the code was refused.
  final BudgetEngine? engine;

  /// What went wrong, or null when the budget is open.
  final String? error;
}

/// Joins another device's budget from its pairing code (ticket 12): reads the
/// budget straight from this Google account's Drive folder, keeps the key,
/// and makes the budget the open one. Nothing goes through a server.
Future<JoinResult> joinBudget({
  required BudgetLibrary library,
  required AppServices services,
  required String code,
}) async {
  final PairingPayload payload;
  try {
    payload = PairingPayload.parse(code);
  } on SyncException catch (error) {
    return JoinResult(error: error.message);
  }
  final outcome = await SyncClient(drive: services.drive)
      .join(budgetId: payload.budgetId, key: payload.key);
  final problem = outcome.error;
  if (problem != null) return JoinResult(error: problem);

  await services.keys.writeKey(payload.budgetId, payload.key);
  // Pairing starts this device's book over, so its own Events are written
  // again under the key it just learned.
  await services.prefs.writeSyncBook(
    payload.budgetId,
    SyncBook(enabled: true, devices: outcome.devices),
  );
  return JoinResult(
    engine: await library.join(id: payload.budgetId, events: outcome.events),
  );
}
