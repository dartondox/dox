import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/app.dart';

/// On macOS with `dart run`, the first use of the library of dox_convert
/// takes approximately 300 ms: that must not be in the first request.
void main() {
  test('the start opens the library of dox_convert', () async {
    expect(DoxUtf8.isLoaded, isFalse);
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
      ),
    );
    expect(DoxUtf8.isLoaded, isTrue);
    await Dox().server.close();
  });
}
