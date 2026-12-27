import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:test/test.dart';

/// The text, or what the error says and where.
Object _result(String Function() decode, List<int> input) {
  try {
    return decode();
  } on FormatException catch (error) {
    return (error.message, error.offset, identical(error.source, input));
  }
}

void _checkDecode(List<int> bytes) {
  for (bool allow in <bool>[true, false]) {
    Object sdk = _result(
      () => utf8.decode(bytes, allowMalformed: allow),
      bytes,
    );
    Object dox = _result(
      () => DoxUtf8.decode(bytes, allowMalformed: allow),
      bytes,
    );
    if (sdk != dox) {
      fail('decode, allowMalformed: $allow, $bytes: sdk $sdk, dox $dox');
    }
  }
}

void _checkEncode(String text) {
  Uint8List sdk = utf8.encode(text);
  Uint8List dox = DoxUtf8.encode(text);
  bool same = sdk.length == dox.length;
  for (int i = 0; same && i < sdk.length; i++) {
    same = sdk[i] == dox[i];
  }
  if (!same) fail('encode ${text.codeUnits}: sdk $sdk, dox $dox');
}

void main() {
  // under 32 bytes the SDK decodes, so each case also comes after this
  Uint8List head = utf8.encode('0123456789abcdef0123456789abcdef');
  List<int> edges = <int>[
    0x00, 0x41, 0x7F, 0x80, 0x8F, 0x90, 0x9F, 0xA0, 0xBB, 0xBF, 0xC0, //
    0xC1, 0xC2, 0xC3, 0xC4, 0xDF, 0xE0, 0xE1, 0xED, 0xEE, 0xEF, 0xF0,
    0xF1, 0xF4, 0xF5, 0xFF,
  ];

  test('each code unit encodes like the SDK', () {
    for (int unit = 0; unit < 0x10000; unit++) {
      String text = String.fromCharCode(unit);
      _checkEncode(text);
      _checkEncode('abcdefghij${text}k');
    }
  });

  test('short text encodes like the SDK, with any character at any place', () {
    for (int n = 0; n <= 9; n++) {
      String plain = 'abcdefghi'.substring(0, n);
      expect(DoxUtf8.encode(plain), utf8.encode(plain));
      for (int at = 0; at < n; at++) {
        for (String other in <String>['é', '日', '\uD800', '\uDC00', '😀']) {
          String text = plain.replaceRange(at, at + 1, other);
          expect(DoxUtf8.encode(text), utf8.encode(text), reason: '$n $at');
        }
      }
    }
  });

  test('each 2 bytes, and 4 bytes at the limits, decode like the SDK', () {
    for (int a = 0; a < 256; a++) {
      for (int b = 0; b < 256; b++) {
        _checkDecode(Uint8List.fromList(<int>[...head, a, b]));
      }
    }
    for (int a in edges) {
      for (int b in edges) {
        for (int c in edges) {
          for (int d in edges.take(12)) {
            _checkDecode(Uint8List.fromList(<int>[...head, a, b, c, d]));
            _checkDecode(Uint8List.fromList(<int>[a, b, c, d, ...head]));
          }
        }
      }
    }
  });

  test('random text and broken bytes give the result of the SDK', () {
    Random random = Random(42);
    List<int> wide = <int>[
      0x41, 0x80, 0xE9, 0xFF, 0x7FF, 0x800, 0x65E5, 0xD7FF, 0xD800, 0xDBFF, //
      0xDC00, 0xDFFF, 0xE000, 0xFEFF, 0xFFFD, 0xFFFF, 0,
    ];
    List<int> latin = <int>[0x80, 0xA0, 0xC3, 0xE9, 0xFF];
    for (int round = 0; round < 40000; round++) {
      List<int> special = round.isEven ? wide : latin;
      int length = random.nextInt(round % 20 == 0 ? 600 : 80);
      int share = random.nextInt(4);
      String text = String.fromCharCodes(<int>[
        for (int i = 0; i < length; i++)
          random.nextInt(4) < share
              ? special[random.nextInt(special.length)]
              : 0x20 + random.nextInt(95),
      ]);
      _checkEncode(text);
      Uint8List bytes = utf8.encode(text);
      _checkDecode(bytes);
      if (bytes.isEmpty) continue;
      bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      _checkDecode(bytes);
      _checkDecode(Uint8List.sublistView(bytes, random.nextInt(bytes.length)));
      if (round % 100 == 0) _checkDecode(List<int>.of(bytes));
    }
  });

  test('text at the sizes of the buffer, and over the size it keeps', () {
    for (int n in <int>[0, 31, 32, 255, 256, 8184, 8185, 65537, 1200001]) {
      for (String text in <String>[
        'a' * n,
        '${'a' * n}日',
        'é' * n,
        '日' * n,
        '日本é😀ab' * (n ~/ 7),
      ]) {
        _checkEncode(text);
        // a failed expect of a large text would print all of it
        Uint8List bytes = utf8.encode(text);
        expect(DoxUtf8.decode(bytes) == text, isTrue, reason: 'length $n');
      }
    }
  });

  test('long plain text with a few accents encodes like the SDK', () {
    for (int n in <int>[511, 512, 513, 5000, 400000, 600000]) {
      for (int at in <int>[0, 63, 64, 65, n ~/ 2, n - 2, n - 1]) {
        for (String accents in <String>['é', 'ÿ\u0080ä', '日', '\uD800']) {
          String text = '${'a' * at}$accents${'b' * (n - at)}';
          expect(DoxUtf8.encode(text), utf8.encode(text), reason: '$at of $n');
        }
      }
      expect(DoxUtf8.encode('a' * n), utf8.encode('a' * n));
    }
  });

  test('a BOM is left out one time, at the start only', () {
    String bom = '\uFEFF';
    String text = '$bom$bom${'text ' * 10}$bom';
    expect(DoxUtf8.decode(utf8.encode(text)), text.substring(1));
  });
}
