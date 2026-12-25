import 'dart:math';

import 'package:budget_core/budget_core.dart';

import 'drive.dart';
import 'envelope.dart';
import 'mcp_folder.dart';
import 'merge.dart';
import 'segment.dart';
import 'sync_book.dart';

/// What one sync run did, for the Encrypted sync screen.
final class SyncOutcome {
  const SyncOutcome({
    required this.book,
    required this.pulled,
    required this.pushed,
    required this.needsAttention,
    this.others = const [],
    this.platforms = const [],
    this.error,
  });

  /// This device's sync state after the run.
  final SyncBook book;

  /// Events this device took from other devices.
  final int pulled;

  /// This device's Events it wrote to its own folder.
  final int pushed;

  /// Invariants the merge left broken (ticket 06), for the Review queue.
  final List<NeedsAttention> needsAttention;

  /// The platforms of the other devices that contributed, `android` or
  /// `mac`, as their manifests say. Empty when nothing came from another
  /// device.
  final List<String> others;

  /// The platform of every other device folder this run read, whether or
  /// not it brought anything new: how a Mac knows a phone also syncs.
  final List<String> platforms;

  /// What went wrong, or null when the run finished.
  final String? error;
}

/// What a pairing found in Drive, for the Join screen.
final class JoinOutcome {
  const JoinOutcome({required this.events, required this.devices, this.error});

  /// Every Event the budget holds, whichever device wrote it, in HLC order.
  final List<Event> events;

  /// How many device folders contributed.
  final int devices;

  /// What went wrong, or null when the pairing read the budget.
  final String? error;
}

/// The device folders in Drive, for the Encrypted sync screen.
final class DevicesOutcome {
  const DevicesOutcome({this.devices = const [], this.error});

  /// Every device folder that still holds something, sorted by platform and
  /// then by id.
  final List<SyncDevice> devices;

  /// What went wrong, or null when Drive was read.
  final String? error;
}

/// What disconnecting one device did.
final class DisconnectOutcome {
  const DisconnectOutcome({required this.book, this.error});

  /// This device's sync state after the folder was removed.
  final SyncBook book;

  /// What went wrong, or null when the device is disconnected.
  final String? error;
}

/// What one key rotation did, for the Recovery phrase screen.
final class RotationOutcome {
  const RotationOutcome({
    required this.book,
    required this.snapshotEvents,
    required this.deletedFiles,
    this.error,
  });

  /// This device's sync state after the rotation.
  final SyncBook book;

  /// Events the fresh snapshot holds, which is the whole budget.
  final int snapshotEvents;

  /// Files the old key sealed, now deleted from Drive.
  final int deletedFiles;

  /// What went wrong, or null when the rotation finished.
  final String? error;
}

/// Moves one budget's Events through Drive, one folder per device, every
/// file sealed with the Budget Key (ticket 12, ADR 0002).
///
/// Pull is "read every other device's folder and merge"; push is "write this
/// device's new Events, and nothing else, into this device's own folder". A
/// file is never written by two devices.
final class SyncClient {
  SyncClient({required this.drive, this.snapshotEvery = 1000});

  final DriveGateway drive;

  /// How many of this device's own Events a snapshot compacts. 0 turns
  /// snapshots off.
  final int snapshotEvery;

