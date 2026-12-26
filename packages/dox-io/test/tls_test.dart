// The TLS library with no socket. It needs libdox_tls (tool/build_tls.sh,
// tool/build_tls.ps1 on Windows).
@TestOn('linux || mac-os || windows')
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/tls.dart';
import 'package:test/test.dart';

Uint8List file(String name) => File('test/tls/$name').readAsBytesSync();

Uint8List dns(String name) => ascii.encode(name);

/// a server or client context with `<name>.pem` and `<name>.key`
TlsContext identity(String name) => TlsContext()
  ..useChain(file('$name.pem'))
  ..useKey(file('$name.key'))
  ..check();

TlsContext trusting() => TlsContext()..trust(file('ca.pem'));

/// One end of a connection, and the records that came for it.
class End {
  End(this.tls);

  final Tls tls;
  Uint8List records = Uint8List(0);
  int result = Tls.wait;

  Uint8List takeOut() {
    Uint8List out = Uint8List.fromList(Tls.outData.asTypedList(Tls.outLength));
    Tls.outClear();
    return out;
  }

  void put(Uint8List more) {
    records =
        (BytesBuilder()
              ..add(records)
              ..add(more))
            .takeBytes();
  }

  /// goes on with the handshake; the records to send
  Uint8List shake() {
    if (result == Tls.wait) {
      result = tls.handshake(records, 0, records.length);
      records = records.sublist(Tls.used);
    }
    return takeOut();
  }

  Uint8List write(List<int> data) {
    expect(tls.write(Uint8List.fromList(data)), isTrue);
    return takeOut();
  }

  /// all the data that is there; [result] is why it stopped
  Uint8List read([int size = 1000]) {
    BytesBuilder data = BytesBuilder();
    Uint8List buf = Uint8List(size);
    while (true) {
      int n = tls.read(records, 0, records.length, buf);
      records = records.sublist(Tls.used);
      result = n;
      if (n <= 0) return data.takeBytes();
      data.add(buf.sublist(0, n));
    }
  }
}

class Pair {
  Pair(Tls client, Tls server) : client = End(client), server = End(server) {
    addTearDown(client.close);
    addTearDown(server.close);
  }

  final End client;
  final End server;

  /// until no side has more to say. [part]: the size of each piece.
  void shake({int part = 1 << 20}) {
    Uint8List out = client.shake();
    End to = server;
    End from = client;
    while (out.isNotEmpty) {
      BytesBuilder back = BytesBuilder();
      for (int i = 0; i < out.length; i += part) {
        to.put(out.sublist(i, min(i + part, out.length)));
        back.add(to.shake());
      }
      out = back.takeBytes();
      (from, to) = (to, from);
    }
  }

  void ready() {
    shake();
    expect(client.result, 1, reason: '${client.result} ${_why(client)}');
    expect(server.result, 1, reason: '${server.result} ${_why(server)}');
    // the sessions of TLS 1.3 come with the first data
    client.put(server.write(<int>[1]));
    expect(client.read(), <int>[1]);
    server.put(client.write(<int>[2]));
    expect(server.read(), <int>[2]);
  }

  static String _why(End end) =>
      end.result == Tls.failed ? end.tls.failure.message : '';
}

Pair pair(TlsContext client, TlsContext server, {String name = 'localhost'}) =>
    Pair(Tls.client(client, dns(name)), Tls.server(server));

/// the handshake fails on the client; its reason
String refused(
  TlsContext client,
  TlsContext server, {
  String name = 'localhost',
}) {
  Pair p = pair(client, server, name: name)..shake();
  expect(p.client.result, Tls.failed);
  // it heard the alert
  expect(p.server.result, Tls.failed);
  return p.client.tls.failure.message;
}

