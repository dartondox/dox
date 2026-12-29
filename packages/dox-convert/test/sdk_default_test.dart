// The switches `-Ddox.convert.default=true` and `DOX_CONVERT_DEFAULT=true`.
// Run this file three ways:
//
//   dart test test/sdk_default_test.dart
//   DOX_CONVERT_DEFAULT=true dart test test/sdk_default_test.dart
//   dart run -Ddox.convert.default=true test/sdk_default_test.dart
//
// `dart test` does not give a `-D` value to the test, so the last run is a
// `dart run` of this file.
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_convert/dox_convert.dart';
import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/json_reader.dart';
import 'package:dox_convert/src/native_text.dart';
import 'package:dox_convert/src/sdk_default.dart';
import 'package:test/test.dart';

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

  // The reader of this package uses one `String` for a key that comes two
  // times. The SDK makes a new one each time.
  test('the keys of a decoded value show which code runs', () {
    bool sameKeys(Object? value) {
      List<Object?> rows = value! as List<Object?>;
      String first = (rows[0]! as Map<String, Object?>).keys.first;
      String second = (rows[1]! as Map<String, Object?>).keys.first;
      return identical(first, second);
    }

    String text = '[{"a long key name":1},{"a long key name":2}]';
    Uint8List bytes = Uint8List.fromList(text.codeUnits);
    expect(sameKeys(jsonDecode(text)), !sdkDefault);
    expect(sameKeys(const JsonDecoder().convert(text)), !sdkDefault);
    expect(sameKeys(json.fuse(utf8).decode(bytes)), !sdkDefault);
    expect(
      sameKeys(utf8.decoder.fuse(json.decoder).convert(bytes)),
      !sdkDefault,
    );
    expect(sameKeys(JsonReader.decode(bytes)), !sdkDefault);
    expect(
      sameKeys(JsonReader.decodeBody(bytes, maxDepth: 64).$1),
      !sdkDefault,
    );
  });

  // The UTF-8 code of this package asks the native functions for a long
  // text. The SDK does not.
  test('the calls of the native functions show which UTF-8 code runs', () {
    int calls = 0;
    int no(int from, int length, int to) {
      calls++;
      return 0;
    }

    DoxUtf8.native = TextCodec(
      utf16ToUtf8: no,
      utf8ToUtf16: no,
      utf8ToLatin1: no,
      isAscii: (Uint8List bytes) {
        calls++;
        return bytes.every((int byte) => byte < 0x80);
      },
    );
    addTearDown(() => DoxUtf8.native = null);

    void check(void Function() run) {
      calls = 0;
      run();
      expect(calls, sdkDefault ? 0 : greaterThan(0));
    }

    String ascii = 'x' * 300;
    String wide = 'é' * 300;
    Uint8List asciiBytes = Uint8List.fromList(ascii.codeUnits);
    check(() => expect(utf8.decode(asciiBytes), ascii));
    check(() => expect(const Utf8Decoder().convert(asciiBytes), ascii));
    check(() => expect(DoxUtf8.decode(asciiBytes), ascii));
    check(() => expect(utf8.decode(utf8.encode(wide)), wide));
    check(() => expect(const Utf8Encoder().convert(wide).length, 600));
    check(() => expect(DoxUtf8.encode(wide).length, 600));
  });

  // So the usual `dart test` run (and CI) also tests the switch.
  test(
    'this file passes with DOX_CONVERT_DEFAULT=true',
    () async {
      ProcessResult result = await Process.run(
        Platform.resolvedExecutable,
        <String>['run', 'test/sdk_default_test.dart'],
        // no colour codes in the text that this test reads
        environment: <String, String>{
          'DOX_CONVERT_DEFAULT': 'true',
          'NO_COLOR': '1',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(result.stdout, contains('+4 ~1: All other tests passed!'));
    },
    skip: sdkDefault ? 'the switch is on' : null,
    timeout: const Timeout(Duration(minutes: 3)),
  );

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