  /// Runs one sync for [engine]'s open budget.
  ///
  /// [platform] is the device kind the manifest records, `android` or `mac`.
  Future<SyncOutcome> sync({
    required BudgetEngine engine,
    required BudgetKey key,
    required SyncBook book,
    String platform = 'android',
  }) async {
    final budget = engine.state.budget;
    if (budget == null) {
      return _failed(book, 'Create the budget before turning on sync.');
    }
    final budgetId = budget.id;
    final deviceId = engine.deviceId;
    try {
      // This device's folders, created once and then reused.
      final budgetFolder = await _folder(budgetId, null);
      final myFolder = await _folder(deviceId, budgetFolder);
      final deviceFolders = [
        for (final entry in await drive.list(budgetFolder))
          if (entry.isFolder && entry.name != McpFolder.folderName) entry,
      ];

      // Pull: every other device's segments and snapshots, then merge.
      final batches = <SyncBatch>[];
      final read = <String, List<DriveFile>>{};
      for (final folder in deviceFolders) {
        if (folder.name == deviceId) continue;
        final files = <DriveFile>[];
        batches.add(await _readDevice(folder, budgetId, key, read: files));
        read[folder.name] = files;
      }
      final merged = engine.merge([
        for (final batch in batches) ...batch.distinct,
      ]);

      // The cloud MCP server no longer writes segments (it leaves edit
      // requests instead), but older ones stay in its folder and every
      // device would open each of them on every sync. Fold them into one
      // snapshot of exactly what was just read, then delete the files read.
      for (final (i, folder)
          in deviceFolders.where((folder) => folder.name != deviceId).indexed) {
        final batch = batches[i];
        final files = read[folder.name]!
            .where((file) => isEventFile(file.name))
            .toList();
        if (batch.platform != 'cloud' || files.length < 2) continue;
        // The engine holds the rewritten Events for every redaction it
        // knows (ticket 11), so the snapshot is built from those, never the
        // raw Events read from the legacy folder.
        final current = {for (final event in engine.events) event.id: event};
        final events = [
          for (final event in batch.distinct) current[event.id] ?? event,
        ]..sort((a, b) => a.hlc.compareTo(b.hlc));
        if (events.isEmpty) continue;
        final snapshot = Snapshot(
          budgetId: budgetId,
          deviceId: folder.name,
          covered: events.last.hlc,
          events: events,
        );
        await _write(
          budgetId,
          folder.name,
          folder.id,
          snapshot.name,
          snapshot.toJson(),
          key,
        );
        for (final file in files) {
          if (file.name != snapshot.name) await drive.delete(file.id);
        }
      }

      // Push: this device's own Events only, into its own folder only.
      final own = [
        for (final event in engine.events)
          if (event.deviceId == deviceId) event,
      ];
      var uploaded = book.uploadedEvents.clamp(0, own.length);
      var seq = book.uploadedSeq;
      var snapshotted = book.snapshottedEvents;

      // A redaction rewrites Events that may already be in Drive, so this
      // device's own segments and snapshot still hold the old value.
      // Publish one fresh snapshot of the rewritten log and drop what came
      // before (ticket 11). Every device does this in its own folder.
      final redacted = {
        for (final event in engine.events)
          if (event.type == EventType.redacted &&
              !book.rewrittenFor.contains(event.id))
            event.id,
      };
      if (redacted.isNotEmpty && own.isNotEmpty) {
        for (final file in await drive.list(myFolder)) {
          if (isEventFile(file.name)) await drive.delete(file.id);
        }
        final snapshot = Snapshot(
          budgetId: budgetId,
          deviceId: deviceId,
          covered: own.last.hlc,
          events: own,
        );
        await _write(
          budgetId,
          deviceId,
          myFolder,
          snapshot.name,
          snapshot.toJson(),
          key,
        );
        uploaded = own.length;
        snapshotted = own.length;
      }

      final fresh = own.skip(uploaded).toList();
      for (var start = 0; start < fresh.length; start += Segment.maxEvents) {
        final events = fresh.sublist(
          start,
          min(start + Segment.maxEvents, fresh.length),
        );
        final segment = Segment(
          budgetId: budgetId,
          deviceId: deviceId,
          seq: ++seq,
          events: events,
        );
        await _write(
          budgetId,
          deviceId,
          myFolder,
          segment.name,
          segment.toJson(),
          key,
        );
        uploaded += events.length;
      }

      // A snapshot compacts this device's own Events, so a second device
      // starts from one file.
      if (snapshotEvery > 0 &&
          own.length >= snapshotEvery &&
          own.length - snapshotted >= snapshotEvery) {
        final snapshot = Snapshot(
          budgetId: budgetId,
          deviceId: deviceId,
          covered: own.last.hlc,
          events: own,
        );
        await _write(
          budgetId,
          deviceId,
          myFolder,
          snapshot.name,
          snapshot.toJson(),
          key,
        );
        snapshotted = own.length;
      }

      await _writeManifest(
        myFolder,
        DeviceManifest(
          deviceId: deviceId,
          platform: platform,
          latestSeq: seq,
          eventCount: own.length,
          updatedMs: DateTime.now().millisecondsSinceEpoch,
        ),
        budgetId,
        key,
      );

      final after = SyncBook(
        enabled: book.enabled,
        uploadedEvents: uploaded,
        uploadedSeq: seq,
        snapshottedEvents: snapshotted,
        // Only folders that hold a manifest or Events are devices: a
        // rotation leaves the other folders empty, and they rejoin when
        // their device pairs again.
        devices:
            1 +
            [
              for (final folder in deviceFolders)
                if (folder.name != deviceId &&
                    !McpFolder.isFolderName(folder.name) &&
                    (read[folder.name]?.isNotEmpty ?? false))
                  folder,
            ].length,
        lastSync: DateTime.now(),
        rewrittenFor: {...book.rewrittenFor, ...redacted},
      );
      return SyncOutcome(
        book: after,
        pulled: merged.length,
        pushed: fresh.length,
        needsAttention: needsAttention(engine.state),
        others: [
          for (final batch in batches)
            if (batch.events.isNotEmpty && batch.platform != null)
              batch.platform!,
        ],
        platforms: [
          for (final batch in batches)
            if (batch.platform != null) batch.platform!,
        ],
      );
    } on DriveException catch (error) {
      return _failed(book, error.message);
    } on SyncException catch (error) {
      return _failed(book, error.message);
    }
  }

