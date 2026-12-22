import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';
import 'package:dox_http_client/src/answer.dart';
import 'package:dox_http_client/src/native.dart' show Decoder;

import '../../dox-io/fuzz/src/fuzz_target.dart';

/// An HTTP/1.1 answer: its head, a chunked body, and a gzip or Brotli body.
/// The first byte of an input has the options (an answer to HEAD, a small
/// limit) and the size of the parts, the rest is what the server sends. The
/// result must be the same for the whole answer and for its parts. The coded
/// bodies need the native library (tool/build_native.sh).
class AnswerTarget extends FuzzTarget<Uint8List> {
  AnswerTarget();

  @override
  String get name => 'answer';

  @override
  String get library => 'package:dox_http_client/src/answer.dart';

  static const String _ok = 'HTTP/1.1 200 OK\r\n';

  @override
  List<Uint8List> get seeds {
    List<int> zipped = gzip.encode(utf8.encode('some text ' * 30));
    // `hello brotli ` 20 times
    List<int> brotli = base64Decode('GwMB+B2pU5+7cC1WhiYnQdjoki3tLQaMBo5lxi8=');
    return <Uint8List>[
      _seed(4, '${_ok}Content-Length: 5\r\nX-A: 1\r\n\r\nhello'),
      _seed(1, '${_ok}Content-Length: 5\r\nConnection: close\r\n\r\n'),
      _seed(2, 'HTTP/1.0 200\r\nConnection: keep-alive\r\n\r\nto the end'),
      _seed(
        8,
        'HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 404 Not Found\r\n'
        'X-A: one \t \r\n \t two\r\nSet-Cookie: a=b\r\nset-cookie: c=\xe9\r\n'
        'Transfer-Encoding: gzip, chunked\r\n\r\n'
        '4\r\nWiki\r\n5;ext=1\r\npedia\r\n0\r\nTrailer: 1\r\n\r\nNEXT',
      ),
      _seed(
        12,
        '${_ok}Transfer-Encoding: chunked\r\nContent-Length: 3\r\n\r\n'
        '0A \r\n0123456789\r\n000\r\n\r\n',
      ),
      _seed(16, 'HTTP/1.1 304 Not Modified\r\nETag: "a"\r\n\r\n'),
      _seed(20, '${_ok}Content-Encoding: gzip\r\n\r\n', <int>[
        ...zipped,
        ...zipped,
        ...<int>[0, 0],
      ]),
      _seed(28, '${_ok}Content-Encoding: br\r\n\r\n', brotli),
      _seed(
        252,
        '${_ok}content-encoding: x-gzip\r\ntransfer-encoding: chunked\r\n\r\n'
        '${zipped.length.toRadixString(16)}\r\n',
        <int>[...zipped, ...latin1.encode('\r\n0\r\n\r\n')],
      ),
    ];
  }

  /// The result of [_read] for each of [seeds].
  static final List<String> _results = <String>[
    r'200 5 true ":OK\ncontent-length:5\nx-a:1\n" hello',
    r'200 0 false ":OK\ncontent-length:5\nconnection:close\n" ',
    r'200 -1 false "connection:keep-alive\n" to the end',
    r'404 -1 true ":Not Found\nx-a:one two\nset-cookie:a=b\nset-cookie:c=é\n'
        r'transfer-encoding:gzip, chunked\n" Wikipedia',
    // two lengths: the connection is not used again
    r'200 -1 false ":OK\ntransfer-encoding:chunked\ncontent-length:3\n" '
        '0123456789',
    r'304 0 true ":Not Modified\netag:\"a\"\n" ',
    // two members and zeros after them
    r'200 -1 false ":OK\ncontent-encoding:gzip\n" '
        '${'some text ' * 60}',
    r'200 -1 false ":OK\ncontent-encoding:br\n" '
        '${'hello brotli ' * 20}',
    r'200 -1 true ":OK\ncontent-encoding:x-gzip\n'
        r'transfer-encoding:chunked\n" '
        '${'some text ' * 30}',
  ];

  /// The comparison in [check] does not see an error that is the same for the
  /// whole and for the parts. This does, for the seeds.
  void checkSeeds() {
    List<Uint8List> all = seeds;
    for (int i = 0; i < _results.length || i < all.length; i++) {
      String result = _read(all[i]);
      if (result != _results[i]) {
        throw StateError('seed $i gives\n$result\nand not\n${_results[i]}');
      }
    }
  }

  static Uint8List _seed(int options, String text, [List<int>? body]) =>
      Uint8List.fromList(<int>[options, ...latin1.encode(text), ...?body]);

  static const List<String> _words = <String>[
    '\r\n',
    '\r\n\r\n',
    '\n',
    ' ',
    '\t',
    ':',
    ';',
    ',',
    '\x00',
    '0\r\n\r\n',
    'ffffffffffffffff',
    '99999999999999999999',
    '-1',
    _ok,
    'HTTP/1.1 103 Early Hints\r\n\r\n',
    'Content-Length: 5\r\n',
    'Transfer-Encoding: chunked\r\n',
    'Content-Encoding: gzip\r\n',
    'Content-Encoding: br\r\n',
    'Connection: close\r\n',
  ];

  @override
  Uint8List mutate(Uint8List seed, Random random) {
    if (random.nextInt(3) > 0 || seed.length > 60000) {
      return mutateBytes(seed, random);
    }
    int at = 1 + random.nextInt(max(1, seed.length));
    return Uint8List.fromList(<int>[
      ...seed.take(at),
      ...latin1.encode(_words[random.nextInt(_words.length)]),
      ...seed.skip(at),
    ]);
  }

  final AnswerHead _head = AnswerHead();

  @override
  void check(Uint8List input) => _read(input);

