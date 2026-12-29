// The switch `-Ddox.convert.default=true`. Run this file both ways:
//
//   dart test test/sdk_default_test.dart
//   dart run -Ddox.convert.default=true test/sdk_default_test.dart
//
// `dart test` does not give a `-D` value to the test, so the second run is
// a `dart run` of this file.
import 'dart:typed_data';

import 'package:dox_convert/dox_convert.dart';
import 'package:dox_convert/json_reader.dart';
import 'package:test/test.dart';

const bool sdkDefault = bool.fromEnvironment('dox.convert.default');

void main() {
  Object? deep() {
    Object? value = 1;
    for (int i = 0; i < 100000; i++) {
      value = <Object?>[value];
    }
    return value;
  }

  // The one result that is not the same: the SDK has no error of its own
  // for a value that is too deep. So it shows which code ran.
  Matcher tooDeep = sdkDefault
      ? throwsA(isA<StackOverflowError>())
      : throwsA(isA<JsonUnsupportedObjectError>());

  test('a value that is too deep shows which code runs', () {
    expect(() => jsonEncode(deep()), tooDeep);
    expect(() => json.fuse(utf8).encode(deep()), tooDeep);
    expect(() => JsonUtf8Encoder().convert(deep()), tooDeep);
  });

  test('the results are the same with and without the switch', () {
    Map<String, Object?> value = <String, Object?>{
      'name': 'Dox ဒေါက်စ် 😀',
      'price': 12.5,
      'ids': <int>[1, 9007199254740993],
      'ok': true,
      'none': null,
    };
    String text = jsonEncode(value);
    expect(
      text,
      '{"name":"Dox ဒေါက်စ် 😀","price":12.5,'
      '"ids":[1,9007199254740993],"ok":true,"none":null}',
    );
    expect(jsonDecode(text), value);

    Uint8List bytes = utf8.encode(text);
    expect(utf8.decode(bytes), text);
    expect(json.fuse(utf8).encode(value), bytes);
    expect(json.fuse(utf8).decode(bytes), value);
    expect(JsonReader.decode(bytes), value);
    expect(() => jsonDecode('{"a":'), throwsFormatException);
    expect(() => utf8.decode(<int>[0xff, 0x41]), throwsFormatException);
  });
}