  /// Writes [events], new Events of [deviceId] alone, into that device's
  /// own folder as segments numbered after [afterSeq], then its manifest
  /// counting [eventCount] Events in all. Unlike [sync] it pulls nothing:
  /// it is for a device that has just read every folder, such as the cloud
  /// MCP server, which can't hold the budget in memory twice. Returns what
  /// went wrong, or null.
  Future<String?> push({
    required String budgetId,
    required String deviceId,
    required List<Event> events,
    required int afterSeq,
    required int eventCount,
    required BudgetKey key,
    String platform = 'android',
  }) async {
    if (events.any((event) => event.deviceId != deviceId)) {
      throw ArgumentError.value(events, 'events', 'Only $deviceId’s own');
    }
    try {
      final budgetFolder = await _folder(budgetId, null);
      final myFolder = await _folder(deviceId, budgetFolder);
      var seq = afterSeq;
      for (var start = 0; start < events.length; start += Segment.maxEvents) {
        final segment = Segment(
          budgetId: budgetId,
          deviceId: deviceId,
          seq: ++seq,
          events: events.sublist(
            start,
            min(start + Segment.maxEvents, events.length),
          ),
        );
        await _write(
          budgetId,
          deviceId,
          myFolder,
          segment.name,
          segment.toJson(),
          key,
        );
      }
      await _writeManifest(
        myFolder,
        DeviceManifest(
          deviceId: deviceId,
          platform: platform,
          latestSeq: seq,
          eventCount: eventCount,
          updatedMs: DateTime.now().millisecondsSinceEpoch,
        ),
        budgetId,
        key,
      );
      return null;
    } on DriveException catch (error) {
      return error.message;
    } on SyncException catch (error) {
      return error.message;
    }
  }

  /// A run that stopped, keeping the book as it was.
  SyncOutcome _failed(SyncBook book, String message) => SyncOutcome(
    book: book,
    pulled: 0,
    pushed: 0,
    needsAttention: const [],
    error: message,
  );

  /// Joins another device's budget with the key from its QR code (ticket 12):
  /// reads every device folder under [budgetId] and returns the Events they
  /// hold. Nothing is written, so a wrong code changes nothing here or in
  /// Drive.
  Future<JoinOutcome> join({
    required String budgetId,
    required BudgetKey key,
  }) async {
    try {
      final budgetFolder = await _find(budgetId, null);
      if (budgetFolder == null) {
        return const JoinOutcome(
          events: [],
          devices: 0,
          error: 'No synced budget uses that code.',
        );
      }
      final events = <Event>[];
      var devices = 0;
      for (final folder in await drive.list(budgetFolder.id)) {
        if (!folder.isFolder || folder.name == McpFolder.folderName) continue;
        final batch = await _readDevice(folder, budgetId, key);
        if (batch.distinct.isEmpty) continue;
        events.addAll(batch.distinct);
        devices++;
      }
      if (events.any((event) => event.budgetId != budgetId)) {
        return const JoinOutcome(
          events: [],
          devices: 0,
          error: 'Those Events belong to another budget.',
        );
      }
      if (events.isEmpty) {
        return const JoinOutcome(
          events: [],
          devices: 0,
          error: 'That budget has nothing in Drive yet.',
        );
      }
      final seen = <String>{};
      return JoinOutcome(
        events: [
          for (final event in events)
            if (seen.add(event.id)) event,
        ]..sort((a, b) => a.hlc.compareTo(b.hlc)),
        devices: devices,
      );
    } on DriveException catch (error) {
      return JoinOutcome(events: const [], devices: 0, error: error.message);
    } on SyncException catch (error) {
      return JoinOutcome(events: const [], devices: 0, error: error.message);
    }
  }

