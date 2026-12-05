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
    this.allWriteTools = false,
    this.deviceId = 'cloud-mcp',
  }) : writeTools = writeTools ?? defaultWriteTools;

  /// Reads the Worker's settings. [pairingCode] is the code the app shows
  /// under Encrypted sync › Pair a device; [mode] is `read-only` (the
  /// default) or `read-write`; [writeTools] is a comma-separated list, or
  /// `all`.
  factory CloudConfig.parse({
    required String pairingCode,
    String? mode,
    String? writeTools,
    String? deviceId,
  }) {
    final tools = writeTools?.trim();
    final all = tools?.toLowerCase() == 'all';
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
      allWriteTools: all,
      writeTools: tools == null || tools.isEmpty || all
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

  /// Write tools offered in Read-write mode, unless [allWriteTools]. A name
  /// that isn't a write tool does nothing; no tool marks lines Reviewed
  /// (but `mark_imported_reviewed`, only for lines an import brought in) or
  /// deletes a budget, an account or a Category, because none exists.
  final Set<String> writeTools;

  /// `MCP_WRITE_TOOLS` is `all`: every write tool, this build's and those
  /// the app lists in its summary, so a tool added to the app is offered
  /// once the app has synced, without redeploying the server.
  final bool allWriteTools;

  /// Whether Read-write mode offers [name], one of this build's write tools.
  bool offers(String name) => allWriteTools || writeTools.contains(name);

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

  /// The tools this server lists without opening Drive: every read tool,
  /// and in Read-write mode the allowed write tools and `list_requests`.
  List<ToolSpec> get tools => [
    if (config.mode.allowsRead) ...BudgetTools.specs,
    if (config.mode.allowsWrite) ...[
      for (final spec in BudgetTools.writeSpecs)
        if (config.offers(spec.name)) spec,
      listRequestsSpec,
    ],
  ];

  /// [tools] as MCP's `tools/list` lists them.
  List<Map<String, Object?>> get toolList => _listed(tools);

  /// [tools], and with `MCP_WRITE_TOOLS` set to `all` the write tools the
  /// app lists in its summary that this build doesn't know. Without a
  /// summary, or when Drive can't be read, just [tools].
  Future<List<Map<String, Object?>>> listTools() async =>
      _listed([...tools, ...(await _published()).values]);

  /// Write tools the app lists in its summary that this build doesn't know.
  Future<Map<String, ToolSpec>> _published() async {
    if (!config.mode.allowsWrite || !config.allWriteTools) return const {};
    try {
      final listing = await McpFolder(
        drive: drive,
        budgetId: config.pairing.budgetId,
        key: config.pairing.key,
        codec: codec,
      ).open();
      final index = await listing?.readIndex();
      return {
        for (final json in index?['writeTools'] as List? ?? const [])
          if (ToolSpec.fromJson(json) case final spec?)
            if (spec.writes &&
                !BudgetTools.writeToolNames.contains(spec.name) &&
                !BudgetTools.neverToolNames.contains(spec.name) &&
                spec.name != listRequestsSpec.name)
              spec.name: spec,
      };
    } on SyncException {
      return const {};
    } on DriveException {
      return const {};
    }
  }

  static List<Map<String, Object?>> _listed(List<ToolSpec> specs) => [
    for (final spec in specs)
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
          // Only delete_transaction and delete_schedule remove anything,
          // and both are revertable.
          'destructiveHint': spec.destructive,
          'idempotentHint': !spec.writes,
          'openWorldHint': false,
        },
      },
  ];

  /// Runs one tool call for [client], the MCP client's announced name.
  /// [canWrite] is false for a connection approved read-only, which the
  /// Worker checks itself for the tools it lists without Drive.
  Future<ToolResult> call(
    String name,
    Map<String, Object?> arguments, {
    String client = '',
    bool canWrite = true,
  }) async {
    if (BudgetTools.neverToolNames.contains(name)) {
      return ToolResult.error(BudgetTools.neverMessage);
    }
    var offered = tools.any((spec) => spec.name == name);
    ToolSpec? published;
    if (!offered && !BudgetTools.specs.any((spec) => spec.name == name)) {
      published = (await _published())[name];
      if (published != null && !canWrite) {
        return ToolResult.error('This connection was approved read-only.');
      }
      offered = published != null;
    }
    if (!offered) {
      if (BudgetTools.writeToolNames.contains(name) ||
          name == listRequestsSpec.name) {
        return ToolResult.error(
          config.mode.allowsWrite
              ? 'This server doesn’t offer “$name”.'
              : 'This server is read-only.',
        );
      }
      return ToolResult.error('No tool named “$name”.');
    }

    final pairing = config.pairing;
    final request = ToolRequest(name, arguments);
    final writes =
        published != null || BudgetTools.writeToolNames.contains(name);
    if (writes) {
      final check = checkMcpRequest(request, now: _now(), published: published);
      if (check case final refusal?) {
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
      return await _run(name, request, arguments, client, writes: writes);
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
    String client, {
    required bool writes,
  }) async {
    final pairing = config.pairing;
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
