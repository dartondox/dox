import 'package:test/test.dart';

import 'sdk/expect.dart';
import 'sdk/tests/ascii.dart' as ascii;
import 'sdk/tests/base64.dart' as base64;
import 'sdk/tests/chunked_conversion1.dart' as chunked_conversion1;
import 'sdk/tests/chunked_conversion2.dart' as chunked_conversion2;
import 'sdk/tests/chunked_conversion_json_decode1.dart'
    as chunked_conversion_json_decode1;
import 'sdk/tests/chunked_conversion_json_encode1.dart'
    as chunked_conversion_json_encode1;
import 'sdk/tests/chunked_conversion_utf82.dart' as chunked_conversion_utf82;
import 'sdk/tests/chunked_conversion_utf83.dart' as chunked_conversion_utf83;
import 'sdk/tests/chunked_conversion_utf84.dart' as chunked_conversion_utf84;
import 'sdk/tests/chunked_conversion_utf85.dart' as chunked_conversion_utf85;
import 'sdk/tests/chunked_conversion_utf86.dart' as chunked_conversion_utf86;
import 'sdk/tests/chunked_conversion_utf87.dart' as chunked_conversion_utf87;
import 'sdk/tests/chunked_conversion_utf88.dart' as chunked_conversion_utf88;
import 'sdk/tests/chunked_conversion_utf89.dart' as chunked_conversion_utf89;
import 'sdk/tests/chunked_conversion_utf8.dart' as chunked_conversion_utf8;
import 'sdk/tests/close.dart' as close;
import 'sdk/tests/codec1.dart' as codec1;
import 'sdk/tests/codec2.dart' as codec2;
import 'sdk/tests/encoding.dart' as encoding;
import 'sdk/tests/html_escape.dart' as html_escape;
import 'sdk/tests/json_chunk.dart' as json_chunk;
import 'sdk/tests/json_lib.dart' as json_lib;
import 'sdk/tests/json_pretty.dart' as json_pretty;
import 'sdk/tests/json.dart' as json;
import 'sdk/tests/json_toEncodable_reviver.dart' as json_toencodable_reviver;
import 'sdk/tests/json_utf8_chunk.dart' as json_utf8_chunk;
import 'sdk/tests/json_utf8.dart' as json_utf8;
import 'sdk/tests/json_util.dart' as json_util;
import 'sdk/tests/latin1.dart' as latin1;
import 'sdk/tests/line_splitter_performance.dart' as line_splitter_performance;
import 'sdk/tests/line_splitter.dart' as line_splitter;
import 'sdk/tests/negative_utf8_codeunit.dart' as negative_utf8_codeunit;
import 'sdk/tests/streamed_conversion_json_decode1.dart'
    as streamed_conversion_json_decode1;
import 'sdk/tests/streamed_conversion_json_encode1.dart'
    as streamed_conversion_json_encode1;
import 'sdk/tests/streamed_conversion_json_utf8_decode.dart'
    as streamed_conversion_json_utf8_decode;
import 'sdk/tests/streamed_conversion_json_utf8_encode.dart'
    as streamed_conversion_json_utf8_encode;
import 'sdk/tests/streamed_conversion_utf8_decode.dart'
    as streamed_conversion_utf8_decode;
import 'sdk/tests/streamed_conversion_utf8_encode.dart'
    as streamed_conversion_utf8_encode;
import 'sdk/tests/utf82.dart' as utf82;
import 'sdk/tests/utf83.dart' as utf83;
import 'sdk/tests/utf84.dart' as utf84;
import 'sdk/tests/utf85.dart' as utf85;
import 'sdk/tests/utf8_decode_regression_180942.dart'
    as utf8_decode_regression_180942;
import 'sdk/tests/utf8_encode.dart' as utf8_encode;
import 'sdk/tests/utf8.dart' as utf8;

