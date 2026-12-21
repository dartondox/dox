import 'dart:convert' as sdk;
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/utils/json_bytes_encoder.dart';

import '../dtos/json_values.dto.dart';

export 'dart:convert'
    hide JsonCodec, JsonDecoder, JsonEncoder, json, jsonDecode, jsonEncode;

// `dart:convert` for the tests of the Dart SDK, with the JSON reader and the
// JSON encoder of Dox in place of the ones of the SDK. Each input goes
// through both, and any difference is an error.

typedef Reviver = Object? Function(Object? key, Object? value);
typedef ToEncodable = Object? Function(dynamic object);

/// What the tests read. The test file checks these, so a reader that gives
/// up on everything is not green.
abstract final class Counts {
  /// the values that the reader of Dox read
  static int read = 0;

  /// the bodies that the code of [JsonValues] read
  static int dto = 0;

  /// the values that `JsonBodyReader.parse` read
  static int parsed = 0;

  /// the values that the encoder of Dox wrote
  static int written = 0;
}

/// Reads JSON with the methods of [JsonBodyReader], in each way that the code
/// of dox_builder does it.
abstract final class OwnReader {
  static final sdk.Converter<List<int>, Object?> _sdk = const sdk.Utf8Decoder()
      .fuse(const sdk.JsonDecoder());
  static final JsonKeys _keys = JsonKeys(const <String>['v']);

  /// The fields of [JsonValues], in two orders.
  static const List<String> _fields = <String>[
    'text', 'whole', 'number', 'decimal', 'yes', 'any', //
    'texts', 'wholes', 'list', 'map', 'inner', 'inners',
  ];

  /// The value of [json], or the error of the SDK. Throws a [StateError] when
  /// the reader of Dox does not agree.
  static Object? decode(List<int> json) {
    Uint8List bytes = Uint8List.fromList(json);
    Object? want;
    FormatException? bad;
    try {
      want = _sdk.convert(bytes);
    } on FormatException catch (error) {
      bad = error;
    }
    (Object?,)? typed;
    for (String way in <String>[
      'any', 'value', 'skip', 'integer', 'integerAt', 'number', //
      'boolean', 'string', 'map',
    ]) {
      (Object?,)? got = _read(bytes, way, want);
      if (got == null) continue;
      if (way == 'any') typed = got;
      if (bad != null) throw StateError('$way took bad JSON: $bytes');
      // `-0` is a double in a map, and a field of type int makes it 0
      if (way.startsWith('integer') && want == 0 && got.$1 == 0) continue;
      if (show(got.$1) != show(want)) {
        throw StateError(
          '$way: ${show(got.$1)}, sdk: ${show(want)}, for $bytes',
        );
      }
    }
    _checkParse(bytes, want, bad);
    _checkDto(bytes);
    if (bad != null) throw bad;
    if (typed == null) return want;
    Counts.read++;
    return typed.$1;
  }

  /// `JsonBodyReader.parse` and `JSON.parse` of the bytes give the value of
  /// the SDK, and `JSON.parse` gives its error.
  static void _checkParse(Uint8List bytes, Object? want, FormatException? bad) {
    Object? got;
    try {
      got = JsonBodyReader.parse(bytes);
      if (bad != null) throw StateError('parse took bad JSON: $bytes');
      if (show(got) != show(want)) {
        throw StateError('parse: ${show(got)}, sdk: ${show(want)}, for $bytes');
      }
      Counts.parsed++;
    } on FormatException {
      // the SDK reads it
    }
    try {
      got = JSON.parse(bytes);
    } on FormatException catch (error) {
      if (bad == null || error.message != bad.message) rethrow;
      return;
    }
    if (bad != null) throw StateError('JSON.parse took bad JSON: $bytes');
    if (show(got) != show(want)) {
      throw StateError(
        'JSON.parse: ${show(got)}, sdk: ${show(want)}, for $bytes',
      );
    }
  }

  /// [json] as the one field of a body, or null when the reader gave up.
  static (Object?,)? _read(Uint8List json, String way, Object? want) {
    JsonBodyReader reader = JsonBodyReader(
      Uint8List.fromList(<int>[...'{"v":'.codeUnits, ...json, 0x7d]),
    );
    try {
      if (!reader.startObject() || reader.firstKey(_keys) != 0) return null;
      Object? value;
      switch (way) {
        case 'any':
          value = _any(reader);
        case 'value':
          value = reader.value();
        case 'skip':
          reader.skip();
          value = want;
        case 'integer':
          value = reader.integer();
        case 'integerAt':
          value = reader.integerAt(reader.here);
          if (reader.to == 0) return null;
          reader.here = reader.to;
        case 'number':
          value = reader.number();
        case 'boolean':
          value = reader.boolean();
        case 'string':
          value = reader.string();
        case 'map':
          value = reader.map();
      }
      if (reader.nextKey(_keys, 0) != JsonKeys.end) return null;
      reader.end();
      return (value,);
    } on Exception {
      return null;
    }
  }

  static Object? _any(JsonBodyReader reader) {
    switch (reader.byteAt(reader.spaceAt(reader.here))) {
      case 0x22 || 0x6e:
        return reader.string();
      case 0x74 || 0x66:
        return reader.boolean();
      case 0x5b:
        reader.startList();
        return <dynamic>[
          for (bool more = reader.firstItem(); more; more = reader.nextItem())
            _any(reader),
        ];
      case 0x7b:
        reader.startObject();
        return <String, dynamic>{
          for (
            String? key = reader.firstText();
            key != null;
            key = reader.nextText()
          )
            key: _any(reader),
        };
      default:
        return reader.number();
    }
  }

