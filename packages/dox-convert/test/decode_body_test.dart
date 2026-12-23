import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/json_reader.dart';
import 'package:test/test.dart';

/// the decoder that [JsonReader.decodeBody] must agree with
final Converter<List<int>, Object?> _sdk = const Utf8Decoder().fuse(
  const JsonDecoder(),
);

/// True when [a] and [b] have the same types, values and order of keys, and
/// the app can change both.
bool _same(Object? a, Object? b) {
  if (a is Map) {
    if (a is! Map<String, dynamic> || b is! Map<String, dynamic>) return false;
    if (a.length != b.length) return false;
    Iterator<MapEntry<String, dynamic>> other = b.entries.iterator;
    for (MapEntry<String, dynamic> entry in a.entries) {
      other.moveNext();
      if (entry.key != other.current.key) return false;
      if (!_same(entry.value, other.current.value)) return false;
    }
    return true;
  }
  if (a is List) {
    if (b is! List<dynamic>) return false;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    // both throw here when they can not grow
    a.add(null);
    b.add(null);
    return true;
  }
  // -0.0 is not identical to 0.0, and 1 is not identical to 1.0
  if (a is num) return identical(a, b);
  return a.runtimeType == b.runtimeType && a == b;
}

/// The value of [body] and null, or null and the text of the error.
(Object?, String?) _result(Object? Function(Uint8List) decode, Uint8List body) {
  try {
    return (decode(body), null);
  } on FormatException catch (error) {
    return (null, '$error');
  }
}

Object? _own(Uint8List body) => JsonReader.decodeBody(body, maxDepth: 512).$1;

/// Makes JSON of mixed values.
class _Values {
  final Random _random = Random(7);

  static const List<String> _numbers = <String>[
    '0', '-0', '-0.0', '1.0', '1e2', '1E+2', '1e-7', '-1', '0.1', '1.10', //
    '0.30000000000000004', '5e-324', '1.7976931348623157e308', '1e-400',
    '999999999999999999', '1234567890123456789', '9223372036854775808',
    '-9223372036854775808', '123456789012345678901234567890',
  ];
  static const List<String> _texts = <String>[
    '', 'a', 'é', '日本語テキスト', '😀', r'\ud83d\ude00', r'\n\t\"\\\/', //
    r'\u00e9', 'abcdefgh', 'abcdefghijklmnop', 'plain é mix 日 😀 end',
  ];
  static const List<String> _spaces = <String>['', '', '', ' ', '\n', '\r\n  '];

  String _one(List<String> list) => list[_random.nextInt(list.length)];

  String _text() => '"${_one(_texts)}${_one(_texts)}"';

  String value(int depth) {
    String space = _one(_spaces);
    int count = _random.nextInt(5);
    return switch (_random.nextInt(depth == 0 ? 4 : 7)) {
      0 => _one(_numbers),
      1 || 2 => _text(),
      3 => _one(const <String>['true', 'false', 'null']),
      4 =>
        '[$space${<String>[for (int i = 0; i < count; i++) value(depth - 1)].join(',$space')}$space]',
      _ =>
        '{$space${<String>[for (int i = 0; i < count; i++) '${_random.nextBool() ? '"k$i"' : _text()}$space:$space${value(depth - 1)}'].join(',$space')}}',
    };
  }

  /// a list of mixed values with [size] bytes
  Uint8List body(int size) {
    // the same 200 KB again and again: the values are made fast
    StringBuffer part = StringBuffer();
    while (part.length < 200000) {
      part.write('${value(5)},');
    }
    Uint8List bytes = utf8.encode('$part');
    BytesBuilder out = BytesBuilder(copy: false)..addByte(0x5b);
    while (out.length + bytes.length + 2 <= size) {
      out.add(bytes);
    }
    out.addByte(0x31);
    out.add(
      Uint8List(size - out.length - 1)
        ..fillRange(0, size - out.length - 1, 0x20),
    );
    out.addByte(0x5d);
    return out.takeBytes();
  }

  /// [body] with one wrong byte, or cut
  Uint8List broken(Uint8List body, int kind) {
    int at = _random.nextInt(body.length);
    if (kind == 0) return Uint8List.sublistView(body, 0, at);
    if (kind == 1) return Uint8List.sublistView(body, 0, body.length - 1);
    const List<int> bytes = <int>[0, 0x22, 0x5c, 0x2c, 0x80, 0xff, 0x7d, 0x5d];
    return Uint8List.fromList(body)
      ..[at] = bytes[_random.nextInt(bytes.length)];
  }
}

