import 'package:budget_mcp/tools.dart';
import 'package:budget_sync/core.dart';

/// The platform the cloud server's manifest records, beside `android` and
/// `mac`.
const cloudPlatform = 'cloud';

/// What the cloud MCP server may do, from the Worker's settings (ADR 0004).
final class CloudConfig {
  CloudConfig({
    required this.pairing,
    this.mode = McpMode.readOnly,
    Set<String>? writeTools,
    this.deviceId = 'cloud-mcp',
  }) : writeTools = writeTools ?? defaultWriteTools;

  /// Reads the Worker's settings. [pairingCode] is the code the app shows
  /// under Encrypted sync › Pair a device; [mode] is `read-only` (the
  /// default) or `read-write`; [writeTools] is a comma-separated list.
  factory CloudConfig.parse({
    required String pairingCode,
    String? mode,
    String? writeTools,
    String? deviceId,
  }) {
    final tools = writeTools?.trim();
    return CloudConfig(
      pairing: PairingPayload.parse(pairingCode),
      mode: switch (mode?.trim().toLowerCase()) {
        null || '' || 'read-only' || 'readonly' => McpMode.readOnly,
        'read-write' || 'readwrite' => McpMode.readWrite,
        'off' => McpMode.off,
        final other => throw ArgumentError.value(
          other,
          'mode',
          'Use read-only or read-write',
        ),
      },
      writeTools: tools == null || tools.isEmpty
          ? null
          : {
              for (final name in tools.split(','))
                if (name.trim().isNotEmpty) name.trim(),
            },
      deviceId: switch (deviceId?.trim()) {
        null || '' => 'cloud-mcp',
        final id => id,
      },
    );
  }

  /// The write tools a read-write cloud server offers unless told otherwise:
  /// fill a line's Category and Personal/Business (it stays Unreviewed),
  /// fix a payee, date or memo, and revert one of its own changes.
  static const defaultWriteTools = {
    'suggest_review',
    'update_transaction',
    'revert_change',
  };

  /// The budget's Drive folder and the Budget Key that opens it.
  final PairingPayload pairing;
  final McpMode mode;

  /// Write tools offered in Read-write mode. A name that isn't one of
  /// ticket 13's write tools does nothing; nothing can add a tool that
  /// deletes, because none exists. `mark_imported_reviewed`, the one tool
  /// that marks lines Reviewed (only lines an import brought in), is
  /// offered only when named here.
  final Set<String> writeTools;

  /// The Drive folder this server writes its own segments to.
  final String deviceId;
}

