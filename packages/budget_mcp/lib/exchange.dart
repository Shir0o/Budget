/// The app's side of the cloud MCP server (ADR 0004, amended): after a sync,
/// apply the edit requests the server saved in Drive, then leave fresh
/// summaries for its read tools. It never imports `dart:io`.
library;

import 'package:budget_core/budget_core.dart';
import 'package:budget_sync/core.dart';

import 'tools.dart';

/// What one exchange did.
final class McpExchangeOutcome {
  const McpExchangeOutcome({
    this.applied = 0,
    this.refused = 0,
    this.waiting = 0,
    this.published = false,
    this.error,
  });

  /// Requests applied and refused this time.
  final int applied;
  final int refused;

  /// Requests left for the phone, which applies them first.
  final int waiting;

  /// Whether fresh summaries went to Drive.
  final bool published;

  /// What went wrong, or null.
  final String? error;
}

/// Applies the cloud server's requests through this device's engine and
/// publishes summaries, only for a budget whose Drive folder shows the
/// server is in use.
final class McpExchange {
  McpExchange({required this.drive, required this.key, this.codec});

  final DriveGateway drive;
  final BudgetKey key;

  /// gzip for the summaries; see [McpFolder.codec].
  final McpCodec? codec;

  /// How long the Mac leaves a request for the phone, so the two don't both
  /// apply it.
  static const macDelay = Duration(minutes: 10);

  /// Runs one exchange for [engine]'s budget. [platform] is `android` or
  /// `mac`. With [phoneSyncs] (another device is an Android phone), a Mac
  /// leaves requests younger than [macDelay] to it. [pushApplied] uploads
  /// what an applied request wrote, which is one more sync.
  Future<McpExchangeOutcome> run({
    required BudgetEngine engine,
    required String platform,
    bool phoneSyncs = false,
    Future<void> Function()? pushApplied,
    DateTime? now,
  }) async {
    final budget = engine.state.budget;
    if (budget == null) return const McpExchangeOutcome();
    final at = now ?? DateTime.now();
    final folder = McpFolder(
      drive: drive,
      budgetId: budget.id,
      key: key,
      codec: codec,
    );
    try {
      var listing = await folder.open();
      if (listing == null) {
        // The server's own folder from before requests is a sign it is in
        // use; a budget that never used it gets nothing.
        final root = await drive.list(null);
        final budgetFolder = root
            .where((entry) => entry.isFolder && entry.name == budget.id)
            .firstOrNull;
        if (budgetFolder == null ||
            !McpFolder.inUse(await drive.list(budgetFolder.id))) {
          return const McpExchangeOutcome();
        }
        listing = await folder.open(create: true);
        if (listing == null) return const McpExchangeOutcome();
      }
      final previous = await listing.readIndex();
      final earlier = [
        for (final result in previous?['requests'] as List? ?? const [])
          if (result is Map) result.cast<String, Object?>(),
      ];
      final done = {for (final result in earlier) result['requestId']};

      final writes = _EngineWrites(engine);
      final tools = BudgetTools(
        store: InMemoryMcpStore([
          McpBudget(
            id: budget.id,
            name: budget.name,
            store: platform,
            book: McpBook(mode: McpMode.readWrite),
            deviceId: engine.deviceId,
          ),
        ]),
        events: _EngineEvents(engine),
        writes: writes,
        now: () => at,
      );
      final results = <Map<String, Object?>>[];
      final handled = <String>[];
      var waiting = 0;
      for (final request in await listing.readRequests()) {
        if (done.contains(request.id)) {
          handled.add(request.fileId);
          continue;
        }
        if (platform == 'mac' &&
            phoneSyncs &&
            at.difference(request.queuedAt) < macDelay) {
          waiting++;
          continue;
        }
        // A request's change is named after the request, so one that went
        // in before a sync stopped halfway (here or on the other device) is
        // reported as applied, not tried again and refused.
        final groupId = requestGroupId(request.id);
        final earlierApply = _appliedBefore(
          engine,
          groupId,
          request.body!,
          platform,
        );
        if (earlierApply != null) {
          results.add(earlierApply);
          handled.add(request.fileId);
          continue;
        }
        writes.groupId = groupId;
        try {
          results.add(
            await applyMcpRequest(
              tools: tools,
              budgetId: budget.id,
              request: request.body!,
              platform: platform,
              now: at,
            ),
          );
        } finally {
          writes.groupId = null;
        }
        handled.add(request.fileId);
      }
      final applied = results.where((r) => r['status'] == 'applied').length;
      if (applied > 0) await pushApplied?.call();

      final views = buildMcpViews(
        events: engine.events,
        budgetId: budget.id,
        platform: platform,
        state: engine.state,
        requests: [...results.reversed, ...earlier],
        now: at,
      );
      await listing.publish(
        index: views.index,
        files: views.files,
        previous: previous,
        done: handled,
        now: at,
      );
      return McpExchangeOutcome(
        applied: applied,
        refused: results.length - applied,
        waiting: waiting,
        published: true,
      );
    } on DriveException catch (error) {
      return McpExchangeOutcome(error: error.message);
    } on SyncException catch (error) {
      return McpExchangeOutcome(error: error.message);
    }
  }
}

/// The change id an edit request's change gets: the same on every device,
/// so whichever device applied it, the others can see it went in.
String requestGroupId(String requestId) => 'mcp-$requestId';

/// The outcome of [request] when a change named [groupId] is already in
/// [engine]'s log, or null when it never went in. [platform] is this
/// device's.
Map<String, Object?>? _appliedBefore(
  BudgetEngine engine,
  String groupId,
  Map<String, Object?> request,
  String platform,
) {
  final event = engine.events
      .where((event) => event.groupId == groupId)
      .firstOrNull;
  if (event == null) return null;
  final summary = engine.history.entry(groupId)?.summary;
  return {
    'requestId': request['id'],
    'tool': request['tool'] as String? ?? '',
    'client': McpClient(request['client'] as String? ?? '').name,
    'queuedAt': request['queuedAt'],
    'status': 'applied',
    'groupId': groupId,
    if (summary != null) 'summary': redactText(summary),
    'appliedAt': DateTime.fromMillisecondsSinceEpoch(
      event.hlc.wallMs,
      isUtc: true,
    ).toIso8601String(),
    // Another device's change doesn't say which kind of device it was.
    if (event.deviceId == engine.deviceId) 'appliedBy': platform,
  };
}

final class _EngineEvents implements EventSource {
  _EngineEvents(this._engine);

  final BudgetEngine _engine;

  @override
  Future<List<Event>> events(McpBudget budget) async => _engine.events;
}

/// A request's Command, run on the app's own engine as `mcp:<client>`, so
/// the app's screens and its next sync see it at once.
final class _EngineWrites implements BudgetWrites {
  _EngineWrites(this._engine);

  final BudgetEngine _engine;

  /// The change id for the request being applied, or null for a fresh one.
  String? groupId;

  @override
  Future<CommandResult> write(
    McpBudget budget,
    Command command,
    Actor actor,
  ) async => _engine.execute(command, as: actor, groupId: groupId);
}
