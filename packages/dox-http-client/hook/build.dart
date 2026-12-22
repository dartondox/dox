// Ships the native libraries of dox_http_client as code assets: the Rust
// library, and libdox_client (BoringSSL, zlib-ng and Brotli, see
// tool/build_native.sh and .ps1) for the Dart engine.
//
// libdox_client comes from the `client_lib_path` user define, else from a
// local build in `build/native/`, else from the GitHub release, in the same
// way as 1, 2 and 3 below. With none, no asset is added: the Dart engine then
// has no https:// and no decoding, and says so.
//
// The Rust library:
// Where the library comes from, first match wins:
// 1. The `lib_path` user define: a path to a ready library (for dev).
//    In the root pubspec.yaml of the app:
//      hooks:
//        user_defines:
//          dox_http_client:
//            lib_path: /path/to/libdox_http_client.so
// 2. A local build in `native/target/release` (for dev, same OS and CPU).
// 3. The ready-built library from the GitHub release, checked with sha256.
//    The release tag is dox_http_client-v<version>.
// 4. `cargo build` from source, when cargo is installed.
// Outside the pub cache (this repo, or a path or git dependency), 4 comes
// before 3, because the source may be newer than the release.
// When none works, no asset is added. Dox then stops at start and says
// why. The build itself never fails because of this package.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';

const String _releases =
    'https://github.com/dartondox/dox-http-native/releases/download';

const int _attempts = 3;

/// Seconds to wait before the 2nd and the 3rd try.
const List<int> _waitSeconds = <int>[1, 3];

/// sha256 of each release asset (`dox_http_client-c-*`: libdox_client). The
/// release workflow (.github/workflows/release.yaml) fills it from
/// `SHA256SUMS` of the release:
/// `dart run tool/native_hashes.dart dox_http_client-v<version>`
const Map<String, String> _sha256 = <String, String>{
  'dox_http_client-linux-arm64.so':
      'cab853a865433ef8004187a76af517a19167d446e000fd051e4c0b362c5af9aa',
  'dox_http_client-linux-x64.so':
      'd1befebdaaaa2759b078828839db21e3e17bbd6a44e7ffbc73fd2e1f31d8c25f',
  'dox_http_client-macos-arm64.dylib':
      '06a5e1dcfe4ba52d0ca0e3dff825b937a7b4fa379da2da0147f27a8b78e36897',
  'dox_http_client-macos-x64.dylib':
      '2e7aee1342c02f41a89fad3b0d3383c79bd3c8d770c68a17ed1191dab410f2a9',
  'dox_http_client-windows-x64.dll':
      '689c3eea5e5ab5d2429c63f86881a3363b62cf900dde149f01c50538f355d767',
};

void main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) return;
    await _addClient(input, output);
    CodeConfig code = input.config.code;
    OS os = code.targetOS;
    Architecture arch = code.targetArchitecture;
    String fileName = os.dylibFileName('dox_http_client');
    bool host = os == OS.current && arch == Architecture.current;
    Uri native = input.packageRoot.resolve('native/');
    // From pub.dev the source matches the release, so download first. In the
    // repo, or as a path or git dependency, the source may be newer than the
    // release (eg. a new ABI), so build it with cargo first.
    bool published = input.packageRoot.pathSegments.contains('hosted');

    Uri? lib =
        _given(input) ??
        (host ? _local(native, fileName) : null) ??
        (published ? await _download(input, os, arch, fileName) : null) ??
        (host ? await _cargo(input, native, fileName, output) : null) ??
        (published ? null : await _download(input, os, arch, fileName));

    if (lib == null) {
      stderr.writeln(
        'dox_http_client: no native library for ${os.name}-${arch.name}. '
        'Install Rust (cargo) to build it from source.',
      );
      return;
    }
    output.dependencies.add(lib);
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'src/bindings.dart',
        linkMode: DynamicLoadingBundled(),
        file: lib,
      ),
    );
  });
}

/// Adds libdox_client, when there is one for the target.
Future<void> _addClient(BuildInput input, BuildOutputBuilder output) async {
  OS os = input.config.code.targetOS;
  Architecture arch = input.config.code.targetArchitecture;
  String fileName = os.dylibFileName('dox_client');
  bool host = os == OS.current && arch == Architecture.current;
  Uri local = input.packageRoot.resolve('build/native/$fileName');
  if (host) output.dependencies.add(_watch(input, local));
  Uri? lib = _given(input, 'client_lib_path');
  if (lib == null && host && File.fromUri(local).existsSync()) lib = local;
  if (lib != null) output.dependencies.add(lib);
  lib ??= await _download(input, os, arch, fileName, part: '-c');
  if (lib == null) return;
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'src/native.dart',
      linkMode: DynamicLoadingBundled(),
      file: lib,
    ),
  );
}

/// What makes the hook run again when [local] shows up: the file, else the
/// closest folder above it that exists. A missing file as a dependency would
/// run the hook on every build.
Uri _watch(BuildInput input, Uri local) {
  if (File.fromUri(local).existsSync()) return local;
  for (String dir in <String>['build/native/', 'build/']) {
    Uri uri = input.packageRoot.resolve(dir);
    if (Directory.fromUri(uri).existsSync()) return uri;
  }
  return input.packageRoot;
}

