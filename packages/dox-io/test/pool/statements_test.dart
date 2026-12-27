import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_io/pool.dart';
import 'package:test/test.dart';

Uint8List _utf8(String text) => utf8.encode(text);

Uint8List _record(int key, {Uint8List? binary}) => MovedStatements.record(
  key,
  key,
  _utf8('SELECT $key'),
  binary,
  _utf8('s$key\x00'),
  _utf8('head $key'),
);

void main() {
  test('statements stay in the block, in parts of many moves', () {
    StatementLog log = StatementLog();
    Uint8List flags = Uint8List.fromList(<int>[1, 0]);
    log.add(Uint8List(0));
    expect(log.length, 0);
    log.add(_record(1));
    log.add(
      Uint8List.fromList(<int>[..._record(2, binary: flags), ..._record(3)]),
    );
    MovedStatements moved = MovedStatements(log.address, log.length);
    int two = moved.find(2);
    expect(moved.name(two), _utf8('s2\x00'));
    expect(moved.head(two), _utf8('head 2'));
    expect(moved.used(two), 2);
    expect(moved.isFor(two, _utf8('SELECT 2'), flags), isTrue);
    expect(moved.isFor(two, _utf8('SELECT 3'), flags), isFalse);
    expect(moved.isFor(two, _utf8('SELECT 2'), null), isFalse);
    expect(moved.isFor(two, _utf8('SELECT 2'), Uint8List(2)), isFalse);
    expect(moved.find(4), -1);
    log.free();
    expect(log.length, 0);
  });

  test('the place of closed statements is used again', () {
    StatementLog log = StatementLog();
    int most = 0;
    for (int i = 0; i < 5000; i++) {
      log.add(_record(i));
      MovedStatements moved = MovedStatements(log.address, log.length);
      if (i >= 100) moved.remove(moved.find(i - 100));
      if (log.length > most) most = log.length;
      if (i % 500 != 499) continue;
      for (int k = i - 99; k <= i; k++) {
        int at = moved.find(k);
        expect(moved.isFor(at, _utf8('SELECT $k'), null), isTrue);
        expect(moved.name(at), _utf8('s$k\x00'));
        expect(moved.head(at), _utf8('head $k'));
      }
      expect(moved.find(i - 100), -1);
    }
    expect(most, lessThan(500 * _record(5000).length));
    log.free();
  });

  test('records of a wrong size are refused', () {
    StatementLog log = StatementLog();
    expect(() => log.add(Uint8List(3)), throwsArgumentError);
    log.free();
  });
}
