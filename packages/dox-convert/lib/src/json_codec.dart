import 'dart:convert' as sdk;
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/json_bytes_encoder.dart';
import 'package:dox_convert/json_reader.dart';
import 'package:dox_convert/src/utf8_codec.dart';

typedef _Reviver = Object? Function(Object? key, Object? value);
typedef _ToEncodable = Object? Function(dynamic object);

/// The JSON codec with the default settings.
const JsonCodec json = JsonCodec();

/// [object] as JSON text.
///
/// [toEncodable] gives the JSON value of an object that is not one. With none,
/// it is the result of `object.toJson()`.
String jsonEncode(
  Object? object, {
  Object? Function(Object? nonEncodable)? toEncodable,
}) => json.encode(object, toEncodable: toEncodable);

/// The value of the JSON text [source].
///
/// [reviver] gets each key and value, and its result is taken in place of the
/// value.
dynamic jsonDecode(
  String source, {
  Object? Function(Object? key, Object? value)? reviver,
}) => json.decode(source, reviver: reviver);

/// The `JsonCodec` of `dart:convert`, with faster code.
final class JsonCodec extends sdk.Codec<Object?, String> {
  const JsonCodec({this._reviver, this._toEncodable});

  JsonCodec.withReviver(dynamic Function(Object? key, Object? value) reviver)
    : this(reviver: reviver);

  final Object? Function(Object? key, Object? value)? _reviver;
  final Object? Function(dynamic)? _toEncodable;

  @override
  dynamic decode(
    String encoded, {
    Object? Function(Object? key, Object? value)? reviver,
  }) => _decode(encoded, reviver ?? _reviver);

  @override
  String encode(
    Object? input, {
    Object? Function(dynamic object)? toEncodable,
  }) => _encode(input, toEncodable ?? _toEncodable);

  @override
  JsonEncoder get encoder =>
      _toEncodable == null ? const JsonEncoder() : JsonEncoder(_toEncodable);

  @override
  JsonDecoder get decoder =>
      _reviver == null ? const JsonDecoder() : JsonDecoder(_reviver);

  /// This codec and then [other]. With `utf8`, it goes from values to bytes
  /// and back with no text in between.
  @override
  sdk.Codec<Object?, R> fuse<R>(sdk.Codec<String, R> other) =>
      other is Utf8Codec
      ? _JsonBytesCodec(this, other as Utf8Codec) as sdk.Codec<Object?, R>
      : super.fuse<R>(other);
}

/// The `JsonEncoder` of `dart:convert`, with faster code.
final class JsonEncoder extends sdk.Converter<Object?, String> {
  const JsonEncoder([Object? Function(dynamic object)? toEncodable])
    : indent = null,
      // ignore: prefer_initializing_formals
      _toEncodable = toEncodable;

  /// Each value in a list or a map gets a line, with [indent] for each level.
  const JsonEncoder.withIndent(
    this.indent, [
    Object? Function(dynamic object)? toEncodable,
    // ignore: prefer_initializing_formals
  ]) : _toEncodable = toEncodable;

  /// The text for one level, or null for JSON on one line.
  final String? indent;
  final Object? Function(dynamic)? _toEncodable;

  sdk.JsonEncoder get _sdk => sdk.JsonEncoder.withIndent(indent, _toEncodable);

  @override
  String convert(Object? object) =>
      indent == null ? _encode(object, _toEncodable) : _sdk.convert(object);

  @override
  sdk.ChunkedConversionSink<Object?> startChunkedConversion(
    Sink<String> sink,
  ) => _sdk.startChunkedConversion(sink);

  @override
  sdk.Converter<Object?, T> fuse<T>(sdk.Converter<String, T> other) =>
      other is Utf8Encoder
      ? JsonUtf8Encoder(indent, _toEncodable) as sdk.Converter<Object?, T>
      : super.fuse<T>(other);
}

/// The `JsonUtf8Encoder` of `dart:convert`, with faster code.
final class JsonUtf8Encoder extends sdk.Converter<Object?, List<int>> {
  /// See [JsonEncoder]. [bufferSize] is the size of the parts that
  /// [startChunkedConversion] gives.
  JsonUtf8Encoder([String? indent, this._toEncodable, int? bufferSize])
    : _fast = indent == null && (bufferSize == null || bufferSize > 0),
      _sdk = sdk.JsonUtf8Encoder(indent, _toEncodable, bufferSize);

  final Object? Function(dynamic object)? _toEncodable;
  final bool _fast;
  final sdk.JsonUtf8Encoder _sdk;

  @override
  List<int> convert(Object? object) {
    if (!_fast || _encoder.isBusy) return _sdk.convert(object);
    return _run(object, _toEncodable, _encoder.convert);
  }

