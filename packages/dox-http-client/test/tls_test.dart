import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '_openssl.dart';
import 'edge_test.dart' show Peer, RawServer, collect, failsWith, isPattern;
import 'edge_test.dart' show pattern, wait;

// `https://` over HTTP/1.1. The certificates
// are made with openssl.

/// A certificate with its key.
class Cert {
  Cert(this.name, this.pem, this.key, [this.issuer]);

  /// the path of its files, with no extension
  final String name;
  final String pem;
  final String key;
  final Cert? issuer;
}

/// Makes certificates in a folder.
class Authority {
  Authority(this.dir);

  final String dir;
  int _count = 0;

  static void _openssl(List<String> arguments) {
    ProcessResult made = Process.runSync('openssl', arguments);
    if (made.exitCode != 0) fail('openssl $arguments: ${made.stderr}');
  }

  /// A certificate with the lines [extensions] of an openssl config, signed by
  /// [issuer] or by itself. [from] and [to]: days from now.
  Cert make(
    List<String> extensions, {
    Cert? issuer,
    int from = -1,
    int to = 30,
    List<String> key = const <String>[
      'ec',
      '-pkeyopt',
      'ec_paramgen_curve:prime256v1',
    ],
  }) {
    String name = '$dir/${_count++}';
    File('$name.cnf').writeAsStringSync('''
[req]
distinguished_name = dn
prompt = no
[dn]
CN = subject ${name.split('/').last}.a.com
[ca]
default_ca = one
[one]
database = $name.db
new_certs_dir = $dir
rand_serial = yes
default_md = sha256
policy = any
[any]
commonName = supplied
[ext]
${extensions.join('\n')}
''');
    File('$name.db').writeAsStringSync('');
    _openssl(<String>[
      ...<String>['req', '-new', '-nodes', '-config', '$name.cnf'],
      ...<String>['-newkey', ...key],
      ...<String>['-keyout', '$name.key', '-out', '$name.csr'],
    ]);
    _openssl(<String>[
      ...<String>['ca', '-batch', '-notext', '-config', '$name.cnf'],
      ...<String>['-in', '$name.csr', '-out', '$name.pem'],
      ...<String>['-extensions', 'ext'],
      ...<String>['-startdate', _date(from), '-enddate', _date(to)],
      if (issuer == null) ...<String>[
        '-selfsign',
        '-keyfile',
        '$name.key',
      ] else ...<String>[
        '-cert',
        '${issuer.name}.pem',
        '-keyfile',
        '${issuer.name}.key',
      ],
    ]);
    return Cert(
      name,
      File('$name.pem').readAsStringSync(),
      File('$name.key').readAsStringSync(),
      issuer,
    );
  }

  static String _date(int days) {
    DateTime day = DateTime.now().toUtc().add(Duration(days: days));
    String two(int n) => '$n'.padLeft(2, '0');
    return '${day.year}${two(day.month)}${two(day.day)}000000Z';
  }

  Cert authority([Cert? issuer]) => make(<String>[
    'basicConstraints = critical, CA:TRUE',
    'keyUsage = critical, keyCertSign, cRLSign',
  ], issuer: issuer);

  Cert leaf(Cert issuer, String names, {int from = -1, int to = 30}) => make(
    <String>['basicConstraints = CA:FALSE', 'subjectAltName = $names'],
    issuer: issuer,
    from: from,
    to: to,
  );
}

/// An HTTPS server that counts its connections and requests.
class TlsServer {
  TlsServer(this._socket, this._answer) {
    _socket.listen(
      (SecureSocket socket) {
        connections++;
        Peer peer = Peer(socket, connections - 1);
        _peers.add(peer);
        _serve(peer).ignore();
      },
      onError: (Object _) => refused++,
      cancelOnError: false,
    );
  }

  /// With the certificate of [cert] and then those of [chain].
  static Future<TlsServer> start(
    Cert cert, {
    List<Cert> chain = const <Cert>[],
    Future<void> Function(Peer peer)? answer,
  }) async {
    SecurityContext context = SecurityContext()
      ..useCertificateChainBytes(
        utf8.encode(<Cert>[cert, ...chain].map((Cert c) => c.pem).join()),
      )
      ..usePrivateKeyBytes(utf8.encode(cert.key));
    TlsServer server = TlsServer(
      await SecureServerSocket.bind('127.0.0.1', 0, context),
      answer,
    );
    addTearDown(server.close);
    return server;
  }

