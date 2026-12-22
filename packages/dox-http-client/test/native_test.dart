import 'dart:ffi';
import 'dart:io';

import 'package:dox_http_client/src/native.dart';
import 'package:test/test.dart';

/// A local build, see tool/build_native.sh.
final String library = Platform.isWindows
    ? 'build/native/dox_client.dll'
    : 'build/native/libdox_client.${Platform.isMacOS ? 'dylib' : 'so'}';

/// The Rust engine works without the library.
final bool _needed = hasNative || Platform.environment['DOX_ENGINE'] == 'dart';

void main() {
  test('the library is there, with all root certificates', () {
    expect(hasNative, isTrue);
    String roots = File('tool/native/roots.inc').readAsStringSync();
    expect(nativeRootCount(), '\n{"'.allMatches(roots).length);
  }, skip: _needed ? false : 'no build of the library');

  test('no name of BoringSSL, zlib-ng or Brotli is exported', () {
    // The VM has its own BoringSSL, and an app can have one more: a name that
    // is not exported can not be taken for theirs.
    DynamicLibrary lib = DynamicLibrary.open(File(library).absolute.path);
    expect(lib.providesSymbol('doxc_version'), isTrue);
    for (String name in <String>[
      'SSL_new',
      'SSL_CTX_new',
      'X509_verify_cert',
      'ERR_clear_error',
      'zng_inflate',
      'BrotliDecoderCreateInstance',
    ]) {
      expect(lib.providesSymbol(name), isFalse, reason: name);
    }
  }, skip: File(library).existsSync() ? false : 'no local build');

  test('without the library, only plain http works', () async {
    // a kernel file has no code assets
    Directory dir = Directory.systemTemp.createTempSync('dox_client_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    String kernel = '${dir.path}/no_native.dill';
    ProcessResult made = await Process.run(
      Platform.resolvedExecutable,
      <String>['compile', 'kernel', '-o', kernel, 'test/_no_native.dart'],
    );
    expect(made.exitCode, 0, reason: '${made.stderr}');
    ProcessResult result = await Process.run(
      Platform.resolvedExecutable,
      <String>[kernel],
      environment: <String, String>{'DOX_ENGINE': 'dart'},
    );
    expect(result.stdout, 'ok', reason: '${result.stderr}');
  }, timeout: const Timeout(Duration(seconds: 90)));
}
