// Ships libdox_client (zlib-ng and Brotli, see tool/build_native.sh, and
// tool/build_native.ps1 on Windows) as a code asset, for gzip and Brotli
// bodies. The library for `https://` comes from the hook of dox_io.
//
// Where the library comes from, first match wins:
// 1. The `lib_path` user define (for dev). In the root pubspec.yaml:
//      hooks:
//        user_defines:
//          dox_http_client:
//            lib_path: /path/to/libdox_client.so
// 2. A local build in `build/native/` of this package (same OS and CPU).
//    The hook runs again when it shows up or changes.
// 3. The ready-built library from the GitHub release, checked with sha256.
// With none, no asset is added: the client then asks for no coded bodies, and
// one that comes anyway fails with an error that says so.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';

const String _releases = 'https://github.com/dartondox/dox/releases/download';

const int _attempts = 3;

/// Seconds to wait before the 2nd and the 3rd try.
const List<int> _waitSeconds = <int>[1, 3];

/// sha256 of each release asset. The Release workflow
/// (.github/workflows/publish.yaml) fills it from `SHA256SUMS` of the
/// release. With no hash for a platform, the hook downloads nothing for it.
const Map<String, String> _sha256 = <String, String>{
  'dox_http_client-linux-arm64.so':
      '0e7788448cd55e8983408a9932f280608e15b9981959c55dfbbe6903d6783a1e',
  'dox_http_client-linux-x64.so':
      'fdc38d88436e031a013132e5dd07b31b5668d7093638a81d458db54792c85c88',
  'dox_http_client-macos-arm64.dylib':
      'c3082b0c7ff3eceb277a0a09a9ed73d52d6ebe4c154c10a92d8f2dae2f1e473a',
  'dox_http_client-macos-x64.dylib':
      '0fe0259b4bd9cdd9b35fdb0297b076944473257e00bbeb55d805cb4bbdb8061b',
  'dox_http_client-windows-x64.dll':
      'ec3151a813f3fdb2084c345c332a5a1d30e29c13b92e1921dc63fac1aeee31a9',
};

void main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) return;
    OS os = input.config.code.targetOS;
    Architecture arch = input.config.code.targetArchitecture;
    String fileName = os.dylibFileName('dox_client');
    bool host = os == OS.current && arch == Architecture.current;
    Uri local = input.packageRoot.resolve('build/native/$fileName');
    if (host) output.dependencies.add(_watch(input, local));
    Uri? lib = _given(input);
    if (lib == null && host && File.fromUri(local).existsSync()) lib = local;
    if (lib != null) output.dependencies.add(lib);
    lib ??= await _download(input, output, os, arch, fileName);
    if (lib == null) return;
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'src/native.dart',
        linkMode: DynamicLoadingBundled(),
        file: lib,
      ),
    );
  });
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

Uri? _given(BuildInput input) {
  String? path = input.userDefines['lib_path'] as String?;
  if (path == null || path.isEmpty) return null;
  File file = File(path);
  if (!file.existsSync()) {
    throw StateError('dox_http_client: $path does not exist');
  }
  return file.absolute.uri;
}

Future<Uri?> _download(
  BuildInput input,
  BuildOutputBuilder output,
  OS os,
  Architecture arch,
  String fileName,
) async {
  String ext = fileName.substring(fileName.lastIndexOf('.'));
  String asset = 'dox_http_client-${os.name}-${arch.name}$ext';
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
  Uri url = releaseUrl(version, asset);
  if (await _fetch(url, asset, hash, file)) return file.uri;
  // The missing file as a dependency runs the hook again on the next build.
  // Else the build would keep the result with no library.
  output.dependencies.add(file.uri);
  stderr.writeln(
    'dox_http_client: no native library for ${os.name}-${arch.name} ($url). '
    'gzip and Brotli do not work. Build it with tool/build_native.sh '
    '(Windows: tool/build_native.ps1), or set lib_path.',
  );
  return null;
}

/// The download URL of [asset]: the release of the tag
/// `dox_http_client-v<version>`.
Uri releaseUrl(String version, String asset) =>
    Uri.parse('$_releases/dox_http_client-v$version/$asset');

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
      // a rename: another hook process never reads a half-written file
      File tmp = File('${file.path}.$pid.tmp');
      tmp.writeAsBytesSync(bytes);
      tmp.renameSync(file.path);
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
