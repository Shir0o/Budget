import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:budget_core/budget_core.dart' show BudgetKey;

import 'drive.dart';
import 'envelope.dart';

/// The folder beside a budget's device folders where the phone or the Mac
/// leaves summaries for the cloud MCP server, and the server leaves edit
/// requests for the app (ADR 0004, amended). It holds no Events, so sync and
/// pairing pass over it, and every file in it is sealed with the Budget Key
/// like the rest.
///
/// - `index-<ms>.bin`: the newest summary's index, which names its files.
/// - `v-<name>-<hash>.bin`: one summary file, named by what it holds and a
///   hash of it, so an unchanged file is never uploaded again.
/// - `req-<ms>-<random>-<tool>.bin`: one edit the server saved for the app.
final class McpFolder {
  McpFolder({
    required this.drive,
    required this.budgetId,
    required this.key,
    this.codec,
  });

  /// The folder's name, which no device id can be: device ids are UUIDs.
  static const folderName = 'mcp';

  /// Whether [name] is this folder, or the one older builds wrote Events
  /// into. Neither is a device.
  static bool isFolderName(String name) =>
      name == folderName || name == 'cloud-mcp';

  final DriveGateway drive;
  final String budgetId;
  final BudgetKey key;

  /// Compresses summaries before they are sealed, and opens compressed
  /// ones. The app gzips; the server inflates with the platform's own
  /// decompressor, which costs far less CPU than decrypting the bytes it
  /// saves. Without one, summaries are written as plain JSON and a
  /// compressed one can't be opened.
  final McpCodec? codec;

  /// Lists the folder: three Drive calls. Null when the budget has no
  /// folder in Drive, or no `mcp` folder and [create] is false.
  Future<McpListing?> open({bool create = false}) async {
    final budgetFolder = await _find(budgetId, null);
    if (budgetFolder == null) return null;
    var folder = await _find(folderName, budgetFolder.id);
    if (folder == null) {
      if (!create) return null;
      final id = await drive.createFolder(
        folderName,
        folderId: budgetFolder.id,
      );
      folder = DriveFile(id: id, name: folderName, isFolder: true);
    }
    return McpListing._(this, folder.id, await drive.list(folder.id));
  }

  /// Whether the cloud MCP server is in use for this budget: its folder or
  /// this folder is in Drive. Only then does the app leave summaries.
  static bool inUse(Iterable<DriveFile> budgetChildren) =>
      budgetChildren.any((entry) => entry.isFolder && isFolderName(entry.name));

  Future<DriveFile?> _find(String name, String? parent) async {
    for (final entry in await drive.list(parent)) {
      if (entry.isFolder && entry.name == name) return entry;
    }
    return null;
  }

  String _sealName(String fileName) => '$budgetId/$folderName/$fileName';

  Future<Map<String, Object?>> _open(DriveFile file) async {
    final clear = await SealedFile.openBytes(
      name: _sealName(file.name),
      file: await drive.download(file.id),
      key: key,
    );
    final List<int> bytes;
    try {
      if (clear.length > 1 && clear[0] == 0x1f && clear[1] == 0x8b) {
        final codec = this.codec;
        if (codec == null) throw const SyncException('A compressed summary');
        bytes = await codec.inflate(Uint8List.fromList(clear));
      } else {
        bytes = clear;
      }
      return (jsonDecode(utf8.decode(bytes)) as Map).cast<String, Object?>();
    } on SyncException {
      rethrow;
    } on Object {
      // Never let an error message or FormatException source (decrypted
      // budget text) escape.
      throw const SyncException('A summary can’t be read.');
    }
  }

  Future<void> _write(
    String folderId,
    String fileName,
    Map<String, Object?> body, {
    bool compress = false,
  }) async {
    final json = utf8.encode(jsonEncode(body));
    final codec = this.codec;
    final bytes = await SealedFile.sealBytes(
      name: _sealName(fileName),
      bytes: compress && codec != null ? await codec.deflate(json) : json,
      key: key,
    );
    await drive.upload(name: fileName, folderId: folderId, bytes: bytes);
  }
}

/// gzip for summaries: the app deflates, the server inflates.
abstract interface class McpCodec {
  Future<Uint8List> deflate(Uint8List bytes);
  Future<Uint8List> inflate(Uint8List bytes);
}

/// One edit request a cloud server left, as the app reads it.
final class McpPendingRequest {
  const McpPendingRequest({
    required this.id,
    required this.tool,
    required this.queuedAt,
    required this.fileId,
    this.body,
  });

  /// `<ms>-<random>`, from the file's name.
  final String id;
  final String tool;
  final DateTime queuedAt;
  final String fileId;

  /// The request: `tool`, `arguments`, `client`, `queuedAt`. Null until
  /// [McpListing.readRequests] opens it.
  final Map<String, Object?>? body;
}

/// What the `mcp` folder held when it was listed.
final class McpListing {
  McpListing._(this._folder, this.folderId, this.files);

  final McpFolder _folder;
  final String folderId;
  final List<DriveFile> files;

  static final _index = RegExp(r'^index-(\d+)\.bin$');
  static final _request = RegExp(r'^req-(\d+)-([0-9a-f]+)-([a-z_]+)\.bin$');

  /// The index files, newest first.
  List<DriveFile> get indexes {
    final found = [
      for (final file in files)
        if (_index.hasMatch(file.name)) file,
    ];
    int stamp(DriveFile file) =>
        int.parse(_index.firstMatch(file.name)!.group(1)!);
    return found..sort((a, b) => stamp(b).compareTo(stamp(a)));
  }