  final SecureServerSocket _socket;
  final Future<void> Function(Peer peer)? _answer;
  final List<Peer> _peers = <Peer>[];
  int connections = 0;
  int requests = 0;

  /// failed handshakes
  int refused = 0;

  int get port => _socket.port;

  Future<void> _serve(Peer peer) async {
    if (_answer != null) return _answer(peer);
    while (await peer.head() != null) {
      requests++;
      peer.write('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello');
    }
  }

  Future<void> close() async {
    await _socket.close();
    for (Peer peer in _peers) {
      peer.socket.destroy();
    }
  }
}

/// Sends the bytes between a client and a server on. The bytes of the server
/// go in pieces of [step], and the connection is cut [cutAfter] them.
class Proxy {
  Proxy(this._socket, this._target, this.step, this.cutAfter) {
    _socket.listen((Socket client) => _join(client).ignore());
  }

  static Future<Proxy> start(int target, {int step = 0, int? cutAfter}) async {
    Proxy proxy = Proxy(
      await ServerSocket.bind('127.0.0.1', 0),
      target,
      step,
      cutAfter,
    );
    addTearDown(proxy._socket.close);
    return proxy;
  }

  final ServerSocket _socket;
  final int _target;
  final int step;
  int? cutAfter;

  /// bytes that go to the client with the next ones of the server
  Uint8List? after;

  /// bytes of the server so far
  int seen = 0;
  Socket? _client;

  int get port => _socket.port;

  Future<void> _join(Socket client) async {
    _client = client;
    client
      ..setOption(SocketOption.tcpNoDelay, true)
      ..done.ignore();
    Socket server = await Socket.connect('127.0.0.1', _target);
    server.done.ignore();
    client.listen(
      server.add,
      onDone: server.destroy,
      onError: (Object _) => server.destroy(),
    );
    try {
      await for (Uint8List read in server) {
        Uint8List bytes = Uint8List.fromList(<int>[...read, ...?after]);
        after = null;
        int size = step == 0 ? bytes.length : step;
        for (int at = 0; at < bytes.length; at += size) {
          int end = min(at + size, bytes.length);
          int? cut = cutAfter;
          if (cut != null && seen + end - at > cut) end = at + cut - seen;
          client.add(Uint8List.sublistView(bytes, at, end));
          seen += end - at;
          if (step > 0) await client.flush();
          if (cut != null && seen >= cut) return;
        }
      }
    } finally {
      await client.flush();
      client.destroy();
      server.destroy();
    }
  }

  /// Ends the connection to the client with no close of TLS.
  void cut() => _client!.destroy();
}

