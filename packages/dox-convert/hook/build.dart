// Ships libdox_convert (simdutf, see tool/build_convert.sh, and
// tool/build_convert.ps1 on Windows) as a code asset, for UTF-8 with the
// vector instructions of the CPU: Linux (.so), macOS (.dylib) and Windows
// (.dll).
//
// Where the library comes from, first match wins:
// 1. The `lib_path` user define (for dev). In the root pubspec.yaml:
//      hooks:
//        user_defines:
//          dox_convert:
//            lib_path: /path/to/libdox_convert.so
// 2. A local build in `build/convert/` of this package
//    (tool/build_convert.sh or tool/build_convert.ps1, same OS and CPU). The
//    hook runs again when it shows up or changes.
// 3. The ready-built library from the GitHub release, checked with sha256.
//    A file with another sha256 is never used: the build fails.
// With none, no asset is added: Dart code does the same work, with the same
// results.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';

const String _releases = 'https://github.com/dartondox/dox/releases/download';

const int _attempts = 3;

/// Seconds to wait before the 2nd and the 3rd try.
const List<int> _waitSeconds = <int>[1, 3];

/// sha256 of each release asset. Fill it from `SHA256SUMS` of the release
/// (the `sums` job of .github/workflows/convert-native.yaml makes it). With
/// no hash for a platform, the hook downloads nothing for it.
const Map<String, String> _sha256 = <String, String>{
  'dox_convert-linux-arm64.so':
      '35454b1e97218e36d583221c13bead9ede1f38774afb99b38efe7b58b6a38534',
  'dox_convert-linux-x64.so':
      '0724669d01f6f12b18580fbae61ca2dba19f866df12602fc34c27ad2f7b49caf',
  'dox_convert-macos-arm64.dylib':
      '9831934e8ae9c1330d2b212d4e744b189612e16b995fe7b9190b3963b8634a8c',
  'dox_convert-macos-x64.dylib':
      'ee98ca1ab0226a633e5422ae2c8c975cdaf41b9aa22fe9bb0c3dc54951dd24ac',
  'dox_convert-windows-x64.dll':
      '02bde29149eac7501eb7d11913fa7507290202b57daa9980467788d4f865e53d',
};

void main(List<String> args) async {
  await build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) return;
    CodeConfig code = input.config.code;
    OS os = code.targetOS;
    if (os != OS.linux && os != OS.macOS && os != OS.windows) return;
    Architecture arch = code.targetArchitecture;
    String fileName = os.dylibFileName('dox_convert');
    bool host = os == OS.current && arch == Architecture.current;

    Uri local = input.packageRoot.resolve('build/convert/$fileName');
    if (host) output.dependencies.add(_watch(input, local));
    Uri? lib = _given(input);
    if (lib != null) output.dependencies.add(lib);
    if (lib == null && host && File.fromUri(local).existsSync()) lib = local;
    lib ??= await _download(input, output, os, arch, fileName);
    if (lib == null) return;
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'src/native_text.dart',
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
    throw StateError('dox_convert: $path does not exist');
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
  for (String dir in <String>['build/convert/', 'build/']) {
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
  String asset = 'dox_convert-${os.name}-${arch.name}$ext';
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
  String script = os == OS.windows ? 'build_convert.ps1' : 'build_convert.sh';
  stderr.writeln(
    'dox_convert: no library for ${os.name}-${arch.name} ($url). Dart code '
    'does the work. For more speed, build it with tool/$script, or set '
    'lib_path.',
  );
  return null;
}

/// The download URL of [asset]: the release of the tag
/// `dox_convert-v<version>`.
Uri releaseUrl(String version, String asset) =>
    Uri.parse('$_releases/dox_convert-v$version/$asset');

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
        stderr.writeln('dox_convert: download $url: ${res.statusCode} $tried');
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
        stderr.writeln('dox_convert: sha256 of $asset does not match $tried');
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
      stderr.writeln('dox_convert: download $url failed: $error $tried');
    } finally {
      client.close(force: true);
    }
  }
  if (mismatch) {
    throw StateError(
      'dox_convert: $url does not have the sha256 $hash. The file is '
      'not used. Set the lib_path user define to a library you built with '
      'tool/build_convert.sh.',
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