  /// The newest index, or null when no app has left one: one download.
  Future<Map<String, Object?>?> readIndex() async {
    final newest = indexes.firstOrNull;
    return newest == null ? null : _folder._open(newest);
  }

  /// The summary file [fileName] as an index names it, or null when the
  /// folder doesn't hold it.
  Future<Map<String, Object?>?> read(String fileName) async {
    for (final file in files) {
      if (file.name == fileName) return _folder._open(file);
    }
    return null;
  }

  /// The edit requests waiting for the app, oldest first, from their names
  /// alone.
  List<McpPendingRequest> get pending {
    final found = <McpPendingRequest>[];
    for (final file in files) {
      final match = _request.firstMatch(file.name);
      if (match == null) continue;
      final ms = int.parse(match.group(1)!);
      found.add(
        McpPendingRequest(
          id: '$ms-${match.group(2)}',
          tool: match.group(3)!,
          queuedAt: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
          fileId: file.id,
        ),
      );
    }
    return found..sort((a, b) => a.id.compareTo(b.id));
  }

  /// [pending] with each request opened. One that doesn't open with the
  /// Budget Key is left out and left alone.
  Future<List<McpPendingRequest>> readRequests() async {
    final opened = <McpPendingRequest>[];
    for (final request in pending) {
      final file = files.firstWhere((f) => f.id == request.fileId);
      try {
        opened.add(
          McpPendingRequest(
            id: request.id,
            tool: request.tool,
            queuedAt: request.queuedAt,
            fileId: request.fileId,
            body: await _folder._open(file),
          ),
        );
      } on SyncException {
        continue;
      }
    }
    return opened;
  }

  /// Saves one edit request for the app, as the cloud server does for a
  /// write tool: one upload. Returns its id.
  Future<String> writeRequest({
    required String tool,
    required Map<String, Object?> arguments,
    required String client,
    DateTime? now,
  }) async {
    if (!RegExp(r'^[a-z_]+$').hasMatch(tool)) {
      throw ArgumentError.value(tool, 'tool');
    }
    final at = (now ?? DateTime.now()).toUtc();
    final random = Random.secure();
    final suffix = [
      for (var i = 0; i < 4; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final id = '${at.millisecondsSinceEpoch}-$suffix';
    await _folder._write(folderId, 'req-$id-$tool.bin', {
      'id': id,
      'tool': tool,
      'arguments': arguments,
      'client': client,
      'queuedAt': at.toIso8601String(),
    });
    return id;
  }

  /// Leaves a new summary: uploads each of [files] that changed, then a new
  /// index naming them, then deletes the requests in [done] (their outcome
  /// is in the index), summary files neither this index nor [previous]
  /// names, and indexes older than the last two. [previous] is the index
  /// [readIndex] gave, or null.
  Future<void> publish({
    required Map<String, Object?> index,
    required Map<String, Map<String, Object?>> files,
    Map<String, Object?>? previous,
    Iterable<String> done = const [],
    DateTime? now,
  }) async {
    final present = {for (final file in this.files) file.name};
    final names = <String, String>{};
    final uploads = <Future<void> Function()>[];
    for (final MapEntry(key: name, value: body) in files.entries) {
      final text = jsonEncode(body);
      final fileName =
          'v-${name.replaceAll('/', '_')}-${contentHash(text)}.bin';
      names[name] = fileName;
      if (present.contains(fileName)) continue;
      uploads.add(
        () => _folder._write(folderId, fileName, body, compress: true),
      );
    }
    // A change to an early month rewrites every month after it, so a sync
    // that applied edits can have dozens of files to send: a few at a time
    // instead of one after another. The index goes last, once every file
    // it names is there.
    await _inBatches(uploads);
    final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await _folder._write(folderId, 'index-$stamp.bin', {
      ...index,
      'files': names,
    }, compress: true);

    final keep = {
      ...names.values,
      ...((previous?['files'] as Map?)?.values.whereType<String>() ??
          const <String>[]),
    };
    await _inBatches([
      for (final id in done) () => _folder.drive.delete(id),
      for (final file in this.files)
        if (file.name.startsWith('v-') && !keep.contains(file.name))
          () => _folder.drive.delete(file.id),
      for (final old in indexes.skip(1)) () => _folder.drive.delete(old.id),
    ]);
  }

  /// Runs [tasks] [size] at a time, each batch finishing before the next.
  static Future<void> _inBatches(
    List<Future<void> Function()> tasks, {
    int size = 6,
  }) async {
    for (var i = 0; i < tasks.length; i += size) {
      final end = i + size < tasks.length ? i + size : tasks.length;
      await Future.wait([for (final task in tasks.sublist(i, end)) task()]);
    }
  }

  /// A short hash of [text], to name a summary file by what it holds. Not a
  /// security measure: the file is sealed either way.
  static String contentHash(String text) {
    var a = 0x811c9dc5;
    var b = 0x01000193 ^ text.length;
    for (final unit in text.codeUnits) {
      a = _mul32(a ^ unit, 0x01000193);
      b = _mul32(b ^ unit, 0x0100019b);
    }
    return a.toRadixString(16).padLeft(8, '0') +
        b.toRadixString(16).padLeft(8, '0');
  }

  /// `(a * b) mod 2^32` without leaving JavaScript's exact integers.
  static int _mul32(int a, int b) {
    final hi = (a >> 16) & 0xffff;
    final lo = a & 0xffff;
    return (lo * b + (((hi * b) & 0xffff) << 16)) & 0xffffffff;
  }
}