  /// The device folders this budget holds in Drive, with the platform and
  /// last write each manifest names (ticket 12), for the Encrypted sync
  /// screen. An empty folder left by a rotation is not a device, and the MCP
  /// server's folder never is.
  Future<DevicesOutcome> devices({
    required String budgetId,
    required BudgetKey key,
  }) async {
    try {
      final budgetFolder = await _find(budgetId, null);
      if (budgetFolder == null) return const DevicesOutcome();
      final devices = <SyncDevice>[];
      for (final folder in await drive.list(budgetFolder.id)) {
        if (!folder.isFolder || McpFolder.isFolderName(folder.name)) continue;
        final files = await drive.list(folder.id);
        if (files.isEmpty) continue;
        DeviceManifest? manifest;
        for (final file in files) {
          if (file.name != DeviceManifest.fileName) continue;
          try {
            manifest = DeviceManifest.fromJson(
              await SealedFile.open(
                name: _name(budgetId, folder.name, file.name),
                file: await drive.download(file.id),
                key: key,
              ),
            );
          } on Object {
            // Sealed with another key, or not a manifest: list the folder,
            // with nothing to say about it.
          }
        }
        devices.add(
          SyncDevice(
            deviceId: folder.name,
            platform: manifest?.platform,
            updatedMs: manifest?.updatedMs,
          ),
        );
      }
      devices.sort((a, b) {
        final platform = (a.platform ?? '').compareTo(b.platform ?? '');
        return platform != 0 ? platform : a.deviceId.compareTo(b.deviceId);
      });
      return DevicesOutcome(devices: devices);
    } on DriveException catch (error) {
      return DevicesOutcome(error: error.message);
    } on SyncException catch (error) {
      return DevicesOutcome(error: error.message);
    }
  }

