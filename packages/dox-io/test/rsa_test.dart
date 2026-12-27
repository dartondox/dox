// Encrypts here, and the `openssl` program decrypts it.
@TestOn('linux || mac-os || windows')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_io/tls.dart';
import 'package:test/test.dart';

/// The key files of these tests, made by the `openssl` program.
class Keys {
  final Directory dir = Directory.systemTemp.createTempSync('dox_io_rsa');

  String path(String name) => '${dir.path}/$name';

  Uint8List read(String name) => File(path(name)).readAsBytesSync();

  void openssl(List<String> arguments) {
    ProcessResult result = Process.runSync('openssl', arguments);
    expect(result.exitCode, 0, reason: '$arguments ${result.stderr}');
  }

  /// `<name>.key`, `<name>.pem` and, for RSA, `<name>.rsa.pem`
  void make(String name, List<String> options) {
    openssl(<String>['genpkey', ...options, '-out', path('$name.key')]);
    openssl(<String>[
      ...<String>['pkey', '-in', path('$name.key')],
      ...<String>['-pubout', '-out', path('$name.pem')],
    ]);
    if (!options.contains('RSA')) return;
    openssl(<String>[
      ...<String>['rsa', '-in', path('$name.key')],
      ...<String>['-RSAPublicKey_out', '-out', path('$name.rsa.pem')],
    ]);
  }

  Uint8List decrypt(String name, Uint8List data, String hash) {
    File(path('in')).writeAsBytesSync(data);
    openssl(<String>[
      ...<String>['pkeyutl', '-decrypt', '-inkey', path('$name.key')],
      ...<String>['-in', path('in'), '-out', path('out')],
      ...<String>['-pkeyopt', 'rsa_padding_mode:oaep'],
      ...<String>['-pkeyopt', 'rsa_oaep_md:$hash'],
      ...<String>['-pkeyopt', 'rsa_mgf1_md:$hash'],
    ]);
    return read('out');
  }
}

Matcher fails(String text) => throwsA(
  isA<TlsException>().having(
    (TlsException e) => e.message,
    'message',
    contains(text),
  ),
);

Uint8List bytes(int length) =>
    Uint8List.fromList(<int>[for (int i = 0; i < length; i++) i * 7 & 255]);

void main() {
  Keys keys = Keys();

  setUpAll(() {
    for (int bits in <int>[512, 2048, 4096]) {
      keys.make('$bits', <String>[
        ...<String>['-algorithm', 'RSA'],
        ...<String>['-pkeyopt', 'rsa_keygen_bits:$bits'],
      ]);
    }
    keys.make('ec', <String>[
      ...<String>['-algorithm', 'EC'],
      ...<String>['-pkeyopt', 'ec_paramgen_curve:P-256'],
    ]);
  });
  tearDownAll(() => keys.dir.deleteSync(recursive: true));

  for (int bits in <int>[2048, 4096]) {
    for (OaepHash hash in OaepHash.values) {
      test('$bits bits, ${hash.name}: openssl gets the data', () {
        int most = bits ~/ 8 - (hash == OaepHash.sha1 ? 42 : 66);
        for (String form in <String>['pem', 'rsa.pem']) {
          Uint8List key = keys.read('$bits.$form');
          for (int length in <int>[0, 1, 21, most]) {
            Uint8List data = bytes(length);
            Uint8List secret = Rsa.encrypt(key, data, hash: hash);
            expect(secret, hasLength(bits ~/ 8));
            expect(keys.decrypt('$bits', secret, hash.name), data);
          }
          expect(
            () => Rsa.encrypt(key, bytes(most + 1), hash: hash),
            fails(
              '${most + 1} bytes are too many for this RSA key, '
              'the most is $most',
            ),
          );
        }
      });
    }
  }

  test('SHA-1 is the default, and two results are not the same', () {
    Uint8List key = keys.read('2048.pem');
    Uint8List first = Rsa.encrypt(key, bytes(8));
    expect(keys.decrypt('2048', first, 'sha1'), bytes(8));
    expect(Rsa.encrypt(key, bytes(8)), isNot(first));
  });

  test('a key with a 0 at the end, in a part of a list', () {
    Uint8List pem = keys.read('2048.pem');
    Uint8List packet = Uint8List.fromList(<int>[1, 2, ...pem, 0]);
    Uint8List secret = Rsa.encrypt(
      Uint8List.sublistView(packet, 2),
      Uint8List.sublistView(bytes(30), 5, 25),
    );
    expect(keys.decrypt('2048', secret, 'sha1'), bytes(30).sublist(5, 25));
  });

  test('a small key', () {
    Uint8List key = keys.read('512.pem');
    Uint8List secret = Rsa.encrypt(key, bytes(22));
    expect(keys.decrypt('512', secret, 'sha1'), bytes(22));
    expect(() => Rsa.encrypt(key, bytes(23)), fails('the most is 22'));
    expect(
      () => Rsa.encrypt(key, Uint8List(0), hash: OaepHash.sha256),
      fails('too small for this hash'),
    );
  });

  test('a bad key', () {
    Uint8List good = keys.read('2048.pem');
    String text = ascii.decode(good);
    for (List<int> bad in <List<int>>[
      <int>[],
      <int>[0],
      utf8.encode('not a key'),
      good.sublist(0, good.length ~/ 2),
      ascii.encode(text.replaceFirst('MII', 'AAA')),
      ascii.encode(text.replaceAll('PUBLIC KEY', 'CERTIFICATE')),
      ascii.encode('-----BEGIN PUBLIC KEY-----\n-----END PUBLIC KEY-----\n'),
      keys.read('2048.key'),
      // good PEM, but the exponent is 1
      utf8.encode(
        '-----BEGIN RSA PUBLIC KEY-----\n'
        '${base64.encode(<int>[
          ...<int>[0x30, 0x81, 0x87, 0x02, 0x81, 0x81, 0x00],
          for (int i = 0; i < 128; i++) 0xff,
          ...<int>[0x02, 0x01, 0x01],
        ])}\n'
        '-----END RSA PUBLIC KEY-----\n',
      ),
    ]) {
      expect(
        () => Rsa.encrypt(Uint8List.fromList(bad), bytes(8)),
        fails('no usable public key in the PEM text'),
      );
    }
    // the error goes, and the next call is good
    expect(Rsa.encrypt(good, bytes(8)), hasLength(256));
  });

  test('a key that is not RSA', () {
    expect(
      () => Rsa.encrypt(keys.read('ec.pem'), bytes(8)),
      fails('not an RSA key'),
    );
  });
}
