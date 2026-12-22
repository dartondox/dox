// Writes THIRD_PARTY_NOTICES: the licenses of the projects that are compiled
// into the native library. Run it in packages/dox-io after a change
// of a tag in tool/build_tls.sh or of tool/roots.dart:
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

The native libraries of dox_io (libdox_tls.so,
libdox_tls.dylib and dox_tls.dll) contain code and data of the
projects below. Their licenses and copyright notices follow.

dox_io itself is under the MIT license (see LICENSE).

The root certificates in the libraries come from webpki-roots. That project
takes them from the Common CA Database of Mozilla, under the Community Data
License Agreement Permissive 2.0 (CDLA-Permissive-2.0). The full text is in
the webpki-roots section below.
''';

/// The parts of libdox_tls: the file of the license, the name, the license
/// and the source.
const List<(String, String, String, String)> _parts =
    <(String, String, String, String)>[
      (
        'boringssl',
        'BoringSSL',
        'Apache-2.0 and others',
        'https://boringssl.googlesource.com/boringssl',
      ),
      (
        'fiat',
        'fiat-crypto (in BoringSSL)',
        'Apache-2.0 OR MIT OR BSD-1-Clause',
        'https://github.com/mit-plv/fiat-crypto',
      ),
      (
        'libdeflate',
        'libdeflate',
        'MIT',
        'https://github.com/ebiggers/libdeflate',
      ),
      (
        'webpki-roots',
        'webpki-roots',
        'CDLA-Permissive-2.0',
        'https://github.com/rustls/webpki-roots',
      ),
    ];

void main(List<String> args) {
  String text = _notices();
  File file = File(output);
  if (args.contains('--check')) {
    if (!file.existsSync() || file.readAsStringSync() != text) {
      stderr.writeln(
        '$output is not up to date. Run '
        'dart run tool/third_party_notices.dart in packages/dox-io.',
      );
      exit(1);
    }
    return;
  }
  file.writeAsStringSync(text);
  print('wrote ${_parts.length} projects to $output');
}

String _notices() {
  String bash = File('tool/build_tls.sh').readAsStringSync();
  String windows = File('tool/build_tls.ps1').readAsStringSync();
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
      stderr.writeln('build_tls.ps1 has another tag or commit of $name');
      exit(1);
    }
    return value;
  }

  String roots = RegExp(r"const String version = '(.+)';")
      .firstMatch(File('tool/roots.dart').readAsStringSync())![1]!;
  Map<String, String> versions = <String, String>{
    'boringssl': tag('SSL'),
    'fiat': tag('SSL'),
    'libdeflate': tag('DEFLATE'),
    'webpki-roots': roots,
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
