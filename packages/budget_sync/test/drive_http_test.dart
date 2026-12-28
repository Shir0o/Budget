import 'dart:io';

import 'package:budget_sync/budget_sync.dart';
import 'package:test/test.dart';

void main() {
  test('a stalled Drive response body times out', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentLength = 1000;
      request.response.write('x');
      await request.response.flush();
      // Deliberately leave the body incomplete: the old transport waited on
      // response chunks with no timeout and could spin forever.
    });

    final transport = HttpDriveTransport(
      timeout: const Duration(milliseconds: 150),
    );

    await expectLater(
      transport.send(
        method: 'GET',
        uri: Uri.parse('http://127.0.0.1:${server.port}/'),
        headers: const {},
      ),
      throwsA(
        isA<DriveException>().having(
          (error) => error.message,
          'message',
          'Google Drive timed out',
        ),
      ),
    );
  });
}
