import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/dox_io.dart';
import 'package:dox_io/tls.dart';
import 'package:test/test.dart';

typedef BadCertificate = bool Function(X509Certificate certificate);
typedef SecureListener = ({
  int port,
  Stream<io.SecureSocket> clients,
  Future<void> Function() close,
});
typedef PlainListener = ({int port, Stream<io.Socket> clients});

const Duration limit = Duration(seconds: 20);

/// The client of `dart:io` on macOS asks the system, and that refuses the long
/// life of these certificates. There it can not show what a good one is.
final bool dartChecks = !io.Platform.isMacOS;

bool _longLife(X509Certificate certificate) =>
    <String>{'/CN=server', '/CN=wild'}.contains(certificate.subject);

String file(String name) => 'test/tls/$name';

/// One side of a test: the sockets of `dart:io`, or those of this package.
abstract class Side {
  const Side(this.name);

  final String name;

  Future<SecureListener> bind(
    SecurityContext context, {
    bool request = false,
    bool require = false,
  });

  Future<io.SecureSocket> connect(
    int port,
    SecurityContext? context, {
    BadCertificate? onBad,
    List<String>? protocols,
    void Function(String line)? keyLog,
  });

  Future<PlainListener> bindPlain();

  Future<io.Socket> connectPlain(int port);

  Future<io.SecureSocket> secure(
    io.Socket socket,
    SecurityContext context, {
    Object? host,
  });

  Future<io.SecureSocket> secureServer(
    io.Socket socket,
    SecurityContext context, {
    List<int>? buffered,
  });
}

class DartSide extends Side {
  const DartSide() : super('dart:io');

  @override
  Future<SecureListener> bind(
    SecurityContext context, {
    bool request = false,
    bool require = false,
  }) async {
    io.SecureServerSocket server = await io.SecureServerSocket.bind(
      '127.0.0.1',
      0,
      context,
      requestClientCertificate: request,
      requireClientCertificate: require,
    );
    addTearDown(server.close);
    return (port: server.port, clients: server, close: server.close);
  }

  @override
  Future<io.SecureSocket> connect(
    int port,
    SecurityContext? context, {
    BadCertificate? onBad,
    List<String>? protocols,
    void Function(String line)? keyLog,
  }) => io.SecureSocket.connect(
    '127.0.0.1',
    port,
    context: context,
    onBadCertificate: onBad ?? (dartChecks ? null : _longLife),
    supportedProtocols: protocols,
    keyLog: keyLog,
  );

  @override
  Future<PlainListener> bindPlain() async {
    io.ServerSocket server = await io.ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    return (port: server.port, clients: server);
  }

  @override
  Future<io.Socket> connectPlain(int port) =>
      io.Socket.connect('127.0.0.1', port);

  @override
  Future<io.SecureSocket> secure(
    io.Socket socket,
    SecurityContext context, {
    Object? host,
  }) => io.SecureSocket.secure(
    socket,
    context: context,
    host: host,
    onBadCertificate: dartChecks ? null : _longLife,
  );

  @override
  Future<io.SecureSocket> secureServer(
    io.Socket socket,
    SecurityContext context, {
    List<int>? buffered,
  }) => io.SecureSocket.secureServer(socket, context, bufferedData: buffered);
}

class DoxSide extends Side {
  const DoxSide() : super('dox_io');

  @override
  Future<SecureListener> bind(
    SecurityContext context, {
    bool request = false,
    bool require = false,
  }) async {
    SecureServerSocket server = await SecureServerSocket.bind(
      '127.0.0.1',
      0,
      context,
      requestClientCertificate: request,
      requireClientCertificate: require,
    );
    addTearDown(server.close);
    return (port: server.port, clients: server, close: server.close);
  }

  @override
  Future<io.SecureSocket> connect(
    int port,
    SecurityContext? context, {
    BadCertificate? onBad,
    List<String>? protocols,
    void Function(String line)? keyLog,
  }) => SecureSocket.connect(
    '127.0.0.1',
    port,
    context: context,
    onBadCertificate: onBad,
    supportedProtocols: protocols,
    keyLog: keyLog,
  );

  @override
  Future<PlainListener> bindPlain() async {
    ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    return (port: server.port, clients: server);
  }

  @override
  Future<io.Socket> connectPlain(int port) => Socket.connect('127.0.0.1', port);

  @override
  Future<io.SecureSocket> secure(
    io.Socket socket,
    SecurityContext context, {
    Object? host,
  }) => SecureSocket.secure(socket, context: context, host: host);

  @override
  Future<io.SecureSocket> secureServer(
    io.Socket socket,
    SecurityContext context, {
    List<int>? buffered,
  }) => SecureSocket.secureServer(socket, context, bufferedData: buffered);
}

const Side dart = DartSide();
const Side dox = DoxSide();

SecurityContext serverContext([String name = 'server']) => SecurityContext()
  ..useCertificateChain(file('$name.pem'))
  ..usePrivateKey(file('$name.key'));

SecurityContext clientContext() =>
    SecurityContext()..setTrustedCertificates(file('ca.pem'));

/// Two connected secure sockets.
class Pair {
  Pair(this.client, this.server);

  final io.SecureSocket client;
  final io.SecureSocket server;

  static Future<Pair> open(
    Side clientSide,
    Side serverSide, {
    SecurityContext? context,
    SecurityContext? forServer,
    List<String>? protocols,
    bool request = false,
  }) async {
    SecureListener listener = await serverSide.bind(
      forServer ?? serverContext(),
      request: request,
    );
    Future<io.SecureSocket> accepted = listener.clients.first;
    io.SecureSocket client = await clientSide.connect(
      listener.port,
      context ?? clientContext(),
      protocols: protocols,
    );
    Pair pair = Pair(client, await accepted);
    addTearDown(pair.destroy);
    return pair;
  }

