import 'dart:typed_data';

import 'package:dox_http_server/src/target.dart';
import 'package:test/test.dart';

void main() {
  // plainScan on the bytes gives what the string functions give
  test('plainScan matches plainPathEnd and plainQueryOf', () {
    for (String target in <String>[
      '/',
      '/a',
      '/baseline11?a=1&b=2',
      '/a?',
      '/a??b',
      '/a?x=%20',
      '/a?x=1#f',
      '/a#f',
      '//a',
      '/./a',
      '/a/../b',
      '/a/.b',
      '/a b',
      '/a%20b',
      '/a?x=[1]',
      '/a?x=^',
      '*',
      '',
      'http://h/a',
      "/!\$&'()*+,;=:@-._~",
    ]) {
      Uint8List b = Uint8List.fromList(<int>[9, ...target.codeUnits, 9]);
      int got = plainScan(b, 1, b.length - 1);
      int end = plainPathEnd(target);
      if (end < 0) {
        expect(got, -1, reason: target);
        continue;
      }
      expect(got & ~plainQueryBit, end, reason: target);
      expect(
        got & plainQueryBit != 0,
        plainQueryOf(target) != null,
        reason: target,
      );
    }
  });
}
