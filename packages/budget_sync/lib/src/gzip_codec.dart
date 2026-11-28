import 'dart:io';
import 'dart:typed_data';

import 'mcp_folder.dart';

/// gzip from `dart:io`, for the app and tests.
final class GzipMcpCodec implements McpCodec {
  const GzipMcpCodec();

  @override
  Future<Uint8List> deflate(Uint8List bytes) async =>
      Uint8List.fromList(gzip.encode(bytes));

  @override
  Future<Uint8List> inflate(Uint8List bytes) async =>
      Uint8List.fromList(gzip.decode(bytes));
}