/// The MCP tools over the budget in Google Drive (ADR 0004, amended). A
/// call never opens the budget's Events: on Cloudflare's free plan a Worker
/// has 10 ms of CPU, too little to replay a budget. A read opens the
/// summaries the phone or the Mac left in the budget's `mcp` folder after
/// its last sync, and a write leaves an edit request there, which the app
/// applies through its own engine the next time it opens. Nothing is kept
/// between calls, and a call makes a handful of Drive requests.
final class CloudMcp {
  CloudMcp({
    required this.drive,
    required this.config,
    this.codec,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final DriveGateway drive;
  final CloudConfig config;

  /// Opens the app's compressed summaries; see [McpFolder.codec].
  final McpCodec? codec;
  final DateTime Function() _now;

  /// The tools this server lists: every read tool, and in Read-write mode
  /// the allowed write tools and `list_requests`.
  List<ToolSpec> get tools => [
    if (config.mode.allowsRead) ...BudgetTools.specs,
    if (config.mode.allowsWrite) ...[
      for (final spec in BudgetTools.writeSpecs)
        if (config.writeTools.contains(spec.name)) spec,
      listRequestsSpec,
    ],
  ];

  /// [tools] as MCP's `tools/list` lists them.
  List<Map<String, Object?>> get toolList => [
    for (final spec in tools)
      {
        'name': spec.name,
        'description': spec.writes
            ? '${spec.description} Saved for the Budget app, which applies '
                  'it the next time it opens on the phone or the Mac; '
                  'list_requests shows the outcome.'
            : spec.description,
        'inputSchema': spec.inputSchema,
        'annotations': {
          'readOnlyHint': !spec.writes,
          // A write tool only adds or edits; nothing is deleted.
          'destructiveHint': false,
          'idempotentHint': !spec.writes,
          'openWorldHint': false,
        },
      },
  ];

  /// Runs one tool call for [client], the MCP client's announced name.
  Future<ToolResult> call(
    String name,
    Map<String, Object?> arguments, {
    String client = '',
  }) async {
    final offered = tools.any((spec) => spec.name == name);
    if (!offered) {
      if (BudgetTools.writeToolNames.contains(name) ||
          name == listRequestsSpec.name) {
        return ToolResult.error(
          config.mode.allowsWrite
              ? 'This server doesn’t offer “$name”.'
              : 'This server is read-only.',
        );
      }
      if (BudgetTools.neverToolNames.contains(name)) {
        return ToolResult.error(
          'MCP can’t mark lines Reviewed or delete anything. Do it in the app.',
        );
      }
      return ToolResult.error('No tool named “$name”.');
    }

    final pairing = config.pairing;
    final request = ToolRequest(name, arguments);
    final writes = BudgetTools.writeToolNames.contains(name);
    if (writes) {
      if (checkMcpRequest(request, now: _now()) case final refusal?) {
        return refusal;
      }
    }
    if (name != 'list_budgets' && arguments['budgetId'] != pairing.budgetId) {
      return ToolResult.error(
        arguments['budgetId'] is String
            ? 'No budget with that id.'
            : '“budgetId” is required.',
      );
    }
    try {
      return await _run(name, request, arguments, client);
    } on SyncException catch (error) {
      return ToolResult.error(error.message);
    } on DriveException catch (error) {
      return ToolResult.error(error.message);
    }
  }

  Future<ToolResult> _run(
    String name,
    ToolRequest request,
    Map<String, Object?> arguments,
    String client,
  ) async {
    final pairing = config.pairing;
    final writes = BudgetTools.writeToolNames.contains(name);
    final listing = await McpFolder(
      drive: drive,
      budgetId: pairing.budgetId,
      key: pairing.key,
      codec: codec,
    ).open(create: true);
    if (listing == null) {
      return ToolResult.error('No synced budget uses that pairing code.');
    }

    if (writes) {
      final id = await listing.writeRequest(
        tool: name,
        arguments: {
          for (final entry in arguments.entries)
            if (entry.key != 'budgetId') entry.key: entry.value,
        },
        client: McpClient(client).name,
        now: _now(),
      );
      return ToolResult({
        'budgetId': pairing.budgetId,
        'requestId': id,
        'tool': name,
        'status': 'pending',
        'note':
            'Saved for the Budget app. It applies the next time Budget opens '
            'on the phone or the Mac; list_requests shows the outcome.',
      });
    }

    final index = await listing.readIndex();
    if (name == listRequestsSpec.name) {
      return ToolResult({
        'budgetId': pairing.budgetId,
        'pending': [
          for (final pending in listing.pending.reversed)
            {
              'requestId': pending.id,
              'tool': pending.tool,
              'queuedAt': pending.queuedAt.toIso8601String(),
            },
        ],
        'done': index?['requests'] ?? const [],
        'asOf': ?index?['builtAt'],
      });
    }
    return McpViewReads(
      files: _ListingFiles(listing, index),
      mode: config.mode,
      now: _now(),
    ).call(request);
  }
}

/// The summaries in one listing of the `mcp` folder, each opened at most
/// once a call.
final class _ListingFiles implements McpViewFiles {
  _ListingFiles(this._listing, this.index);

  final McpListing _listing;

  @override
  final Map<String, Object?>? index;

  final _opened = <String, Map<String, Object?>?>{};

  @override
  Future<Map<String, Object?>?> open(String name) async {
    if (_opened.containsKey(name)) return _opened[name];
    final fileName = (index?['files'] as Map?)?[name];
    final body = fileName is String ? await _listing.read(fileName) : null;
    return _opened[name] = body;
  }
}