  @override
  sdk.ChunkedConversionSink<Object?> startChunkedConversion(
    Sink<List<int>> sink,
  ) => _sdk.startChunkedConversion(sink);
}

/// The `JsonDecoder` of `dart:convert`, with faster code.
final class JsonDecoder extends sdk.Converter<String, Object?> {
  /// See [jsonDecode].
  const JsonDecoder([
    // ignore: prefer_initializing_formals
    Object? Function(Object? key, Object? value)? reviver,
  ]) : _reviver = reviver;

  final Object? Function(Object? key, Object? value)? _reviver;

  @override
  dynamic convert(String input) => _decode(input, _reviver);

  @override
  sdk.StringConversionSink startChunkedConversion(Sink<Object?> sink) =>
      sdk.JsonDecoder(_reviver).startChunkedConversion(sink);
}

/// UTF-8 bytes to JSON values: a `Utf8Decoder` and a [JsonDecoder] in one.
final class JsonBytesDecoder extends sdk.Converter<List<int>, Object?> {
  JsonBytesDecoder(sdk.Utf8Decoder first, JsonDecoder next)
    : _fast = next._reviver == null,
      _sdk = first.fuse(sdk.JsonDecoder(next._reviver));

  final bool _fast;
  final sdk.Converter<List<int>, Object?> _sdk;

  @override
  Object? convert(List<int> input) {
    if (_fast && input is Uint8List && input.length <= JsonReader.decodeMax) {
      try {
        return JsonReader.parse(input);
      } on FormatException {
        // bad JSON, or a form that the reader leaves to the SDK
      }
    }
    return _sdk.convert(input);
  }

  @override
  sdk.ByteConversionSink startChunkedConversion(Sink<Object?> sink) =>
      _sdk.startChunkedConversion(sink) as sdk.ByteConversionSink;
}

/// JSON values to UTF-8 bytes and back.
final class _JsonBytesCodec extends sdk.Codec<Object?, List<int>> {
  _JsonBytesCodec(this._json, this._utf8);

  final JsonCodec _json;
  final Utf8Codec _utf8;

  @override
  sdk.Converter<Object?, List<int>> get encoder =>
      _json.encoder.fuse(_utf8.encoder);

  @override
  sdk.Converter<List<int>, Object?> get decoder =>
      _utf8.decoder.fuse(_json.decoder);
}

/// The one encoder of the isolate: it keeps its buffer and the keys that it
/// wrote. A `toJson()` that encodes JSON itself gets the SDK.
final JsonBytesEncoder _encoder = JsonBytesEncoder(_toJson, useWritable: false);

/// the function of the call that runs, or null for `toJson()`
_ToEncodable? _custom;

Object? _toJson(dynamic object) {
  _ToEncodable? custom = _custom;
  // the error of an object with no `toJson()` is the one of the SDK
  // ignore: avoid_dynamic_calls
  return custom == null ? object.toJson() : custom(object);
}

T _run<T>(Object? object, _ToEncodable? custom, T Function(Object?) encode) {
  _custom = custom;
  try {
    return encode(object);
  } finally {
    _custom = null;
  }
}

String _encode(Object? object, _ToEncodable? custom) {
  if (_encoder.isBusy) return sdk.JsonEncoder(custom).convert(object);
  return _run(object, custom, _encoder.convertText);
}

dynamic _decode(String source, _Reviver? reviver) {
  if (reviver == null && source.length <= JsonReader.decodeMax) {
    Uint8List? bytes = DoxUtf8.encodeAscii(source) ?? _dense(source);
    if (bytes != null) {
      try {
        return JsonReader.parse(bytes);
      } on FormatException {
        // bad JSON, or a form that the reader leaves to the SDK
      }
    }
  }
  return sdk.JsonDecoder(reviver).convert(source);
}

/// [source], which is not ASCII, as bytes when that is the faster way, else
/// null.
///
/// The reader takes keys and numbers 2 times as fast as the SDK. But the SDK
/// copies long text as it is, and here it goes to UTF-8 and back. So the
/// quotes in 32 places of [source] tell how much of it is long text.
Uint8List? _dense(String source) {
  if (source.length < 96) return null;
  int step = source.length >> 5;
  int quotes = 0;
  for (int i = 0; i < 32; i++) {
    if (source.codeUnitAt(i * step) == 0x22) quotes++;
  }
  if (quotes < 4) return null;
  Uint8List bytes = DoxUtf8.encode(source);
  int last = bytes.length - 2;
  for (int i = 0; i < last; i++) {
    // U+FFFD: it can be half of a surrogate pair, which has no UTF-8 but
    // stays in the values of the SDK
    if (bytes[i] == 0xEF && bytes[i + 1] == 0xBF && bytes[i + 2] == 0xBD) {
      return null;
    }
  }
  return bytes;
}
