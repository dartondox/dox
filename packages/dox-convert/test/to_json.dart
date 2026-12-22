import 'dart:typed_data';

import 'package:dox_convert/dox_convert.dart';

/// What `JSON` of dox_core does with a value that is not JSON.
Object? toJson(dynamic object) =>
    object is DateTime ? object.toIso8601String() : object.toJson();

final JsonBytesEncoder _encoder = JsonBytesEncoder(toJson);

/// [value] as JSON, with one encoder for all calls
Uint8List jsonBytes(Object? value) => _encoder.convert(value);
