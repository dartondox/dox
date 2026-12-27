import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../../../dox-convert/test/sdk_json/convert.dart' show OwnReader;
import '../../../dox-convert/test/sdk_json/sdk/json.dart' as json;
import '../dtos/json_values.dto.dart';

/// The JSON test of the Dart SDK that dox_convert has, with each input also
/// as a field of a DTO.
abstract final class _Dto {
  /// The fields of [JsonValues], in two orders.
  static const List<String> _fields = <String>[
    'text', 'whole', 'number', 'decimal', 'yes', 'any', //
    'texts', 'wholes', 'list', 'map', 'inner', 'inners',
  ];

  /// the bodies that the code of [JsonValues] read
  static int read = 0;

  /// [json] in each field of [JsonValues]: in the order of the DTO, in another
  /// order, and with spaces. The result must be the one of the map path.
  static void check(Uint8List json) {
    String value = latin1.decode(json);
    for (String field in _fields) {
      for (String body in <String>[
        '{"$field":$value}',
        '{"text": "a", "$field": $value, "inners": []}',
        '{"inners":[{"$field":$value}],"$field" :$value,"text":"a"}',
        '{"inner":{"$field":$value,"text":null},"none":$value}',
      ]) {
        _checkBody(latin1.encode(body));
      }
    }
  }

  static void _checkBody(Uint8List body) {
    JsonBodyReader reader = JsonBodyReader(body);
    Object? dto;
    try {
      dto = reader.read(
        $JsonValuesDto as JsonObjectReader,
        DtoState(root: null, keepValues: false),
      );
    } on Exception {
      return;
    }
    String fast = OwnReader.show($JsonValuesDto.toMap(dto! as JsonValues));
    Object? data;
    try {
      data = JSON.parse(body);
    } on FormatException {
      throw StateError('the DTO took bad JSON: ${latin1.decode(body)}');
    }
    DtoState state = DtoState(root: data, keepValues: false);
    JsonValues? other = $JsonValuesDto.convert(data, state, const <Object>[]);
    String slow = other == null
        ? 'issues'
        : OwnReader.show($JsonValuesDto.toMap(other));
    if (fast != slow) {
      throw StateError(
        'DTO: $fast, from the map: $slow, for ${latin1.decode(body)}',
      );
    }
    read++;
  }
}

void main() {
  tearDown(() => OwnReader.also = null);

  test('json_test of the Dart SDK, read as a DTO', () {
    OwnReader.also = _Dto.check;
    json.main();
    expect(_Dto.read, greaterThan(5000));
  });
}
