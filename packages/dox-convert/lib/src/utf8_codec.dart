import 'dart:convert' as sdk;
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/src/json_codec.dart';

// Extension types and not classes: the object stays the one of the SDK, so it
// goes through all code that asks for a type of `dart:convert`. A constructor
// that is const can only pick from const objects, so each one has two.

const sdk.Utf8Codec _strictCodec = sdk.Utf8Codec();
const sdk.Utf8Codec _looseCodec = sdk.Utf8Codec(allowMalformed: true);
const sdk.Utf8Decoder _strict = sdk.Utf8Decoder();
const sdk.Utf8Decoder _loose = sdk.Utf8Decoder(allowMalformed: true);

/// The UTF-8 codec: the `utf8` of `dart:convert`, with faster code.
const Utf8Codec utf8 = Utf8Codec();

/// The `Utf8Codec` of `dart:convert`, with faster code.
extension type const Utf8Codec._(sdk.Utf8Codec _codec)
    implements sdk.Utf8Codec {
  /// With [allowMalformed], [decode] gives U+FFFD for bytes that are not
  /// UTF-8. Else it throws a [FormatException].
  const Utf8Codec({bool allowMalformed = false})
    : this._(allowMalformed ? _looseCodec : _strictCodec);

  /// The text of the UTF-8 bytes [codeUnits]. A BOM at the start is left out.
  @pragma('vm:prefer-inline')
  String decode(List<int> codeUnits, {bool? allowMalformed}) =>
      codeUnits.length < DoxUtf8.short
      ? _codec.decode(codeUnits, allowMalformed: allowMalformed)
      : DoxUtf8.decode(
          codeUnits,
          allowMalformed: allowMalformed ?? identical(_codec.decoder, _loose),
        );

  /// [string] as UTF-8. Half of a surrogate pair becomes U+FFFD.
  Uint8List encode(String string) => DoxUtf8.encode(string);

  Utf8Encoder get encoder => const Utf8Encoder();
  Utf8Decoder get decoder => Utf8Decoder._(_codec.decoder);
}

/// The `Utf8Encoder` of `dart:convert`, with faster code.
extension type const Utf8Encoder._(sdk.Utf8Encoder _encoder)
    implements sdk.Utf8Encoder {
  const Utf8Encoder() : this._(const sdk.Utf8Encoder());

  /// The code units from [start] to [end] of [string] as UTF-8.
  Uint8List convert(String string, [int start = 0, int? end]) =>
      start == 0 && (end == null || end == string.length)
      ? DoxUtf8.encode(string)
      : _encoder.convert(string, start, end);
}

/// The `Utf8Decoder` of `dart:convert`, with faster code.
extension type const Utf8Decoder._(sdk.Utf8Decoder _decoder)
    implements sdk.Utf8Decoder {
  /// See [Utf8Codec.new].
  const Utf8Decoder({bool allowMalformed = false})
    : this._(allowMalformed ? _loose : _strict);

  /// The text of the UTF-8 bytes from [start] to [end] of [codeUnits].
  String convert(List<int> codeUnits, [int start = 0, int? end]) {
    if (start == 0 && (end == null || end == codeUnits.length)) {
      if (identical(_decoder, _strict)) return DoxUtf8.decode(codeUnits);
      if (identical(_decoder, _loose)) {
        return DoxUtf8.decode(codeUnits, allowMalformed: true);
      }
    }
    return _decoder.convert(codeUnits, start, end);
  }

  /// This decoder and then [next]. With a [JsonDecoder], it reads JSON from
  /// the bytes with no text in between.
  sdk.Converter<List<int>, T> fuse<T>(sdk.Converter<String, T> next) =>
      next is JsonDecoder
      ? JsonBytesDecoder(_decoder, next as JsonDecoder)
            as sdk.Converter<List<int>, T>
      : _decoder.fuse<T>(next);
}
