import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

// The text and the JSON of a body must be as the Dart SDK gives them, also
// for a body that is not correct.

/// The result of [call] with the types of all its values, or its error.
Future<String> result(Future<Object?> Function() call) async {
  try {
    return typed(await call());
  } on FormatException catch (e) {
    return 'FormatException: ${e.message}, at ${e.offset}';
  }
}

String typed(Object? value) => switch (value) {
  Map<String, dynamic> map =>
    'map{${map.entries.map((MapEntry<String, dynamic> e) => '${e.key}=${typed(e.value)}').join(',')}}',
  List<dynamic> list => 'list[${list.map(typed).join(',')}]',
  String _ || null => jsonEncode(value),
  int _ => 'int $value',
  double _ => 'double $value',
  _ => '$value',
};

final Converter<List<int>, Object?> sdkJson = const Utf8Decoder().fuse(
  const JsonDecoder(),
);

DoxHttpClientResponse answer(List<int> bytes, [String? type]) =>
    DoxHttpClientResponse.bytes(
      bytes,
      200,
      headers: <String, String>{'content-type': ?type},
    );

Future<void> check(Uint8List bytes) async {
  String reason = bytes.length < 400 ? '$bytes' : '${bytes.length} bytes';
  expect(
    answer(bytes).body,
    utf8.decode(bytes, allowMalformed: true),
    reason: reason,
  );
  expect(
    await result(answer(bytes).json),
    await result(() async {
      Object? value = sdkJson.convert(bytes);
      if (value is Map<String, dynamic>) return value;
      throw FormatException(
        'The body is not a JSON object: ${value.runtimeType}',
      );
    }),
    reason: reason,
  );
  for (int size in <int>[1 << 30, 7]) {
    // the SDK gives the place of an error in its part, or none
    String text(String result) =>
        result.replaceFirst(RegExp(r', at (\d+|null)$'), '');
    expect(
      text(await result(() => parts(bytes, size).bytesToString())),
      text(await result(() => utf8.decodeStream(cut(bytes, size)))),
      reason: 'parts of $size: $reason',
    );
  }
}

Stream<Uint8List> cut(Uint8List bytes, int size) =>
    Stream<Uint8List>.fromIterable(<Uint8List>[
      for (int at = 0; at < bytes.length; at += size)
        Uint8List.sublistView(bytes, at, min(at + size, bytes.length)),
    ]);

DoxHttpClientStreamedResponse parts(Uint8List bytes, int size) =>
    DoxHttpClientStreamedResponse(cut(bytes, size), 200);

final Random random = Random(42);

const List<String> texts = <String>[
  '',
  'id',
  'name',
  'a longer key with spaces',
  'é',
  'ünïcödé text with Latin-1',
  '日本語のテキスト',
  'emoji 👩‍👩‍👧 here',
  '"quoted" \\ \n\t\u0001\u2028',
  '\ufeff',
];

Object? value(int depth) => switch (random.nextInt(depth > 4 ? 8 : 10)) {
  0 => null,
  1 => random.nextBool(),
  2 => random.nextInt(1 << 32) - (1 << 31),
  3 => (random.nextInt(1 << 32) << 31) | random.nextInt(1 << 31),
  4 => random.nextDouble() * pow(10, random.nextInt(40) - 20),
  5 => random.nextInt(1000).toDouble(),
  6 || 7 => texts[random.nextInt(texts.length)] * random.nextInt(12),
  8 => <Object?>[for (int i = random.nextInt(6); i > 0; i--) value(depth + 1)],
  _ => object(depth + 1),
};

Map<String, Object?> object(int depth) => <String, Object?>{
  for (int i = random.nextInt(8); i > 0; i--)
    '${texts[random.nextInt(texts.length)]}$i': value(depth),
};

