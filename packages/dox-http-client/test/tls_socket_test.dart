import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_client/src/tls_socket.dart';
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/poller.dart';
import 'package:dox_io/tls.dart';
import 'package:test/test.dart';

/// [size] bytes that are not the same in each place.
Uint8List pattern(int size) {
  Uint8List bytes = Uint8List(size);
  for (int i = 0; i < size; i++) {
    bytes[i] = (i * 31 + (i >> 8)) & 0xFF;
  }
  return bytes;
}

final Uint8List raw = Uint8List(1 << 17);

/// Calls [step] again until it does not say [TlsResult.wait].
Future<int> until(int Function() step) async {
  for (int i = 0; i < 2000; i++) {
    int result = step();
    if (result != TlsResult.wait) return result;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  throw TimeoutException('the socket gives nothing');
}

void main() {
  late SecureServerSocket server;
  late TlsContext context;
  late List<int> fds;

  setUp(() async {
    Directory dir = Directory.systemTemp.createTempSync('dox_tls_socket_test');
    try {
      ProcessResult made = Process.runSync('openssl', <String>[
        ...<String>['req', '-x509', '-nodes', '-days', '2', '-newkey', 'ec'],
        ...<String>['-pkeyopt', 'ec_paramgen_curve:prime256v1'],
        ...<String>['-keyout', '${dir.path}/key.pem'],
        ...<String>['-out', '${dir.path}/cert.pem', '-subj', '/CN=a.test'],
        ...<String>['-addext', 'subjectAltName=DNS:a.test'],
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChain('${dir.path}/cert.pem')
          ..usePrivateKey('${dir.path}/key.pem')
          ..setAlpnProtocols(<String>['h2'], true),
      );
      context = TlsSocket.context(
        File('${dir.path}/cert.pem').readAsBytesSync(),
        http2: true,
      );
    } finally {
      dir.deleteSync(recursive: true);
    }
    fds = <int>[];
  });

  tearDown(() async {
    fds.forEach(c.closeSocket);
    context.close();
    await server.close();
  });

  Future<TlsSocket> dial() async {
    Uint8List address = InternetAddress.loopbackIPv4.rawAddress;
    int fd = c.dialSocket(address);
    fds.add(fd);
    // Windows: only an event of a poller says that a connect is up.
    Poller poller = Poller()..set(fd, c.epollOut, add: true, use: 0);
    expect(c.connect(fd, address, server.port), isTrue);
    for (int i = 0, state = 0; state == 0; i++) {
      expect(i, lessThan(1000));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      int events = 0;
      for (int n = poller.waitNow(), k = 0; k < n; k++) {
        if (poller.fdAt(k) == fd) events = poller.eventsAt(k);
      }
      state = c.dialState(fd, events);
      expect(state, isNot(-1));
    }
    poller
      ..remove(fd)
      ..close();
    TlsSocket socket = TlsSocket(
      fd,
      Tls.client(context, Uint8List.fromList('a.test'.codeUnits)),
    );
    addTearDown(socket.close);
    return socket;
  }

  test('two handshakes that end before the first data', () async {
    // the end of the first one is not lost: both use one output
    Future<Set<int>> all = server
        .take(2)
        .asyncMap((SecureSocket socket) async => (await socket.first).single)
        .toSet();
    List<TlsSocket> clients = <TlsSocket>[await dial(), await dial()];
    for (TlsSocket client in clients) {
      int result = await until(() => client.handshake(raw));
      expect(result & TlsSocket.h2, isNot(0));
    }
    for (int i = 0; i < 2; i++) {
      expect(clients[i].write(Uint8List.fromList(<int>[i]), 0, 1), 1);
      expect(clients[i].waits, isFalse);
    }
    Set<int> got = await all.timeout(const Duration(seconds: 5));
    expect(got, <int>{0, 1});
  });

  test('a small read keeps the records for the next one', () async {
    TlsSocket client = await dial();
    Future<SecureSocket> next = server.first;
    await until(() => client.handshake(raw));
    client.write(Uint8List(1), 0, 1);
    SecureSocket peer = await next;
    Uint8List sent = pattern(300000);
    peer.add(sent);
    // the first read then finds more than one record
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Uint8List got = Uint8List(sent.length);
    int at = 0;
    bool more = false;
    for (int size = 1; at < got.length; size = size * 3 % 40009) {
      int left = got.length - at;
      int n = size < left ? size : left;
      int count = client.more
          ? client.read(raw, got, at, n)
          : await until(() => client.read(raw, got, at, n));
      expect(count, greaterThan(0));
      more = more || client.more;
      at += count;
    }
    expect(more, isTrue);
    expect(got, sent);
    expect(client.read(raw, got, 0, 1), TlsResult.wait);
    peer.destroy();
  });

  test('a full socket: the records wait, and all arrive', () async {
    TlsSocket client = await dial();
    Future<SecureSocket> next = server.first;
    await until(() => client.handshake(raw));
    Uint8List data = pattern(12 << 20);
    int sent = client.write(data, 0, data.length);
    SecureSocket peer = await next;
    // nobody reads yet
    for (int i = 0; i < 100 && !client.waits; i++) {
      sent += client.write(data, sent, data.length);
    }
    expect(client.waits, isTrue);
    expect(sent, lessThan(data.length));
    BytesBuilder got = BytesBuilder(copy: false);
    Completer<void> all = Completer<void>();
    peer.listen((Uint8List part) {
      got.add(part);
      if (got.length >= data.length && !all.isCompleted) all.complete();
    });
    while (sent < data.length || client.waits) {
      int n = client.write(data, sent, data.length);
      expect(n, greaterThanOrEqualTo(0));
      sent += n;
      await Future<void>.delayed(Duration.zero);
    }
    await all.future.timeout(const Duration(seconds: 10));
    expect(got.takeBytes(), data);
  });
}
