import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';
import 'package:dox_http_server/src/headers.dart';

import 'src/fuzz_target.dart';

/// Request headers (`DoxHttpHeaders.raw`, made like the parser makes them)
/// and what an app reads of them. Each input line `name: value` with a
/// token name and a clean value is one header line. The reads must not
/// throw, except [DoxHttpHeaders.value] for a name with two values (like
/// dart:io). A read must give the same answer before and after the map of
/// all headers was made, and in any case of the name.
class HeadersTarget extends FuzzTarget<String> {
  const HeadersTarget();

  @override
  String get name => 'headers';

  @override
  String get library => 'package:dox_http_server/src/headers.dart';

  @override
  List<String> get seeds => const <String>[
    'Host: example.com:8080\nContent-Length: 12\nContent-Type: text/html; '
        'charset=utf-8',
    'host: [::1]:443\nConnection: keep-alive, Upgrade\nCookie: a=1; b=2',
    'Host: x\nDate: Sun, 06 Nov 1994 08:49:37 GMT\n'
        'If-Modified-Since: Sunday, 06-Nov-94 08:49:37 GMT\n'
        'Expires: Sun Nov  6 08:49:37 1994',
    'Transfer-Encoding: gzip, chunked\nConnection: close\nX-A: 1\nx-a: 2',
    'Content-Type: multipart/form-data; boundary="a b"\nAccept: */*',
    'Accept: a\nAccept: b\nCookie: c=1\nCookie: d=2\nConnection: x',
  ];

  /// a character change, or a line twice (a name with two values)
  @override
  String mutate(String seed, Random random) {
    if (random.nextInt(4) != 0) return mutateString(seed, random);
    List<String> lines = seed.split('\n');
    String line = lines[random.nextInt(lines.length)];
    return (lines..insert(random.nextInt(lines.length + 1), line)).join('\n');
  }

  @override
  void check(String input) {
    Uint8List head = Uint8List(input.length * 2 + 4);
    Uint16List offsets = Uint16List(4 * 64);
    int at = 0;
    int count = 0;
    for (String line in input.split('\n')) {
      if (count == 64) break;
      int colon = line.indexOf(':');
      if (colon <= 0) continue;
      String name = line.substring(0, colon);
      String value = line.substring(colon + 1).trim();
      if (!_token(name) || !_clean(value)) continue;
      offsets[count * 4] = at;
      at = _write(head, at, name);
      offsets[count * 4 + 1] = at;
      head[at++] = 0x3a;
      offsets[count * 4 + 2] = at;
      at = _write(head, at, value);
      offsets[count * 4 + 3] = at;
      count++;
    }
    bool http10 = input.length.isOdd;
    _reads(_make(head, at, offsets, count, http10));
    // the same reads after the map of all headers was made
    DoxHttpHeaders built = _make(head, at, offsets, count, http10);
    built.forEach(_lower);
    _same(_make(head, at, offsets, count, http10), built);
  }

  static DoxHttpHeaders _make(
    Uint8List head,
    int length,
    Uint16List offsets,
    int count,
    bool http10,
  ) => DoxHttpHeaders.raw(
    Uint8List.sublistView(head, 0, length),
    offsets,
    count,
    http10: http10,
    persistent: !http10,
  );

  static bool _token(String s) {
    for (int c in s.codeUnits) {
      if (c > 255 || tokenByte[c] == 0) return false;
    }
    return true;
  }

  /// the bytes the parser lets through in a value: tab, text, obs-text
  static bool _clean(String s) {
    for (int c in s.codeUnits) {
      if (c > 255 || (c < 32 && c != 9) || c == 127) return false;
    }
    return true;
  }

  static int _write(Uint8List out, int at, String s) {
    for (int c in s.codeUnits) {
      out[at++] = c;
    }
    return at;
  }

  static void _lower(String name, List<String> values) {
    if (name != name.toLowerCase()) throw StateError('name $name');
  }

  /// what an app reads; only `value` of a name with two values may throw
  static void _reads(DoxHttpHeaders h) {
    h.date;
    h.expires;
    h.ifModifiedSince;
    try {
      h.contentType;
    } on HttpException catch (e) {
      // dart:io too throws this for a bad value
      if (!e.message.startsWith('Failed to parse')) rethrow;
    }
    h.persistentConnection;
    h.chunkedTransferEncoding;
    h.toString();
    if ((h[HttpHeaders.hostHeader]?.length ?? 0) < 2) {
      h.host;
      h.port;
    }
    if ((h[HttpHeaders.contentLengthHeader]?.length ?? 0) < 2) h.contentLength;
  }

  /// [raw] (no map made) and [built] must read the same, in any case
  static void _same(DoxHttpHeaders raw, DoxHttpHeaders built) {
    for (String name in <String>[
      'host',
      'Host',
      'content-type',
      'Content-Type',
      'cookie',
      'x-a',
      'X-A',
    ]) {
      String a = _value(raw, name);
      String b = _value(built, name);
      if (a != b) throw StateError('value($name): $a before the map, $b after');
      String c = '${raw[name]}';
      String d = '${built[name.toLowerCase()]}';
      if (c != d) throw StateError('[$name] is $c, [lowercase] is $d');
    }
  }

  static String _value(DoxHttpHeaders h, String name) {
    try {
      return '${h.value(name)}';
    } on HttpException {
      return 'two values';
    }
  }
}

Future<void> main(List<String> args) => const HeadersTarget().run(args);