  void destroy() {
    // an error of a cut connection has no other place
    client.done.ignore();
    server.done.ignore();
    client.destroy();
    server.destroy();
  }
}

/// What a socket gave until its end: the bytes, then `done` or the error.
Future<(Uint8List, String)> drain(Stream<List<int>> socket) async {
  BytesBuilder bytes = BytesBuilder();
  try {
    await for (List<int> part in socket.timeout(limit)) {
      bytes.add(part);
    }
    return (bytes.takeBytes(), 'done');
  } on TimeoutException {
    rethrow;
  } on Object catch (error) {
    return (bytes.takeBytes(), '${error.runtimeType}');
  }
}

/// Writes all of [bytes], and lets no event run before it is done.
///
/// On Windows, a raw socket of dart:io takes 64 KB at most, and nothing while
/// a write is on its way. That one ends on another thread, so a sleep helps.
/// The other systems must take all of it at once.
void writeNow(io.RawSocket socket, Uint8List bytes) {
  int written = socket.write(bytes);
  Stopwatch time = Stopwatch()..start();
  while (io.Platform.isWindows &&
      written < bytes.length &&
      time.elapsed < limit) {
    io.sleep(const Duration(milliseconds: 1));
    written += socket.write(bytes, written);
  }
  expect(written, bytes.length);
}

Uint8List randomBytes(int length, [int seed = 1]) {
  Random random = Random(seed);
  Uint8List bytes = Uint8List(length);
  for (int i = 0; i < length; i++) {
    bytes[i] = random.nextInt(256);
  }
  return bytes;
}

/// A connect to a server with [certificate], and how it ends.
Future<String> refused(
  Side clientSide,
  Side serverSide,
  String certificate, {
  SecurityContext? context,
  SecurityContext? server,
  Object host = '127.0.0.1',
}) async {
  PlainListener listener = await serverSide.bindPlain();
  Future<void> serve() async {
    io.Socket socket = await listener.clients.first;
    try {
      io.SecureSocket secure = await serverSide.secureServer(
        socket,
        server ?? serverContext(certificate),
      );
      secure.done.ignore();
      await drain(secure);
      secure.destroy();
    } on Object {
      // the client refused it
    }
  }

  Future<void> served = serve();
  String result;
  try {
    io.SecureSocket client = await clientSide
        .secure(
          await clientSide.connectPlain(listener.port),
          context ?? clientContext(),
          host: host,
        )
        .timeout(limit);
    result = 'connected';
    client.destroy();
  } on TimeoutException {
    rethrow;
  } on HandshakeException catch (error) {
    result = '$error';
  }
  await served.timeout(limit);
  return result;
}

void main() {
  for (Side client in <Side>[dart, dox]) {
    for (Side server in <Side>[dart, dox]) {
      // the first round shows that the tests are right for dart:io
      group('${client.name} to ${server.name} |', () {
        both(client, server);
      });
    }
  }
  group('own |', ownTests);
  group('openssl |', opensslTests, testOn: '!windows');
}

