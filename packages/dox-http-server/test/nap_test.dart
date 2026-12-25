import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

/// [DoxHttpServer.working] must go back to 0: a count that stays up turns the
/// short sleep off for ever, one that is too low lets a handler wait for it.
void main() {
  late DoxHttpServer server;
  late Completer<void> inHandler;
  late Completer<void> release;

  setUp(() async {
    inHandler = Completer<void>();
    release = Completer<void>();
    server = await DoxHttpServer.bind(0, address: InternetAddress.loopbackIPv4);
    server.listen(_Handler(server, () => inHandler, () => release).call);
  });

  tearDown(() => server.close(force: true));

  Future<Socket> send(String path, [String more = '']) async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.write('GET $path HTTP/1.1\r\nhost: a\r\n$more\r\n');
    return s;
  }

  Future<void> idle() async {
    for (int i = 0; DoxHttpServer.working != 0; i++) {
      expect(i, lessThan(200), reason: 'still ${DoxHttpServer.working}');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('a handler counts until it answers', () async {
    Socket s = await send('/wait');
    await inHandler.future;
    expect(DoxHttpServer.working, 1);
    release.complete();
    expect(utf8.decode(await s.first), contains('200 OK'));
    expect(DoxHttpServer.working, 0);
    s.destroy();
  });

  test('a client that leaves before the answer', () async {
    Socket s = await send('/wait');
    await inHandler.future;
    s.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // the handler still works
    expect(DoxHttpServer.working, 1);
    release.complete();
    await idle();
  });

  test('a streamed answer counts until its end', () async {
    Socket s = await send('/stream');
    await inHandler.future;
    expect(DoxHttpServer.working, 1);
    release.complete();
    await idle();
    s.destroy();
  });

  test('a WebSocket counts until it closes', () async {
    WebSocket ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
    expect(DoxHttpServer.working, 1);
    await ws.close();
    await idle();
  });

  test('an HTTP/2 connection counts until it closes', () async {
    server.http2 = true;
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    s.write('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n');
    // an empty SETTINGS frame
    s.add(<int>[0, 0, 0, 4, 0, 0, 0, 0, 0]);
    await s.first;
    expect(DoxHttpServer.working, 1);
    s.destroy();
    await idle();
  });

  test('requests in short gaps, with timers beside them', () async {
    Socket s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    int timers = 0;
    Timer timer = Timer.periodic(
      const Duration(milliseconds: 1),
      (Timer _) => timers++,
    );
    StreamIterator<List<int>> answers = StreamIterator<List<int>>(s);
    for (int i = 0; i < 500; i++) {
      s.write('GET / HTTP/1.1\r\nhost: a\r\n\r\n');
      expect(await answers.moveNext(), isTrue);
      expect(utf8.decode(answers.current), endsWith('ok'));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    timer.cancel();
    expect(timers, greaterThan(0));
    expect(DoxHttpServer.working, 0);
    s.destroy();
  });
}

class _Handler {
  _Handler(this.server, this.inHandler, this.release);

  final DoxHttpServer server;
  final Completer<void> Function() inHandler;
  final Completer<void> Function() release;

  Future<void> call(HttpRequest req) async {
    HttpResponse res = req.response;
    switch (req.uri.path) {
      case '/wait':
        inHandler().complete();
        await release().future;
      case '/stream':
        res.bufferOutput = false;
        res.write('a');
        await res.flush();
        inHandler().complete();
        await release().future;
      case '/ws':
        WebSocket ws = await WebSocketTransformer.upgrade(req);
        ws.listen(null);
        return;
    }
    res.write('ok');
    await res.close();
  }
}
