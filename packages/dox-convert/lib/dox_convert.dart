/// `dart:convert`, with faster JSON and UTF-8.
///
/// Change `import 'dart:convert';` to
/// `import 'package:dox_convert/dox_convert.dart';`. The code compiles as
/// before and gives the same results and the same errors.
///
/// These are faster: `utf8.encode`, `utf8.decode`, `jsonEncode`, `jsonDecode`,
/// JSON from bytes (`utf8.decoder.fuse(json.decoder)`) and JSON to bytes
/// (`json.fuse(utf8)`, `JsonUtf8Encoder`). All else is the code of the SDK: an
/// indent, a reviver, streams and chunks, and all of `dart:convert` that has
/// no JSON or UTF-8.
///
/// **The types of UTF-8** ([Utf8Codec], [Utf8Encoder], [Utf8Decoder]) are
/// views of the SDK types: at run time, an object of them is an object of
/// `dart:convert`. So [utf8] is identical to the `utf8` of `dart:convert`
/// and to `Encoding.getByName('utf-8')`, and `x is Utf8Codec` is true for the
/// objects of both. You can give it to `dart:io` and to each package.
///
/// The compiler finds the faster code by the type of the variable. A `utf8`
/// that you hold as an `Encoding`, a `Codec`, a `Converter` or a `dynamic`
/// runs the code of the SDK.
///
/// **The types of JSON** ([JsonCodec], [JsonEncoder], [JsonDecoder],
/// [JsonUtf8Encoder]) are classes of this package. They are a `Codec` or a
/// `Converter`, but not a `JsonCodec` of `dart:convert`: code that asks for
/// that type does not take them. The errors ([JsonUnsupportedObjectError],
/// [JsonCyclicError]) are those of `dart:convert`.
///
/// Three things are not the same. When a map has a key that is not a `String`,
/// `toJson()` of the values before that key can run. When a `toJson()` changes
/// the map around it, the new values are written, or a
/// [ConcurrentModificationError] is thrown. And very deep maps (more than
/// about 1000 levels) can use all of the stack earlier. The error is then a
/// [JsonUnsupportedObjectError] with the text `nested too deep`, and not a
/// [StackOverflowError].
library;

export 'dart:convert'
    hide
        JsonCodec,
        JsonDecoder,
        JsonEncoder,
        JsonUtf8Encoder,
        Utf8Codec,
        Utf8Decoder,
        Utf8Encoder,
        json,
        jsonDecode,
        jsonEncode,
        utf8;

export 'src/json_codec.dart'
    show
        JsonCodec,
        JsonDecoder,
        JsonEncoder,
        JsonUtf8Encoder,
        json,
        jsonDecode,
        jsonEncode;
export 'src/utf8_codec.dart' show Utf8Codec, Utf8Decoder, Utf8Encoder, utf8;