void main() {
  const int mb = 1 << 20;

  group('decodeBody has the results of the SDK |', () {
    for (int size in <int>[
      300000, mb - 1, mb + 1, 3 * mb, //
      JsonReader.bodyMax - 1, JsonReader.bodyMax + 1,
    ]) {
      test('mixed values, $size bytes', () {
        _Values values = _Values();
        Uint8List body = values.body(size);
        expect(body.length, size);
        expect(_same(_own(body), _sdk.convert(body)), isTrue);
        for (int i = 0; i < (size > 4 * mb ? 2 : 12); i++) {
          Uint8List broken = values.broken(body, i % 4);
          var (Object? value, String? error) = _result(_own, broken);
          var (Object? other, String? otherError) = _result(
            _sdk.convert,
            broken,
          );
          expect(error, otherError);
          expect(_same(value, other), isTrue);
        }
      });
    }

    test('small bodies and a BOM', () {
      for (String text in <String>[
        '1', '"x"', 'null', '-0', ' 12 ', '1.0', '', '[1', '[1]]', '{"a":1}', //
        r'"\ud800"', '{"a":1,"a":[2]}', '[]', '{}', '01', '[1,]',
      ]) {
        for (String start in <String>['', '\ufeff', '\ufeff\ufeff']) {
          Uint8List body = utf8.encode('$start$text');
          var (Object? value, String? error) = _result(_own, body);
          var (Object? other, String? otherError) = _result(_sdk.convert, body);
          expect(error, otherError, reason: text);
          expect(_same(value, other), isTrue, reason: text);
        }
      }
    });
  });

  test('a whole number of 18 to 20 digits is the one of the SDK', () {
    Random random = Random(3);
    List<String> numbers = <String>[
      '9223372036854775806', '9223372036854775807', '9223372036854775808', //
      '9223372036854775809', '9999999999999999999', '1000000000000000000',
      '999999999999999999', '10000000000000000000', '18446744073709551615',
      '18446744073709551616', '18446744073709551617', '27670116110564327423',
      '9007199254740993000', '0000000000000000001', '0123456789012345678',
      for (int i = 0; i < 20000; i++)
        '${1 + random.nextInt(9)}'
            '${<int>[for (int k = 0; k < 17 + i % 3; k++) random.nextInt(10)].join()}',
    ];
    for (String number in numbers) {
      for (String text in <String>[number, '-$number']) {
        // a long number in a list, in an object, and alone
        for (String json in <String>['[$text,1]', '{"id":$text}', text]) {
          Uint8List body = utf8.encode(json);
          var (Object? value, String? error) = _result(_own, body);
          var (Object? other, String? otherError) = _result(_sdk.convert, body);
          expect(error, otherError, reason: json);
          if (!_same(value, other)) fail('$json: $value, and not $other');
        }
      }
    }
    // the fast reader takes these, with no help of the SDK decoder
    expect(
      JsonReader.parse(utf8.encode('9223372036854775807')),
      1 - (1 << 63) - 2,
    );
    expect(JsonReader.parse(utf8.encode('-9223372036854775808')), 1 << 63);
  });

  test('a number like 1e309', () {
    for (String number in <String>['1e309', '-1e309', '9' * 310]) {
      for (int size in <int>[1, 2 * mb, JsonReader.bodyMax + 1]) {
        Uint8List body = utf8.encode('["${'x' * size}",{"a":$number},1]');
        var (Object? value, JsonFault? fault) = JsonReader.decodeBody(
          body,
          maxDepth: 512,
        );
        expect(fault, JsonFault.notFinite);
        expect(_same(value, _sdk.convert(body)), isTrue);
        // the code of a DTO needs an error
        expect(() => JsonReader.parse(body), throwsFormatException);
      }
    }
  });

  test('the limit of the levels at each size', () {
    for (int size in <int>[1, 2 * mb, JsonReader.bodyMax + 1]) {
      Uint8List body = utf8.encode('["${'x' * size}",${'[' * 9}${']' * 9}]');
      expect(JsonReader.decodeBody(body, maxDepth: 10).$2, isNull);
      expect(JsonReader.decodeBody(body, maxDepth: 9), (
        null,
        JsonFault.tooDeep,
      ));
    }
    // more levels than the fast reader takes, after an Infinity
    Uint8List body = utf8.encode('[1e309,${'[' * 99}${']' * 99}]');
    expect(JsonReader.decodeBody(body, maxDepth: 100).$2, JsonFault.notFinite);
    expect(JsonReader.decodeBody(body, maxDepth: 99).$2, JsonFault.tooDeep);
  });
}
