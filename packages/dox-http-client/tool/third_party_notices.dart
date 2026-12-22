// Writes THIRD_PARTY_NOTICES: the licenses of the Rust crates and of the C
// libraries that are compiled into the native libraries. Run it in
// packages/dox-http-client after a change of native/Cargo.toml,
// native/Cargo.lock, a tag in tool/build_native.sh or tool/roots.dart:
//
//   dart run tool/third_party_notices.dart
//
// With `--check` it only fails when the file is not up to date (CI).
//
// It reads `cargo metadata` for the 5 release targets, takes the normal
// (not build or dev) dependencies, and leaves out proc-macro crates: they
// run at build time and are not in the library. For each crate it copies
// the license files of the crate package (LICENSE*, COPYING*, NOTICE*).
//
// The licenses of the C libraries are in tool/native/licenses. The build
// script fails when one is not that of the source it builds, and this
// program when the two build scripts do not have the same tags.
import 'dart:convert';
import 'dart:io';

const List<String> targets = <String>[
  'aarch64-apple-darwin',
  'x86_64-apple-darwin',
  'x86_64-unknown-linux-gnu',
  'aarch64-unknown-linux-gnu',
  'x86_64-pc-windows-msvc',
];

const String output = 'THIRD_PARTY_NOTICES';

const String header = '''
THIRD PARTY NOTICES

The native libraries of dox_http_client contain code and data of the
projects below: libdox_http_client.so, libdox_http_client.dylib and
dox_http_client.dll those of "Rust crates", libdox_client.so,
libdox_client.dylib and dox_client.dll those of "C libraries". Their
licenses and copyright notices follow.

dox_http_client itself is under the MIT license (see LICENSE).

The root certificates in the libraries come from the webpki-roots crate.
That crate takes them from the Common CA Database of Mozilla, under the
Community Data License Agreement Permissive 2.0 (CDLA-Permissive-2.0). The
full text is in the webpki-roots sections below.

===============================================================================
Rust crates
===============================================================================
''';

Future<void> main(List<String> args) async {
  bool check = args.contains('--check');
  Map<String, Map<String, dynamic>> crates = <String, Map<String, dynamic>>{};
  for (String target in targets) {
    ProcessResult r = Process.runSync('cargo', <String>[
      'metadata',
      '--format-version',
      '1',
      '--locked',
      '--filter-platform',
      target,
    ], workingDirectory: 'native');
    if (r.exitCode != 0) {
      stderr.writeln('cargo metadata failed: ${r.stderr}');
      exit(1);
    }
    Map<String, dynamic> meta =
        jsonDecode(r.stdout as String) as Map<String, dynamic>;
    Map<String, Map<String, dynamic>> packages = <String, Map<String, dynamic>>{
      for (dynamic p in meta['packages'] as List<dynamic>)
        p['id'] as String: p as Map<String, dynamic>,
    };
    Map<String, dynamic> resolve = meta['resolve'] as Map<String, dynamic>;
    Map<String, Map<String, dynamic>> nodes = <String, Map<String, dynamic>>{
      for (dynamic n in resolve['nodes'] as List<dynamic>)
        n['id'] as String: n as Map<String, dynamic>,
    };
    List<String> stack = <String>[resolve['root'] as String];
    Set<String> seen = <String>{};
    while (stack.isNotEmpty) {
      for (dynamic dep in nodes[stack.removeLast()]!['deps'] as List<dynamic>) {
        bool normal = (dep['dep_kinds'] as List<dynamic>).any(
          (dynamic k) => k['kind'] == null,
        );
        String id = dep['pkg'] as String;
        if (!normal || !seen.add(id)) continue;
        Map<String, dynamic> package = packages[id]!;
        bool procMacro = (package['targets'] as List<dynamic>).any(
          (dynamic t) => (t['kind'] as List<dynamic>).contains('proc-macro'),
        );
        if (procMacro) continue;
        crates['${package['name']} ${package['version']}'] = package;
        stack.add(id);
      }
    }
  }

  Map<String, List<File>> filesOf = <String, List<File>>{
    for (String key in crates.keys) key: _licenseFiles(crates[key]!),
  };
  StringBuffer out = StringBuffer(header);
  List<String> missing = <String>[];
  // a license text that is the same as one above is not repeated
  Map<String, String> printed = <String, String>{};
  for (String key in crates.keys.toList()..sort()) {
    Map<String, dynamic> package = crates[key]!;
    List<File> files = filesOf[key]!;
    String? from;
    // a crate without its own license file: the file of another crate of
    // the same repository (eg. alloc-stdlib and alloc-no-stdlib)
    if (files.isEmpty) {
      for (String other in filesOf.keys) {
        if (filesOf[other]!.isNotEmpty &&
            crates[other]!['repository'] == package['repository'] &&
            crates[other]!['license'] == package['license']) {
          files = filesOf[other]!;
          from = other;
          break;
        }
      }
    }
    out
      ..writeln()
      ..writeln('-' * 79)
      ..writeln(key)
      ..writeln('License: ${package['license']}')
      ..writeln('Source: ${package['repository'] ?? ''}')
      ..writeln('-' * 79);
    if (from != null) {
      out
        ..writeln()
        ..writeln('(The crate has no license file. The file of $from, from the')
        ..writeln('same repository, follows.)');
    }
    if (files.isEmpty) missing.add(key);
    for (File f in files) {
      String name = f.uri.pathSegments.last;
      String text = f.readAsStringSync().trimRight();
      String? first = printed[text];
      if (first != null) {
        out
          ..writeln()
          ..writeln('$name: the same text as $first above.');
        continue;
      }
      printed[text] = '$name of $key';
      out
        ..writeln()
        ..writeln('$name:')
        ..writeln()
        ..writeln(text);
    }
  }

  _clibraries(out);

  if (missing.isNotEmpty) {
    stderr.writeln('no license file in the crate package: $missing');
    exit(1);
  }
  String text = out.toString();
  File file = File(output);
  if (check) {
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
  print('wrote ${crates.length} crates and the C libraries to $output');
}

/// The parts of libdox_client: the file of the license, the name, the license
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
      ('zlib-ng', 'zlib-ng', 'Zlib', 'https://github.com/zlib-ng/zlib-ng'),
      ('brotli', 'brotli', 'MIT', 'https://github.com/google/brotli'),
      (
        'webpki-roots',
        'webpki-roots',
        'CDLA-Permissive-2.0',
        'https://github.com/rustls/webpki-roots',
      ),
    ];

void _clibraries(StringBuffer out) {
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

  String roots = RegExp(r"const String version = '(.+)';")
      .firstMatch(File('tool/roots.dart').readAsStringSync())![1]!;
  Map<String, String> versions = <String, String>{
    'boringssl': tag('SSL'),
    'fiat': tag('SSL'),
    'zlib-ng': tag('ZLIB'),
    'brotli': tag('BROTLI'),
    'webpki-roots': roots,
  };
  out
    ..writeln()
    ..writeln('=' * 79)
    ..writeln('C libraries')
    ..writeln('=' * 79);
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
}

List<File> _licenseFiles(Map<String, dynamic> package) {
  Directory dir = File(package['manifest_path'] as String).parent;
  return dir
      .listSync()
      .whereType<File>()
      .where(
        (File f) => RegExp(
          r'^(LICEN[CS]E|COPYING|NOTICE|UNLICENSE)',
          caseSensitive: false,
        ).hasMatch(f.uri.pathSegments.last),
      )
      .toList()
    ..sort((File a, File b) => a.path.compareTo(b.path));
}
