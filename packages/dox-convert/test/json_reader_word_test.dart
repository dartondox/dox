import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/json_reader.dart';
import 'package:test/test.dart';

/// the decoder that the reader must agree with
final Converter<List<int>, Object?> _sdk = const Utf8Decoder().fuse(
  const JsonDecoder(),
);

/// Fills the buffer that the next reader uses with digits. A step that reads
/// past the zeros after its body then gives a wrong number.
void _dirty() => JsonReader.parse(utf8.encode('["${'7' * 3000}"]'));

/// True when [a] and [b] have the same types, values and order of keys, and
/// the app can change both.
bool _same(Object? a, Object? b) {
  // -0.0 is not identical to 0.0, and 1 is not identical to 1.0
  if (a is num) return identical(a, b);
  if (a.runtimeType != b.runtimeType) return false;
  if (a is Map<String, dynamic> && b is Map<String, dynamic>) {
    return _same(a.keys.toList(), b.keys.toList()) &&
        _same(a.values.toList(), b.values.toList());
  }
  if (a is List<dynamic> && b is List<dynamic>) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// The reader gives the value or the error of the SDK for [text].
void _check(String text) {
  Uint8List body = utf8.encode(text);
  Object? expected;
  String? error;
  try {
    expected = _sdk.convert(body);
  } on FormatException catch (e) {
    error = '$e';
  }
  _dirty();
  Object? value;
  JsonFault? fault;
  try {
    (value, fault) = JsonReader.decodeBody(body, maxDepth: 512);
  } on FormatException catch (e) {
    if ('$e' != error) fail('$text: $e, and not $error');
    // the fast reader found the error, and not only the SDK
    expect(() => JsonReader.parse(body), throwsFormatException, reason: text);
    return;
  }
  if (error != null || !_same(value, expected)) {
    fail('$text: $value, and not ${error ?? expected}');
  }
  // these two refuse an Infinity: the caller asks the SDK then
  if (fault != null) return;
  _dirty();
  expect(_same(JsonReader.parse(body), expected), isTrue, reason: text);
  expect(_same(JsonReader.parseText(text), expected), isTrue, reason: text);
}

/// A double with digits near 2^53. Its text has a dot, an exponent or both.
String _nearLimit(Random random) {
  int digits = (1 << 53) + random.nextInt(4001) - 2000;
  // also 15 digits, and 17: the last ones over the limit
  if (random.nextInt(4) == 0) digits ~/= 10;
  if (random.nextInt(4) == 0) digits = digits * 10 + random.nextInt(10);
  int power = random.nextInt(39) - 19;
  String text = '$digits';
  int part = random.nextInt(text.length);
  int exponent = power + part;
  String sign = random.nextBool() ? '-' : '';
  String whole = text.substring(0, text.length - part);
  String dot = part == 0 ? '' : '.${text.substring(text.length - part)}';
  if (exponent == 0 && part > 0) return '$sign$whole$dot';
  return '$sign$whole${dot}e$exponent';
}

void main() {
  const List<String> ends = <String>[
    ',', '}', ']', ' ', '\t', '\n', '\r', '.', 'e', 'E', '-', '+', '', //
    '/', ':', '"', 'x', '\u0000', '\u007f', 'é', '٣',
  ];

  test('a number that ends at each place of a word', () {
    for (int digits = 1; digits <= 21; digits++) {
      for (String first in <String>['1', '9', '0']) {
        String whole = '$first${'9876543210' * 3}'.substring(0, digits);
        for (String number in <String>[
          whole,
          '1.$whole',
          '$whole.5',
          '$whole.$whole',
        ]) {
          for (String sign in <String>['', '-']) {
            for (String end in ends) {
              String text = '$sign$number$end';
              _check(text);
              _check('[$text');
              _check('[$text]');
              _check('[$text,1]');
              _check('{"a":$text}');
              _check('{"a":$text,"b":2}');
              _check('[$text 5]');
              _check('[${text}5]');
            }
          }
        }
      }
    }
  });

  test('many digits, decimals and exponents', () {
    const List<String> digits = <String>[
      '1234567890123456789012', '9999999999999999999999', //
      '1000000000000000000000', '9007199254740993000000',
      '9223372036854775808000', '1844674407370955161600',
    ];
    for (String source in digits) {
      for (int whole = 1; whole <= 21; whole++) {
        String start = source.substring(0, whole);
        List<String> numbers = <String>[
          start,
          for (int part = 1; part <= 20; part++) ...<String>[
            '$start.${source.substring(0, part)}',
            '$start.${'0' * (part - 1)}7',
            '0.${'0' * (part - 1)}$start',
          ],
        ];
        for (String number in numbers) {
          for (String power in <String>['', 'e5', 'E-7', 'e+22', 'e-300']) {
            _check('$number$power');
            _check('[-$number$power');
            _check('[-$number$power,$number$power]');
          }
          for (String end in <String>['e', 'E-', 'e+', '.', '-', ' ', '\n}']) {
            _check('$number$end');
            _check('{"a":$number$end');
          }
        }
      }
    }
  });

  test('one digit before each byte', () {
    for (int digit = 0; digit <= 9; digit++) {
      for (int next = 0; next < 128; next++) {
        String text = '$digit${String.fromCharCode(next)}';
        for (String body in <String>[
          text, '-$text', '[$text', '[$text]', '[-$text]', '[${text}1]', //
          '[$text,2]', '{"a":$text}', '{"a":$text"b":1}', '[1.$text]',
        ]) {
          _check(body);
        }
      }
    }
  });

  test('100000 doubles at the limit of the exact division', () {
    // The digits are near 2^53, and the power of 10 of the whole number is
    // -19 to 19. A list has 100 of them.
    Random random = Random(53);
    for (int round = 0; round < 1000; round++) {
      List<String> texts = <String>[
        for (int i = 0; i < 100; i++) _nearLimit(random),
      ];
      List<double> expected = texts.map(double.parse).toList();
      Uint8List body = utf8.encode('[${texts.join(',')}]');
      List<dynamic> list = JsonReader.parse(body)! as List<dynamic>;
      // the code of a DTO reads the same numbers one by one
      JsonReader reader = JsonReader(body)..startList();
      bool more = reader.firstItem();
      for (int i = 0; i < 100; i++) {
        expect(more, isTrue);
        num? one = reader.number();
        more = reader.nextItem();
        if (!identical(list[i], expected[i]) || !identical(one, expected[i])) {
          fail('${texts[i]}: ${list[i]} and $one, and not ${expected[i]}');
        }
      }
      expect(more, isFalse);
    }
  });

  test('zeros, signs and exponents', () {
    for (String number in <String>[
      '0', '-0', '-0.0', '0.0', '-0.5', '00', '-00', '01', '-01', '00.5', //
      '0.0000000', '0.00000000', '-', '--1', '+1', '.5', '-.5', '1.', '-1.',
      '1..2', '1.2.3', '1e', '1e+', '1e5', '-0e5', '1.5e-3', '1.5E+3', '1.e3',
      '9999999', '99999999', '9999999.9999999', '99999999.99999999',
      '0.1', '0.3', '1.1', '2.675', '1234567.1234567', '1e999', '1.5e999',
      '9223372036854775807', '9223372036854775808', '9999999999999999999',
      '-9223372036854775808', '-9223372036854775809', '1000000000000000000',
      '10000000000000000000', '18446744073709551617',
    ]) {
      _check(number);
      _check('[$number]');
      _check('{"a":$number,"b":[$number]}');
    }
  });

  test('a value in the last bytes of the body', () {
    for (String value in <String>[
      '7', '-7', '1234567', '12345678', '0.5', '1234567.1234567', '-0', //
      '1234567890123456789', 'true', 'false', 'null', '-', '1.', 'tru', 'n',
    ]) {
      for (int before = 0; before <= 16; before++) {
        for (int after = 0; after <= 16; after++) {
          _check('${' ' * before}$value${' ' * after}');
          _check('[${' ' * before}$value${' ' * after}');
          _check('[${' ' * before}$value${' ' * after}]');
        }
      }
    }
  });

  test('true, false and null', () {
    for (String word in <String>['true', 'false', 'null']) {
      for (int length = 0; length <= word.length; length++) {
        String cut = word.substring(0, length);
        for (String end in <String>[...ends, 'f', 'e', 'l', 'E', 'true']) {
          _check('$cut$end');
          _check('[$cut$end');
          _check('[$cut$end]');
          _check('{"a":$cut$end}');
        }
      }
      for (int i = 0; i < word.length; i++) {
        _check(word.replaceRange(i, i + 1, word[i].toUpperCase()));
        _check('[${word.replaceRange(i, i + 1, 'x')}]');
      }
    }
    for (int c = 0; c < 128; c++) {
      _check('[${String.fromCharCode(c)}]');
      _check('[fals${String.fromCharCode(c)}]');
    }
  });

  test('a list of each size can grow', () {
    List<int> sizes = <int>[
      for (int i = 0; i < 140; i++) i,
      for (int i = 256; i <= 16384; i *= 2) ...<int>[i - 1, i, i + 1],
    ];
    for (int size in sizes) {
      List<int> items = List<int>.generate(size, (int i) => i);
      String text = '[${items.join(',')}]';
      _check(text);
      // in a map and in a list that have values of their own on both sides
      _check('{"a":1,"b":$text,"c":[0,$text,[],$text,2],"d":3}');
      List<dynamic> list =
          JsonReader.parse(utf8.encode(text))! as List<dynamic>;
      expect(list, items);
      for (int i = 0; i < 5; i++) {
        list.add('more');
      }
      expect(list.length, size + 5);
      list
        ..length = size
        ..insert(0, null)
        ..removeAt(0);
      expect(list, items);
      list.clear();
      expect(list, isEmpty);
    }
  });

  test('random numbers and lists', () {
    Random random = Random(21);
    String digits(int most) => <int>[
      for (int i = random.nextInt(most) + 1; i > 0; i--) random.nextInt(10),
    ].join();
    String value(int depth) {
      switch (random.nextInt(depth == 0 ? 5 : 8)) {
        case 0:
          return '${random.nextBool() ? '-' : ''}${1 + random.nextInt(9)}'
              '${digits(20)}';
        case 1:
        case 2:
          return '${random.nextBool() ? '-' : ''}${random.nextInt(9999999)}'
              '.${digits(18)}';
        case 3:
          return '${random.nextInt(99)}.${digits(5)}'
              'e${random.nextInt(600) - 300}';
        case 4:
          return const <String>['true', 'false', 'null', '"é"', '0'][random
              .nextInt(5)];
        case 5:
          return '{${<String>[for (int i = random.nextInt(5); i > 0; i--) '"k$i":${value(depth - 1)}'].join(',')}}';
        default:
          return '[${<String>[for (int i = random.nextInt(40); i > 0; i--) value(depth - 1)].join(',')}]';
      }
    }

    for (int i = 0; i < 4000; i++) {
      String text = value(3);
      _check(text);
      int at = random.nextInt(text.length);
      _check(text.substring(0, at));
      _check(
        text.replaceRange(
          at,
          at + 1,
          const <String>['0', '.', '-', ',', 'e'][i % 5],
        ),
      );
    }
  });
}
