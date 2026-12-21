import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';

import '../test/dtos/body.dto.dart';
import '../test/dtos/json_values.dto.dart';
import '../test/dtos/nested.dto.dart';
import 'src/fuzz_target.dart';

/// A JSON body, read straight into a DTO, against the same body read as a
/// map.
///
/// The fast reader can give up on any body. But when it takes one, the DTO
/// (or the issues of its rules) must be the same as from the map, and
/// `JSON.parse()` must take the body too.
class JsonBodyTarget extends FuzzTarget {
  const JsonBodyTarget();

  @override
  String get name => 'json_body';

  @override
  String get library => 'package:dox_core/utils/json_body_reader.dart';

  static const List<DtoSchema<Object>> schemas = <DtoSchema<Object>>[
    $BodyAllDto,
    $BodyTagDto,
    $BodyBlankDto,
    $CreateOrderDto,
    $SignUpDto,
    $JsonValuesDto,
  ];

  @override
  List<String> get seeds => const <String>[
    '{"name":"Ann","count":2,"price":4.25,"size":-3,"active":false,'
        '"at":"2026-01-02T03:04:05Z","level":"high","words":["a","b"]}',
    '{"words":[],"price":7,"count":-12,"name":" Bo ","tags":[{"name":"x",'
        '"children":[{"name":"y"},{"name":"z","children":null}]}],"page":3}',
    ' { "name" : "a\\u00e9\\n" , "count" : 4 , "price" : 1.5e3 , "words" : '
        '[ "ü" , "\\"" ] , "größe" : 5 , "path" : "p" , "state" : [ 1 ] } \n',
    '{"name":"Ann","count":3,"price":0.1,"words":["a"],"page":0,"limit":99,'
        '"rank":1,"note":null,"code":"c","extra":{"a":[1,-0,1e2,null]},'
        '"meta":{"k":"v","n":{}},"numbers":[1,null],"grid":[[1.5,2],[]],'
        '"scores":{"a":1,"b":2},"groups":{"g":[{"name":"t"}]},'
        '"tag":{"name":"long name"}}',
    '{"name":"tag","children":[{"name":"b"}]}',
    '{"text":" ","at":"","count":1,"on":true}',
    '{"text":"no","at":"2026-02-30","count":"5","on":"yes"}',
    '{"address":{"city":"Nowhere","post_code":"10110"},"items":[{"name":'
        '"Shoes","quantity":2},{"name":"Socks","quantity":1}],"x":[true]}',
    '{"password":"12345678","password_confirmation":"1234567x",'
        '"starts_at":"2026-01-02","ends_at":"2026-01-01"}',
    '{"text":"abc","whole":1234567,"number":1.5,"decimal":2,"yes":true,'
        '"any":{"a":[]},"texts":["a","long text 12345"],"wholes":[1,-2],'
        '"list":[null],"map":{"k":1},"inner":{"whole":-0},"inners":[{}]}',
    '{"text": "a text of 22 characters", "whole": 12, "yes": false, '
        '"inner": {"text": null, "texts": []}, "inners": [{"yes": true}, {}]}',
    '{"inners":[{"yes":true,"text":"\\ud83d\\ude00 é"}],"yes" :false,'
        '"new":[{"text":1}],"te\\u0078t":"b","text":"c","whole":7}',
    '{\n  "yes": true,\n  "whole": 5,\n  "texts": [\n    "a",\n    "b"\n  ]\n}',
  ];

  @override
  void check(String input) {
    // also bytes that are not UTF-8
    Uint8List bytes = input.codeUnits.every((int c) => c < 0x100)
        ? Uint8List.fromList(input.codeUnits)
        : utf8.encode(input);
    checkParse(bytes);
    for (DtoSchema<Object> schema in schemas) {
      String? fast = readFast(bytes, schema);
      if (fast == null) continue;
      String map = readMap(bytes, schema);
      if (fast != map) {
        throw StateError('${schema.name}: $fast, from the map: $map');
      }
    }
  }

  /// The maps of the fast reader, against the decoder of the SDK.
  static void checkParse(Uint8List bytes) {
    Object? own;
    try {
      own = JsonBodyReader.parse(bytes);
    } on FormatException {
      return;
    }
    Object? sdk = utf8.decoder.fuse(json.decoder).convert(bytes);
    if ('$own' != '$sdk') throw StateError('parse: $own, the SDK: $sdk');
  }

  /// The result of the fast reader, or null when it gave up.
  static String? readFast(Uint8List bytes, DtoSchema<Object> schema) {
    JsonBodyReader reader = JsonBodyReader(bytes);
    _State state = _State(bytes);
    Object? dto;
    try {
      dto = reader.read(schema as JsonObjectReader, state);
    } catch (_) {
      if (reader.isDone) rethrow;
      return null;
    }
    return _result(schema, dto, state);
  }

  /// The result of `JSON.parse()` and `convert()`.
  static String readMap(Uint8List bytes, DtoSchema<Object> schema) {
    Object? data;
    try {
      data = JSON.parse(bytes);
    } on FormatException {
      return 'invalid JSON';
    }
    DtoState state = DtoState(root: data, keepValues: false);
    return _result(schema, schema.convert(data, state, <Object>[]), state);
  }

  static String _result(DtoSchema<Object> schema, Object? dto, DtoState state) {
    if (state.issues.isEmpty && schema.hasChecks) {
      schema.crossCheck(dto!, state, const <Object>[]);
    }
    if (state.issues.isEmpty) return jsonEncode(schema.toMap(dto!));
    return <String>[
      for (ValidationIssue issue in state.issues)
        '${issue.path} ${issue.code} ${issue.message} ${issue.params}',
    ].join('\n');
  }
}

class _State extends DtoState {
  _State(this._bytes) : super(root: null, keepValues: false);

  final Uint8List _bytes;

  @override
  Object? get root => JSON.parse(_bytes);
}

Future<void> main(List<String> args) => const JsonBodyTarget().run(args);
