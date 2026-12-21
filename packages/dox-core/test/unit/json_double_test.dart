import 'dart:math';
import 'dart:typed_data';

import 'package:dox_core/utils/json_body_reader.dart';
import 'package:dox_core/utils/json_double.dart';
import 'package:test/test.dart';

int _bitsOf(double value) => (ByteData(8)..setFloat64(0, value)).getInt64(0);

/// [text] as the JSON reader and `double.parse` read it, bit for bit.
void _check(String text) {
  Object? got = JsonBodyReader.parse(Uint8List.fromList(text.codeUnits));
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

    test('takes only the powers of its table', () {
      expect(JsonDouble.takes(-64) && JsonDouble.takes(64), true);
      expect(JsonDouble.takes(-65) || JsonDouble.takes(65), false);
    });
  });
}
