import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/upload_temp_files.dart';
import 'package:dox_core/utils/log_buffer.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

/// a provider whose shutdown fails, with a handler that fails too,
/// so `stopIsolate` throws on purpose
class BrokenProvider extends DoxProvider {
  @override
  void setup() {}

  @override
  void shutdown() => throw StateError('provider broke');
}

class ThrowingHandler extends ExceptionHandler {
  const ThrowingHandler();

  @override
  void report(Object error, StackTrace stackTrace) {
    throw StateError('handler broke');
  }
}

class _Request implements HttpRequest {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late List<String> written;
  late void Function(String) oldWriter;

  setUp(() async {
    written = <String>[];
    oldWriter = LogBuffer.writer;
    LogBuffer.writer = written.add;
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        providers: <DoxProvider>[BrokenProvider()],
        exceptionHandler: const ThrowingHandler(),
      ),
    );
  });

  tearDown(() {
    LogBuffer.writer = oldWriter;
  });

  group('shutdown that throws |', () {
    test('stopIsolate still writes the waiting lines', () async {
      LogBuffer.write('before error');
      await expectLater(Dox().stopIsolate(), throwsStateError);
      expect(written.join(), contains('before error'));
    });

    test('stopIsolate still deletes the upload temp files', () async {
      Directory folder = Directory.systemTemp.createTempSync('stop-flush-');
      addTearDown(() => folder.deleteSync(recursive: true));
      File file = File('${folder.path}/upload.tmp')..createSync();
      keepTempFile(_Request(), file);

      await expectLater(Dox().stopIsolate(), throwsStateError);
      expect(file.existsSync(), isFalse);
    });

    test('stop still writes the waiting lines', () async {
      LogBuffer.write('before stop error');
      await expectLater(Dox().stop(), throwsStateError);
      expect(written.join(), contains('before stop error'));
    });
  });
}
