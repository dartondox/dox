import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_server/src/utf8.dart';
import 'package:test/test.dart';

/// [s] encoded with asciiInto, utf8Size and utf8Into at offset [at], the
/// way the WebSocket text frame does it.
Uint8List encode(String s, int at) {
  Uint8List o = Uint8List(at + s.length * 3 + 8);
  int i = asciiInto(s, o, at);
  int length = s.length;
  if (i < s.length) {
    length = i + utf8Size(s, i);
    utf8Into(s, i, o, at + i);
  }
  return Uint8List.sublistView(o, at, at + length);
}

void main() {
  test('the same bytes as utf8.encode', () {
    List<String> texts = <String>[
      '',
      'a',
      'hello',
      'x' * 15,
      'x' * 16, // the 4-units path
      'x' * 17,
      'abcdefghijklmnopqrstuvwxyz😀',
      'abcdefghijklmnop\u0080',
      '\u007f\u0080߿ࠀ￿',
      'é✓😀',
      'สวัสดีครับ',
      'abc\ud800def', // lone high surrogate
      'abc\udc00def', // lone low surrogate
      '\ud83d', // high surrogate at the end
      '\udc00\ud800', // a pair in the wrong order
      '😀\ud83d', // a pair, then a lone one
    ];
    for (String s in texts) {
      for (int at = 0; at < 9; at++) {
        expect(encode(s, at), utf8.encode(s), reason: '$s at $at');
      }
    }
  });

  test('random text of every UTF-8 width and lone surrogates', () {
    Random r = Random(42);
    List<int> pool = <int>[
      0x41, 0x7f, 0x80, 0xe9, 0x7ff, 0x800, 0x2713, 0xfffd, 0xffff, //
      0xd83d, 0xde00, 0xd800, 0xdc00,
    ];
    for (int t = 0; t < 2000; t++) {
      int n = r.nextInt(80);
      String s = String.fromCharCodes(
        List<int>.generate(
          n,
          (int _) => r.nextInt(3) == 0 ? pool[r.nextInt(pool.length)] : 0x61,
        ),
      );
      expect(
        encode(s, r.nextInt(8)),
        utf8.encode(s),
        reason: s.codeUnits.toString(),
      );
    }
  });

  test('utf8Size counts from an index', () {
    String s = 'ab✓😀\ud800';
    expect(utf8Size(s, 0), utf8.encode(s).length);
    expect(utf8Size(s, 2), utf8.encode(s.substring(2)).length);
    expect(asciiInto(s, Uint8List(16), 0), 2);
  });
}
