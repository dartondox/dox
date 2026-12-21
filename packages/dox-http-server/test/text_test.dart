import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';
import 'package:dox_http_server/src/text.dart';
import 'package:ffi/ffi.dart';
import 'package:test/test.dart';

const int _room = 1 << 16;

/// Runs [convert] between two buffers that end with a mark, which must stay.
int _run(
  int Function(int, int, int) convert,
  Pointer<Uint8> from,
  int units,
  Pointer<Uint8> to,
  int most,
) {
  Uint8List out = to.asTypedList(_room);
  out.fillRange(most, most + 64, 0xA5);
  int length = convert(from.address, units, to.address);
  for (int i = most; i < most + 64; i++) {
    if (out[i] != 0xA5) fail('a write at $i, the longest output is $most');
  }
  return length;
}

void main() {
  // null: no library, or an old one
  TextCodec? codec = NativeText.codec;

  test('the bundled library has the text functions', () {
    expect(codec, isNotNull);
  });

  test('isAscii finds a byte over 0x7F at every place', () {
    for (int n in <int>[0, 1, 7, 16, 63, 1023, 1024, 1025, 3000]) {
      // a part of a list that starts at an odd place
      Uint8List all = Uint8List(n + 5)..fillRange(0, n + 5, 0xFF);
      Uint8List bytes = Uint8List.sublistView(all, 3, 3 + n)
        ..fillRange(0, n, 0x7F);
      expect(codec!.isAscii(bytes), isTrue);
      expect(codec.isAscii(bytes.asUnmodifiableView()), isTrue);
      for (int i = 0; i < n; i++) {
        bytes[i] = 0x80;
        expect(codec.isAscii(bytes), isFalse, reason: '$i of $n');
        bytes[i] = 0;
      }
    }
  });

  test('random text gives the result of dart:convert', () {
    Pointer<Uint8> from = malloc<Uint8>(_room);
    Pointer<Uint8> to = malloc<Uint8>(_room);
    Random random = Random(6);
    List<List<int>> kinds = <List<int>>[
      <int>[0x20, 0x7E], <int>[0x80, 0xFF], <int>[0x100, 0x7FF], //
      <int>[0x800, 0xD7FF], <int>[0xE000, 0xFFFF], <int>[0xD800, 0xDFFF],
    ];
    int bad = 0;
    for (int round = 0; round < 20000; round++) {
      int main = random.nextInt(5);
      int rate = 1 + random.nextInt(200);
      String text = String.fromCharCodes(<int>[
        for (int n = 1 + random.nextInt(300); n > 0; n--)
          () {
            List<int> kind = random.nextInt(rate) == 0
                ? kinds[random.nextInt(6)]
                : kinds[main];
            return kind[0] + random.nextInt(kind[1] - kind[0] + 1);
          }(),
        if (random.nextBool()) ...<int>[0xD83D, 0xDE00],
      ]);
      Uint8List utf = utf8.encode(text);
      int n = text.length;
      from.cast<Uint16>().asTypedList(n).setAll(0, text.codeUnits);
      int length = _run(codec!.utf16ToUtf8, from, n, to, n * 3);
      if (utf8.decode(<int>[0x61, ...utf]) != 'a$text') {
        // half of a surrogate pair
        expect(length, 0);
        bad++;
      } else {
        expect(to.asTypedList(length), utf);
      }

      if (random.nextInt(3) == 0) {
        utf[random.nextInt(utf.length)] = random.nextInt(256);
      }
      from.asTypedList(utf.length).setAll(0, utf);
      String? want;
      try {
        // after an `a`: dart:convert drops a U+FEFF at the start
        want = utf8.decode(<int>[0x61, ...utf]).substring(1);
      } on FormatException {
        want = null;
      }
      length = _run(codec.utf8ToUtf16, from, utf.length, to, utf.length * 2);
      expect(
        length == 0
            ? null
            : String.fromCharCodes(to.cast<Uint16>().asTypedList(length)),
        want,
      );
      length = _run(codec.utf8ToLatin1, from, utf.length, to, utf.length);
      bool latin = want != null && want.codeUnits.every((int c) => c < 0x100);
      expect(
        length == 0 ? null : String.fromCharCodes(to.asTypedList(length)),
        latin ? want : null,
      );
    }
    expect(bad, greaterThan(100));
    malloc.free(from);
    malloc.free(to);
  }, skip: codec == null);
}