  /// [json] in each field of [JsonValues]: in the order of the DTO, in another
  /// order, and with spaces. The result must be the one of the map path.
  static void _checkDto(Uint8List json) {
    String value = sdk.latin1.decode(json);
    for (String field in _fields) {
      for (String body in <String>[
        '{"$field":$value}',
        '{"text": "a", "$field": $value, "inners": []}',
        '{"inners":[{"$field":$value}],"$field" :$value,"text":"a"}',
        '{"inner":{"$field":$value,"text":null},"none":$value}',
      ]) {
        _checkBody(sdk.latin1.encode(body));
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
    String fast = show($JsonValuesDto.toMap(dto! as JsonValues));
    Object? data;
    try {
      data = JSON.parse(body);
    } on FormatException {
      throw StateError('the DTO took bad JSON: ${sdk.latin1.decode(body)}');
    }
    DtoState state = DtoState(root: data, keepValues: false);
    JsonValues? other = $JsonValuesDto.convert(data, state, const <Object>[]);
    String slow = other == null ? 'issues' : show($JsonValuesDto.toMap(other));
    if (fast != slow) {
      throw StateError(
        'DTO: $fast, from the map: $slow, for ${sdk.latin1.decode(body)}',
      );
    }
    Counts.dto++;
  }

  /// [value] as text, with the type of each number and each UTF-16 unit.
  static String show(Object? value) => switch (value) {
    Map<dynamic, dynamic> map =>
      '{${map.entries.map((MapEntry<dynamic, dynamic> e) => '${show(e.key)}:${show(e.value)}').join(',')}}',
    List<dynamic> list => '[${list.map(show).join(',')}]',
    String text => 'S${text.codeUnits}',
    _ => '${value.runtimeType}:$value',
  };
}

class JsonDecoder extends sdk.Converter<String, Object?> {
  const JsonDecoder([this.reviver]);

  final Reviver? reviver;

  @override
  dynamic convert(String input) {
    Object? value;
    // the tests also give text with no UTF-8 form: a body can not have it
    if (sdk.utf8.decode(sdk.utf8.encode(input)) == input) {
      value = OwnReader.decode(sdk.utf8.encode(input));
    } else {
      value = const sdk.JsonDecoder().convert(input);
    }
    return reviver == null ? value : sdk.JsonDecoder(reviver).convert(input);
  }

  @override
  sdk.StringConversionSink startChunkedConversion(Sink<Object?> sink) =>
      _DecodeSink(this, sink);
}

/// Dox reads a body when all of it is there, so this puts the parts together.
class _DecodeSink extends sdk.StringConversionSinkBase {
  _DecodeSink(this.decoder, this.sink);

  final JsonDecoder decoder;
  final Sink<Object?> sink;
  final StringBuffer text = StringBuffer();

  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    text.write(chunk.substring(start, end));
    if (isLast) close();
  }

  @override
  void close() {
    sink
      ..add(decoder.convert('$text'))
      ..close();
  }
}

class JsonEncoder extends sdk.Converter<Object?, String> {
  const JsonEncoder([this.toEncodable]) : indent = null;

  /// Dox writes no indent: this is the encoder of the SDK.
  const JsonEncoder.withIndent(this.indent, [this.toEncodable]);

  final String? indent;
  final ToEncodable? toEncodable;

  static Object? _toJson(dynamic object) => object.toJson();

  static final JsonBytesEncoder _own = JsonBytesEncoder(_toJson);

  @override
  String convert(Object? input) {
    if (indent != null) {
      return sdk.JsonEncoder.withIndent(indent, toEncodable).convert(input);
    }
    Uint8List? want;
    Object? bad;
    try {
      want = sdk.JsonUtf8Encoder(null, toEncodable).convert(input) as Uint8List;
    } on JsonUnsupportedObjectError catch (error) {
      bad = error;
    }
    JsonBytesEncoder own = toEncodable == null
        ? _own
        : JsonBytesEncoder(toEncodable!);
    Uint8List bytes;
    try {
      bytes = own.convert(input);
    } on JsonUnsupportedObjectError catch (error) {
      if (error.runtimeType != bad.runtimeType) {
        throw StateError('error $error, sdk: $bad');
      }
      rethrow;
    }
    if (want == null || '$bytes' != '$want') {
      throw StateError('wrote $bytes, sdk: ${want ?? bad}');
    }
    Counts.written++;
    return sdk.utf8.decode(bytes);
  }

  @override
  sdk.ChunkedConversionSink<Object?> startChunkedConversion(
    Sink<String> sink,
  ) => _EncodeSink(this, sink);
}

typedef JsonUnsupportedObjectError = sdk.JsonUnsupportedObjectError;

class _EncodeSink implements sdk.ChunkedConversionSink<Object?> {
  _EncodeSink(this.encoder, this.sink);

  final JsonEncoder encoder;
  final Sink<String> sink;

  @override
  void add(Object? chunk) => sink.add(encoder.convert(chunk));

  @override
  void close() => sink.close();
}

class JsonCodec extends sdk.Codec<Object?, String> {
  const JsonCodec({this.reviver, this.toEncodable});

  final Reviver? reviver;
  final ToEncodable? toEncodable;

  @override
  JsonDecoder get decoder => JsonDecoder(reviver);

  @override
  JsonEncoder get encoder => JsonEncoder(toEncodable);

  @override
  dynamic decode(String encoded) => decoder.convert(encoded);
}

const JsonCodec json = JsonCodec();

dynamic jsonDecode(String source) => json.decode(source);

String jsonEncode(Object? object) => json.encode(object);
