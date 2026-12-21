// needs libdox_tls (tool/build_tls.sh, tool/build_tls.ps1 on Windows)
@TestOn('linux || mac-os || windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:dox_http_server/src/connection/connection.dart'
    show Connection, pipelineCap;
import 'package:test/test.dart';

import 'tls_test.dart' as tls;

/// A client sends many requests and reads no answers: the server holds
/// only a few answers. When the client reads again, all the answers come.
void main() {
  const int total = 20000;
  Uint8List body = Uint8List(1000);

  setUpAll(() {
    tls.dir = Directory.systemTemp.createTempSync('dox-pipeline');
    tls.makeCert(1);
  });
  tearDownAll(() => tls.dir.deleteSync(recursive: true));

  for (bool secure in <bool>[false, true]) {
    for (bool wait in <bool>[false, true]) {
      test('${secure ? 'TLS' : 'plain'}, '
          '${wait ? 'a handler that waits' : 'a handler that does not wait'}: '
          'a client that does not read holds few answers', () async {
        DoxHttpServer server = await DoxHttpServer.bind(
          0,
          address: InternetAddress.loopbackIPv4,
          tls: secure ? tls.options(1) : null,
        );
        addTearDown(() => server.close(force: true));
        int handled = 0;
        server.listen((HttpRequest req) async {
          if (wait) await Future<void>.delayed(Duration.zero);
          handled++;
          req.response.contentLength = body.length;
          req.response.add(body);
          await req.response.close();
        });
        Connection? conn;
        Connection.testHook = (Connection c) => conn = c;
        addTearDown(() => Connection.testHook = null);

        Socket s = secure
            ? await SecureSocket.connect(
                InternetAddress.loopbackIPv4,
                server.port,
                onBadCertificate: (X509Certificate _) => true,
              )
            : await Socket.connect(InternetAddress.loopbackIPv4, server.port);
        addTearDown(s.destroy);
        int bytes = 0;
        Completer<void> done = Completer<void>();
        StreamSubscription<Uint8List> sub = s.listen(
          (Uint8List b) => bytes += b.length,
          onDone: done.complete,
          onError: done.completeError,
        );
        sub.pause();
        s.add(
          latin1.encode(
            '${'GET / HTTP/1.1\r\nHost: a\r\n\r\n' * (total - 1)}'
            'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
          ),
        );

        // the server stops when the socket is full
        int before = -1;
        while (handled != before) {
          before = handled;
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        expect(handled, inExclusiveRange(0, total));
        // the limit, and the answer that went over it (TLS adds a little)
        expect(conn!.unsent, lessThan(pipelineCap + 8 * 1024));
        expect(conn!.outBytes.length, lessThanOrEqualTo(2 * pipelineCap));

        sub.resume();
        await done.future.timeout(const Duration(seconds: 30));
        expect(handled, total);
        expect(bytes, greaterThan(total * body.length));
      });
    }
  }
}