  /// Checks [input]. Gives the head and the body, for [checkSeeds].
  String _read(Uint8List input) {
    if (input.isEmpty) return '';
    bool headOnly = input[0] & 1 != 0;
    int limit = input[0] & 2 != 0 ? 10 : 1 << 20;
    int size = 1 + (input[0] >> 2);
    Uint8List b = Uint8List.sublistView(input, 1);

    int end = _head.parse(b, b.length, headOnly, limit);
    if (end > b.length || end < 0 && end != answerBad && end != answerTooBig) {
      throw StateError('the head ends at $end of ${b.length}');
    }
    if (b.length <= maxHead) {
      for (int n = 0; n < b.length; n += size) {
        int part = _head.parse(b, n, headOnly, limit);
        // a wrong byte is an error as soon as it is there
        bool same = end > 0
            ? part == (n < end ? 0 : end)
            : part == 0 || part == end;
        if (!same) throw StateError('$part for $n bytes, $end for all');
      }
      _head.parse(b, b.length, headOnly, limit);
    }
    if (end <= 0) return '$end';
    _checkHead(headOnly, limit);

    Uint8List body = Uint8List.sublistView(b, end);
    if (_head.chunked) {
      (int, List<int>) whole = _chunks(body, body.length + 1, limit);
      (int, List<int>) parts = _chunks(body, size, limit);
      if (whole.$1 != parts.$1) {
        throw StateError('chunks: ${whole.$1}, in parts ${parts.$1}');
      }
      if (whole.$1 >= 0) _same(whole.$2, parts.$2);
      body = Uint8List.fromList(whole.$2);
    } else if (_head.length >= 0 && _head.length < body.length) {
      body = Uint8List.sublistView(body, 0, _head.length);
    }
    String head =
        '${_head.status} ${_head.length} ${_head.keep} '
        '${jsonEncode(latin1.decode(_head.lines))} ';
    if (_head.coding == 0 || body.isEmpty) return head + latin1.decode(body);
    List<int>? whole = _decode(body, body.length);
    List<int>? parts = _decode(body, size);
    if ((whole == null) != (parts == null)) {
      throw StateError('a coded body is bad only ${_which(whole == null)}');
    }
    if (whole == null) return '$head bad';
    _same(whole, parts!);
    return head + latin1.decode(whole);
  }

  static String _which(bool whole) => whole ? 'in one part' : 'in parts';

  void _checkHead(bool headOnly, int limit) {
    int status = _head.status;
    if (status < 200 || status > 999) throw StateError('status $status');
    if (headOnly || status == 204 || status == 304) {
      if (_head.length != 0) throw StateError('$status has a body');
    } else if (_head.length > limit) {
      throw StateError('a body of ${_head.length}');
    }
    if (_head.keep && _head.length < 0 && !_head.chunked) {
      throw StateError('kept, but the body ends with the connection');
    }
    String lines = latin1.decode(_head.lines);
    if (lines.isEmpty) return;
    if (!RegExp(
      r'^(:[^\x00-\x08\x0a-\x1f\x7f]*\n)?'
      r"([!#$%&'*+.^_`|~0-9a-z-]+:[^\x00-\x08\x0a-\x1f\x7f]*\n)*$",
    ).hasMatch(lines)) {
      throw StateError('header lines: ${jsonEncode(lines)}');
    }
  }

  /// The result of the last step, and the data.
  static (int, List<int>) _chunks(Uint8List wire, int size, int limit) {
    ChunkReader reader = ChunkReader();
    List<int> out = <int>[];
    List<int> held = <int>[];
    for (int at = 0; at < wire.length; at += size) {
      Uint8List b = Uint8List.fromList(<int>[
        ...held,
        ...Uint8List.sublistView(wire, at, min(at + size, wire.length)),
      ]);
      int result = reader.step(b, 0, b.length, limit - out.length);
      if (result < 0) return (result, out);
      if (reader.end > reader.read || reader.read > b.length) {
        throw StateError('read ${reader.read}, end ${reader.end}');
      }
      out.addAll(Uint8List.sublistView(b, 0, reader.end));
      if (result == 1) return (1, out);
      held = b.sublist(reader.read);
    }
    return (0, out);
  }

  /// The body, at most 256 KB of it, or null when it is bad.
  List<int>? _decode(Uint8List body, int size) {
    const int most = 1 << 18;
    Decoder decoder = Decoder(_head.coding);
    Uint8List out = Uint8List(8192);
    BytesBuilder got = BytesBuilder();
    try {
      for (int from = 0; ;) {
        int to = min(from + size, body.length);
        int end = to == body.length ? Decoder.last : Decoder.part;
        int result = decoder.step(body, from, to, end, out, 0, out.length);
        if (decoder.used < 0 ||
            decoder.used > to - from ||
            decoder.made < 0 ||
            decoder.made > out.length) {
          throw StateError('used ${decoder.used}, made ${decoder.made}');
        }
        from += decoder.used;
        got.add(Uint8List.sublistView(out, 0, decoder.made));
        if (result == Decoder.bad) return null;
        if (result == Decoder.done || got.length > most) {
          Uint8List all = got.takeBytes();
          return all.length > most ? all.sublist(0, most) : all;
        }
        if (result == Decoder.wait && end == Decoder.last) return null;
      }
    } finally {
      decoder.close();
    }
  }

  static void _same(List<int> a, List<int> b) {
    bool same = a.length == b.length;
    for (int i = 0; same && i < a.length; i++) {
      same = a[i] == b[i];
    }
    if (!same) throw StateError('${a.length} bytes, in parts ${b.length}');
  }
}

Future<void> main(List<String> args) {
  AnswerTarget target = AnswerTarget()..checkSeeds();
  return target.run(args);
}
