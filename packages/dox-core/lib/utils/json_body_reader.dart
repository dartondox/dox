import 'dart:typed_data';

import 'package:dox_convert/json_reader.dart';
import 'package:dox_validation/dox_validation.dart';

export 'package:dox_convert/json_reader.dart' show JsonKeys;

/// Makes a DTO from the bytes of a JSON body, with no `Map` in between.
/// dox_builder writes it for a `@Dto`. Do not call it in an app.
abstract interface class JsonObjectReader {
  /// Reads one object. [reader] is after its `{`. Gives null when a rule
  /// failed: the issue is in [state].
  Object? readObject(JsonBodyReader reader, DtoState state);
}

/// The [JsonReader] for the code of a `@Dto`, which dox_builder makes.
/// Do not use it in an app: use `JSON.parse()`.
final class JsonBodyReader extends JsonReader {
  JsonBodyReader(super.body, {super.maxDepth});

  /// See [JsonReader.parse].
  static Object? parse(Uint8List body) => JsonReader.parse(body);

  /// Reads the body as the DTO of [dto].
  Object? read(JsonObjectReader dto, DtoState state) {
    try {
      if (!startObject()) giveUp();
      return dto.readObject(this, state);
    } finally {
      release();
    }
  }

  /// Reads the object of a nested DTO, after [startObject] or [enter].
  @pragma('vm:prefer-inline')
  Object object(DtoSchema<Object> schema, DtoState state) {
    // a DTO of a package that an older dox_builder made can not do it
    if (schema is! JsonObjectReader) giveUp();
    return (schema as JsonObjectReader).readObject(this, state) ?? giveUp();
  }
}
