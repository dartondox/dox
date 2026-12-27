import 'dart:convert';
import 'dart:convert' as sdk show Converter, jsonDecode;

import 'package:dox_core/utils/json.dart';
import 'package:test/test.dart';

class _Nested {
  Map<String, String> toJson() {
    return <String, String>{
      'inner': JSON.stringify(<String, int>{'t': 1}),
    };
  }
}

class JsonSerializableObject {
  Map<String, String> toJson() {
    return <String, String>{'success': 'true'};
  }
}

void main() {
  group('JSON |', () {
    test('stringify & parse', () {
      Map<String, dynamic> data = <String, dynamic>{
        'name': 'dox',
        'date': DateTime(2023),
      };
      String jsonString = JSON.stringify(data);
      expect(jsonString.contains('dox'), true);

      Map<String, dynamic> jsond = JSON.parse(jsonString);
      expect(jsond['name'], 'dox');
      expect(jsond['date'], '2023-01-01T00:00:00.000');
    });

    test('json serializable object', () {
      String jsonString = JSON.stringify(JsonSerializableObject());
      expect(jsonString.contains('success'), true);
    });

    test('map with a DateTime and an object with toJson, round trip', () {
      String text = JSON.stringify(<String, dynamic>{
        'at': DateTime.utc(2023),
        'obj': JsonSerializableObject(),
      });
      expect(JSON.parse(text), <String, dynamic>{
        'at': '2023-01-01T00:00:00.000Z',
        'obj': <String, dynamic>{'success': 'true'},
      });
    });

    test('bytes with a DateTime and a toJson object', () {
      List<int> b = JSON.bytes(<String, dynamic>{
        'at': DateTime.utc(2023),
        'obj': JsonSerializableObject(),
      });
      expect(
        utf8.decode(b),
        '{"at":"2023-01-01T00:00:00.000Z","obj":{"success":"true"}}',
      );
    });

    test('bytes and parse with bytes round trip, non-ASCII', () {
      Map<String, dynamic> x = <String, dynamic>{'a': 'é 日本 😀'};
      List<int> b = JSON.bytes(x);
      expect(b, utf8.encode(JSON.stringify(x)));
      expect(JSON.parse(b), x);
    });

    test('parse of bytes gives the values and types of the SDK', () {
      sdk.Converter<List<int>, Object?> decoder = utf8.decoder.fuse(
        json.decoder,
      );
      List<String> texts = <String>[
        '0', '-0', '0.0', '-0.0', '1', '-1', '1.5', '19.99', //
        '9007199254740992', '9007199254740993', '0.9007199254740993',
        '900719925474099.3', '123456789012345678', '-123456789012345678',
        '1234567890123456789', '12345678901234567890', '0.000000000000000001',
        '1.3700000000000001', '0.30000000000000004', '4.109999999999999',
        '1e5', '1E-5', '1.5e+300', '1e400', '-1e400', '1e-400',
        '[1,2.5,"a",true,false,null,{"k":[{}]}]',
        '{"a":1,"a":2,"b":{"c":"é 日本 😀\\n"}}', ' \n{ "x" : [ ] }\t',
      ];
      for (String text in texts) {
        List<int> bytes = utf8.encode(text);
        Object? want = decoder.convert(bytes);
        Object? got = JSON.parse(bytes);
        expect('$got ${got.runtimeType}', '$want ${want.runtimeType}');
      }
    });

    test('parse of a String gives the values and the errors of the SDK', () {
      String answer(Object? Function(String) parse, String text) {
        try {
          Object? value = parse(text);
          return '${value.runtimeType} $value';
        } on FormatException catch (e) {
          return '${e.runtimeType} ${e.message} ${e.offset} ${e.source}';
        }
      }

      for (String text in <String>[
        '0', '-0', '-0.0', '1.5', '9007199254740993', '1234567890123456789', //
        '12345678901234567890', '0.30000000000000004', '1e400', '1e-400',
        '[1,2.5,"a",true,false,null,{"k":[{}]}]', ' \n{ "x" : [ ] }\t',
        '{"a":1,"a":2,"b":{"c":"é 日本 😀\\n\\u00e9\\ud83d"}}', '""', '"é"',
        '"${String.fromCharCode(0xD83D)}"', '[${List<int>.filled(5000, 7)}]',
        // bad
        '', ' ', '{', '[1,]', '{"a":}', '{"a" 1}', '{a:1}', '01', '1.', '-',
        '+1', 'nul', 'NaN', '"a', '"\n"', '"\\x"', '"\\u12"', '[1] 2', "'a'",
        '\u00a01', '\ufeff1', '[1,\n é]', '{"é": 1,}', '/* */ 1',
      ]) {
        expect(answer(JSON.parse, text), answer(sdk.jsonDecode, text));
      }
    });

    test('parse throws FormatException for bad bytes', () {
      expect(() => JSON.parse(<int>[0xff]), throwsFormatException);
      expect(() => JSON.parse(utf8.encode('{')), throwsFormatException);
    });

    test('parse of bytes returns a date as a String', () {
      Object? r = JSON.parse(
        JSON.bytes(<String, dynamic>{'at': DateTime.utc(2023)}),
      );
      expect((r as Map<String, dynamic>)['at'], '2023-01-01T00:00:00.000Z');
    });

    test('parse of a String and of bytes give equal results', () {
      String text = '{"a":[1,2,{"b":null}],"c":"é"}';
      expect(JSON.parse(utf8.encode(text)), JSON.parse(text));
    });

    test('parse of another type throws ArgumentError', () {
      expect(() => JSON.parse(42), throwsArgumentError);
      expect(() => JSON.parse(<String, dynamic>{}), throwsArgumentError);
    });

    test('stringify gives the same text as the SDK encoder', () {
      List<Object?> values = <Object?>[
        null,
        true,
        0,
        -12,
        1.5,
        'a"b\\c\n\t\u0001',
        'é 日本 😀',
        String.fromCharCode(0xD83D),
        'a${String.fromCharCode(0xDE00)}b',
        'x' * 5000,
        <Object?>[],
        <String, Object?>{},
        <String, Object?>{
          'list': <Object?>[
            1,
            'two',
            null,
            <String, Object?>{'k': 2.25},
          ],
          'at': DateTime.utc(2023),
          'obj': JsonSerializableObject(),
        },
      ];
      for (Object? value in values) {
        expect(
          JSON.stringify(value),
          const JsonEncoder(advanceEncode).convert(value),
        );
      }
    });

    test('stringify inside a toJson and while bytes are lent', () {
      List<int> view = jsonBytesView(<String, int>{'kept': 1});
      expect(JSON.stringify(_Nested()), '{"inner":"{\\"t\\":1}"}');
      expect(utf8.decode(view), '{"kept":1}');
      giveBackJsonBytes(view);
      expect(jsonBytesLent, false);
      expect(JSON.stringify(<String, int>{'a': 1}), '{"a":1}');
      expect(jsonBytesLent, false);
    });

    test('a value with no toJson fails the same way in both paths', () {
      expect(
        () => JSON.bytes(Object()),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      expect(
        () => JSON.stringify(Object()),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
    });
  });
}
