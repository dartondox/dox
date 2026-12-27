import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/json_bytes_encoder.dart';
import 'package:dox_convert/json_reader.dart';
import 'package:dox_convert/src/json_double.dart';
import 'package:test/test.dart';

int _bitsOf(double value) => (ByteData(8)..setFloat64(0, value)).getInt64(0);

/// the bits of the fraction of a double
const int _fraction = (1 << 52) - 1;

/// [text] as the JSON reader and `double.parse` read it, bit for bit.
void _check(String text) {
  Object? got = JsonReader.parse(Uint8List.fromList(text.codeUnits));
  double want = double.parse(text);
  if (got is! double || _bitsOf(got) != _bitsOf(want)) {
    fail('$text: $got, double.parse: $want');
  }
}

void main() {
  group('JsonDouble |', () {
    test('known values', () {
      for (String text in <String>[
        '0.30000000000000004', '1.3700000000000001', '-0.33333333333333331', //
        '1e23', '8.5e22', '9007199254740993.0', '9007199254740995.0',
        '1.7976931348623157e+308', '5e-324', '2.2250738585072011e-308',
        '9999999999999999999e0', '9223372036854775808.0e1', '-0e5', '0.0e0',
        '1e00000000005', '1e64', '1e65', '1e-64', '1e-83', '1.5E+2',
      ]) {
        _check(text);
      }
    });

    test('random digits and powers', () {
      Random random = Random(7);
      for (int i = 0; i < 300000; i++) {
        StringBuffer text = StringBuffer(random.nextBool() ? '-' : '');
        text.write(1 + random.nextInt(9));
        int whole = random.nextInt(6);
        for (int d = 0; d < whole; d++) {
          text.write(random.nextInt(10));
        }
        text.write('.');
        int part = 1 + random.nextInt(18);
        for (int d = 0; d < part; d++) {
          text.write(random.nextInt(10));
        }
        if (random.nextBool()) text.write('e${random.nextInt(170) - 85}');
        _check(text.toString());
      }
    });

    test('random doubles, as Dart writes them', () {
      Random random = Random(8);
      for (int i = 0; i < 200000; i++) {
        double value = random.nextDouble() * pow(10, random.nextInt(40) - 20);
        String text = value.toString();
        if (text.contains('.') || text.contains('e')) _check(text);
      }
    });

    test('numbers between two doubles, and next to it', () {
      Random random = Random(9);
      for (int i = 0; i < 100000; i++) {
        // an odd number of 54 bits is between two doubles
        int odd = (1 << 53) + random.nextInt(1 << 31) * (1 << 21) + 1;
        for (int n in <int>[odd - 1, odd, odd + 1]) {
          _check('$n.0');
          _check('${n}e0');
          _check('$n.${random.nextInt(100)}');
        }
        BigInt half = BigInt.from(odd | 1) * BigInt.from(5);
        _check('${half}e-1');
      }
    });

    test('rounds up to the next power of 2', () {
      for (String text in <String>[
        '9007199254740991.7', '4503599627370495.9', //
        '1.9999999999999999', '9223372036854775807.0',
      ]) {
        _check(text);
      }
    });

    // a wrong bit in the table shows only next to a midpoint
    test('each power: the 19 digits below and above a midpoint', () {
      Random random = Random(10);
      for (int q = -64; q <= 64; q++) {
        BigInt ten = BigInt.from(10).pow(q.abs());
        for (int i = 0; i < 300; i++) {
          int digits =
              1000000000000000000 + random.nextInt(1 << 32) * 1900000000;
          int bits = _bitsOf(double.parse('${digits}e$q'));
          // the midpoint above that double is top / bottom
          BigInt top = BigInt.from((((bits & _fraction) | 1 << 52) << 1) + 1);
          BigInt bottom = BigInt.one;
          int shift = (bits >> 52) - 1076;
          if (shift < 0) {
            bottom <<= -shift;
          } else {
            top <<= shift;
          }
          if (q < 0) {
            top *= ten;
          } else {
            bottom *= ten;
          }
          BigInt below = top ~/ bottom;
          _check('${below}e$q');
          _check('${below + BigInt.one}e$q');
        }
      }
    });

    test('takes only the powers of its table', () {
      expect(JsonDouble.takes(-64) && JsonDouble.takes(64), true);
      expect(JsonDouble.takes(-65) || JsonDouble.takes(65), false);
    });

    test('writes the text of double.toString()', () {
      for (int e = -1074; e < 1024; e++) {
        double power = pow(2.0, e).toDouble();
        for (int i = -3; i <= 3; i++) {
          _checkWrite(_doubleOf(_bitsOf(power) + (e < -1070 ? 0 : i)));
        }
      }
      for (int e = -323; e < 309; e++) {
        int bits = _bitsOf(double.parse('1e$e'));
        for (int i = -3; i <= 3; i++) {
          if (bits + i >= 0) _checkWrite(_doubleOf(bits + i));
        }
      }
      for (double value in <double>[0, 5, 0.1 + 0.2, 1 / 3, 1e21, 123456.789]) {
        _checkWrite(value);
      }
      Random random = Random(9);
      for (int i = 0; i < _writes; i++) {
        int high = random.nextInt(1 << 32);
        _checkWrite(_doubleOf(high << 32 | random.nextInt(1 << 32)));
        // the exponents with no SDK text
        int exponent = 1000 + random.nextInt(80);
        _checkWrite(
          _doubleOf(
            exponent << 52 |
                random.nextInt(1 << 20) << 32 |
                random.nextInt(1 << 32),
          ),
        );
        int digits = 1 + random.nextInt(17);
        int n = 0;
        for (int d = 0; d < digits; d++) {
          n = n * 10 + random.nextInt(10);
        }
        _checkWrite(double.parse('${n}e-${random.nextInt(24)}'));
        // few bits: a decimal can be exactly half way between two doubles
        _checkWrite(random.nextInt(1 << 12) / (1 << random.nextInt(30)));
      }
    });
  });
}

/// Set JSON_DOUBLES for a longer run.
final int _writes =
    int.tryParse(Platform.environment['JSON_DOUBLES'] ?? '') ?? 100000;

double _doubleOf(int bits) => (ByteData(8)..setInt64(0, bits)).getFloat64(0);

final JsonBytesEncoder _encoder = JsonBytesEncoder((Object? o) => o);

/// [value] and -[value] as the encoder and `toString()` write them.
void _checkWrite(double value) {
  if (!value.isFinite) return;
  for (double number in <double>[value, -value]) {
    String got = String.fromCharCodes(_encoder.convert(number));
    if (got != number.toString()) fail('$got, toString: $number');
  }
}