void main() {
  late Directory dir;
  late Authority authority;
  late Cert root;
  late Cert middle;
  late Cert good;

  setUpAll(() {
    needsOpenssl3();
    dir = Directory.systemTemp.createTempSync('dox_tls_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    // a backslash is an escape in the config file of openssl
    authority = Authority(dir.path.replaceAll(r'\', '/'));
    root = authority.authority();
    middle = authority.authority(root);
    good = authority.leaf(middle, 'DNS:a.test, DNS:b.test, IP:127.0.0.1');
  });

  /// A client that trusts [root], and finds each name on this machine.
  DoxHttpClient make({
    String? trust,
    Duration timeout = const Duration(seconds: 10),
    int maxConnectionsPerHost = 0,
    int maxResponseSize = 0,
    bool http2 = false,
  }) {
    DoxHttpClient client = DoxHttpClient(
      trustedCertificates: trust ?? root.pem,
      timeout: timeout,
      maxConnectionsPerHost: maxConnectionsPerHost,
      maxResponseSize: maxResponseSize,
      http2: http2,
      lookup: (String _) async => <InternetAddress>[
        InternetAddress.loopbackIPv4,
      ],
    );
    addTearDown(client.close);
    return client;
  }

  Uri url(String host, int port, [String path = '/']) =>
      Uri.parse('https://$host:$port$path');

  /// The certificate [cert] is refused for [host], and the server gets no
  /// request, also not for a second try of the same client.
  Future<void> refused(
    Cert cert,
    String host, {
    List<Cert> chain = const <Cert>[],
    String? trust,
  }) async {
    TlsServer server = await TlsServer.start(cert, chain: chain);
    DoxHttpClient client = make(trust: trust);
    for (int i = 0; i < 2; i++) {
      await expectLater(
        client.post(url(host, server.port), body: 'secret'),
        failsWith(DoxHttpFailure.tlsFailed),
        reason: host,
      );
    }
    await wait(50);
    expect(server.requests, 0);
  }

  Future<void> accepted(
    Cert cert,
    String host, {
    List<Cert> chain = const <Cert>[],
    String? trust,
  }) async {
    TlsServer server = await TlsServer.start(cert, chain: chain);
    DoxHttpClient client = make(trust: trust);
    for (int i = 0; i < 2; i++) {
      expect((await client.get(url(host, server.port))).body, 'hello');
    }
    expect(server.connections, 1);
  }

  group('a certificate', () {
    test('with its chain is good', () async {
      for (String host in <String>['a.test', 'A.Test', 'b.test', '127.0.0.1']) {
        await accepted(good, host, chain: <Cert>[middle]);
      }
      // the intermediate can be the one that the caller trusts
      await accepted(good, 'a.test', trust: middle.pem);
    });

    test('for another host fails', () async {
      for (String host in <String>['c.test', 'x.a.test', 'test', 'a.test.c']) {
        await refused(good, host, chain: <Cert>[middle]);
      }
    });

    test('for another IP address fails', () async {
      for (String names in <String>[
        'IP:127.0.0.2',
        'DNS:127.0.0.1',
        'DNS:a.test',
        'IP:0:0:0:0:0:ffff:7f00:1',
      ]) {
        await refused(authority.leaf(root, names), '127.0.0.1');
      }
      // an address does not fit a name
      await refused(authority.leaf(root, 'IP:127.0.0.1'), 'a.test');
    });

    test('with a name only in the subject fails', () async {
      Cert cert = authority.make(<String>[
        'basicConstraints = CA:FALSE',
      ], issuer: root);
      String name = 'subject ${cert.name.split('/').last}.a.com';
      await refused(cert, name.split(' ').last);
      Cert other = authority.leaf(root, 'IP:127.0.0.1');
      await refused(other, '${other.name.split('/').last}.a.com');
    });

    test('that expired, or is not valid yet, fails', () async {
      await refused(
        authority.leaf(root, 'DNS:a.test', from: -30, to: -1),
        'a.test',
      );
      await refused(authority.leaf(root, 'DNS:a.test', from: 2), 'a.test');
    });

    test('that signed itself fails, but not when it is trusted', () async {
      Cert cert = authority.make(<String>[
        'basicConstraints = CA:FALSE',
        'subjectAltName = DNS:a.test',
      ]);
      await refused(cert, 'a.test');
      await accepted(cert, 'a.test', trust: root.pem + cert.pem);
      // it is trusted for its own names only
      await refused(cert, 'b.test', trust: cert.pem);
    });

    test('of an unknown authority fails', () async {
      Cert other = authority.authority();
      Cert cert = authority.leaf(other, 'DNS:a.test');
      await refused(cert, 'a.test');
      // the server can not bring its own root
      await refused(cert, 'a.test', chain: <Cert>[other]);
    });

    test('with no intermediate fails', () async {
      await refused(good, 'a.test');
    });

    test('of a certificate that is no authority fails', () async {
      Cert fake = authority.leaf(good, 'DNS:c.test');
      await refused(fake, 'c.test', chain: <Cert>[good, middle]);
    });

    test('for another use fails', () async {
      Cert cert = authority.make(<String>[
        'basicConstraints = CA:FALSE',
        'subjectAltName = DNS:a.test',
        'extendedKeyUsage = clientAuth',
      ], issuer: root);
      await refused(cert, 'a.test');
    });

    test('with a small RSA key fails', () async {
      Cert make(String bits) => authority.make(
        <String>['basicConstraints = CA:FALSE', 'subjectAltName = DNS:a.test'],
        issuer: root,
        key: <String>['rsa:$bits'],
      );
      await refused(make('1024'), 'a.test');
      await accepted(make('2048'), 'a.test');
    });

    test('with a wildcard is for one label', () async {
      Cert cert = authority.leaf(root, 'DNS:*.a.com');
      await accepted(cert, 'x.a.com');
      for (String host in <String>['a.com', 'b.c.a.com', 'xa.com', 'x.b.com']) {
        await refused(cert, host);
      }
      await refused(authority.leaf(root, 'DNS:x*.a.com'), 'xy.a.com');
    });
  });

  test('trustedCertificates that are not PEM', () {
    String broken = root.pem.replaceRange(40, 60, 'AAAAAAAAAAAAAAAAAAAA');
    for (String text in <String>['x', broken, root.pem + broken]) {
      expect(() => make(trust: text), throwsArgumentError, reason: text);
    }
    make(trust: 'a comment\n${root.pem}and more\n${good.pem}');
  });

  test('a server with TLS 1.1 only fails', () async {
    List<int> got = <int>[];
    RawServer server = await RawServer.start((Peer peer) async {
      await peer.take(5);
      // ServerHello of TLS 1.1, with a cipher that it has
      List<int> hello = <int>[
        ...<int>[3, 2],
        ...List<int>.filled(32, 7),
        ...<int>[0, 0xc0, 0x13, 0],
      ];
      peer.socket.add(<int>[
        ...<int>[22, 3, 2, 0, hello.length + 4],
        ...<int>[2, 0, 0, hello.length],
        ...hello,
      ]);
      while (true) {
        Uint8List? one = await peer.take(1);
        if (one == null) return;
        got.addAll(one);
      }
    });
    await expectLater(
      make().post(url('a.test', server.port), body: 'secret'),
      failsWith(DoxHttpFailure.tlsFailed),
    );
    await wait(50);
    expect(latin1.decode(got), isNot(contains('POST')));
  });

  /// The page of `openssl s_server` with [cert]. It says if the handshake was
  /// a short one ("Reused") or a full one ("New"). It closes TLS after each
  /// page: dart:io does not.
  Future<(Process, int)> pages(Cert cert, String version, [int at = 0]) async {
    Process server = await Process.start('openssl', <String>[
      ...<String>['s_server', '-accept', '127.0.0.1:$at', '-www'],
      '-tls${version.replaceFirst('.', '_')}',
      ...<String>['-cert', '${cert.name}.pem', '-key', '${cert.name}.key'],
    ]);
    addTearDown(server.kill);
    server.stderr.drain<void>().ignore();
    String line = await server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((String line) => line.startsWith('ACCEPT'));
    // it does not print a port that it was given
    return (server, at == 0 ? int.parse(line.split(':').last) : at);
  }

  test('TLS 1.3: 16 connections at once use a session each', () async {
    (Process, int) server = await pages(good, '1.3');
    DoxHttpClient client = make(trust: root.pem + middle.pem);
    Future<List<bool>> wave() => Future.wait(<Future<bool>>[
      for (int i = 0; i < 16; i++)
        client
            .get(url('a.test', server.$2))
            .then((DoxHttpClientResponse res) => res.body.contains('Reused')),
    ]);
    await wave();
    for (int i = 0; i < 3; i++) {
      expect(await wave(), everyElement(isTrue));
    }
  });

  for (String version in <String>['1.2', '1.3']) {
    test('TLS $version only, a page that ends with TLS', () async {
      (Process, int) server = await pages(good, version);
      Uri page = url('a.test', server.$2);
      DoxHttpClient client = make(trust: root.pem + middle.pem);
      for (int i = 0; i < 2; i++) {
        DoxHttpClientResponse res = await client.get(page);
        expect(res.statusCode, 200);
        expect(res.body, contains('TLSv$version'));
        expect(res.body.trimRight().toLowerCase(), endsWith('</html>'));
        String streamed = utf8.decode(
          await collect((await client.sendStreamed('GET', page)).body),
        );
        expect(streamed.trimRight().toLowerCase(), endsWith('</html>'));
      }
    });

    test('TLS $version: a session is used for the same name only', () async {
      (Process, int) server = await pages(good, version);
      int port = server.$2;
      Matcher full = contains('New, TLSv$version');
      Matcher short = contains('Reused, TLSv$version');
      String trust = root.pem + middle.pem;
      DoxHttpClient client = make(trust: trust);
      Future<String> get(DoxHttpClient client, String host) async =>
          (await client.get(url(host, port))).body;
      expect(await get(client, 'a.test'), full);
      for (int i = 0; i < 12; i++) {
        expect(await get(client, 'a.test'), short);
      }
      expect(await get(client, 'b.test'), full);
      expect(await get(client, 'b.test'), short);
      expect(await get(client, '127.0.0.1'), full);
      expect(await get(client, '127.0.0.1'), short);
      // this server has no certificate for this name: a session of another
      // name must not hide it
      await expectLater(
        get(client, 'c.test'),
        failsWith(DoxHttpFailure.tlsFailed),
      );
      // another client, also with the same certificates
      expect(await get(make(trust: trust), 'a.test'), full);
    });

    test('TLS $version: a session that the server refuses', () async {
      (Process, int) server = await pages(good, version);
      int port = server.$2;
      DoxHttpClient client = make(trust: root.pem + middle.pem);
      Future<String> get() async =>
          (await client.get(url('a.test', port))).body;
      Future<void> change(Cert cert) async {
        server.$1.kill();
        await server.$1.exitCode;
        server = await pages(cert, version, port);
      }

      await get();
      expect(await get(), contains('Reused'));
      // a new process does not know the session: the full check again
      await change(good);
      expect(await get(), contains('New'));
      expect(await get(), contains('Reused'));
      await change(authority.leaf(middle, 'DNS:c.test'));
      for (int i = 0; i < 2; i++) {
        await expectLater(get(), failsWith(DoxHttpFailure.tlsFailed));
      }
      await change(authority.leaf(root, 'DNS:a.test', from: -9, to: -1));
      await expectLater(get(), failsWith(DoxHttpFailure.tlsFailed));
      await change(good);
      expect(await get(), contains('New'));
    });
  }

  group('a connection', () {
    test('is only for the name that was checked', () async {
      TlsServer server = await TlsServer.start(good, chain: <Cert>[middle]);
      DoxHttpClient client = make();
      for (int i = 0; i < 2; i++) {
        for (String host in <String>['a.test', 'b.test', '127.0.0.1']) {
          expect((await client.get(url(host, server.port))).body, 'hello');
        }
      }
      expect(server.connections, 3);
      // same address and port, and a kept connection: but not its name
      await expectLater(
        client.get(url('c.test', server.port)),
        failsWith(DoxHttpFailure.tlsFailed),
      );
      expect(server.requests, 6);
    });

    test('that ends in the handshake fails', () async {
      // before the first byte, and in the ServerHello
      for (List<int> bytes in <List<int>>[
        <int>[],
        <int>[22, 3, 3, 0, 90, 2, 0, 0],
      ]) {
        RawServer server = await RawServer.start((Peer peer) async {
          await peer.take(100);
          peer.socket.add(bytes);
          await peer.socket.flush();
          await peer.socket.close();
        });
        await expectLater(
          make().get(url('a.test', server.port)),
          failsWith(DoxHttpFailure.connectionClosed),
        );
        expect(server.count, 1);
      }
      // at each part of a real one
      TlsServer server = await TlsServer.start(good, chain: <Cert>[middle]);
      for (int cut in <int>[1, 5, 60, 130, 300, 700]) {
        Proxy proxy = await Proxy.start(server.port, cutAfter: cut);
        await expectLater(
          make().get(url('a.test', proxy.port)),
          failsWith(DoxHttpFailure.connectionClosed),
          reason: '$cut',
        );
      }
      expect(server.requests, 0);
    });

    test('to a name that no certificate can have fails', () async {
      TlsServer server = await TlsServer.start(good, chain: <Cert>[middle]);
      for (String host in <String>['not a name', 'a..test', '-', 'a_b\x01']) {
        await expectLater(
          make().get(Uri(scheme: 'https', host: host, port: server.port)),
          failsWith(DoxHttpFailure.tlsFailed),
          reason: host,
        );
      }
      expect(server.requests, 0);
    });

    test('starts with a message that fits in one packet', () async {
      Completer<int> size = Completer<int>();
      RawServer server = await RawServer.start((Peer peer) async {
        List<int> head = (await peer.take(5))!;
        size.complete(5 + head[3] * 256 + head[4]);
        await peer.socket.close();
      });
      await expectLater(
        make().get(url('a.test', server.port)),
        failsWith(DoxHttpFailure.connectionClosed),
      );
      expect(await size.future, lessThan(1200));
    });

    test('with a server that does not answer has the timeout', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.take(1 << 20);
      });
      DoxHttpClient client = make(timeout: const Duration(milliseconds: 300));
      await expectLater(
        client.get(url('a.test', server.port)),
        failsWith(DoxHttpFailure.timeout),
      );
      await server.peers.single.ended.future.timeout(
        const Duration(seconds: 5),
      );
    });

    test('that is closed or aborted in the handshake ends', () async {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.take(1 << 20);
      });
      DoxHttpClient client = make();
      Completer<void> abort = Completer<void>();
      Future<Object?> aborted = client.sendStreamed(
        'GET',
        url('a.test', server.port),
        abort: abort.future,
      );
      Future<void> check = expectLater(
        aborted,
        failsWith(DoxHttpFailure.aborted),
      );
      await wait(100);
      abort.complete();
      await check;
      check = expectLater(
        client.get(url('a.test', server.port)),
        failsWith(DoxHttpFailure.clientClosed),
      );
      await wait(100);
      client.close();
      await check;
      for (Peer peer in server.peers) {
        await peer.ended.future.timeout(const Duration(seconds: 5));
      }
      expect(server.count, 2);
    });

    test('with TLS bytes in small pieces', () async {
      Uint8List big = pattern(0, 60000);
      TlsServer server = await TlsServer.start(
        good,
        chain: <Cert>[middle],
        answer: (Peer peer) async {
          while (await peer.head() != null) {
            peer.write('HTTP/1.1 200 OK\r\nContent-Length: 60000\r\n\r\n');
            peer.socket.add(big);
          }
        },
      );
      for (int step in <int>[1, 700]) {
        Proxy proxy = await Proxy.start(server.port, step: step);
        DoxHttpClient client = make();
        // one byte at a time: only the handshake and a part of the body
        if (step == 1) {
          DoxHttpClientStreamedResponse res = await client.sendStreamed(
            'GET',
            url('a.test', proxy.port),
          );
          expect((await res.body.first).first, 0);
          continue;
        }
        for (int i = 0; i < 2; i++) {
          DoxHttpClientResponse res = await client.get(
            url('a.test', proxy.port),
          );
          expect(isPattern(res.bodyBytes), isTrue);
          expect(res.bodyBytes.length, 60000);
        }
      }
    });
  });

  group('a cut body', () {
    // a length, chunks, and the end of the connection
    Map<String, String> answers = <String, String>{
      'with a length': 'HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nhello',
      'in chunks':
          'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n'
          '5\r\nhello\r\n',
      'that ends with the connection': 'HTTP/1.0 200 OK\r\n\r\nhello',
    };
    for (MapEntry<String, String> answer in answers.entries) {
      test(answer.key, () async {
        late Proxy proxy;
        TlsServer server = await TlsServer.start(
          good,
          chain: <Cert>[middle],
          answer: (Peer peer) async {
            await peer.head();
            peer.write(answer.value);
            await peer.socket.flush();
            await wait(100);
            // no close of TLS
            proxy.cut();
          },
        );
        proxy = await Proxy.start(server.port);
        DoxHttpClient client = make();
        await expectLater(
          client.post(url('a.test', proxy.port)),
          failsWith(DoxHttpFailure.connectionClosed),
        );
        DoxHttpClientStreamedResponse res = await client.sendStreamed(
          'POST',
          url('a.test', proxy.port),
        );
        await expectLater(
          collect(res.body),
          failsWith(DoxHttpFailure.connectionClosed),
        );
      });
    }

    test('in the middle of a record', () async {
      TlsServer server = await TlsServer.start(
        good,
        chain: <Cert>[middle],
        answer: (Peer peer) async {
          await peer.head();
          peer.write('HTTP/1.0 200 OK\r\n\r\n');
          peer.socket.add(pattern(0, 200000));
          await peer.socket.close();
        },
      );
      for (int cut in <int>[5000, 100000, 200000]) {
        Proxy proxy = await Proxy.start(server.port, cutAfter: cut);
        await expectLater(
          make().get(url('a.test', proxy.port)),
          failsWith(DoxHttpFailure.connectionClosed),
        );
      }
    });
  });

  test('a whole answer before bytes that are no TLS is an answer', () async {
    late Proxy proxy;
    TlsServer server = await TlsServer.start(
      good,
      chain: <Cert>[middle],
      answer: (Peer peer) async {
        while (await peer.head() != null) {
          // the last bytes of the handshake go out first
          await wait(50);
          proxy.after = Uint8List(64)..fillRange(0, 64, 0xff);
          peer.write('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello');
        }
      },
    );
    proxy = await Proxy.start(server.port);
    DoxHttpClient client = make();
    for (int i = 0; i < 2; i++) {
      DoxHttpClientResponse res = await client.get(url('a.test', proxy.port));
      expect(res.body, 'hello');
    }
    // the connection was not kept
    expect(server.connections, 2);
  });

  test('a changed byte in a record fails', () async {
    // a server that breaks its own records after the handshake
    TlsServer server = await TlsServer.start(good, chain: <Cert>[middle]);
    ServerSocket between = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(between.close);
    between.listen((Socket client) async {
      Socket target = await Socket.connect('127.0.0.1', server.port);
      target.done.ignore();
      client.done.ignore();
      client.listen((Uint8List b) => target.add(b), onDone: target.destroy);
      target.listen((Uint8List bytes) {
        // the answer comes after the request
        if (server.requests > 0) bytes[bytes.length - 1] ^= 1;
        client.add(bytes);
      }, onDone: client.destroy);
    });
    await expectLater(
      make().get(url('a.test', between.port)),
      failsWith(DoxHttpFailure.tlsFailed),
    );
  });

  group('big bodies', () {
    test('up and down, whole and streamed', () async {
      const int size = 20 << 20;
      TlsServer server = await TlsServer.start(
        good,
        chain: <Cert>[middle],
        answer: (Peer peer) async {
          while (true) {
            String? head = await peer.head();
            if (head == null) return;
            RegExpMatch? length = RegExp('content-length: ([0-9]+)')
                .firstMatch(head);
            Uint8List body = (await peer.take(int.parse(length![1]!)))!;
            peer.write('HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\n');
            peer.write('\r\n');
            peer.socket.add(body);
          }
        },
      );
      Uri to = url('a.test', server.port);
      DoxHttpClient client = make();
      Uint8List body = pattern(0, size);
      DoxHttpClientResponse res = await client.post(to, bodyBytes: body);
      expect(res.bodyBytes.length, size);
      expect(isPattern(res.bodyBytes), isTrue);

      Stream<List<int>> parts() async* {
        for (int at = 0; at < size; at += 100000) {
          yield Uint8List.sublistView(body, at, min(at + 100000, size));
        }
      }

      DoxHttpClientStreamedResponse streamed = await client.sendStreamed(
        'POST',
        to,
        body: parts(),
        contentLength: size,
      );
      // a listener that stops now and then
      BytesBuilder got = BytesBuilder(copy: false);
      int count = 0;
      await for (Uint8List part in streamed.body) {
        got.add(part);
        if (++count % 20 == 0) await wait(1);
      }
      expect(isPattern(got.toBytes()), isTrue);
      expect(got.length, size);
      expect(server.connections, 1);
    });

    test('a paused listener leaves the socket alone', () async {
      const int size = 32 << 20;
      int written = 0;
      TlsServer server = await TlsServer.start(
        good,
        chain: <Cert>[middle],
        answer: (Peer peer) async {
          await peer.head();
          peer.write('HTTP/1.1 200 OK\r\nContent-Length: $size\r\n\r\n');
          for (; written < size; written += 65536) {
            peer.socket.add(pattern(written, 65536));
            await peer.socket.flush();
          }
        },
      );
      DoxHttpClientStreamedResponse res = await make().sendStreamed(
        'GET',
        url('a.test', server.port),
      );
      await wait(500);
      int before = written;
      expect(before, lessThan(size ~/ 2));
      await wait(200);
      expect(written, before);
      Uint8List body = await collect(res.body);
      expect((body.length, isPattern(body)), (size, true));
    });

    test('an answer before the whole request', () async {
      TlsServer server = await TlsServer.start(
        good,
        chain: <Cert>[middle],
        answer: (Peer peer) async {
          await peer.head();
          peer.pause();
          peer.write('HTTP/1.1 401 No\r\nContent-Length: 0\r\n\r\n');
        },
      );
      DoxHttpClient client = make();
      Uri to = url('a.test', server.port);
      Uint8List body = Uint8List(32 << 20);
      expect((await client.post(to, bodyBytes: body)).statusCode, 401);
      expect((await client.post(to)).statusCode, 401);
      expect(server.connections, 2);
    });
  });

  test('many requests wait for few connections', () async {
    TlsServer server = await TlsServer.start(good, chain: <Cert>[middle]);
    DoxHttpClient client = make(maxConnectionsPerHost: 3);
    List<DoxHttpClientResponse> all = await Future.wait(
      <Future<DoxHttpClientResponse>>[
        for (int i = 0; i < 100; i++) client.get(url('a.test', server.port)),
      ],
    );
    expect(all.every((DoxHttpClientResponse r) => r.body == 'hello'), isTrue);
    expect(server.connections, 3);
  });

  test('a kept connection that the server closed is not used', () async {
    TlsServer server = await TlsServer.start(
      good,
      chain: <Cert>[middle],
      answer: (Peer peer) async {
        await peer.head();
        peer.write('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello');
        await peer.socket.flush();
        await peer.socket.close();
      },
    );
    DoxHttpClient client = make();
    for (int i = 0; i < 3; i++) {
      expect((await client.post(url('a.test', server.port))).body, 'hello');
      await wait(30);
    }
    expect(server.connections, 3);
  });

  test('requests do not wait for a handshake that never ends', () async {
    Cert leaf = authority.leaf(root, 'DNS:a.test');
    SecurityContext context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(leaf.pem))
      ..usePrivateKeyBytes(utf8.encode(leaf.key));
    ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    int count = 0;
    // a socket that nobody uses would close
    List<Socket> sockets = <Socket>[];
    server.listen((Socket socket) async {
      sockets.add(socket);
      if (count++ == 0) return; // never answers
      SecureSocket tls = await SecureSocket.secureServer(socket, context);
      tls.listen(
        (_) => tls.write('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello'),
        onError: (Object _) {},
      );
    });
    DoxHttpClient client = make(http2: true);
    Uri url = Uri.parse('https://a.test:${server.port}/');
    Object? first;
    client
        .get(url, timeout: const Duration(seconds: 20))
        .then<Object>(
          (DoxHttpClientResponse res) => res,
          onError: (Object e) => e,
        )
        .then((Object end) => first = end)
        .ignore();
    await wait(50);
    for (int i = 0; i < 3; i++) {
      DoxHttpClientResponse res = await client.get(
        url,
        timeout: const Duration(seconds: 5),
      );
      expect(res.body, 'hello');
    }
    expect(first, isNull);
    // the others share one connection
    expect(count, 2);
    sockets.first.destroy();
  });

  test('http:// and https:// on one port do not share', () async {
    TlsServer server = await TlsServer.start(good, chain: <Cert>[middle]);
    DoxHttpClient client = make();
    expect((await client.get(url('a.test', server.port))).body, 'hello');
    await expectLater(
      client.get(Uri.parse('http://a.test:${server.port}/')),
      throwsA(isA<DoxHttpClientException>()),
    );
    expect(server.requests, 1);
  });
}
