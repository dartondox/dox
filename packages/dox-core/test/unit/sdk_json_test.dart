import 'dart:convert' as sdk;
import 'dart:typed_data';

import 'package:dox_core/utils/json_bytes_encoder.dart';
import 'package:test/test.dart';

import '../sdk_json/convert.dart';
import '../sdk_json/sdk/chunked_conversion_json_decode1.dart' as decode1;
import '../sdk_json/sdk/chunked_conversion_json_encode1.dart' as encode1;
import '../sdk_json/sdk/json.dart' as json;
import '../sdk_json/sdk/json_chunk.dart' as json_chunk;
import '../sdk_json/sdk/json_lib.dart' as json_lib;
import '../sdk_json/sdk/json_toencodable_reviver.dart' as reviver;
import '../sdk_json/sdk/json_unicode.dart' as unicode;
import '../sdk_json/sdk/json_utf8.dart' as json_utf8;
import '../sdk_json/sdk/json_utf8_chunk.dart' as json_utf8_chunk;
import '../sdk_json/sdk/json_util.dart' as json_util;

/// The JSON tests of the Dart SDK (`tests/lib/convert`), with the JSON reader
/// and the JSON encoder of Dox, see `sdk_json/convert.dart`.
///
/// Not here: `json_pretty_test` (Dox writes no indent) and the 4
/// `streamed_conversion_json` tests (they send the values of `decode1` and
/// `encode1` through a `Stream`, and Dox has none here).
void main() {
  group('the JSON tests of the Dart SDK |', () {
    setUp(() {
      Counts.read = Counts.dto = Counts.parsed = Counts.written = 0;
    });

    test('json_test', () {
      json.main();
      expect(Counts.read, greaterThan(5000));
      expect(Counts.dto, greaterThan(5000));
      expect(Counts.parsed, greaterThan(5000));
    });

    test('json_lib_test', () {
      json_lib.main();
      expect(Counts.read, greaterThan(20));
      expect(Counts.written, greaterThan(20));
    });

    test('json_util_test', () {
      json_util.main();
      expect(Counts.read, greaterThan(50));
      expect(Counts.written, greaterThan(30));
    });

    test('json_utf8_test', json_utf8.main);

    test('json_chunk_test', json_chunk.main);

    test('json_utf8_chunk_test', json_utf8_chunk.main);

    test('json_toEncodable_reviver_test', () {
      reviver.main();
      expect(Counts.written, greaterThan(2));
    });

    test('chunked_conversion_json_decode1_test', () {
      decode1.main();
      expect(Counts.read, greaterThan(200));
    });

    test('chunked_conversion_json_encode1_test', () {
      encode1.main();
      expect(Counts.written, 2 * encode1.TESTS.length);
    });

    test('json_unicode_tests, both ways', () {
      JsonBytesEncoder encoder = JsonBytesEncoder((dynamic object) => object);
      for (dynamic one in unicode.JSON_UNICODE_TESTS) {
        Uint8List bytes = Uint8List.fromList(one[0] as List<int>);
        expect(OwnReader.decode(bytes), one[1]);
        expect(encoder.convert(one[1]), sdk.JsonUtf8Encoder().convert(one[1]));
      }
      expect(Counts.read, unicode.JSON_UNICODE_TESTS.length);
    });
  });
}
