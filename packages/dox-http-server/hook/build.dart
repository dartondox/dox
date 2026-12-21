// Ships libdox_tls (BoringSSL, libdeflate and simdutf, see
// tool/build_tls.sh, and tool/build_tls.ps1 on Windows) as a code asset, for
// the TLS, the gzip and the text of DoxHttpServer: Linux (.so), macOS (.dylib) and Windows (.dll).
//
// Where the library comes from, first match wins:
// 1. The `lib_path` user define (for dev). In the root pubspec.yaml:
//      hooks:
//        user_defines:
//          dox_http_server:
//            lib_path: /path/to/libdox_tls.so
// 2. A local build in `build/tls/` of this package (tool/build_tls.sh or
//    tool/build_tls.ps1, same OS and CPU). The hook runs again when it
//    shows up or changes.
// 3. The ready-built library from the GitHub release, checked with sha256.
//    A file with another sha256 is never used: the build fails.
// With none, no asset is added: a server with tls throws a TlsException
// at bind, and gzip uses a system libdeflate, zlib or dart:io. A server
// without tls needs no library.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';

const String _releases = 'https://github.com/dartondox/dox/releases/download';

const int _attempts = 3;

/// Seconds to wait before the 2nd and the 3rd try.
const List<int> _waitSeconds = <int>[1, 3];

/// sha256 of each release asset. Fill it from `SHA256SUMS` of the release
/// (the `sums` job of .github/workflows/server-native.yaml makes it). With
/// no hash for a platform, the hook downloads nothing for it.
const Map<String, String> _sha256 = <String, String>{
  'dox_http_server-linux-arm64.so':
      '70e742d3a1911576d5ad9f149d427281dc83d8428add96f34d21129e03e9a820',
  'dox_http_server-linux-x64.so':
      'ab1f2bb196a48e1cfd739dd0ff12cd9389fd75ee8d25cfd1892cab974f9c80c1',
  'dox_http_server-macos-arm64.dylib':
      'ce6083e13d9fe903c8db82f2153ed43500d2eb1730d2ddabcbec0801f981ed78',
  'dox_http_server-macos-x64.dylib':
      'c4afd5a67ae20a08f3df00a2da9c54a80aef3593173b064ba1c7c79e01fc72fc',
  'dox_http_server-windows-x64.dll':
      '0bbfc5c8e62cf60aab5e1c881f9eb85dacd0e0ad2c87989794e1048db15e5680',
};

void main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) return;
    CodeConfig code = input.config.code;
    OS os = code.targetOS;
    if (os != OS.linux && os != OS.macOS && os != OS.windows) return;
    Architecture arch = code.targetArchitecture;
    String fileName = os.dylibFileName('dox_tls');
    bool host = os == OS.current && arch == Architecture.current;

    Uri local = input.packageRoot.resolve('build/tls/$fileName');
    if (host) output.dependencies.add(_watch(input, local));
    Uri? lib = _given(input);
    if (lib != null) output.dependencies.add(lib);
    if (lib == null && host && File.fromUri(local).existsSync()) lib = local;
    lib ??= await _download(input, output, os, arch, fileName);
    if (lib == null) return;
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

/// What makes the hook run again when [local] shows up or changes: the
/// file, else the closest folder above it that exists (its list of files
/// changes when the next part shows up). A missing file as a dependency
/// would rerun the hook on every build. The download is the hook's own
/// output, so it is no dependency.
Uri _watch(BuildInput input, Uri local) {
  if (File.fromUri(local).existsSync()) return local;
  for (String dir in <String>['build/tls/', 'build/']) {
    Uri uri = input.packageRoot.resolve(dir);
    if (Directory.fromUri(uri).existsSync()) return uri;
  }
  return input.packageRoot;
}

Future<Uri?> _download(
  BuildInput input,
  BuildOutputBuilder output,
  OS os,
  Architecture arch,
  String fileName,
) async {
  String ext = fileName.substring(fileName.lastIndexOf('.'));
  String asset = 'dox_http_server-${os.name}-${arch.name}$ext';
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
  if (await fetchAsset(url, asset, hash, file)) return file.uri;
  // the missing file as a dependency runs the hook again on the next
  // build, so a failed download (no network, GitHub down) is tried again.
  // Else the build would keep the result with no library.
  output.dependencies.add(file.uri);
  String script = os == OS.windows ? 'build_tls.ps1' : 'build_tls.sh';
  stderr.writeln(
    'dox_http_server: no TLS library for ${os.name}-${arch.name} '
    '($url). Build it with tool/$script, or set lib_path.',
  );
  return null;
}

/// The download URL of [asset]: the release of the tag
/// `dox_http_server-v<version>`.
Uri releaseUrl(String version, String asset) =>
    Uri.parse('$_releases/dox_http_server-v$version/$asset');

/// Downloads [url] into [file]. True when it is there with the sha256
/// [hash], false when the download fails (eg. 404, no network). Throws a
/// [StateError] when every try gave other bytes: never use such a file.
Future<bool> fetchAsset(Uri url, String asset, String hash, File file) async {
  bool mismatch = false;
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
          'dox_http_server: download $url: ${res.statusCode} $tried',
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
        mismatch = true;
        stderr.writeln(
          'dox_http_server: sha256 of $asset does not match $tried',
        );
        continue;
      }
      mismatch = false;
      // a rename: another hook process never reads a half-written file
      file.parent.createSync(recursive: true);
      File tmp = File('${file.path}.$pid.tmp');
      tmp.writeAsBytesSync(bytes);
      tmp.renameSync(file.path);
      return true;
    } on Exception catch (error) {
      stderr.writeln('dox_http_server: download $url failed: $error $tried');
    } finally {
      client.close(force: true);
    }
  }
  if (mismatch) {
    throw StateError(
      'dox_http_server: $url does not have the sha256 $hash. The file is '
      'not used. Set the lib_path user define to a library you built with '
      'tool/build_tls.sh.',
    );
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