void main() {
  test('data in both directions, in pieces of one byte too', () {
    for (int part in <int>[1, 7, 1 << 20]) {
      Pair p = pair(trusting(), identity('server'))..shake(part: part);
      expect(p.client.result, 1);
      expect(p.server.result, 1);
      expect(p.client.tls.protocolVersion, 0x0304);
      Uint8List data = Uint8List.fromList(
        List<int>.generate(100000, (int i) => i * 7 % 251),
      );
      Uint8List records = p.client.write(data);
      BytesBuilder got = BytesBuilder();
      for (int i = 0; i < records.length; i += 5000) {
        p.server.put(records.sublist(i, min(i + 5000, records.length)));
        got.add(p.server.read(333));
        expect(p.server.result, Tls.wait);
      }
      expect(got.takeBytes(), data);
      p.client.put(p.server.write(data));
      expect(p.client.read(1 << 20), data);
    }
  });

  test('close_notify ends the data', () {
    Pair p = pair(trusting(), identity('server'))..ready();
    p.server.put(p.client.write(<int>[1, 2]));
    p.client.tls.shutdown();
    p.server.put(p.client.takeOut());
    expect(p.server.read(), <int>[1, 2]);
    expect(p.server.result, Tls.closed);
    // the other direction is still open
    p.client.put(p.server.write(<int>[3]));
    expect(p.client.read(), <int>[3]);
  });

  test('a changed record fails, and no data of it comes', () {
    Pair p = pair(trusting(), identity('server'))..ready();
    Uint8List records = p.client.write(<int>[1, 2, 3]);
    records[records.length - 1] ^= 1;
    p.server.put(records);
    expect(p.server.read(), isEmpty);
    expect(p.server.result, Tls.failed);
    expect(p.server.tls.failure.message, contains('BAD_DECRYPT'));
    expect(p.server.tls.write(Uint8List(1)), isFalse);
  });

  test('records that no one took go to no other connection', () {
    Pair p = pair(trusting(), identity('server'))..ready();
    expect(p.client.tls.write(Uint8List(100)), isTrue);
    expect(Tls.outLength, greaterThan(100));
    pair(trusting(), identity('server')).ready();
  });

  test('no data before the handshake', () {
    Pair p = pair(trusting(), identity('server'));
    expect(p.client.tls.read(Uint8List(0), 0, 0, Uint8List(1)), Tls.failed);
    expect(p.client.tls.write(Uint8List(1)), isFalse);
  });

  test('bad ranges and closed connections throw', () {
    Pair p = pair(trusting(), identity('server'))..ready();
    Tls tls = p.client.tls;
    Uint8List ten = Uint8List(10);
    expect(() => tls.read(ten, 0, 11, ten), throwsRangeError);
    expect(() => tls.read(ten, 5, 4, ten), throwsRangeError);
    expect(() => tls.read(ten, -1, 4, ten), throwsRangeError);
    expect(() => tls.read(ten, 0, 10, ten, 11), throwsRangeError);
    expect(() => tls.read(ten, 0, 10, ten, -1), throwsRangeError);
    expect(() => tls.handshake(ten, 0, 11), throwsRangeError);
    tls
      ..close()
      ..close();
    expect(() => tls.write(ten), throwsStateError);
  });

  group('the certificate of the server', () {
    test('no trusted roots', () {
      expect(
        refused(TlsContext(), identity('server')),
        contains(
          'CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate',
        ),
      );
    });

    test('another name', () {
      for (String name in <String>['other.test', 'localhost.test', 'server']) {
        expect(
          refused(trusting(), identity('server'), name: name),
          contains('Hostname mismatch'),
        );
      }
    });

    test('a name that is no name', () {
      for (String name in <String>['', 'a\x00.test', 'x' * 1025]) {
        expect(
          () => Tls.client(trusting(), dns(name)),
          throwsA(isA<TlsException>()),
        );
      }
      expect(
        () => Tls.client(trusting(), Uint8List(5), ip: true),
        throwsA(isA<TlsException>()),
      );
      refused(trusting(), identity('server'), name: 'local host');
    });

    test('names with capitals and a dot at the end', () {
      pair(trusting(), identity('server'), name: 'LocalHost.').ready();
    });

    test('a wildcard is for one label', () {
      pair(trusting(), identity('wild'), name: 'a.dox.test').ready();
      refused(trusting(), identity('wild'), name: 'a.b.dox.test');
      refused(trusting(), identity('wild'), name: 'dox.test');
    });

    test('an address', () {
      Uint8List four = InternetAddress('127.0.0.1').rawAddress;
      Uint8List six = InternetAddress('::1').rawAddress;
      Uint8List other = InternetAddress('127.0.0.2').rawAddress;
      TlsContext server = identity('server');
      for (Uint8List ip in <Uint8List>[four, six]) {
        Pair(Tls.client(trusting(), ip, ip: true), Tls.server(server)).ready();
      }
      Pair bad = Pair(
        Tls.client(trusting(), other, ip: true),
        Tls.server(server),
      )..shake();
      expect(bad.client.result, Tls.failed);
      expect(bad.client.tls.failure.message, contains('IP address mismatch'));
    });

    test('expired, and not valid yet', () {
      expect(
        refused(trusting(), identity('expired')),
        contains('certificate has expired'),
      );
      expect(
        refused(trusting(), identity('future')),
        contains('certificate is not yet valid'),
      );
    });

    test('self-signed: only when it is trusted itself', () {
      expect(
        refused(trusting(), identity('self')),
        contains('self signed certificate'),
      );
      pair(TlsContext()..trust(file('self.pem')), identity('self')).ready();
    });

    test('a certificate that is not for servers', () {
      expect(
        refused(trusting(), identity('client'), name: 'client'),
        contains('unsupported certificate purpose'),
      );
    });

    test('no subjectAltName: not with strict', () {
      pair(trusting(), identity('plain')).ready();
      refused(trusting()..strict(), identity('plain'));
      pair(trusting()..strict(), identity('server')).ready();
    });

    test('strict: a name that no server can have is an error', () {
      for (String name in <String>['not a name', 'a..test', '.', r'a$b']) {
        Tls.client(trusting(), dns(name)).close();
        expect(
          () => Tls.client(trusting()..strict(), dns(name)),
          throwsA(isA<TlsException>()),
          reason: name,
        );
      }
      Tls.client(trusting()..strict(), dns('a_b.test.')).close();
    });

    test('the bundled roots do not sign it', () {
      expect(Tls.bundledRoots, greaterThan(100));
      refused(TlsContext()..trustBundled(), identity('server'));
      pair(trusting()..trustBundled(), identity('server')).ready();
    });

    test('the caller can take a bad one', () {
      for (bool good in <bool>[true, false]) {
        Pair p = Pair(
          Tls.client(trusting(), dns('other.test'), asks: true),
          Tls.server(identity('server')),
        )..shake();
        expect(p.client.result, Tls.ask);
        X509Certificate cert = p.client.tls.certificate!;
        expect(cert.subject, '/CN=server');
        expect(cert.issuer, '/CN=dox middle');
        expect(cert.startValidity, DateTime.utc(2026));
        expect(cert.endValidity, DateTime.utc(2126));
        expect(cert.pem, _first(utf8.decode(file('server.pem'))));
        expect(cert.sha1.length, 20);
        p.client.tls.accept(good);
        p.client.result = Tls.wait;
        p.shake();
        expect(p.client.result, good ? 1 : Tls.failed);
        expect(p.server.result, good ? 1 : Tls.failed);
      }
    });

    test('with asks, a good one needs no answer', () {
      Pair(
        Tls.client(trusting(), dns('localhost'), asks: true),
        Tls.server(identity('server')),
      ).ready();
    });
  });

  group('any name (verify-ca)', () {
    Pair any(
      TlsContext client,
      String server, {
      bool ip = false,
      bool asks = false,
    }) => Pair(
      Tls.client(
        client,
        ip ? Uint8List.fromList(<int>[10, 0, 0, 1]) : dns('other.test'),
        ip: ip,
        asks: asks,
        anyName: true,
      ),
      Tls.server(identity(server)),
    );

    test('a good chain with another name', () {
      any(trusting(), 'server').ready();
      any(trusting(), 'server', ip: true).ready();
      any(trusting()..strict(), 'server').ready();
      any(trusting()..trustBundled(), 'server').ready();
      // no subjectAltName
      any(trusting()..strict(), 'plain').ready();
      any(TlsContext()..trust(file('self.pem')), 'self').ready();
      // only with the option
      refused(trusting(), identity('server'), name: 'other.test');
    });

    test('all other checks stay', () {
      Map<String, String> bad = <String, String>{
        'self': 'self signed certificate',
        'forged': 'certificate signature failure',
        'expired': 'certificate has expired',
        'future': 'certificate is not yet valid',
        'client': 'unsupported certificate purpose',
      };
      for (MapEntry<String, String> entry in bad.entries) {
        for (bool strict in <bool>[true, false]) {
          TlsContext client = trusting();
          if (strict) client.strict();
          Pair p = any(client, entry.key)..shake();
          expect(p.client.result, Tls.failed, reason: entry.key);
          expect(p.server.result, Tls.failed);
          expect(p.client.tls.failure.message, contains(entry.value));
          expect(
            (any(client, entry.key, asks: true)..shake()).client.result,
            Tls.ask,
          );
        }
        // the default check says no too
        refused(trusting(), identity(entry.key));
      }
      for (TlsContext client in <TlsContext>[
        TlsContext(),
        TlsContext()..trustBundled(),
      ]) {
        Pair p = any(client, 'server')..shake();
        expect(p.client.result, Tls.failed);
        expect(
          p.client.tls.failure.message,
          contains('unable to get local issuer certificate'),
        );
      }
    });

    test('the server still hears the name', () {
      TlsContext server = identity('self')
        ..addName('other.test', identity('server'));
      Pair p = Pair(
        Tls.client(trusting(), dns('other.test'), anyName: true),
        Tls.server(server),
      )..ready();
      expect(p.client.tls.certificate!.subject, '/CN=server');
    });

    test('its session is not for a client that checks the name', () {
      TlsContext client = trusting();
      TlsContext server = identity('server');
      Pair next({required bool anyName}) => Pair(
        Tls.client(
          client,
          dns('other.test'),
          port: 1,
          sessions: true,
          anyName: anyName,
        ),
        Tls.server(server),
      );
      next(anyName: true).ready();
      Pair checked = next(anyName: false)..shake();
      expect(checked.client.result, Tls.failed);
      Pair again = next(anyName: true)..ready();
      expect(again.client.tls.resumed, isTrue);
    });
  });

  group('the check of the system', () {
    Future<int> shake(Tls client) async {
      Pair p = Pair(client, Tls.server(identity('server')))..shake();
      if (p.client.result == Tls.evaluate) {
        client.judge(await client.evaluated());
        p.client.result = Tls.wait;
        p.shake();
      }
      return p.client.result;
    }

    test('refuses an unknown certificate', () async {
      TlsContext context = TlsContext()..trustSystem();
      expect(await shake(Tls.client(context, dns('localhost'))), Tls.failed);
    });

    test('a connection that goes away in the check', () async {
      TlsContext context = TlsContext()..trustSystem();
      Tls client = Tls.client(context, dns('localhost'));
      Pair p = Pair(client, Tls.server(identity('server')))..shake();
      if (p.client.result != Tls.evaluate) return;
      Future<int> result = client.evaluated();
      client.close();
      expect(await result, isNot(0));
      expect(() => client.judge(0), throwsStateError);
    });
  });

  group('ALPN', () {
    test('the server chooses', () {
      TlsContext client = trusting()
        ..setAlpn(
          TlsContext.encodeAlpn(<String>['http/1.1', 'h2']),
          server: false,
        );
      TlsContext server = identity('server')
        ..setAlpn(
          TlsContext.encodeAlpn(<String>['h2', 'http/1.1']),
          server: true,
        );
      Pair p = pair(client, server)..ready();
      expect(p.client.tls.alpn, 'h2');
      expect(p.server.tls.alpn, 'h2');

      Pair own = pair(client, server);
      own.client.tls.protocols = TlsContext.encodeAlpn(<String>['http/1.1']);
      own.ready();
      expect(own.client.tls.alpn, 'http/1.1');

      Pair none = pair(client, server);
      none.client.tls.protocols = TlsContext.encodeAlpn(<String>['x']);
      none.ready();
      expect(none.client.tls.alpn, isNull);
      expect(none.server.tls.alpn, isNull);
    });

    test('bad lists', () {
      expect(() => TlsContext.encodeAlpn(<String>['']), throwsArgumentError);
      expect(
        () => TlsContext.encodeAlpn(<String>['x' * 256]),
        throwsArgumentError,
      );
      Uint8List cut = Uint8List.fromList(<int>[3, 1]);
      expect(
        () => trusting().setAlpn(cut, server: false),
        throwsA(isA<TlsException>()),
      );
      expect(
        () => Tls.client(trusting(), dns('a')).protocols = cut,
        throwsArgumentError,
      );
    });
  });

  test('the name that the client asks for (SNI)', () {
    TlsContext server = identity('server')
      ..addName('*.dox.test', identity('wild'))
      ..addName('plain.test', identity('plain'));
    pair(trusting(), server).ready();
    pair(trusting(), server, name: 'a.dox.test').ready();
    Pair p = Pair(
      Tls.client(trusting(), dns('PLAIN.test'), asks: true),
      Tls.server(server),
    )..shake();
    expect(p.client.tls.certificate!.issuer, '/CN=dox ca');
    expect(p.client.tls.certificate!.subject, '/CN=localhost');
  });

  group('the certificate of the client', () {
    Pair clients(
      TlsContext client, {
      bool request = false,
      bool require = false,
    }) => Pair(
      Tls.client(client..trust(file('ca.pem')), dns('localhost')),
      Tls.server(
        identity('server')
          ..trust(file('ca.pem'))
          ..setAuthorities(file('ca.pem')),
        request: request,
        require: require,
      ),
    );

    test('it is there when the server asks', () {
      Pair p = clients(identity('client'), require: true)..ready();
      expect(p.server.tls.certificate!.subject, '/CN=client');
      Pair not = clients(identity('client'))..ready();
      expect(not.server.tls.certificate, isNull);
    });

    test('none: fine when it is only a request', () {
      Pair p = clients(TlsContext(), request: true)..ready();
      expect(p.server.tls.certificate, isNull);
      Pair required = clients(TlsContext(), require: true)..shake();
      expect(required.server.result, Tls.failed);
      expect(
        required.server.tls.failure.message,
        contains('PEER_DID_NOT_RETURN_A_CERTIFICATE'),
      );
    });

    test('an untrusted one, and one for servers', () {
      for (String name in <String>['self', 'server', 'expired']) {
        for (bool require in <bool>[true, false]) {
          Pair p = clients(identity(name), request: true, require: require)
            ..shake();
          expect(p.server.result, Tls.failed, reason: name);
        }
      }
    });
  });

  group('sessions', () {
    Pair keep(
      TlsContext client,
      TlsContext server, {
      String name = 'localhost',
      int port = 1,
      bool sessions = true,
      bool asks = false,
    }) {
      Pair p = Pair(
        Tls.client(
          client,
          dns(name),
          port: port,
          sessions: sessions,
          asks: asks,
        ),
        Tls.server(server),
      )..shake();
      if (p.client.result == Tls.ask) {
        p.client.tls.accept(true);
        p.client.result = Tls.wait;
      }
      return p..ready();
    }

    test('the next handshake is short, for the same server only', () {
      TlsContext client = trusting();
      TlsContext server = identity('server');
      expect(keep(client, server).client.tls.resumed, isFalse);
      Pair again = keep(client, server);
      expect(again.client.tls.resumed, isTrue);
      expect(again.server.tls.resumed, isTrue);
      expect(again.client.tls.certificate!.subject, '/CN=server');
      expect(keep(client, server, port: 2).client.tls.resumed, isFalse);
      expect(keep(client, server, sessions: false).client.tls.resumed, isFalse);
      expect(keep(trusting(), server).client.tls.resumed, isFalse);
      // another server does not know the session: a full handshake
      expect(keep(client, identity('server')).client.tls.resumed, isFalse);
    });

    test('a certificate that only the caller took gives none', () {
      TlsContext client = trusting();
      TlsContext server = identity('server');
      for (int i = 0; i < 3; i++) {
        Pair p = keep(client, server, name: 'other.test', asks: true);
        expect(p.client.tls.resumed, isFalse);
      }
    });

    test('a server that changed its certificate is checked again', () {
      TlsContext client = trusting();
      keep(client, identity('server'));
      Pair p = Pair(
        Tls.client(client, dns('localhost'), port: 1, sessions: true),
        Tls.server(identity('expired')),
      )..shake();
      expect(p.client.result, Tls.failed);
    });
  });

  test('the oldest version', () {
    TlsContext server = identity('server')..minVersion = 0x0304;
    pair(trusting(), server).ready();
    expect(() => server.minVersion = 1, throwsArgumentError);
  });

  test('the lines of a key log', () {
    Pair p = Pair(
      Tls.client(trusting(), dns('localhost'), keyLog: true),
      Tls.server(identity('server')),
    )..ready();
    String log = p.client.tls.takeKeyLog();
    expect(
      log,
      contains(RegExp(r'^CLIENT_TRAFFIC_SECRET_0 \w+ \w+$', multiLine: true)),
    );
    expect(log, endsWith('\n'));
    expect(p.client.tls.takeKeyLog(), isEmpty);
    expect(p.server.tls.takeKeyLog(), isEmpty);
  });

  group('files', () {
    test('PKCS12 with a password', () {
      Uint8List p12 = file('server.p12');
      TlsContext server = TlsContext()
        ..useChain(p12, password: 'secret')
        ..useKey(p12, password: 'secret')
        ..check();
      pair(trusting(), server).ready();
      expect(
        () => TlsContext().useChain(p12, password: 'wrong'),
        throwsA(isA<TlsException>()),
      );
      expect(
        () => TlsContext().useKey(p12, password: 'wrong'),
        throwsA(anyOf(isA<TlsException>(), isArgumentError)),
      );
    });

    test('a key of another certificate, no key, no certificate', () {
      TlsContext other = TlsContext()..useChain(file('server.pem'));
      expect(other.check, throwsA(isA<TlsException>()));
      expect(() {
        other
          ..useKey(file('client.key'))
          ..check();
      }, throwsA(isA<TlsException>()));
      expect(TlsContext().check, throwsA(isA<TlsException>()));
      expect(
        () => TlsContext().useKey(file('server.pem')),
        throwsArgumentError,
      );
      expect(
        () => TlsContext().useChain(utf8.encode('no certificate')),
        throwsA(isA<TlsException>()),
      );
      expect(
        () => TlsContext().trust(Uint8List(0)),
        throwsA(isA<TlsException>()),
      );
    });

    test('no secret in the errors', () {
      String key = utf8.decode(file('server.key'));
      String broken = key.replaceRange(60, 70, '!!!!!!!!!!');
      try {
        TlsContext().useKey(utf8.encode(broken), password: 'secret');
        fail('it took the key');
      } on Object catch (e) {
        expect('$e', isNot(contains('secret')));
        expect('$e', isNot(contains(key.split('\n')[2].substring(0, 20))));
      }
    });

    test('a closed context throws, its connections go on', () {
      TlsContext client = trusting();
      TlsContext server = identity('server');
      Pair p = pair(client, server);
      client
        ..close()
        ..close();
      server.close();
      expect(() => Tls.server(server), throwsStateError);
      p.ready();
    });
  });

  test('random bytes in place of records never crash', () {
    Random random = Random(1);
    TlsContext client = trusting();
    TlsContext server = identity('server');
    for (int round = 0; round < 500; round++) {
      Pair p = pair(client, server);
      Uint8List hello = p.client.shake();
      for (int i = 0; i < 1 + random.nextInt(4); i++) {
        hello[random.nextInt(hello.length)] = random.nextInt(256);
      }
      p.server.put(hello.sublist(0, random.nextInt(hello.length + 1)));
      Uint8List answer = p.server.shake();
      if (answer.isNotEmpty) {
        answer[random.nextInt(answer.length)] ^= 1 << random.nextInt(8);
        p.client.put(answer);
        p.client.shake();
        // one bit changed: no handshake can be done
        expect(p.client.result, isNot(1));
      }
      p.client.tls.close();
      p.server.tls.close();
    }
  });
}

/// the first certificate of a PEM file
String _first(String pem) {
  // Git on Windows can change the line ends
  pem = pem.replaceAll('\r\n', '\n');
  const String end = '-----END CERTIFICATE-----\n';
  return pem.substring(0, pem.indexOf(end) + end.length);
}
