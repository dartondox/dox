import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../utils/free_port.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/api_router.dart';
import 'requirements/handler.dart';

/// true when nothing listens on [port] any more
Future<bool> refused(int port) async {
  try {
    Socket s = await Socket.connect('127.0.0.1', port);
    s.destroy();
    return false;
  } on SocketException {
    return true;
  }
}

/// The server of this isolate only: no other isolate listens on the ports.
void main() {
  setUp(() {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        responseHandler: ResponseHandler(),
        routers: <Router>[ApiRouter()],
      ),
    );
  });

  for (String how in <String>['close', 'shutdown']) {
    test(
      '$how stops the additional ports while the main port drains',
      () async {
        int port = await freePort();
        int extra = await freePort();
        await Dox().server.listen(
          port,
          address: '127.0.0.1',
          additionalPorts: <int>[extra],
        );
        expect(await refused(extra), isFalse);

        // a request that is not sent to its end keeps the main port busy
        Socket open = await Socket.connect('127.0.0.1', port);
        open.write('GET /api/ping HTTP/1.1\r\nHost: x\r\n');
        await open.flush();
        await Future<void>.delayed(const Duration(milliseconds: 100));

        Future<void> closing = how == 'close'
            ? Dox().server.close()
            : Dox().server.shutdown(const Duration(seconds: 10));
        bool stopped = false;
        for (int i = 0; i < 40 && !stopped; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          stopped = await refused(extra);
        }
        expect(
          stopped,
          isTrue,
          reason: 'the additional port still takes connections',
        );

        open.destroy();
        await closing.timeout(const Duration(seconds: 15));
        expect(await refused(port), isTrue);
      },
    );
  }
}