void main() {
  test('answers written by hand', () async {
    for (String json in <String>[
      '{}',
      ' {"a" : 1 }\n',
      '{"a":1,"b":2,"a":3}',
      '{"b":1,"a":2,"c":{"z":1,"y":2}}',
      '{"n":9223372036854775807,"m":-9223372036854775808}',
      '{"n":9223372036854775808,"m":123456789012345678901234567890}',
      '{"n":-0,"m":-0.0,"o":1e3,"p":1E-400,"q":1e400,"r":1.0}',
      '{"n":0.1,"m":2.2250738585072014e-308,"o":5e-324,"p":1.7976931348623157e308}',
      r'{"s":"\u00e9\ud83d\ude00\ud800 \/\b\f"}',
      '{"a":[],"b":[[]],"c":[{}]}',
      '\ufeff{"a":1}',
      '\ufeff\ufeff{"a":1}',
      '[1,2]',
      'null',
      '"text"',
      '12',
      '',
      ' ',
      '{',
      '{"a":1',
      '{"a":1}}',
      '{"a":01}',
      '{"a":+1}',
      '{"a":1.}',
      '{"a":.5}',
      "{'a':1}",
      '{"a":1,}',
      '{"a":tru}',
      '{"a":"\n"}',
      '{"a":1} \u00a0',
      '{"a":NaN}',
      '${'[' * 200}${']' * 200}',
      '{"a":${'{"a":' * 200}1${'}' * 200}}',
    ]) {
      await check(utf8.encode(json));
    }
  });

  test('random JSON, whole and with changed bytes', () async {
    for (int i = 0; i < 1500; i++) {
      Uint8List bytes = utf8.encode(jsonEncode(object(0)));
      await check(bytes);
      for (int k = 0; k < 3; k++) {
        Uint8List bad = Uint8List.fromList(bytes);
        for (int n = random.nextInt(3); n >= 0; n--) {
          bad[random.nextInt(bad.length)] = random.nextInt(256);
        }
        await check(bad);
      }
      await check(
        Uint8List.sublistView(bytes, 0, random.nextInt(bytes.length)),
      );
    }
  });

  test('random bytes', () async {
    for (int i = 0; i < 2000; i++) {
      await check(
        Uint8List.fromList(<int>[
          for (int n = random.nextInt(400); n > 0; n--)
            random.nextInt(4) == 0 ? random.nextInt(256) : 0x61,
        ]),
      );
    }
  });

  test('a body over 1 MB', () async {
    for (String text in <String>['ascii ', 'é ü ', '日本語', '👩 ']) {
      Uint8List bytes = utf8.encode(
        jsonEncode(<String, Object?>{'a': text * 300000, 'b': 1.5}),
      );
      expect(bytes.length, greaterThan(1 << 20));
      Map<String, dynamic> json = await answer(bytes).json();
      expect(json['a'] == text * 300000, isTrue);
      expect(answer(bytes).body == utf8.decode(bytes), isTrue);
      expect(
        await parts(bytes, 70001).bytesToString() == utf8.decode(bytes),
        isTrue,
      );
      bytes[bytes.length ~/ 2] = 0xff;
      expect(
        answer(bytes).body == utf8.decode(bytes, allowMalformed: true),
        isTrue,
      );
      await expectLater(answer(bytes).json(), throwsFormatException);
      await expectLater(
        parts(bytes, 70001).bytesToString(),
        throwsFormatException,
      );
    }
  });

  test('the caller can change the maps and the lists', () async {
    Map<String, dynamic> json = await answer(
      utf8.encode('{"a":{"b":[1]},"c":{}}'),
    ).json();
    json['new'] = 'x';
    (json['a'] as Map<String, dynamic>)['b2'] = 1.5;
    ((json['a'] as Map<String, dynamic>)['b'] as List<dynamic>).add('y');
    (json['c'] as Map<String, dynamic>)['d'] = null;
    json.remove('a');
    expect(json, <String, Object?>{
      'c': <String, Object?>{'d': null},
      'new': 'x',
    });
    // the next answer has nothing of it
    expect(
      await answer(utf8.encode('{"a":{"b":[1]},"c":{}}')).json(),
      <String, Object?>{
        'a': <String, Object?>{
          'b': <int>[1],
        },
        'c': <String, Object?>{},
      },
    );
  });

  test('the charset of the answer and of the request', () async {
    List<int> latin = latin1.encode('déjà ÿ');
    expect(answer(latin, 'text/plain; charset=iso-8859-1').body, 'déjà ÿ');
    expect(
      answer(latin, 'text/plain; charset=utf-8').body,
      'd\ufffdj\ufffd \ufffd',
    );
    expect(
      await parts(Uint8List.fromList(latin), 3).bytesToString(latin1),
      'déjà ÿ',
    );
    for (String text in <String>[
      ...texts,
      'x' * 5000,
      'é\ud800' * 900,
      '日' * 3000,
    ]) {
      expect(DoxHttpClientResponse(text, 200).bodyBytes, utf8.encode(text));
      DoxHttpRequest request = DoxHttpRequest('POST', Uri.parse('http://a/'))
        ..body = text;
      expect(request.bodyBytes, utf8.encode(text));
      expect(request.body, utf8.decode(utf8.encode(text)));
      DoxHttpMultipartRequest form = DoxHttpMultipartRequest(
        'POST',
        Uri.parse('http://a/'),
      )..fields[text.replaceAll('\n', ' ')] = text;
      int length = form.contentLength;
      List<int> body = <int>[
        await for (List<int> part in form.finalize()) ...part,
      ];
      expect(body, hasLength(length));
      expect(
        utf8.decode(body, allowMalformed: true),
        contains(
          '\r\n\r\n${utf8.decode(<int>[0x20, ...utf8.encode(text)]).substring(1)}\r\n',
        ),
      );
    }
    expect(
      () => (DoxHttpRequest(
        'POST',
        Uri.parse('http://a/'),
      )..bodyBytes = Uint8List.fromList(<int>[0xff])).body,
      throwsFormatException,
    );
  });
}
