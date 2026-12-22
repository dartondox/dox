import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/dox_convert.dart';
import 'package:test/test.dart';

import 'to_json.dart';

/// Makes JSON text with rows: objects with the same keys, and some with
/// other keys, another order, or a key two times.
class _Rows {
  _Rows(this._random);

  final Random _random;

  static final List<String> _names = <String>[
    'id',
    'name',
    '',
    'a',
    'seven77',
    'eight888',
    'a key of 28 characters long.', //
    'a key of 29 characters long..', 'a key of 30 characters long...',
    'k' * 64, 'k' * 65, 'größe', '名前', r'with \" quote', r'back\\slash',
    r'tab\t', r'\u0069d', 'created_at', 'updated_at',
  ];

  String _space() =>
      _random.nextInt(8) == 0 ? ' \n\t '.substring(_random.nextInt(4)) : '';

  String value(int depth) {
    int kind = _random.nextInt(depth > 4 ? 8 : 11);
    return switch (kind) {
      0 => '${_random.nextInt(2000) - 1000}',
      1 => <String>[
        '-0',
        '0',
        '1.5',
        '1e3',
        '-2.5E-3',
        '123456789012345678901',
      ][_random.nextInt(6)],
      2 => '"text"',
      3 => r'"a longer text with é and \n"',
      4 => 'null',
      5 => 'true',
      6 => 'false',
      7 => <String>['{}', '[]', '""'][_random.nextInt(3)],
      8 =>
        '[${_space()}${<String>[for (int i = _random.nextInt(5); i >= 0; i--) value(depth + 1)].join('${_space()},${_space()}')}${_space()}]',
      _ => rows(depth + 1),
    };
  }

  String rows(int depth) {
    List<String> keys = <String>[
      for (int i = _random.nextInt(8); i >= 0; i--)
        _names[_random.nextInt(_names.length)],
    ];
    List<String> out = <String>[];
    for (int i = _random.nextInt(4); i >= 0; i--) {
      if (_random.nextInt(6) == 0) keys.shuffle(_random);
      if (_random.nextInt(8) == 0) keys.removeLast();
      if (keys.isEmpty) keys.add('id');
      out.add(
        '{${_space()}${<String>[for (String key in keys) '"$key"${_space()}:${_space()}${value(depth)}'].join(',${_space()}')}${_space()}}',
      );
    }
    return out.length == 1 ? out.first : '[${out.join(',')}]';
  }
}

/// [value] as text that also shows the type of each number.
String _show(Object? value) {
  if (value is Map) {
    return '{${value.entries.map((MapEntry<Object?, Object?> e) => '${jsonEncode(e.key)}:${_show(e.value)}').join(',')}}';
  }
  if (value is List) return '[${value.map(_show).join(',')}]';
  return '${value.runtimeType} ${jsonEncode(value)}';
}

Object? _parse(String text) =>
    JsonReader.parse(Uint8List.fromList(utf8.encode(text)));

void _same(String text) {
  Object? expected = jsonDecode(text);
  Object? result = _parse(text);
  expect(_show(result), _show(expected), reason: text);
  expect(utf8.decode(jsonBytes(result)), jsonEncode(expected), reason: text);
}

