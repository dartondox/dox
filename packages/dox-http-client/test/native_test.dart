import 'dart:ffi';
import 'dart:io';

import 'package:dox_http_client/src/native.dart';
import 'package:dox_io/tls.dart';
import 'package:test/test.dart';

/// A local build, see tool/build_native.sh.
final String library = Platform.isWindows
    ? 'build/native/dox_client.dll'
    : 'build/native/libdox_client.${Platform.isMacOS ? 'dylib' : 'so'}';

void main() {
  test('the libraries are there', () {
    expect(hasNative, isTrue);
    expect(Tls.hasLibrary, isTrue);
  });

  test('no name of zlib-ng or Brotli is exported', () {
    // The VM has its own zlib, and an app can have one more: a name that is
    // not exported can not be taken for theirs.
    DynamicLibrary lib = DynamicLibrary.open(File(library).absolute.path);
    expect(lib.providesSymbol('doxc_version'), isTrue);
    for (String name in <String>[
      'inflate',
      'zng_inflate',
      'BrotliDecoderCreateInstance',
    ]) {
      expect(lib.providesSymbol(name), isFalse, reason: name);
    }
  }, skip: File(library).existsSync() ? false : 'no local build');

  test('without the libraries, only plain http works', () async {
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
    );
    expect(result.stdout, 'ok', reason: '${result.stderr}');
  }, timeout: const Timeout(Duration(seconds: 90)));
}
