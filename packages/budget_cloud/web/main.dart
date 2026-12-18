// The JavaScript entry the Cloudflare Worker in mcp/ loads (ADR 0004). Built
// with `dart compile js -O2 web/main.dart -o ../../mcp/src/budget.dart.js`.
// The Worker does OAuth and MCP's JSON-RPC; this file runs the tools.
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:budget_cloud/budget_cloud.dart';
import 'package:budget_sync/core.dart';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

@JS('budgetMcp')
external set _budgetMcp(JSFunction handler);

@JS('console.error')
external void _log(JSString message);

@JS('budgetInflate')
external JSPromise<JSUint8Array> _inflate(JSUint8Array bytes);

/// gzip through the Worker's own DecompressionStream, which costs far less
/// CPU than the pure Dart cipher spends on the bytes it saves.
final class _StreamCodec implements McpCodec {
  const _StreamCodec();

  @override
  Future<Uint8List> deflate(Uint8List bytes) =>
      throw UnsupportedError('The server only reads summaries.');

  @override
  Future<Uint8List> inflate(Uint8List bytes) async =>
      (await _inflate(bytes.toJS).toDart).toDart;
}

@JS('fetch')
external JSPromise<_Response> _fetch(JSString url, _RequestInit init);

extension type _RequestInit._(JSObject _) implements JSObject {
  external factory _RequestInit({
    required JSString method,
    required JSAny headers,
    JSAny? body,
  });
}

extension type _Response._(JSObject _) implements JSObject {
  external int get status;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

/// Google Drive over the Worker's own fetch.
final class _FetchTransport implements DriveTransport {
  @override
  Future<DriveResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    Uint8List? body,
  }) async {
    try {
      final response = await _fetch(
        uri.toString().toJS,
        _RequestInit(
          method: method.toJS,
          headers: headers.jsify()!,
          body: body?.toJS,
        ),
      ).toDart;
      final bytes = (await response.arrayBuffer().toDart).toDart;
      return DriveResponse(status: response.status, body: bytes.asUint8List());
    } on Object {
      throw const DriveException('Couldn’t reach Google Drive');
    }
  }
}

final class _Token implements DriveAccess {
  const _Token(this.token);

  final String token;

  @override
  Future<String?> accessToken() async => token;
}

/// One request from the Worker, as JSON:
/// `{config: {pairingCode, mode, writeTools, deviceId}, accessToken,
/// method: "list" | "call" | "orders", name, arguments, client, canWrite,
/// messages}`. Answers `{tools: [...]}` for list (with an accessToken, also
/// the write tools the app lists in its summary) and `{text, isError}` for
/// call and for orders, the daily check of order emails (each message one
/// raw email).
Future<String> _handle(String json) async {
  try {
    final request = (jsonDecode(json) as Map).cast<String, Object?>();
    final config = (request['config'] as Map).cast<String, Object?>();
    final drive = GoogleDriveAppData(
      transport: _FetchTransport(),
      access: _Token(request['accessToken'] as String? ?? ''),
    );
    final cloudConfig = CloudConfig.parse(
      pairingCode: config['pairingCode'] as String? ?? '',
      mode: config['mode'] as String?,
      writeTools: config['writeTools'] as String?,
      deviceId: config['deviceId'] as String?,
    );
    if (request['method'] == 'orders') {
      final result = await OrderCheck(drive: drive, config: cloudConfig).run([
        for (final message in request['messages'] as List? ?? const [])
          if (message is String) message,
      ]);
      return jsonEncode({'text': result.text, 'isError': result.isError});
    }
    final cloud = CloudMcp(
      drive: drive,
      config: cloudConfig,
      codec: const _StreamCodec(),
    );
    if (request['method'] == 'list') {
      final withDrive = (request['accessToken'] as String? ?? '').isNotEmpty;
      return jsonEncode({
        'tools': withDrive ? await cloud.listTools() : cloud.toolList,
      });
    }
    final result = await cloud.call(
      request['name'] as String? ?? '',
      (request['arguments'] as Map?)?.cast<String, Object?>() ?? const {},
      client: request['client'] as String? ?? '',
      canWrite: request['canWrite'] != false,
    );
    return jsonEncode({'text': result.text, 'isError': result.isError});
  } on SyncException catch (error) {
    return _error(error.message);
  } on ArgumentError catch (error) {
    // Settings the Worker was deployed with; never echoes the pairing code.
    return _error('The server’s settings are wrong: ${error.message}');
  } on Object catch (error) {
    // Only the kind: an error message or stack can quote decrypted budget data.
    _log('budget-cloud: ${error.runtimeType}'.toJS);
    return _error('Something went wrong reading the budget.');
  }
}

String _error(String message) => jsonEncode({
  'text': jsonEncode({'error': message}),
  'isError': true,
});

void main() {
  // A Worker has no `window`, so the package's browser check fails. The
  // pure Dart ciphers need nothing from the host but random bytes.
  Cryptography.instance = DartCryptography.defaultInstance;
  _budgetMcp = ((JSString json) => _handle(
    json.toDart,
  ).then((text) => text.toJS).toJS).toJS;
}