void main() {
  test('rows with equal and other keys give the result of the SDK', () {
    _Rows rows = _Rows(Random(3));
    for (int i = 0; i < 4000; i++) {
      _same(rows.rows(0));
    }
  });

  test(
    'a body cut at any place, or with a changed byte, is an error or right',
    () {
      _Rows rows = _Rows(Random(4));
      Random random = Random(5);
      for (int i = 0; i < 4000; i++) {
        Uint8List bytes = utf8.encode(rows.rows(0));
        if (random.nextBool()) {
          bytes = bytes.sublist(0, random.nextInt(bytes.length));
        } else {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        Object? result;
        try {
          result = JsonReader.parse(bytes);
        } on FormatException {
          continue;
        }
        expect(_show(result), _show(jsonDecode(utf8.decode(bytes))));
      }
    },
  );

  test('each map is its own: a change is not in the other rows', () {
    for (int round = 0; round < 3; round++) {
      List<dynamic> rows = _parse(
        '[{"a":1,"b":{"c":2}},{"a":3,"b":{"c":4}},{"a":5,"b":{"c":6}}]',
      ) as List<dynamic>;
      Map<String, dynamic> first = rows[0] as Map<String, dynamic>;
      first['new'] = true;
      first.remove('a');
      (first['b'] as Map<String, dynamic>)['c'] = 'x';
      expect(rows[1], <String, dynamic>{
        'a': 3,
        'b': <String, dynamic>{'c': 4},
      });
      expect(first.keys, <String>['b', 'new']);
      rows.add(1);
      expect(rows.length, 4);
    }
  });

  test('a value of one body is not in the next one', () {
    _parse('[{"user":"ann","secret":"s3cr3t"},{"user":"bo","secret":"other"}]');
    expect(_parse('{"user":null}'), <String, dynamic>{'user': null});
    // it stops in the middle of a known row
    expect(() => _parse('{"user":"cy"'), throwsFormatException);
    expect(_parse('{"user":"dan","secret":null}'), <String, dynamic>{
      'user': 'dan',
      'secret': null,
    });
  });

  test('over the limits: many keys, long keys, always other keys', () {
    _same(
      '{${<String>[for (int i = 0; i < 300; i++) '"key$i":{"v":$i}'].join(',')}}',
    );
    // more keys than the shapes hold, so they are dropped more than one time
    for (int i = 0; i < 25000; i++) {
      String text = '{"id":$i,"by $i":{"n":$i,"m$i":[{"id":1}]}}';
      Object? result = _parse(text);
      if (i % 50 == 0) {
        _same(text);
      } else {
        expect(utf8.decode(jsonBytes(result)), text);
      }
    }
    _same('[{"id":1,"name":"x"},{"id":2,"name":"y"},{"id":3,"name":"z"}]');
  });

  test(
    'a map with a bad key inside a row is an error, and the next is right',
    () {
      Map<String, Object?> row(Object? inner) => <String, Object?>{
        'id': 1,
        'inner': inner,
        'last': 2,
      };
      for (int i = 0; i < 3; i++) {
        expect(
          utf8.decode(jsonBytes(row(<String, int>{'k': i}))),
          jsonEncode(row(<String, int>{'k': i})),
        );
        expect(
          () => jsonBytes(row(<Object?, int>{'k': 1, 5: 2, 'z': 3})),
          throwsA(isA<JsonUnsupportedObjectError>()),
        );
      }
    },
  );

  test('a known key with a map after a bad key does not hide the bad key', () {
    Map<String, Object?> good = <String, Object?>{
      'id': 1,
      'user': <String, int>{'n': 1},
    };
    for (Map<Object, Object?> bad in <Map<Object, Object?>>[
      <Object, Object?>{
        'id': 1,
        7: 'x',
        'user': <String, int>{'n': 1},
      },
      <Object, Object?>{
        7: 'x',
        'id': <String, int>{'n': 1},
      },
    ]) {
      for (Object? value in <Object?>[
        bad,
        <Object?>[good, bad, good],
      ]) {
        expect(utf8.decode(jsonBytes(good)), jsonEncode(good));
        expect(
          () => jsonBytes(value),
          throwsA(isA<JsonUnsupportedObjectError>()),
        );
      }
    }
  });

  test('rows with other String objects as keys give the same text', () {
    String text = '[{"id":1,"a longer name":2},{"id":3,"a longer name":4}]';
    for (int i = 0; i < 3; i++) {
      expect(utf8.decode(jsonBytes(jsonDecode(text))), text);
    }
  });

  test('a toJson that makes maps does not change the row around it', () {
    for (int i = 0; i < 3; i++) {
      Map<String, Object?> row = <String, Object?>{
        'id': i,
        'model': _Model(<String, Object?>{
          'id': i,
          'model': <int>[1],
        }),
        'after': <String, Object?>{'id': 1},
        'end': null,
      };
      expect(
        utf8.decode(jsonBytes(<Object?>[row, row])),
        jsonEncode(<Object?>[row, row]),
      );
    }
  });
}

class _Model {
  _Model(this.value);

  final Object? value;

  Object? toJson() => value;
}