Uri? _given(BuildInput input, [String key = 'lib_path']) {
  String? path = input.userDefines[key] as String?;
  if (path == null || path.isEmpty) return null;
  File file = File(path);
  if (!file.existsSync()) {
    throw StateError('dox_http_client: $path does not exist');
  }
  return file.absolute.uri;
}

Uri? _local(Uri native, String fileName) {
  Uri lib = native.resolve('target/release/$fileName');
  return File.fromUri(lib).existsSync() ? lib : null;
}

Future<Uri?> _download(
  BuildInput input,
  OS os,
  Architecture arch,
  String fileName, {
  String part = '',
}) async {
  String ext = fileName.substring(fileName.lastIndexOf('.'));
  String asset = 'dox_http_client$part-${os.name}-${arch.name}$ext';
  String? hash = _sha256[asset];
  if (hash == null) return null; // no release for this platform (yet)

  String pubspec = File.fromUri(input.packageRoot.resolve('pubspec.yaml'))
      .readAsStringSync();
  String version = RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(pubspec)![1]!;
  File file = File.fromUri(input.outputDirectoryShared.resolve(asset));
  if (file.existsSync() && _sha(file.readAsBytesSync()) == hash) {
    return file.uri;
  }
  for (Uri url in releaseUrls(version, asset)) {
    if (await _fetch(url, asset, hash, file)) return file.uri;
  }
  return null;
}

/// The download URLs of [asset], in the order to try. The release tag is
/// `dox_http_client-v<version>`.
List<Uri> releaseUrls(String version, String asset) => <Uri>[
  Uri.parse('$_releases/dox_http_client-v$version/$asset'),
];

/// Downloads [url] into [file]. True when the bytes have the sha256 [hash].
Future<bool> _fetch(Uri url, String asset, String hash, File file) async {
  // GitHub sometimes answers 503 or 504. Try up to 3 times, with a short wait.
  for (int attempt = 1; attempt <= _attempts; attempt++) {
    if (attempt > 1) {
      await Future<void>.delayed(Duration(seconds: _waitSeconds[attempt - 2]));
    }
    String tried = '(attempt $attempt of $_attempts)';
    // a stalled download must not hang the build forever. Each try has one
    // time limit for the whole thing: connect, response head and body.
    DateTime deadline = DateTime.now().add(_tryLimit);
    HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      HttpClientRequest req = await client.getUrl(url).timeout(_left(deadline));
      HttpClientResponse res = await req.close().timeout(_left(deadline));
      if (res.statusCode != 200) {
        stderr.writeln(
          'dox_http_client: download $url: ${res.statusCode} $tried',
        );
        if (shouldRetryStatus(res.statusCode)) continue;
        return false;
      }
      List<int> bytes = <int>[
        for (List<int> chunk in await res.toList().timeout(_left(deadline)))
          ...chunk,
      ];
      if (_sha(bytes) != hash) {
        // the body may be an error page, so try again
        stderr.writeln(
          'dox_http_client: sha256 of $asset does not match $tried',
        );
        continue;
      }
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes);
      return true;
    } on Exception catch (error) {
      stderr.writeln('dox_http_client: download $url failed: $error $tried');
    } finally {
      client.close(force: true);
    }
  }
  return false;
}

/// The longest time one download try may take, from connect to the last byte.
const Duration _tryLimit = Duration(seconds: 60);

/// Time left until [deadline]. Zero or less makes the next wait time out now.
Duration _left(DateTime deadline) => deadline.difference(DateTime.now());

/// True when a new try may help: a server error (5xx) or "too many requests".
/// A 404 means the asset does not exist, so it is not tried again.
bool shouldRetryStatus(int status) => status == 429 || status >= 500;

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

Future<Uri?> _cargo(
  BuildInput input,
  Uri native,
  String fileName,
  BuildOutputBuilder output,
) async {
  String home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
  String cargo = 'cargo';
  File inHome = File('$home/.cargo/bin/cargo');
  if (home.isNotEmpty && inHome.existsSync()) cargo = inHome.path;

  Uri target = input.outputDirectoryShared.resolve('cargo/');
  try {
    ProcessResult result = await Process.run(cargo, <String>[
      'build',
      '--release',
      '--manifest-path',
      File.fromUri(native.resolve('Cargo.toml')).path,
      '--target-dir',
      Directory.fromUri(target).path,
    ]);
    if (result.exitCode != 0) {
      stderr.writeln('dox_http_client: cargo build failed\n${result.stderr}');
      return null;
    }
  } on ProcessException {
    return null; // no cargo
  }
  // every Rust file, so a change in any of them builds the library again
  output.dependencies.add(native.resolve('Cargo.toml'));
  output.dependencies.add(native.resolve('Cargo.lock'));
  for (FileSystemEntity file in Directory.fromUri(
    native.resolve('src/'),
  ).listSync(recursive: true)) {
    if (file is File && file.path.endsWith('.rs')) {
      output.dependencies.add(file.uri);
    }
  }
  Uri lib = target.resolve('release/$fileName');
  return File.fromUri(lib).existsSync() ? lib : null;
}
