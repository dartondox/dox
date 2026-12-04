// Ships libdox_tls.so (BoringSSL, see tool/build_tls.sh) as a code asset,
// for the TLS of DartHttpServer: Linux (.so) and macOS (.dylib).
//
// Where the library comes from, first match wins:
// 1. The `lib_path` user define (for dev). In the root pubspec.yaml:
//      hooks:
//        user_defines:
//          dox_http_server:
//            lib_path: /path/to/libdox_tls.so
// 2. A local build in `build/tls/` of this package (tool/build_tls.sh).
// With none, no asset is added: a server with tls throws a TlsException
// at bind. A server without tls needs no library.
// ponytail: the GitHub release download (with sha256) comes with release CI.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) return;
    OS os = input.config.code.targetOS;
    if (os != OS.linux && os != OS.macOS) return;
    Uri? lib = _given(input) ?? _local(input);
    if (lib == null) return;
    output.dependencies.add(lib);
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'src/tls.dart',
        linkMode: DynamicLoadingBundled(),
        file: lib,
      ),
    );
  });
}

Uri? _given(BuildInput input) {
  String? path = input.userDefines['lib_path'] as String?;
  if (path == null || path.isEmpty) return null;
  File file = File(path);
  if (!file.existsSync()) {
    throw StateError('dox_http_server: $path does not exist');
  }
  return file.absolute.uri;
}

Uri? _local(BuildInput input) {
  String file = input.config.code.targetOS == OS.macOS
      ? 'libdox_tls.dylib'
      : 'libdox_tls.so';
  Uri lib = input.packageRoot.resolve('build/tls/$file');
  return File.fromUri(lib).existsSync() ? lib : null;
}
