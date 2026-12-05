import 'dart:math';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';
import 'package:dox_http_server/src/target.dart';

import 'src/fuzz_target.dart';

/// The request target helpers (`lib/src/target.dart`). The byte scan
/// [plainScan] must agree with [plainPathEnd] and [plainQueryOf]. A plain
/// path and query must be what [Uri] reads. [targetUri] must give the same
/// path and query as [Uri.parse], and must not throw for a target that
/// [Uri.parse] reads. An origin-form target (it starts with `/`) is always
/// a path, so `//x/y` is the path `//x/y`, not the host `x`: it is checked
/// against [Uri.parse] of `http://h` and the target when [Uri.parse]
/// reads a host.
class RequestTargetTarget extends FuzzTarget<String> {
  const RequestTargetTarget();

  @override
  String get name => 'request_target';

  @override
  String get library => 'package:dox_http_server/src/target.dart';

  @override
  List<String> get seeds => const <String>[
    '/',
    '/a/b/c',
    '/a?b=1&c=%41',
    '/a/./b/../c',
    '//x/y',
    '/%7Euser/a%2Fb',
    '/a?b#c',
    "/a!\$&'()*+,;=:@b?x=/?y",
    'http://example.com:8080/a?q',
    '*',
    '/café?q=ÿ',
    '/a b',
    '/[::1]/x',
  ];

  @override
  String mutate(String seed, Random random) => mutateString(seed, random);

  @override
  void check(String input) {
    // a target is bytes: keep the low byte of each code unit
    Uint8List b = Uint8List.fromList(input.codeUnits);
    String t = String.fromCharCodes(b);
    int scan = plainScan(b, 0, b.length);
    int end = plainPathEnd(t);
    String? query = plainQueryOf(t);
    if ((scan < 0) != (end < 0)) {
      throw StateError('plainScan $scan and plainPathEnd $end disagree');
    }
    if (scan >= 0) {
      if (scan & ~plainQueryBit != end) {
        throw StateError(
          'plainScan path end ${scan & ~plainQueryBit}, '
          'plainPathEnd $end',
        );
      }
      if ((scan & plainQueryBit != 0) != (query != null)) {
        throw StateError('plainScan query bit and plainQueryOf disagree');
      }
      Uri uri = Uri.parse(t);
      if (uri.path != plainPath(t)) {
        throw StateError('plain path ${plainPath(t)}, Uri path ${uri.path}');
      }
      if (query != null && uri.query != query) {
        throw StateError('plain query $query, Uri query ${uri.query}');
      }
    }
    Uri? parsed = Uri.tryParse(t);
    if (parsed == null) return;
    if (parsed.hasAuthority && t.startsWith('/')) {
      // the path of `http://h` and the target, with its dot segments
      // removed the way [Uri] does for a path with no scheme
      Uri h = Uri.parse('http://h$t');
      parsed = Uri(path: h.path, query: h.hasQuery ? h.query : null);
    }
    Uri fast;
    try {
      fast = targetUri(t);
    } on FormatException catch (e) {
      throw StateError('targetUri throws for a target Uri.parse reads: $e');
    }
    String path = parsed.path;
    if (fast.path != path || fast.query != parsed.query) {
      throw StateError(
        'targetUri ${fast.path} ? ${fast.query}, '
        'Uri.parse $path ? ${parsed.query}',
      );
    }
  }
}

Future<void> main(List<String> args) => const RequestTargetTarget().run(args);
