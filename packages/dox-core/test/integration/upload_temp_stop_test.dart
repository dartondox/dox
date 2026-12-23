import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/form_data_visitor.dart';
import 'package:dox_core/http/request/upload_temp_files.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';
import 'requirements/config/app.dart';

/// the system temp folder of this test file, as in upload_temp_files_test
final class _OwnTemp extends IOOverrides {
  _OwnTemp(this.folder);

  final Directory folder;

  @override
  Directory getSystemTempDirectory() => folder;
}

const String boundary = 'dox-boundary';
const int fileCount = 6;
const String uuidName = 'dox-upload-8371ef51-03f6-42b3-9ae7-5e74790199d4.tmp';

/// a multipart body with [fileCount] files that each go to a temp file
Uint8List body() {
  List<int> out = <int>[];
  for (int i = 0; i < fileCount; i++) {
    out.addAll(
      '--$boundary\r\n'
              'Content-Disposition: form-data; name="f$i"; filename="$i.bin"'
              '\r\n\r\n'
          .codeUnits,
    );
    out.addAll(List<int>.filled(multipartMemoryLimit + 100, 65));
    out.addAll('\r\n'.codeUnits);
  }
  out.addAll('--$boundary--\r\n'.codeUnits);
  return Uint8List.fromList(out);
}

void main() {
  late Directory temp;
  late DoxHttpClient client;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('upload-temp-stop-');
    IOOverrides.global = _OwnTemp(temp);
    client = DoxHttpClient();
  });

  tearDown(() {
    client.close();
    IOOverrides.global = null;
    temp.deleteSync(recursive: true);
  });

  Future<void> start() async {
    // only a test that starts a server stops one: `stop` needs a config
    addTearDown(Dox().stop);
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        shutdownTimeout: const Duration(milliseconds: 200),
        cache: config.cache,
      ),
    );
  }

  Future<DoxHttpClientResponse> upload(String path) {
    return client.post(
      Uri.parse('http://localhost:${Dox().server.httpServer.port}$path'),
      headers: <String, String>{
        'content-type': 'multipart/form-data; boundary=$boundary',
      },
      bodyBytes: body(),
    );
  }

  int files() => temp.listSync().length;

  group('Upload temp files at a stop |', () {
    test('a normal request releases its files with no stop', () async {
      int inHandler = 0;
      Route.post('/stop/normal', (DoxRequest req) {
        inHandler = files();
        return 'ok';
      });
      await start();
      expect((await upload('/stop/normal')).statusCode, 200);
      expect(inHandler, fileCount);
      for (int i = 0; i < 100 && files() > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(files(), 0);
    });

    test('a handler that still runs at the stop', () async {
      Completer<void> running = Completer<void>();
      Completer<void> end = Completer<void>();
      addTearDown(end.complete);
      Route.post('/stop/busy', (DoxRequest req) async {
        running.complete();
        await end.future;
        return 'ok';
      });
      await start();
      upload('/stop/busy').ignore();
      await running.future;
      expect(files(), fileCount);
      await Dox().stop();
      expect(files(), 0);
    });

    test('AfterResponse work that still runs at the stop', () async {
      AfterResponse.enable();
      addTearDown(AfterResponse.disable);
      Completer<void> end = Completer<void>();
      addTearDown(end.complete);
      Route.post('/stop/after', (DoxRequest req) {
        AfterResponse.run(() => end.future);
        return 'ok';
      });
      await start();
      expect((await upload('/stop/after')).statusCode, 200);
      expect(files(), fileCount);
      await Dox().stop();
      expect(files(), 0);
    });

    test('a late handler after a 503', () async {
      Completer<void> end = Completer<void>();
      addTearDown(end.complete);
      Route.post('/stop/late', (DoxRequest req) async {
        await end.future;
        return 'late';
      }).timeout(const Duration(milliseconds: 100));
      await start();
      expect((await upload('/stop/late')).statusCode, 503);
      expect(files(), fileCount);
      await Dox().stop();
      expect(files(), 0);
    });
  });

  group('Old upload temp files |', () {
    File make(String name, {int hoursOld = 48}) {
      return File('${temp.path}/$name')
        ..writeAsStringSync('x')
        ..setLastModifiedSync(
          DateTime.now().subtract(Duration(hours: hoursOld)),
        );
    }

    test('a start deletes an old file', () async {
      File old = make(uuidName);
      await start();
      for (int i = 0; i < 100 && old.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(old.existsSync(), isFalse);
    });

    test('the sweep deletes only old files with the exact name', () async {
      String other = uuidName.replaceFirst('8371ef51', '00000000');
      File old = make(uuidName);
      List<File> kept = <File>[
        make(other, hoursOld: 23),
        make('dox-upload-notes.tmp'),
        make('$uuidName.bak'),
        make('my-$uuidName'),
        make(uuidName.replaceFirst('.tmp', '.txt')),
        make('target'),
      ];
      Directory folder = Directory(
        '${temp.path}/${uuidName.replaceFirst('8371ef51', '11111111')}',
      )..createSync();
      Link link = Link(
        '${temp.path}/${uuidName.replaceFirst('8371ef51', '22222222')}',
      )..createSync(kept.last.path);

      await sweepOldTempFiles();

      expect(old.existsSync(), isFalse);
      for (File file in kept) {
        expect(file.existsSync(), isTrue, reason: file.path);
      }
      expect(folder.existsSync(), isTrue);
      expect(link.existsSync(), isTrue);
    }, testOn: '!windows');

    test('the sweep gives no error with no folder', () async {
      IOOverrides.global = _OwnTemp(Directory('${temp.path}/none'));
      await sweepOldTempFiles();
      IOOverrides.global = _OwnTemp(temp);
    });
  });
}
