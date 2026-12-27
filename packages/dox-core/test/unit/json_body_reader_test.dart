import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../dtos/body.dto.dart';
import '../dtos/json_values.dto.dart';

/// [body] as a DTO from the bytes, or null when the reader gave up.
T? fast<T extends Object>(String body, DtoSchema<T> schema) {
  JsonBodyReader reader = JsonBodyReader(utf8.encode(body));
  DtoState state = DtoState(root: null, keepValues: false);
  try {
    Object? dto = reader.read(schema as JsonObjectReader, state);
    expect(reader.isDone, isTrue);
    return dto as T?;
  } on FormatException {
    return null;
  }
}

/// The JSON of [body] after it went through the bytes and a [JsonValues].
Map<String, dynamic>? values(String body) {
  JsonValues? dto = fast(body, $JsonValuesDto);
  if (dto == null) return null;
  Map<String, dynamic> map = $JsonValuesDto.toMap(dto);
  map.removeWhere((String key, dynamic value) => value == null);
  return map;
}

/// A DTO that reads another body while it is read itself, as a constructor
/// or a rule of an app can do.
class Outer implements JsonObjectReader {
  Outer(this.times);

  final int times;
  final List<String?> inner = <String?>[];

  @override
  Object? readObject(JsonBodyReader reader, DtoState state) {
    JsonKeys keys = JsonKeys(const <String>['a', 'b']);
    List<String?> texts = <String?>[];
    for (
      int key = reader.firstKey(keys);
      key != JsonKeys.end;
      key = reader.nextKey(keys, key)
    ) {
      texts.add(reader.string());
      for (int i = 0; i < times; i++) {
        inner.add(fast('{"text":"inner text $i"}', $JsonValuesDto)?.text);
      }
    }
    reader.end();
    return texts;
  }
}

