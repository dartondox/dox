import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/dox_convert.dart';
import 'package:dox_convert/src/native_text.dart';
import 'package:test/test.dart';

/// The native functions of a server, written with dart:convert. They write
/// over some bytes also when they give 0, as the real ones can.
class _Codec {
  int calls = 0;
  int refused = 0;

  int _no(int to) {
    refused++;
    Pointer<Uint8>.fromAddress(to).asTypedList(8).fillRange(0, 8, 0x21);
    return 0;
  }

  int utf16ToUtf8(int from, int length, int to) {
    calls++;
    String text = String.fromCharCodes(
      Pointer<Uint16>.fromAddress(from).asTypedList(length),
    );
    Uint8List bytes = utf8.encode(text);
    if (utf8.decode(<int>[0x61, ...bytes]) != 'a$text') return _no(to);
    Pointer<Uint8>.fromAddress(to).asTypedList(bytes.length).setAll(0, bytes);
    return bytes.length;
  }

  String? _text(int from, int length) {
    calls++;
    try {
      return utf8
          .decode(<int>[
            0x61,
            ...Pointer<Uint8>.fromAddress(from).asTypedList(length),
          ])
          .substring(1);
    } on FormatException {
      return null;
    }
  }

  int utf8ToUtf16(int from, int length, int to) {
    String? text = _text(from, length);
    if (text == null) return _no(to);
    Pointer<Uint16>.fromAddress(to)
        .asTypedList(text.length)
        .setAll(0, text.codeUnits);
    return text.length;
  }

  int asciiCalls = 0;

  bool isAscii(Uint8List bytes) {
    asciiCalls++;
    return bytes.every((int byte) => byte < 0x80);
  }

  int utf8ToLatin1(int from, int length, int to) {
    String? text = _text(from, length);
    if (text == null || text.codeUnits.any((int c) => c > 0xFF)) return _no(to);
    Pointer<Uint8>.fromAddress(to)
        .asTypedList(text.length)
        .setAll(0, text.codeUnits);
    return text.length;
  }
}

void main() {
  tearDown(() => DoxUtf8.native = null);

  test('with native functions the results are those of the SDK', () {
    _Codec codec = _Codec();
    DoxUtf8.native = TextCodec(
      utf16ToUtf8: codec.utf16ToUtf8,
      utf8ToUtf16: codec.utf8ToUtf16,
      utf8ToLatin1: codec.utf8ToLatin1,
      isAscii: codec.isAscii,
    );
    Random random = Random(7);
    List<String> pieces = <String>[
      'plain text ', 'é', 'ÿà', 'ı', '日本語のテキスト', '日', '€uro ', '😀', //
      '\uD800', '\uDC00', '<td>12</td>', '\uFEFF', '\u0800\uFFFF', 'Быстрая ',
    ];
    for (int round = 0; round < 20000; round++) {
      int kinds = 1 + random.nextInt(pieces.length);
      String text = <String>[
        if (random.nextBool()) 'x' * random.nextInt(300),
        for (int k = random.nextInt(70); k > 0; k--)
          pieces[random.nextInt(kinds)],
      ].join();
      Uint8List bytes = utf8.encode(text);
      expect(DoxUtf8.encode(text), bytes);
      if (bytes.isNotEmpty && random.nextInt(4) == 0) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      for (bool allow in <bool>[true, false]) {
        Object result(String Function() decode) {
          try {
            return decode();
          } on FormatException catch (error) {
            return (error.message, error.offset);
          }
        }

        expect(
          result(() => DoxUtf8.decode(bytes, allowMalformed: allow)),
          result(() => utf8.decode(bytes, allowMalformed: allow)),
        );
      }
    }
    expect(codec.calls, greaterThan(10000));
    expect(codec.refused, greaterThan(1000));
    expect(codec.asciiCalls, greaterThan(1000));
  });
}
