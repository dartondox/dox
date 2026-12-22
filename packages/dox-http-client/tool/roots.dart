// Writes tool/native/roots.inc: the root certificates of Mozilla that the
// native library trusts for `https://`. Run it in packages/dox-http-client
// after a change of [version] and [hash]:
//
//   dart run tool/roots.dart
//
// The source is the webpki-roots crate, a copy of the CCADB report of the
// roots that Mozilla trusts for TLS servers, under the CDLA-Permissive-2.0.
// The sha256 of a crate version is on crates.io and never changes.
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const String version = '1.0.12';
const String hash =
    '7265c9301c16a8711c992c2d8da90ee77ef54b1ed51482d6dfeb00dc756b1297';

const String output = 'tool/native/roots.inc';
const String license = 'tool/native/licenses/webpki-roots';

Future<void> main() async {
  Uri url = Uri.parse(
    'https://static.crates.io/crates/webpki-roots/webpki-roots-$version.crate',
  );
  HttpClient client = HttpClient();
  HttpClientResponse res = await (await client.getUrl(url)).close();
  BytesBuilder crate = BytesBuilder();
  await res.forEach(crate.add);
  client.close();
  if (sha256.convert(crate.toBytes()).toString() != hash) {
    stderr.writeln('$url: the sha256 is not $hash');
    exit(1);
  }
  Map<String, String> files = untar(gzip.decode(crate.toBytes()));
  String source = files['webpki-roots-$version/src/lib.rs']!;

  StringBuffer out = StringBuffer(
    '// Made by tool/roots.dart from webpki-roots $version. Do not edit.\n'
    '// {DER as base64, the only DNS suffix it may be used for or nullptr}\n',
  );
  RegExp anchor = RegExp(
    r'Label: "([^\n]*)"\n.*?SHA256 Fingerprint: ([0-9a-f:]+)\n'
    r'.*?-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----'
    r'.*?name_constraints: (None|Some\([^\n]*\))\n',
    dotAll: true,
  );
  int count = 0;
  for (RegExpMatch m in anchor.allMatches(source)) {
    String base64 = m[3]!.replaceAll(RegExp(r'[\s*]'), '');
    String got = sha256.convert(base64Decode(base64)).toString();
    if (got != m[2]!.replaceAll(':', '')) {
      stderr.writeln('${m[1]}: the fingerprint is not that of the certificate');
      exit(1);
    }
    out.write('{"$base64", ${suffix(m[4]!)}}, // ${m[1]}\n');
    count++;
  }
  if (count == 0 || count != 'TrustAnchor {'.allMatches(source).length) {
    stderr.writeln('$count certificates: not all of the crate');
    exit(1);
  }
  File(output).writeAsStringSync(out.toString());
  File(license).writeAsStringSync(files['webpki-roots-$version/LICENSE']!);
  stdout.writeln('$output: $count root certificates');
}

/// The DNS suffix of a name constraint that Mozilla sets on a root. Only the
/// form with one suffix is known: `permittedSubtrees {dNSName ".tr"}`.
String suffix(String constraints) {
  if (constraints == 'None') return 'nullptr';
  RegExpMatch? m = RegExp(
    r'^Some\(Der::from_slice\(b"\\xa0\\x([0-9a-f]{2})0\\x([0-9a-f]{2})'
    r'\\x82\\x([0-9a-f]{2})(\.[a-z.]+)"\)\)$',
  ).firstMatch(constraints);
  int length = m == null ? 0 : m[4]!.length;
  if (m == null ||
      int.parse(m[3]!, radix: 16) != length ||
      int.parse(m[2]!, radix: 16) != length + 2 ||
      int.parse(m[1]!, radix: 16) != length + 4) {
    stderr.writeln('unknown name constraint: $constraints');
    exit(1);
  }
  return '"${m[4]}"';
}

/// The files of a tar archive that are text.
Map<String, String> untar(List<int> tar) {
  Map<String, String> files = <String, String>{};
  for (int at = 0; at + 512 <= tar.length && tar[at] != 0;) {
    String field(int from, int length) => latin1
        .decode(tar.sublist(at + from, at + from + length))
        .split('\x00')
        .first
        .trim();
    int size = int.parse(field(124, 12), radix: 8);
    files[field(0, 100)] = utf8.decode(
      tar.sublist(at + 512, at + 512 + size),
      allowMalformed: true,
    );
    at += 512 + (size + 511) ~/ 512 * 512;
  }
  return files;
}
