import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../../fuzz/json_body.dart';
import '../dtos/body.dto.dart';

String? fast(String json, DtoSchema<Object> schema) =>
    JsonBodyTarget.readFast(utf8.encode(json), schema);

String map(String json, DtoSchema<Object> schema) =>
    JsonBodyTarget.readMap(utf8.encode(json), schema);

String body(String fields) =>
    '{"name":"Ann","count":2,"price":1,"words":["a"]$fields}';

void main() {
  const JsonBodyTarget target = JsonBodyTarget();

  test('a right body is read from the bytes, with the same DTO', () {
    for (String fields in <String>[
      '',
      ',"size":-0,"extra":-0,"grid":[[-0,-0.0,0.1,123456789.123456]]',
      ',"size":12345678901234567890',
      ',"price":0.30000000000000004',
      ',"price":1234567890123456.7',
      ',"price":-1.5E-3,"size":1e2',
      ',"numbers":[999999999999999999,-999999999999999999,null]',
      r',"note":"\ud83d\ude00 \ud800 \" \\ \/ é 😀","path":"﻿x"',
      r',"größe":7,"gr\u00f6\u00dfe":8,"n\u0061me":"Bo"',
      ',"name":"Bob","count":8,"words":["x","y"]',
      ',"unknown":{"a":[{},[],"é",true,false,null,-1.5e+3]},"x":"","":1',
      ',"rank":5,"note":"","path":""',
      ',"extra":{"a":1,"a":2},"scores":{"b":1,"a":2,"b":3},"meta":null',
      ',"tag":{"name":"a","children":[{"name":"b","children":[]}]}',
      ',"limit":99',
      ',"extra":"a"',
      r',"extra":"\n"',
      ',"extra":1e2',
      ',"extra":0.5',
      ',"extra":true',
      ',"extra":null',
      ',"extra":[1,"a"]',
      ',"code":"x","level":"low"',
      ',\t\n\r "at" : "2026-01-02" ',
    ]) {
      String json = body(fields);
      String expected = map(json, $BodyAllDto);
      expect(expected, startsWith('{'), reason: json);
      expect(fast(json, $BodyAllDto), expected, reason: json);
    }
  });

  test('rules of the body fail with the same issues', () {
    for (String fields in <String>[
      ',"name":"A","count":3,"page":0',
      ',"words":["a","b","c","d"]',
      ',"code":"x"',
    ]) {
      String json = body(fields);
      String expected = map(json, $BodyAllDto);
      expect(expected, startsWith('['), reason: json);
      expect(fast(json, $BodyAllDto), expected, reason: json);
    }
    expect(
      fast(body(',"count":3'), $BodyAllDto),
      contains('The total must be even'),
    );
  });

  test('a body that is not right goes to the map path', () {
    for (String json in <String>[
      '',
      ' ',
      '{',
      'null',
      '[]',
      '"a"',
      '{}',
      body('').replaceFirst('}', ''),
      '${body('')}x',
      '${body('')}{}',
      '﻿${body('')}',
      body(','),
      body(',"count"'),
      body(',"count":'),
      body(',"count":01'),
      body(',"count":-'),
      body(',"count":"2"'),
      body(',"count":2.5'),
      body(',"count":null'),
      body(',"size":1.'),
      body(',"size":.5'),
      body(',"size":+1'),
      body(',"size":01.5'),
      body(',"size":1e'),
      body(',"size":1e999'),
      body(',"x":01'),
      body(',"x":1e+'),
      body(',"x":[1,]'),
      body(',"x":{"a":1,}'),
      body(',"x":{a:1}'),
      body(',"x":tru'),
      body(',"x":nul'),
      body(',"x":"\n"'),
      body(r',"x":"\x"'),
      body(r',"x":"\u12"'),
      body(',"active":truE'),
      body(',"level":"mid"'),
      body(',"at":"2026-02-30"'),
      body(',"rank":""'),
      body(',"tag":{"name":"long name"}'),
      body(',"tag":{"name":"a","b":1}'),
      body(',"tag":[]'),
      body(',"x":${'[' * 100}${']' * 100}'),
      body(',"x":${'[' * 100000}'),
    ]) {
      expect(fast(json, $BodyAllDto), isNull, reason: json);
    }
  });

  test('bytes that are not UTF-8 go to the map path', () {
    for (String field in <String>['name', 'x', '\u00ff']) {
      for (String value in <String>['\u00ff', '\u00c3', '\u00ed\u00a0\u0080']) {
        Uint8List bytes = latin1.encode(body(',"$field":"$value"'));
        expect(JsonBodyTarget.readFast(bytes, $BodyAllDto), isNull);
      }
    }
  });

  test('a view on a larger buffer ends at its end', () {
    Uint8List all = utf8.encode('xx${body('')}}}');
    Uint8List view = Uint8List.sublistView(all, 2, all.length - 2);
    expect(JsonBodyTarget.readFast(view, $BodyAllDto), isNotNull);
    expect(
      JsonBodyTarget.readFast(
        Uint8List.sublistView(all, 2, all.length - 3),
        $BodyAllDto,
      ),
      isNull,
    );
  });

  test('a DTO with a rule on another field keeps the map path', () {
    expect($BodyConfirmedDto, isNot(isA<JsonObjectReader>()));
  });

  test('changed bodies give what the map path gives', () {
    Random random = Random(7);
    const String parts = '{}[]",:\\ 0123456789.eE+-truefalsn\u0000\u00c3\u00ff';
    List<String> seeds = target.seeds;
    int taken = 0;
    for (int n = 0; n < 60000; n++) {
      String text = seeds[random.nextInt(seeds.length)];
      for (int i = random.nextInt(4); i >= 0; i--) {
        int at = random.nextInt(text.length);
        int end = min(text.length, at + random.nextInt(4));
        String from = seeds[random.nextInt(seeds.length)];
        int start = random.nextInt(from.length);
        text = switch (random.nextInt(4)) {
          0 => text.replaceRange(at, end, ''),
          1 => text.replaceRange(at, end, parts[random.nextInt(parts.length)]),
          2 => text.replaceRange(
            at,
            end,
            from.substring(start, min(from.length, start + 12)),
          ),
          _ => text.replaceRange(at, at, text.substring(at, end)),
        };
        if (text.isEmpty) text = '{';
      }
      target.check(text);
      if (JsonBodyTarget.readFast(utf8.encode(text), $BodyAllDto) != null) {
        taken++;
      }
    }
    // the test is worth nothing when the reader gives up on all of them
    expect(taken, greaterThan(1000));
  });
}
