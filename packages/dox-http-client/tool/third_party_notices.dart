// Writes THIRD_PARTY_NOTICES: the licenses of the projects that are compiled
// into the native library. Run it in packages/dox-http-client after a change
// of a tag in tool/build_native.sh:
//
//   dart run tool/third_party_notices.dart
//
// With `--check` it only fails when the file is not up to date (CI).
//
// The licenses are in tool/native/licenses. The build script fails when one is
// not that of the source it builds, and this program when the two build
// scripts do not have the same tags.
import 'dart:io';

const String output = 'THIRD_PARTY_NOTICES';

const String header = '''
THIRD PARTY NOTICES

The native libraries of dox_http_client (libdox_client.so,
libdox_client.dylib and dox_client.dll) contain code of the
projects below. Their licenses and copyright notices follow.

dox_http_client itself is under the MIT license (see LICENSE).

The TLS library is in the package dox_io, with its own notices.
''';

/// The parts of libdox_client: the file of the license, the name, the license
/// and the source.
const List<(String, String, String, String)> _parts =
    <(String, String, String, String)>[
      ('zlib-ng', 'zlib-ng', 'Zlib', 'https://github.com/zlib-ng/zlib-ng'),
      ('brotli', 'brotli', 'MIT', 'https://github.com/google/brotli'),
    ];

void main(List<String> args) {
  String text = _notices();
  File file = File(output);
  if (args.contains('--check')) {
    if (!file.existsSync() || file.readAsStringSync() != text) {
      stderr.writeln(
        '$output is not up to date. Run '
        'dart run tool/third_party_notices.dart in packages/dox-http-client.',
      );
      exit(1);
    }
    return;
  }
  file.writeAsStringSync(text);
  print('wrote ${_parts.length} projects to $output');
}

String _notices() {
  String bash = File('tool/build_native.sh').readAsStringSync();
  String windows = File('tool/build_native.ps1').readAsStringSync();
  String tag(String name) {
    String value = RegExp(
      '^${name}_TAG=(.+)\$',
      multiLine: true,
    ).firstMatch(bash)![1]!;
    String sha = RegExp(
      '^${name}_SHA=(.+)\$',
      multiLine: true,
    ).firstMatch(bash)![1]!;
    if (!windows.contains("'$value'") || !windows.contains("'$sha'")) {
      stderr.writeln('build_native.ps1 has another tag or commit of $name');
      exit(1);
    }
    return value;
  }

  Map<String, String> versions = <String, String>{
    'zlib-ng': tag('ZLIB'),
    'brotli': tag('BROTLI'),
  };
  StringBuffer out = StringBuffer(header);
  for ((String, String, String, String) part in _parts) {
    out
      ..writeln()
      ..writeln('-' * 79)
      ..writeln('${part.$2} ${versions[part.$1]}')
      ..writeln('License: ${part.$3}')
      ..writeln('Source: ${part.$4}')
      ..writeln('-' * 79)
      ..writeln()
      ..writeln(
        File('tool/native/licenses/${part.$1}').readAsStringSync().trimRight(),
      );
  }
  return out.toString();
}