void main() {
  group('JSON body to DTO |', () {
    test('an ID of 19 digits', () {
      for (String id in <String>[
        '1234567890123456789', '9223372036854775807', //
        '-9223372036854775807', '1000000000000000000',
      ]) {
        // in the order of the DTO, and in another one
        for (String body in <String>[
          '{"whole":$id,"number":$id}',
          '{"number":$id,"whole": $id }',
          '{"any":$id,"whole":$id,"wholes":[$id,1]}',
        ]) {
          JsonValues? dto = fast(body, $JsonValuesDto);
          expect(dto?.whole, int.parse(id), reason: body);
          expect(dto!.number ?? dto.any, int.parse(id), reason: body);
        }
      }
      // these are not in an int: the map path tells what is wrong
      for (String number in <String>[
        '9223372036854775808', '9999999999999999999', '-9223372036854775809', //
        '18446744073709551617', '0123456789012345678', '1234567890123456789.5',
        '1234567890123456789e1',
      ]) {
        expect(fast('{"whole":$number}', $JsonValuesDto), isNull);
        expect(fast('{"text":"a","whole":$number}', $JsonValuesDto), isNull);
      }
    });

    const Map<String, dynamic> all = <String, dynamic>{
      'text': 'a text',
      'whole': -1234,
      'number': 1.5,
      'decimal': 2.0,
      'yes': true,
      'any': 'x',
      'texts': <String>['a', 'a text of 22 characters'],
      'wholes': <int>[1, 2],
      'list': <dynamic>[null],
      'map': <String, dynamic>{'k': 'v'},
    };

    test('the keys in any order', () {
      List<String> keys = all.keys.toList();
      for (int turn = 0; turn < keys.length; turn++) {
        // two times: the reader learns the order from the first body
        for (int i = 0; i < 2; i++) {
          Map<String, dynamic> turned = <String, dynamic>{
            for (String key in keys) key: all[key],
          };
          expect(values(jsonEncode(turned)), all);
          expect(values(JsonEncoder.withIndent('  ').convert(turned)), all);
        }
        keys = turn.isEven
            ? keys.reversed.toList()
            : <String>[...keys.skip(1), keys.first];
      }
    });

    test('a key left out at any place', () {
      for (String left in all.keys) {
        Map<String, dynamic> some = <String, dynamic>{...all}..remove(left);
        expect(values(jsonEncode(some)), some, reason: left);
      }
      expect(values('{}'), <String, dynamic>{});
      expect(values(' { } '), <String, dynamic>{});
    });

    test('white space at any place', () {
      for (String space in <String>['', ' ', '\n', '\t ', '\r\n        ']) {
        String s = space;
        expect(
          values(
            '$s{$s"text"$s:$s"a"$s,$s"yes"$s:${s}false$s,$s"texts"$s:$s['
            '$s"b"$s,$s"c"$s]$s,$s"inners"$s:$s[$s{$s"whole"$s:${s}1$s}$s,'
            '$s{$s}$s]$s}$s',
          ),
          <String, dynamic>{
            'text': 'a',
            'yes': false,
            'texts': <String>['b', 'c'],
            'inners': <Matcher>[
              containsPair('whole', 1),
              containsPair('whole', null),
            ],
          },
          reason: jsonEncode(space),
        );
      }
    });

    test('the last one of two equal keys counts', () {
      expect(values('{"text":"a","text":"b","whole":1}'), <String, dynamic>{
        'text': 'b',
        'whole': 1,
      });
      expect(values('{"whole":1,"text":"a","whole":2}'), <String, dynamic>{
        'text': 'a',
        'whole': 2,
      });
    });

    test('a key with an escape, and a key that is not in the DTO', () {
      expect(
        values(r'{"new":{"text":[1,{"a":"}"}]},"te\u0078t":"a","wholes2":0}'),
        <String, dynamic>{'text': 'a'},
      );
      // strict: the map path makes the error
      expect(fast('{"name":"a","new":1}', $BodyTagDto), isNull);
      expect(fast('{"name":"a"}', $BodyTagDto)?.name, 'a');
    });

    test('null, and no text in a field that needs one', () {
      expect(
        values('{"text":null,"whole":null,"texts":null,"inner":null}'),
        <String, dynamic>{},
      );
      expect(values('{"text":"","yes":true}'), <String, dynamic>{'yes': true});
      expect(fast('{"name":""}', $BodyTagDto), isNull);
      expect(fast('{"name":null}', $BodyTagDto), isNull);
      expect(fast('{"children":[]}', $BodyTagDto), isNull);
    });

    test('a special character at each place of a text', () {
      for (int length = 1; length < 40; length++) {
        for (String one in <String>['a', '"', r'\', '\n', 'é', '€', '😀']) {
          for (int at = 0; at < length; at++) {
            String text = '${'b' * at}$one${'c' * (length - at - 1)}';
            String json = jsonEncode(<String, dynamic>{
              'text': text,
              'texts': <String>[text, text],
            });
            expect(values(json), <String, dynamic>{
              'text': text,
              'texts': <String>[text, text],
            });
          }
        }
        // a control character is not right, and the body must not end here
        String plain = 'b' * length;
        expect(values('{"text":"$plain\u0001"}'), isNull);
        expect(values('{"text":"$plain'), isNull);
        expect(values('{"text":"$plain\\'), isNull);
      }
    });

    test('a comma at a wrong place', () {
      for (String bad in <String>[
        '{,"yes":true}',
        '{,"text":"a"}',
        '{,}',
        '{"text":"a",}',
        '{"text":"a",,"yes":true}',
        '{"text":"a" "yes":true}',
        '{"yes":true,}',
        '{"inners":[{,"yes":true}]}',
        '{"inners":[,{}]}',
        '{"inners":[{},]}',
        '{"texts":["a",]}',
        '{"texts":[,"a"]}',
        '{"text":"a"}}',
        '{"text":"a"},',
      ]) {
        expect(values(bad), isNull, reason: bad);
      }
    });

    test('a body that ends at any place', () {
      String body = jsonEncode(all);
      for (int end = 0; end < body.length; end++) {
        expect(values(body.substring(0, end)), isNull);
      }
    });

    test('numbers with more digits than a whole number', () {
      expect(values('{"whole":999999999999999999}'), <String, dynamic>{
        'whole': 999999999999999999,
      });
      for (String bad in <String>['9999999999999999999', '01', '1.0', '1e3']) {
        expect(values('{"whole":$bad}'), isNull, reason: bad);
      }
    });

    test('a body that is read in the middle of another one', () {
      Outer outer = Outer(3);
      JsonBodyReader reader = JsonBodyReader(
        utf8.encode('{"a":"first text","b":"second text"}'),
      );
      expect(reader.read(outer, DtoState(root: null)), <String>[
        'first text',
        'second text',
      ]);
      expect(outer.inner, <String>[
        for (int i = 0; i < 6; i++) 'inner text ${i % 3}',
      ]);
    });

    test('a large body, and a small one after it', () {
      String long = 'x' * (3 << 20);
      expect(values('{"text":"$long","whole":1}'), <String, dynamic>{
        'text': long,
        'whole': 1,
      });
      expect(values('{"text":"é\\n$long"}')?['text'], 'é\n$long');
      expect(values('{"whole":2}'), <String, dynamic>{'whole': 2});
    });

    test('a result does not change with the next body', () {
      JsonValues first = fast(
        '{"text":"the first text","texts":["short","a longer text"]}',
        $JsonValuesDto,
      )!;
      fast(
        '{"text":"THE OTHER TEXT","texts":["SHORT","A LONGER TEXT"]}',
        $JsonValuesDto,
      );
      expect(first.text, 'the first text');
      expect(first.texts, <String>['short', 'a longer text']);
    });

    test('bytes that are not UTF-8', () {
      Uint8List body = utf8.encode('{"text":"a12345678"}');
      body[10] = 0xff;
      JsonBodyReader reader = JsonBodyReader(body);
      expect(
        () => reader.read(
          $JsonValuesDto as JsonObjectReader,
          DtoState(root: null),
        ),
        throwsFormatException,
      );
    });
  });
}
