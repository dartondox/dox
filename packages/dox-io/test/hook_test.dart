import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../hook/build.dart';

/// a stand-in for the GitHub release: `/lib` gives [body], else 404
late HttpServer release;
final List<int> body = List<int>.generate(1000, _byte);
late Directory dir;

int _byte(int i) => i % 251;

Future<void> _serve(HttpRequest req) async {
  if (req.uri.path == '/lib') {
    req.response.add(body);
  } else {
    req.response.statusCode = 404;
  }
  await req.response.close();
}

Uri _url(String path) => Uri.parse('http://127.0.0.1:${release.port}$path');

void main() {
  setUp(() async {
    release = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    release.listen(_serve);
    dir = Directory.systemTemp.createTempSync('dox_hook_');
  });

  tearDown(() async {
    await release.close(force: true);
    dir.deleteSync(recursive: true);
  });

  test('the right sha256: the file is written', () async {
    File file = File('${dir.path}/lib');
    String hash = sha256.convert(body).toString();
    expect(await fetchAsset(_url('/lib'), 'lib', hash, file), isTrue);
    expect(file.readAsBytesSync(), body);
  });

  test('another sha256: the build fails and no file is written', () async {
    File file = File('${dir.path}/lib');
    await expectLater(
      fetchAsset(_url('/lib'), 'lib', '0' * 64, file),
      throwsA(isA<StateError>()),
    );
    expect(file.existsSync(), isFalse);
  });

  test('a missing asset: false, no file', () async {
    File file = File('${dir.path}/lib');
    expect(await fetchAsset(_url('/none'), 'lib', '0' * 64, file), isFalse);
    expect(file.existsSync(), isFalse);
  });

  test('the release URL', () {
    expect(
      releaseUrl('1.2.3', 'dox_io-linux-x64.so').toString(),
      'https://github.com/dartondox/dox/releases/download/'
      'dox_io-v1.2.3/dox_io-linux-x64.so',
    );
  });

  test('THIRD_PARTY_NOTICES has the licenses of the sources', () {
    ProcessResult check = Process.runSync(Platform.resolvedExecutable, <String>[
      'tool/third_party_notices.dart',
      '--check',
    ]);
    expect(check.exitCode, 0, reason: '${check.stderr}');
  }, testOn: '!windows');
}