void both(Side clientSide, Side serverSide) {
  bool checks = clientSide == dox || dartChecks;
  test('much data in both directions at one time', () async {
    Pair p = await Pair.open(clientSide, serverSide);
    Uint8List up = randomBytes(3000001);
    Uint8List down = randomBytes(2000003, 2);
    Future<(Uint8List, String)> atServer = drain(p.server);
    Future<(Uint8List, String)> atClient = drain(p.client);
    p.client.add(up);
    p.server.add(down);
    await Future.wait(<Future<void>>[p.client.close(), p.server.close()]);
    expect((await atServer).$1, up);
    expect((await atClient).$1, down);
    expect((await atServer).$2, 'done');
    expect((await atClient).$2, 'done');
  });

  test('half close: the answer comes after the end of the request', () async {
    Pair p = await Pair.open(clientSide, serverSide);
    Future<(Uint8List, String)> atClient = drain(p.client);
    p.client.write('question');
    unawaited(p.client.close());
    var (Uint8List question, String end) = await drain(p.server);
    expect((utf8.decode(question), end), ('question', 'done'));
    p.server.write('answer');
    await p.server.close();
    var (Uint8List answer, String last) = await atClient;
    expect((utf8.decode(answer), last), ('answer', 'done'));
  });

  test('a paused reader stops the writer, and loses nothing', () async {
    Pair p = await Pair.open(clientSide, serverSide);
    Uint8List data = randomBytes(16 << 20);
    BytesBuilder got = BytesBuilder();
    Completer<void> end = Completer<void>();
    StreamSubscription<Uint8List> reader = p.server.listen(
      got.add,
      onDone: end.complete,
    )..pause();
    p.client.add(data);
    bool flushed = false;
    Future<void> closed = p.client.close().then((_) => flushed = true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(got.length, 0);
    expect(flushed, false);
    reader.resume();
    await end.future.timeout(limit);
    await closed;
    expect(got.takeBytes(), data);
  });

  test('destroy with data that waits', () async {
    Pair p = await Pair.open(clientSide, serverSide);
    p.client
      ..add(Uint8List(16 << 20))
      ..destroy();
    var (Uint8List got, String _) = await drain(p.server);
    expect(got.length, lessThan(16 << 20));
    await p.client.done.timeout(limit).catchError((Object _) {});
  });

  test('STARTTLS', () async {
    PlainListener listener = await serverSide.bindPlain();
    Future<io.SecureSocket> serve() async {
      io.Socket socket = await listener.clients.first;
      Completer<void> asked = Completer<void>();
      late StreamSubscription<Uint8List> reader;
      reader = socket.listen((Uint8List data) {
        expect(utf8.decode(data), 'STARTTLS\n');
        reader.pause();
        asked.complete();
      });
      await asked.future;
      Future<io.SecureSocket> secure = serverSide.secureServer(
        socket,
        serverContext(),
      );
      return secure;
    }

    Future<io.SecureSocket> accepted = serve();
    io.Socket plain = await clientSide.connectPlain(listener.port);
    plain.write('STARTTLS\n');
    await plain.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    io.SecureSocket client = await clientSide
        .secure(plain, clientContext(), host: 'localhost')
        .timeout(limit);
    io.SecureSocket server = await accepted;
    client.write('secret');
    await client.close();
    expect(utf8.decode((await drain(server)).$1), 'secret');
    server.destroy();
    client.destroy();
  });

  test('bufferedData: the server read a part of the handshake', () async {
    PlainListener listener = await serverSide.bindPlain();
    Future<io.SecureSocket> connected = clientSide.connect(
      listener.port,
      clientContext(),
    );
    io.Socket socket = await listener.clients.first;
    Completer<Uint8List> first = Completer<Uint8List>();
    late StreamSubscription<Uint8List> reader;
    reader = socket.listen((Uint8List data) {
      reader.pause();
      first.complete(data);
    });
    io.SecureSocket server = await serverSide
        .secureServer(socket, serverContext(), buffered: await first.future)
        .timeout(limit);
    io.SecureSocket client = await connected.timeout(limit);
    server.write('hello');
    await server.close();
    expect(utf8.decode((await drain(client)).$1), 'hello');
    client.destroy();
    server.destroy();
  });

  for (String name in <String>['expired', 'future', 'self']) {
    test('a certificate is refused: $name', () async {
      expect(
        await refused(clientSide, serverSide, name),
        allOf(contains('Handshake'), contains('CERTIFICATE_VERIFY_FAILED')),
      );
    });
  }

  test('a certificate of an unknown CA is refused', () async {
    for (SecurityContext context in <SecurityContext>[
      SecurityContext(),
      SecurityContext(withTrustedRoots: true),
      SecurityContext.defaultContext,
    ]) {
      expect(
        await refused(clientSide, serverSide, 'server', context: context),
        contains('CERTIFICATE_VERIFY_FAILED'),
      );
    }
  }, skip: !checks);

  test('the name must fit', () async {
    Future<String> to(String certificate, Object host) =>
        refused(clientSide, serverSide, certificate, host: host);
    Matcher bad = contains('CERTIFICATE_VERIFY_FAILED');
    expect(await to('server', 'localhost'), 'connected');
    expect(await to('server', InternetAddress('127.0.0.1')), 'connected');
    expect(await to('server', 'other.test'), bad);
    expect(await to('server', '127.0.0.2'), bad);
    expect(await to('wild', 'a.dox.test'), 'connected');
    expect(await to('wild', 'a.b.dox.test'), bad);
    expect(await to('wild', 'dox.test'), bad);
  }, skip: !checks);

  test('onBadCertificate decides, and gets the certificate', () async {
    SecureListener listener = await serverSide.bind(serverContext('self'));
    StreamSubscription<io.SecureSocket> accepting = listener.clients.listen((
      io.SecureSocket socket,
    ) {
      socket.done.ignore();
      socket.listen(null, onError: (Object _) {}, onDone: socket.destroy);
    }, onError: (Object _) {});
    List<String> asked = <String>[];
    io.SecureSocket client = await clientSide.connect(
      listener.port,
      clientContext(),
      onBad: (X509Certificate certificate) {
        asked.add(certificate.subject);
        return true;
      },
    );
    expect(asked, isNotEmpty);
    expect(asked.toSet(), <String>{'/CN=self'});
    expect(client.peerCertificate!.subject, '/CN=self');
    expect(client.peerCertificate!.pem, contains('BEGIN CERTIFICATE'));
    client.destroy();

    await expectLater(
      clientSide.connect(listener.port, clientContext(), onBad: (_) => false),
      throwsA(isA<HandshakeException>()),
    );
    await expectLater(
      clientSide.connect(
        listener.port,
        clientContext(),
        onBad: (_) => throw const FormatException('mine'),
      ),
      throwsFormatException,
    );
    await accepting.cancel();
  });

  test('onBadCertificate is not asked for a good certificate', () async {
    SecureListener listener = await serverSide.bind(serverContext());
    Future<io.SecureSocket> accepted = listener.clients.first;
    io.SecureSocket client = await clientSide.connect(
      listener.port,
      clientContext(),
      onBad: (_) => fail('asked'),
    );
    client.destroy();
    (await accepted).destroy();
  }, skip: !checks);

  test('ALPN', () async {
    Future<(String?, String?)> choose(
      List<String> ofServer,
      List<String>? ofClient,
    ) async {
      Pair p = await Pair.open(
        clientSide,
        serverSide,
        forServer: serverContext()..setAlpnProtocols(ofServer, true),
        protocols: ofClient,
      );
      return (p.client.selectedProtocol, p.server.selectedProtocol);
    }

    expect(
      await choose(<String>['h2', 'http/1.1'], <String>['http/1.1', 'h2']),
      ('h2', 'h2'),
    );
    expect(await choose(<String>['h2'], <String>['other']), (null, null));
    expect(await choose(<String>['h2'], null), (null, null));
  });

  test('client certificates', () async {
    SecurityContext forServer() =>
        serverContext()..setTrustedCertificates(file('ca.pem'));
    SecurityContext withOwn() => clientContext()
      ..useCertificateChain(file('client.pem'))
      ..usePrivateKey(file('client.key'));

    Pair p = await Pair.open(
      clientSide,
      serverSide,
      forServer: forServer(),
      context: withOwn(),
      request: true,
    );
    expect(p.server.peerCertificate!.subject, '/CN=client');
    expect(p.client.peerCertificate!.subject, '/CN=server');
    Pair none = await Pair.open(
      clientSide,
      serverSide,
      forServer: forServer(),
      request: true,
    );
    expect(none.server.peerCertificate, isNull);

    // required, and the client has none, or one of another CA
    SecurityContext wrong = clientContext()
      ..useCertificateChain(file('self.pem'))
      ..usePrivateKey(file('self.key'));
    for (SecurityContext context in <SecurityContext>[clientContext(), wrong]) {
      SecureListener listener = await serverSide.bind(
        forServer(),
        require: true,
      );
      Future<Object?> outcome = listener.clients.first.then<Object?>(
        (io.SecureSocket socket) => socket,
        onError: (Object error) => error,
      );
      // with TLS 1.3 the client is connected before the server refuses it
      try {
        io.SecureSocket client = await clientSide.connect(
          listener.port,
          context,
        );
        client.done.ignore();
        await drain(client);
        client.destroy();
      } on io.IOException {
        // refused
      }
      expect(await outcome.timeout(limit), isA<HandshakeException>());
    }
  });

  test('PKCS12 with a password', () async {
    SecurityContext context = SecurityContext()
      ..useCertificateChain(file('server.p12'), password: 'secret')
      ..usePrivateKey(file('server.p12'), password: 'secret');
    Pair p = await Pair.open(clientSide, serverSide, forServer: context);
    expect(p.client.peerCertificate!.subject, '/CN=server');
  });

  test('TLS 1.3 only, and the key log', () async {
    SecurityContext context = serverContext()
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;
    SecureListener listener = await serverSide.bind(context);
    Future<io.SecureSocket> accepted = listener.clients.first;
    List<String> lines = <String>[];
    io.SecureSocket client = await clientSide.connect(
      listener.port,
      clientContext(),
      keyLog: lines.add,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(lines.join(), contains('CLIENT_TRAFFIC_SECRET_0'));
    expect(lines, everyElement(endsWith('\n')));
    client.destroy();
    (await accepted).destroy();
  });

  test('a cut connection: what came, then the end', () async {
    // a proxy that cuts after some bytes, with no close_notify
    io.ServerSocket proxy = await io.ServerSocket.bind('127.0.0.1', 0);
    addTearDown(proxy.close);
    SecureListener listener = await serverSide.bind(serverContext());
    Future<io.SecureSocket> accepted = listener.clients.first;
    Future<io.SecureSocket> connected = clientSide.connect(
      proxy.port,
      clientContext(),
    );
    io.Socket near = await proxy.first;
    io.Socket far = await io.Socket.connect('127.0.0.1', listener.port);
    near.done.ignore();
    far.done.ignore();
    near.listen(far.add, onError: (Object _) {});
    Completer<void> cut = Completer<void>();
    int seen = 0;
    far.listen((Uint8List data) {
      if (cut.isCompleted) return;
      // in the middle of a record
      int part = min(data.length, 100000 - seen);
      seen += part;
      near.add(Uint8List.sublistView(data, 0, part));
      if (seen == 100000) {
        cut.complete();
        unawaited(near.close());
      }
    }, onError: (Object _) {});
    io.SecureSocket client = await connected.timeout(limit);
    io.SecureSocket server = await accepted;
    server.done.ignore();
    client.done.ignore();
    Uint8List data = randomBytes(1 << 20);
    server.add(data);
    var (Uint8List got, String end) = await drain(client);
    expect(got.length, inExclusiveRange(10000, 100000));
    expect(got, data.sublist(0, got.length));
    expect(end, 'done');
    client.destroy();
    server.destroy();
    near.destroy();
    far.destroy();
  });

  test('good data, a bad record and the end, in one piece', () async {
    for (int length in <int>[0, 3, 20000, 100000]) {
      for (bool closes in <bool>[false, true]) {
        SecureListener listener = await serverSide.bind(serverContext());
        io.RawServerSocket proxy = await io.RawServerSocket.bind(
          '127.0.0.1',
          0,
        );
        Future<io.SecureSocket> accepted = listener.clients.first;
        Future<io.RawSocket> proxied = proxy.first;
        Future<io.SecureSocket> connected = clientSide.connect(
          proxy.port,
          clientContext(),
        );
        io.RawSocket near = await proxied;
        io.Socket far = await io.Socket.connect('127.0.0.1', listener.port);
        far.done.ignore();
        near.listen((io.RawSocketEvent event) {
          if (event == io.RawSocketEvent.read) far.add(near.read()!);
        }, onError: (Object _) {});
        BytesBuilder? held;
        far.listen((Uint8List data) {
          held == null ? writeNow(near, data) : held.add(data);
        }, onError: (Object _) {});
        io.SecureSocket client = await connected.timeout(limit);
        io.SecureSocket server = await accepted;
        client.done.ignore();
        server.done.ignore();
        Future<(Uint8List, String)> read = drain(client);
        // the sessions of TLS 1.3 come first
        await Future<void>.delayed(const Duration(milliseconds: 50));
        held = BytesBuilder();
        Uint8List data = randomBytes(length);
        server.add(data);
        await server.flush();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        held.add(<int>[0x17, 3, 3, 0, 32, ...List<int>.filled(32, 7)]);
        // all of it waits in the system when the client closes
        writeNow(near, held.takeBytes());
        near.shutdown(SocketDirection.send);
        if (closes) unawaited(client.close());
        var (Uint8List got, String end) = await read;
        String reason = '$length bytes, closes $closes';
        expect(end, 'TlsException', reason: reason);
        expect(got, data, reason: reason);
        client.destroy();
        server.destroy();
        far.destroy();
        await near.close();
        await proxy.close();
        await listener.close();
      }
    }
  });

  test('a peer that does not speak TLS', () async {
    io.ServerSocket text = await io.ServerSocket.bind('127.0.0.1', 0);
    addTearDown(text.close);
    text.listen((io.Socket socket) {
      socket.done.ignore();
      socket
        ..listen(null, onError: (Object _) {})
        ..write('HTTP/1.1 400 Bad Request\r\n\r\n');
    });
    await expectLater(
      clientSide.connect(text.port, clientContext()).timeout(limit),
      throwsA(isA<HandshakeException>()),
    );

    SecureListener listener = await serverSide.bind(serverContext());
    Future<Object> outcome = listener.clients.first.then<Object>(
      (io.SecureSocket socket) => socket,
      onError: (Object error) => error,
    );
    io.Socket client = await io.Socket.connect('127.0.0.1', listener.port);
    client.done.ignore();
    client.write('GET / HTTP/1.1\r\n\r\n');
    expect(await outcome.timeout(limit), isA<HandshakeException>());
    client.destroy();
  });

  test('a peer that goes away in the handshake', () async {
    io.ServerSocket silent = await io.ServerSocket.bind('127.0.0.1', 0);
    addTearDown(silent.close);
    silent.listen((io.Socket socket) => socket.close());
    await expectLater(
      clientSide.connect(silent.port, clientContext()).timeout(limit),
      throwsA(isA<io.IOException>()),
    );
  });

  // when its end comes after the close_notify, a reset is an error here
  test(
    'a close after the end of the other side: its answer, no error',
    () async {
      // it fits in the buffer of the system
      Uint8List answer = randomBytes(20000);
      for (bool listens in <bool>[false, true]) {
        Pair p = await Pair.open(clientSide, serverSide);
        Future<(Uint8List, String)>? read = listens ? drain(p.client) : null;
        p.server.add(answer);
        await p.server.close();
        p.server.destroy();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await p.client.close().timeout(limit);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        var (Uint8List got, String end) = await (read ?? drain(p.client));
        expect(end, 'done', reason: 'listens $listens');
        expect(got, answer, reason: 'listens $listens');
      }
    },
  );

  test('random programs', () async {
    for (int seed = 0; seed < 25; seed++) {
      Pair p = await Pair.open(clientSide, serverSide);
      await Future.wait(<Future<void>>[
        _randomSide(p.client, p.server, seed * 2),
        _randomSide(p.server, p.client, seed * 2 + 1),
      ]).timeout(limit, onTimeout: () => fail('seed $seed hangs'));
    }
  });
}

/// [from] writes in random parts, with flushes and waits. [to] reads with
/// random pauses. All must come, in order, and then the end.
Future<void> _randomSide(io.Socket from, io.Socket to, int seed) async {
  Random random = Random(seed);
  Uint8List data = randomBytes(random.nextInt(400000), seed);
  Future<void> write() async {
    int at = 0;
    while (at < data.length) {
      int most = <int>[10, 1000, 16384, 100000][random.nextInt(4)];
      int end = min(data.length, at + 1 + random.nextInt(most));
      switch (random.nextInt(3)) {
        case 0:
          from.add(Uint8List.sublistView(data, at, end));
        case 1:
          from.add(data.sublist(at, end).toList());
        default:
          await from.addStream(
            Stream<List<int>>.value(Uint8List.sublistView(data, at, end)),
          );
      }
      at = end;
      if (random.nextInt(4) == 0) await from.flush();
      if (random.nextInt(8) == 0) await Future<void>.delayed(Duration.zero);
    }
    await from.close();
  }

  BytesBuilder got = BytesBuilder();
  Completer<void> end = Completer<void>();
  late StreamSubscription<Uint8List> reader;
  Random pauses = Random(seed + 1000);
  reader = to.listen(
    (Uint8List part) {
      got.add(part);
      if (pauses.nextInt(4) == 0) {
        reader.pause(Future<void>.delayed(const Duration(milliseconds: 1)));
      }
    },
    onDone: end.complete,
    onError: end.completeError,
  );
  await Future.wait(<Future<void>>[write(), end.future]);
  expect(got.takeBytes(), data, reason: 'seed $seed');
}

void ownTests() {
  test('the types fit those of dart:io', () async {
    Pair p = await Pair.open(dox, dox);
    expect(p.client, isA<SecureSocket>());
    expect(p.client, isA<Socket>());
    SecurityContext context = SecurityContext();
    expect(context, isA<io.SecurityContext>());
    RawSecureSocket? raw;
    expect(raw, isA<io.RawSecureSocket?>());
  });

  test('a context that dart:io made is refused', () async {
    io.SecurityContext context = io.SecurityContext();
    await expectLater(
      () async => SecureSocket.connect('127.0.0.1', 1, context: context),
      throwsA(anyOf(isArgumentError, isA<SocketException>())),
    );
    ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    await expectLater(
      SecureSocket.connect('127.0.0.1', server.port, context: context),
      throwsArgumentError,
    );
  });

  test('a certificate added through the type of dart:io trusts less', () async {
    SecurityContext context = SecurityContext();
    io.SecurityContext asIo = context;
    asIo.setTrustedCertificates(file('ca.pem'));
    expect(
      await refused(dox, dox, 'server', context: context),
      contains('CERTIFICATE_VERIFY_FAILED'),
    );
  });

  test('a wrong password shows no secret', () {
    Object? error;
    try {
      SecurityContext().usePrivateKey(file('server.p12'), password: 'hunter2');
    } on Object catch (e) {
      error = e;
    }
    expect(error, isNotNull);
    expect('$error', isNot(contains('hunter2')));
  });

  test('a socket of dart:io gets the TLS of dart:io', () async {
    PlainListener listener = await dart.bindPlain();
    Future<SecureSocket> accepted = listener.clients.first.then(
      (io.Socket socket) => SecureSocket.secureServer(socket, serverContext()),
    );
    SecureSocket client = await SecureSocket.secure(
      await io.Socket.connect('127.0.0.1', listener.port),
      context: clientContext(),
      onBadCertificate: dartChecks ? null : _longLife,
      host: 'localhost',
    );
    SecureSocket server = await accepted;
    client.write('hi');
    await client.close();
    expect(utf8.decode((await drain(server)).$1), 'hi');
    expect(client.peerCertificate!.subject, '/CN=server');
    client.destroy();
    server.destroy();
  });

  test('TLS in TLS', () async {
    Pair outer = await Pair.open(dox, dox);
    Future<SecureSocket> accepted = SecureSocket.secureServer(
      outer.server,
      serverContext('wild'),
    );
    SecureSocket client = await SecureSocket.secure(
      outer.client,
      context: clientContext(),
      host: 'a.dox.test',
    ).timeout(limit);
    SecureSocket server = await accepted.timeout(limit);
    Uint8List data = randomBytes(1000000);
    client.add(data);
    unawaited(client.close());
    expect((await drain(server)).$1, data);
    server.write('back');
    await server.close();
    expect(utf8.decode((await drain(client)).$1), 'back');
  });

  test('raw sockets: data that waits, a reset, a used subscription', () async {
    for (bool used in <bool>[false, true]) {
      RawServerSocket listener = await RawServerSocket.bind('127.0.0.1', 0);
      Future<RawSocket> accepted = listener.first;
      RawSocket plain = await RawSocket.connect('127.0.0.1', listener.port);
      RawSocket peer = await accepted;
      StreamSubscription<RawSocketEvent>? subscription;
      // the ClientHello waits before the first event of the server
      if (used) {
        subscription = peer.listen(null);
        peer.readEventsEnabled = false;
      }
      Future<RawSecureSocket> connected = RawSecureSocket.secure(
        plain,
        context: clientContext(),
        host: 'localhost',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      RawSecureSocket server = await RawSecureSocket.secureServer(
        peer,
        serverContext(),
        subscription: subscription,
      ).timeout(limit);
      RawSecureSocket client = await connected.timeout(limit);
      List<String> log = <String>[];
      Completer<void> end = Completer<void>();
      client.listen(
        (RawSocketEvent event) {
          int? length = event == RawSocketEvent.read
              ? client.read()!.length
              : null;
          log.add('$event ${length ?? ''}'.trim());
        },
        onError: (Object error) => log.add('${error.runtimeType}'),
        onDone: end.complete,
      );
      server.write(Uint8List(100));
      server.shutdown(SocketDirection.send);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(log, <String>[
        'RawSocketEvent.write',
        'RawSocketEvent.read 100',
        'RawSocketEvent.readClosed',
      ]);
      // SO_LINGER with 0: a reset
      server.setRawOption(
        RawSocketOption(
          RawSocketOption.levelSocket,
          io.Platform.isMacOS ? 0x80 : 13,
          Uint8List.sublistView(Int32List.fromList(<int>[1, 0])),
        ),
      );
      await server.close();
      await end.future.timeout(limit);
      expect(log.last, 'SocketException');
    }
  }, testOn: '!windows');

  test('the end came before the TLS starts', () async {
    RawServerSocket listener = await RawServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    Future<RawSocket> accepted = listener.first;
    RawSocket plain = await RawSocket.connect('127.0.0.1', listener.port);
    RawSocket peer = await accepted;
    Completer<void> ended = Completer<void>();
    StreamSubscription<RawSocketEvent> subscription = plain.listen((
      RawSocketEvent event,
    ) {
      if (event == RawSocketEvent.readClosed) ended.complete();
    });
    peer.shutdown(SocketDirection.send);
    await ended.future;
    await expectLater(
      RawSecureSocket.secure(
        plain,
        subscription: subscription,
        context: clientContext(),
      ).timeout(limit),
      throwsA(isA<HandshakeException>()),
    );
    await peer.close();
  });

  test('TLS on a socket from a ResourceHandle', () async {
    io.Directory dir = io.Directory.systemTemp.createTempSync('dox_io');
    addTearDown(() => dir.deleteSync(recursive: true));
    InternetAddress path = InternetAddress(
      '${dir.path}/s',
      type: InternetAddressType.unix,
    );
    RawServerSocket carrier = await RawServerSocket.bind(path, 0);
    Future<RawSocket> accepted = carrier.first;
    RawSocket from = await RawSocket.connect(path, 0);
    RawSocket to = await accepted;
    SecureListener listener = await dox.bind(serverContext());
    Future<io.SecureSocket> server = listener.clients.first;
    RawSocket plain = await RawSocket.connect('127.0.0.1', listener.port);
    from.sendMessage(
      <SocketControlMessage>[
        SocketControlMessage.fromHandles(<ResourceHandle>[
          ResourceHandle.fromRawSocket(plain),
        ]),
      ],
      <int>[1],
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    Socket received = to
        .readMessage()!
        .controlMessages
        .single
        .extractHandles()
        .single
        .toSocket();
    await plain.close();
    SecureSocket client = await SecureSocket.secure(
      received,
      context: clientContext(),
      host: 'localhost',
    ).timeout(limit);
    client.write('over a handle');
    await client.close();
    expect(utf8.decode((await drain(await server)).$1), 'over a handle');
    client.destroy();
    (await server).destroy();
    await from.close();
    await to.close();
  }, testOn: '!windows');

  test('raw sockets below: a close after the end of the other side', () async {
    Uint8List answer = randomBytes(20000);
    for (String below in <String>['dox_io', 'dart:io', 'TLS', 'TLS in TLS']) {
      io.RawSocket plain;
      io.RawSocket peer;
      if (below == 'dart:io') {
        io.RawServerSocket server = await io.RawServerSocket.bind(
          '127.0.0.1',
          0,
        );
        Future<io.RawSocket> accepted = server.first;
        plain = await io.RawSocket.connect('127.0.0.1', server.port);
        peer = await accepted;
      } else {
        RawServerSocket server = await RawServerSocket.bind('127.0.0.1', 0);
        Future<RawSocket> accepted = server.first;
        plain = await RawSocket.connect('127.0.0.1', server.port);
        peer = await accepted;
      }
      int layers = switch (below) {
        'TLS' => 2,
        'TLS in TLS' => 3,
        _ => 1,
      };
      late RawSecureSocket client;
      late RawSecureSocket server;
      for (int i = 0; i < layers; i++) {
        Future<RawSecureSocket> accepted = RawSecureSocket.secureServer(
          peer,
          serverContext(),
        );
        plain = client = await RawSecureSocket.secure(
          plain,
          context: clientContext(),
          host: 'localhost',
        ).timeout(limit);
        peer = server = await accepted.timeout(limit);
      }
      // as an app that does not read: the answer waits in the system
      client.readEventsEnabled = false;
      expect(server.write(answer), answer.length);
      await server.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      client.shutdown(SocketDirection.send);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      BytesBuilder got = BytesBuilder();
      List<String> errors = <String>[];
      Completer<void> end = Completer<void>();
      client.listen(
        (RawSocketEvent event) {
          if (event == RawSocketEvent.read) got.add(client.read()!);
        },
        onError: (Object error) => errors.add('$error'),
        onDone: end.complete,
      );
      client.readEventsEnabled = true;
      await end.future.timeout(limit);
      expect(got.takeBytes(), answer, reason: below);
      // one of dart:io does not say that its end came: the reset can follow
      if (below != 'dart:io') expect(errors, isEmpty, reason: below);
    }
  });

  test('startConnect, and its cancel', () async {
    SecureListener listener = await dox.bind(serverContext());
    Future<io.SecureSocket> accepted = listener.clients.first;
    ConnectionTask<SecureSocket> task = await SecureSocket.startConnect(
      '127.0.0.1',
      listener.port,
      context: clientContext(),
    );
    SecureSocket client = await task.socket.timeout(limit);
    client.destroy();
    (await accepted).destroy();

    RawSecureConnectionTask raw = await RawSecureSocket.startConnect(
      '127.0.0.1',
      listener.port,
      context: clientContext(),
    );
    Future<void> refusedTask = expectLater(
      raw.socket,
      throwsA(isA<SocketException>()),
    );
    raw.cancel();
    await refusedTask;
  });

  test('many sockets at one time', () async {
    SecureListener listener = await dox.bind(serverContext());
    listener.clients.listen((io.SecureSocket socket) {
      socket.done.ignore();
      socket.addStream(socket).then((_) => socket.close());
    });
    Future<void> one(int seed) async {
      io.SecureSocket client = await dox.connect(
        listener.port,
        clientContext(),
      );
      Uint8List data = randomBytes(50000 + seed * 1000, seed);
      client.add(data);
      unawaited(client.close());
      expect((await drain(client)).$1, data);
      client.destroy();
    }

    await Future.wait(<Future<void>>[for (int i = 0; i < 50; i++) one(i)]);
  });
}

/// Certificates of a private CA for [names], of the form `DNS:a.co`. macOS
/// takes none with a long life, so they are made here.
Future<io.Directory> makeCertificates(Map<String, String> names) async {
  io.Directory dir = io.Directory.systemTemp.createTempSync('dox_io');
  addTearDown(() => dir.deleteSync(recursive: true));
  Future<void> openssl(String arguments) async {
    io.ProcessResult result = await io.Process.run(
      'openssl',
      arguments.split(' '),
      workingDirectory: dir.path,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  Future<void> make(String name, String extensions, String signer) async {
    io.File('${dir.path}/$name.ext').writeAsStringSync(extensions);
    await openssl('ecparam -name prime256v1 -genkey -noout -out $name.key');
    await openssl('req -new -key $name.key -subj /CN=$name -out $name.csr');
    await openssl(
      'x509 -req -in $name.csr -days 300 -sha256 -extfile $name.ext '
      '$signer -out $name.pem',
    );
  }

  await make(
    'ca',
    'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n',
    '-signkey ca.key',
  );
  int serial = 1;
  for (MapEntry<String, String> cert in names.entries) {
    await make(
      cert.key,
      'basicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\n'
          'subjectAltName=${cert.value}\n',
      '-CA ca.pem -CAkey ca.key -set_serial ${++serial}',
    );
  }
  return dir;
}

void opensslTests() {
  test('the system roots and a private CA: names and addresses', () async {
    io.Directory dir = await makeCertificates(<String, String>{
      'address': 'IP:127.0.0.1,IP:::1',
      'name4': 'DNS:a.co',
      'name16': 'DNS:www.example1.com',
    });
    Future<String> to(Side side, String name, String host) => refused(
      side,
      side,
      '',
      server: SecurityContext()
        ..useCertificateChain('${dir.path}/$name.pem')
        ..usePrivateKey('${dir.path}/$name.key'),
      context: SecurityContext(withTrustedRoots: true)
        ..setTrustedCertificates('${dir.path}/ca.pem'),
      host: host,
    );
    const Map<(String, String), bool> good = <(String, String), bool>{
      ('address', '127.0.0.1'): true,
      ('address', '::1'): true,
      ('address', '127.0.0.2'): false,
      ('address', '::2'): false,
      ('name4', 'a.co'): true,
      ('name16', 'www.example1.com'): true,
      // the bytes of these addresses are the text of the names
      ('name4', '97.46.99.111'): false,
      ('name16', '7777:772e:6578:616d:706c:6531:2e63:6f6d'): false,
    };
    for (Side side in <Side>[dart, dox]) {
      Map<(String, String), bool> got = <(String, String), bool>{};
      for ((String, String) pair in good.keys) {
        String result = await to(side, pair.$1, pair.$2);
        got[pair] = result == 'connected';
        if (!got[pair]!) expect(result, contains('CERTIFICATE_VERIFY_FAILED'));
      }
      expect(got, good, reason: side.name);
    }
  });

  test('the system checks the chain for a client of any name', () async {
    io.Directory dir = await makeCertificates(<String, String>{
      'name4': 'DNS:a.co',
    });
    Uint8List read(String name) =>
        io.File('${dir.path}/$name').readAsBytesSync();
    TlsContext identity = TlsContext()
      ..useChain(read('name4.pem'))
      ..useKey(read('name4.key'));
    // 1 when the client takes the certificate
    Future<int> shake(TlsContext trust, {required bool anyName}) async {
      Tls client = Tls.client(
        trust..trustSystem(),
        ascii.encode('b.co'),
        anyName: anyName,
      );
      Tls server = Tls.server(identity);
      addTearDown(client.close);
      addTearDown(server.close);
      Uint8List take() {
        Uint8List out = Uint8List.fromList(Tls.outBytes);
        Tls.outClear();
        return out;
      }

      client.handshake(Uint8List(0), 0, 0);
      Uint8List records = take();
      server.handshake(records, 0, records.length);
      records = take();
      int result = client.handshake(records, 0, records.length);
      if (result == Tls.evaluate) {
        client.judge(await client.evaluated());
        result = client.handshake(Uint8List(0), 0, 0);
      }
      Tls.outClear();
      return result;
    }

    TlsContext own() => TlsContext()..trust(read('ca.pem'));
    expect(await shake(own(), anyName: true), 1);
    expect(await shake(own(), anyName: false), Tls.failed);
    expect(await shake(TlsContext(), anyName: true), Tls.failed);
  });

  for (String version in <String>['-tls1_2', '-tls1_3']) {
    test('s_client $version', () async {
      SecureListener listener = await dox.bind(
        serverContext()..setAlpnProtocols(<String>['h2'], true),
      );
      Future<io.SecureSocket> accepted = listener.clients.first;
      io.Process openssl = await io.Process.start('openssl', <String>[
        ...<String>['s_client', '-connect', '127.0.0.1:${listener.port}'],
        ...<String>[version, '-CAfile', file('ca.pem'), '-alpn', 'h2'],
        ...<String>['-verify_return_error', '-verify_hostname', 'localhost'],
        '-ign_eof',
      ]);
      addTearDown(openssl.kill);
      Future<String> out = openssl.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      unawaited(openssl.stderr.drain<void>());
      io.SecureSocket server = await accepted.timeout(limit);
      openssl.stdin.write('from openssl\n');
      await openssl.stdin.flush();
      expect(utf8.decode(await server.first.timeout(limit)), 'from openssl\n');
      server.write('from dox\n');
      await server.close();
      expect(await openssl.exitCode.timeout(limit), 0);
      String text = await out;
      expect(text, contains('from dox'));
      expect(text, contains('Verify return code: 0 (ok)'));
      expect(text, contains('ALPN protocol: h2'));
      expect(text, contains(version == '-tls1_2' ? 'TLSv1.2' : 'TLSv1.3'));
      server.destroy();
    });

    test('s_server $version', () async {
      io.ServerSocket free = await io.ServerSocket.bind('127.0.0.1', 0);
      int port = free.port;
      await free.close();
      io.Process openssl = await io.Process.start('openssl', <String>[
        ...<String>['s_server', '-accept', '127.0.0.1:$port', version, '-rev'],
        ...<String>['-cert', file('server.pem'), '-key', file('server.key')],
        ...<String>['-cert_chain', file('server.pem')],
      ]);
      addTearDown(openssl.kill);
      Completer<void> ready = Completer<void>();
      openssl.stdout.listen((List<int> data) {
        if (utf8.decode(data).contains('ACCEPT') && !ready.isCompleted) {
          ready.complete();
        }
      });
      unawaited(openssl.stderr.drain<void>());
      await ready.future.timeout(limit);
      io.SecureSocket client = await dox.connect(port, clientContext());
      client.write('abc\n');
      expect(utf8.decode(await client.first.timeout(limit)), 'cba\n');
      client.destroy();

      // a client with TLS 1.3 only does not go down to TLS 1.2
      SecurityContext strict = clientContext()
        ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;
      if (version == '-tls1_2') {
        await expectLater(
          dox.connect(port, strict).timeout(limit),
          throwsA(isA<HandshakeException>()),
        );
      }
    });
  }
}