/// All tests of `dart:convert` in the Dart SDK (`tests/lib/convert`), with
/// the import of `package:dox_convert/dox_convert.dart`.
void main() {
  group('the tests of dart:convert |', () {
    sdkTest('ascii_test', ascii.main);
    sdkTest('base64_test', base64.main);
    sdkTest('chunked_conversion1_test', chunked_conversion1.main);
    sdkTest('chunked_conversion2_test', chunked_conversion2.main);
    sdkTest(
      'chunked_conversion_json_decode1_test',
      chunked_conversion_json_decode1.main,
    );
    sdkTest(
      'chunked_conversion_json_encode1_test',
      chunked_conversion_json_encode1.main,
    );
    sdkTest('chunked_conversion_utf82_test', chunked_conversion_utf82.main);
    sdkTest('chunked_conversion_utf83_test', chunked_conversion_utf83.main);
    sdkTest('chunked_conversion_utf84_test', chunked_conversion_utf84.main);
    sdkTest('chunked_conversion_utf85_test', chunked_conversion_utf85.main);
    sdkTest('chunked_conversion_utf86_test', chunked_conversion_utf86.main);
    sdkTest('chunked_conversion_utf87_test', chunked_conversion_utf87.main);
    sdkTest('chunked_conversion_utf88_test', chunked_conversion_utf88.main);
    sdkTest('chunked_conversion_utf89_test', chunked_conversion_utf89.main);
    sdkTest('chunked_conversion_utf8_test', chunked_conversion_utf8.main);
    sdkTest('close_test', close.main);
    sdkTest('codec1_test', codec1.main);
    sdkTest('codec2_test', codec2.main);
    sdkTest('encoding_test', encoding.main);
    sdkTest('html_escape_test', html_escape.main);
    sdkTest('json_chunk_test', json_chunk.main);
    sdkTest('json_lib_test', json_lib.main);
    sdkTest('json_pretty_test', json_pretty.main);
    sdkTest('json_test', json.main);
    sdkTest('json_toEncodable_reviver_test', json_toencodable_reviver.main);
    sdkTest('json_utf8_chunk_test', json_utf8_chunk.main);
    sdkTest('json_utf8_test', json_utf8.main);
    sdkTest('json_util_test', json_util.main);
    sdkTest('latin1_test', latin1.main);
    sdkTest('line_splitter_performance_test', line_splitter_performance.main);
    sdkTest('line_splitter_test', line_splitter.main);
    sdkTest('negative_utf8_codeunit_test', negative_utf8_codeunit.main);
    sdkTest(
      'streamed_conversion_json_decode1_test',
      streamed_conversion_json_decode1.main,
    );
    sdkTest(
      'streamed_conversion_json_encode1_test',
      streamed_conversion_json_encode1.main,
    );
    sdkTest(
      'streamed_conversion_json_utf8_decode_test',
      streamed_conversion_json_utf8_decode.main,
    );
    sdkTest(
      'streamed_conversion_json_utf8_encode_test',
      streamed_conversion_json_utf8_encode.main,
    );
    sdkTest(
      'streamed_conversion_utf8_decode_test',
      streamed_conversion_utf8_decode.main,
    );
    sdkTest(
      'streamed_conversion_utf8_encode_test',
      streamed_conversion_utf8_encode.main,
    );
    sdkTest('utf82_test', utf82.main);
    sdkTest('utf83_test', utf83.main);
    sdkTest('utf84_test', utf84.main);
    sdkTest('utf85_test', utf85.main);
    sdkTest(
      'utf8_decode_regression_180942_test',
      utf8_decode_regression_180942.main,
    );
    sdkTest('utf8_encode_test', utf8_encode.main);
    sdkTest('utf8_test', utf8.main);
  });
}

void sdkTest(String name, Function main) {
  test(name, () async {
    if (main is void Function()) {
      main();
    } else {
      (main as void Function(List<String>))(<String>[]);
    }
    await asyncDone();
  });
}