  /// Removes one device from this budget's sync (ticket 12): folds what its
  /// folder holds into this device's log, publishes one snapshot of every
  /// Event under this device's own folder so those Events outlive the
  /// folder, then deletes that device's folder.
  ///
  /// It does not rotate the key: a device that still holds the Budget Key can
  /// pair again, so a lost or stolen one is locked out with [rotate] instead.
  /// This device's own folder is never removed here.
  Future<DisconnectOutcome> disconnect({
    required BudgetEngine engine,
    required BudgetKey key,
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
    if (deviceId == engine.deviceId) {
      return DisconnectOutcome(
        book: book,
        error: 'This device can’t disconnect itself. Turn sync off instead.',
      );
    }
    if (McpFolder.isFolderName(deviceId)) {
      return DisconnectOutcome(
        book: book,
        error: 'That folder belongs to the cloud MCP server, not a device.',
      );
    }
    final budgetId = budget.id;
    try {
      final budgetFolder = await _find(budgetId, null);
      if (budgetFolder == null) {
        return DisconnectOutcome(
          book: book,
          error: 'This budget isn’t in Drive yet.',
        );
      }
      DriveFile? target;
      // This device always remains, whether or not its folder is in Drive.
      var remaining = 1;
      for (final entry in await drive.list(budgetFolder.id)) {
        if (!entry.isFolder || McpFolder.isFolderName(entry.name)) continue;
        if (entry.name == deviceId) {
          target = entry;
        } else if (entry.name != engine.deviceId &&
            (await drive.list(entry.id)).isNotEmpty) {
          // An empty folder is a rotated-out device that must pair again,
          // not a device in the budget.
          remaining++;
        }
      }
      if (target == null) {
        return DisconnectOutcome(
          book: book,
          error: 'That device isn’t in Drive any more.',
        );
      }

      // Keep what the device wrote before its folder goes. A file the
      // current key can't open is from before a rotation, so its Events are
      // already out of the budget and can be skipped.
      final kept = (await _readDevice(
        target,
        budgetId,
        key,
        skipUnreadable: true,
      )).distinct;
      if (kept.isNotEmpty) engine.merge(kept);

      // Publish the whole log under this device's folder, so the removed
      // device's Events reach every remaining device from here.
      final events = engine.events;
      if (events.isNotEmpty) {
        final myFolder = await _folder(engine.deviceId, budgetFolder.id);
        final snapshot = Snapshot(
          budgetId: budgetId,
          deviceId: engine.deviceId,
          covered: events.last.hlc,
          events: events,
        );
        final present = [
          for (final file in await drive.list(myFolder))
            if (file.name == snapshot.name) file,
        ];
        if (present.isEmpty) {
          await _write(
            budgetId,
            engine.deviceId,
            myFolder,
            snapshot.name,
            snapshot.toJson(),
            key,
          );
        }
      }

      for (final file in await drive.list(target.id)) {
        await drive.delete(file.id);
      }
      await drive.delete(target.id);

      final own = [
        for (final event in engine.events)
          if (event.deviceId == engine.deviceId) event,
      ];
      return DisconnectOutcome(
        book: SyncBook(
          enabled: book.enabled,
          uploadedEvents: book.uploadedEvents,
          uploadedSeq: book.uploadedSeq,
          // The fresh snapshot holds this device's own Events too.
          snapshottedEvents: own.length,
          devices: remaining,
          lastSync: DateTime.now(),
          rewrittenFor: book.rewrittenFor,
        ),
      );
    } on DriveException catch (error) {
      return DisconnectOutcome(book: book, error: error.message);
    } on SyncException catch (error) {
      return DisconnectOutcome(book: book, error: error.message);
    }
  }

  /// Rotates the Budget Key (ticket 12, for a lost or stolen device): seals a
  /// fresh snapshot of every Event with [newKey], deletes every file the old
  /// key sealed, and starts this device's folder again.
  ///
  /// Every other device is unpaired by this: its key no longer opens anything,
  /// so it has to join again with the new QR code. [oldKey] must open what is
  /// in Drive, so rotating with a wrong key deletes nothing.
  Future<RotationOutcome> rotate({
    required BudgetEngine engine,
    required BudgetKey oldKey,
    required BudgetKey newKey,
    required SyncBook book,
    String platform = 'android',
  }) async {
    final budget = engine.state.budget;
    if (budget == null) {
      return _rotationFailed(book, 'Create the budget before turning on sync.');
    }
    final budgetId = budget.id;
    final deviceId = engine.deviceId;
    try {
      final budgetFolder = await _folder(budgetId, null);
      final deviceFolders = [
        for (final entry in await drive.list(budgetFolder))
          if (entry.isFolder) entry,
      ];
      try {
        await _prove(budgetId, deviceFolders, oldKey);
      } on SyncException {
        return _rotationFailed(
          book,
          'That isn’t this budget’s current Budget Key.',
        );
      }
      var deleted = 0;
      for (final folder in deviceFolders) {
        for (final file in await drive.list(folder.id)) {
          await drive.delete(file.id);
          deleted++;
        }
      }

      // The snapshot is now Drive's only copy of the log, so it holds every
      // Event from every device, not just this one's.
      final events = engine.events;
      final folderId =
          (await _find(deviceId, budgetFolder))?.id ??
          await drive.createFolder(deviceId, folderId: budgetFolder);
      final snapshot = Snapshot(
        budgetId: budgetId,
        deviceId: deviceId,
        covered: events.last.hlc,
        events: events,
      );
      await _write(
        budgetId,
        deviceId,
        folderId,
        snapshot.name,
        snapshot.toJson(),
        newKey,
      );
      final own = [
        for (final event in events)
          if (event.deviceId == deviceId) event,
      ];
      await _writeManifest(
        folderId,
        DeviceManifest(
          deviceId: deviceId,
          platform: platform,
          latestSeq: 0,
          eventCount: own.length,
          updatedMs: DateTime.now().millisecondsSinceEpoch,
        ),
        budgetId,
        newKey,
      );
      return RotationOutcome(
        book: SyncBook(
          enabled: book.enabled,
          uploadedEvents: own.length,
          snapshottedEvents: own.length,
          // New segments start at 1 again, beside the snapshot. The other
          // folders are empty now, so this is the only device.
          devices: 1,
          lastSync: DateTime.now(),
          rewrittenFor: book.rewrittenFor,
        ),
        snapshotEvents: events.length,
        deletedFiles: deleted,
      );
    } on DriveException catch (error) {
      return _rotationFailed(book, error.message);
    } on SyncException catch (error) {
      return _rotationFailed(book, error.message);
    }
  }

  /// A rotation that stopped, keeping the book as it was.
  RotationOutcome _rotationFailed(SyncBook book, String message) =>
      RotationOutcome(
        book: book,
        snapshotEvents: 0,
        deletedFiles: 0,
        error: message,
      );

  /// Opens one file under [budgetId] with [key], so a rotation with the wrong
  /// key is refused before anything is deleted.
  Future<void> _prove(
    String budgetId,
    List<DriveFile> folders,
    BudgetKey key,
  ) async {
    for (final folder in folders) {
      for (final file in await drive.list(folder.id)) {
        if (file.name != DeviceManifest.fileName && !isEventFile(file.name)) {
          continue;
        }
        await SealedFile.open(
          name: _name(budgetId, folder.name, file.name),
          file: await drive.download(file.id),
          key: key,
        );
        return;
      }
    }
  }

  /// The sealed file a cloud server keeps order offers in, inside its own
  /// device folder. It holds no Events, so sync and join pass over it.
  static const orderOffersFile = 'orders.json';

  /// The sealed file the device that runs bank sync shares its last fetch's
  /// balances in, inside its own device folder: app account ids, amounts and
  /// dates only, never the SimpleFIN access URL. It holds no Events, so sync
  /// and join pass over it.
  static const bankBalancesFile = 'bank.json';

  /// Replaces [deviceId]'s order offers with [body], sealed with [key].
  /// Returns why it failed, or null.
  Future<String?> writeOrderOffers({
    required String budgetId,
    required String deviceId,
    required BudgetKey key,
    required Map<String, Object?> body,
  }) => _writeSide(budgetId, deviceId, key, orderOffersFile, body);

  /// Every device's order offers, as the bodies [writeOrderOffers] sealed;
  /// where a device has two files, the one whose `checkedAt` is later.
  /// Empty when there are none. With [deviceId], only that device's folder
  /// is read, as the cloud server reads its own.
  Future<List<Map<String, Object?>>> readOrderOffers({
    required String budgetId,
    required BudgetKey key,
    String? deviceId,
  }) async => [
    ...(await _readSide(
      budgetId,
      key,
      orderOffersFile,
      stamp: 'checkedAt',
      only: deviceId,
    )).values,
  ];

  /// Replaces [deviceId]'s shared bank balances with [body], sealed with
  /// [key]. Returns why it failed, or null.
  Future<String?> writeBankBalances({
    required String budgetId,
    required String deviceId,
    required BudgetKey key,
    required Map<String, Object?> body,
  }) => _writeSide(budgetId, deviceId, key, bankBalancesFile, body);

  /// The bank balances each device shared, by device id, as the bodies
  /// [writeBankBalances] sealed; where a device has two files, the one whose
  /// `sharedAt` is later. Empty when there are none.
  Future<Map<String, Map<String, Object?>>> readBankBalances({
    required String budgetId,
    required BudgetKey key,
  }) => _readSide(budgetId, key, bankBalancesFile, stamp: 'sharedAt');

  Future<String?> _writeSide(
    String budgetId,
    String deviceId,
    BudgetKey key,
    String name,
    Map<String, Object?> body,
  ) async {
    try {
      final budgetFolder = await _folder(budgetId, null);
      final folder = await _folder(deviceId, budgetFolder);
      final old = [
        for (final file in await drive.list(folder))
          if (file.name == name) file,
      ];
      await _write(budgetId, deviceId, folder, name, body, key);
      // Delete the old copies only once the new one is in, so a failed
      // upload never loses what was there.
      for (final file in old) {
        await drive.delete(file.id);
      }
      return null;
    } on DriveException catch (error) {
      return error.message;
    } on SyncException catch (error) {
      return error.message;
    }
  }

  Future<Map<String, Map<String, Object?>>> _readSide(
    String budgetId,
    BudgetKey key,
    String name, {
    required String stamp,
    String? only,
  }) async {
    final budgetFolder = await _find(budgetId, null);
    if (budgetFolder == null) return const {};
    final bodies = <String, Map<String, Object?>>{};
    for (final folder in await drive.list(budgetFolder.id)) {
      if (!folder.isFolder || folder.name == McpFolder.folderName) continue;
      if (only != null && folder.name != only) continue;
      final files = [
        for (final file in await drive.list(folder.id))
          if (file.name == name) file,
      ];
      Map<String, Object?>? newest;
      for (final file in files) {
        final body = await SealedFile.open(
          name: _name(budgetId, folder.name, name),
          file: await drive.download(file.id),
          key: key,
        );
        final at = body[stamp] as String? ?? '';
        if (newest == null ||
            at.compareTo(newest[stamp] as String? ?? '') > 0) {
          newest = body;
        }
      }
      if (newest != null) bodies[folder.name] = newest;
    }
    return bodies;
  }

  /// The folder called [name] under [parent], made when it isn't there yet.
  Future<String> _folder(String name, String? parent) async =>
      (await _find(name, parent))?.id ??
      await drive.createFolder(name, folderId: parent);

  /// The folder called [name] under [parent], or null when there is none.
  Future<DriveFile?> _find(String name, String? parent) async {
    for (final entry in await drive.list(parent)) {
      if (entry.isFolder && entry.name == name) return entry;
    }
    return null;
  }

  /// Every Event [folder] holds, from its segments and snapshots, and the
  /// platform its manifest names. With [skipUnreadable], a file this key
  /// can't open (one from before a rotation) is passed over instead of
  /// failing the whole folder.
  Future<SyncBatch> _readDevice(
    DriveFile folder,
    String budgetId,
    BudgetKey key, {
    List<DriveFile>? read,
    bool skipUnreadable = false,
  }) async {
    final events = <Event>[];
    String? platform;
    for (final file in await drive.list(folder.id)) {
      if (file.name != DeviceManifest.fileName && !isEventFile(file.name)) {
        continue;
      }
      read?.add(file);
      try {
        final body = await SealedFile.open(
          name: _name(budgetId, folder.name, file.name),
          file: await drive.download(file.id),
          key: key,
        );
        if (file.name == DeviceManifest.fileName) {
          platform = DeviceManifest.fromJson(body).platform;
        } else {
          events.addAll(readEvents(body));
        }
      } on SyncException {
        if (!skipUnreadable) rethrow;
      }
    }
    return SyncBatch(deviceId: folder.name, platform: platform, events: events);
  }

  Future<void> _write(
    String budgetId,
    String deviceId,
    String folderId,
    String fileName,
    Map<String, Object?> body,
    BudgetKey key,
  ) async {
    final bytes = await SealedFile.seal(
      name: _name(budgetId, deviceId, fileName),
      body: body,
      key: key,
    );
    await drive.upload(name: fileName, folderId: folderId, bytes: bytes);
  }

  /// Replaces this device's manifest, deleting the old one first so Drive
  /// doesn't keep two files of the same name.
  Future<void> _writeManifest(
    String folderId,
    DeviceManifest manifest,
    String budgetId,
    BudgetKey key,
  ) async {
    for (final file in await drive.list(folderId)) {
      if (file.name == DeviceManifest.fileName) await drive.delete(file.id);
    }
    await _write(
      budgetId,
      manifest.deviceId,
      folderId,
      DeviceManifest.fileName,
      manifest.toJson(),
      key,
    );
  }

  /// What a sealed file is authenticated as: its whole path under the app
  /// data folder, so it can't be renamed into another device's or budget's.
  static String _name(String budgetId, String deviceId, String fileName) =>
      '$budgetId/$deviceId/$fileName';
}
