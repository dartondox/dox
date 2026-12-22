import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';
import 'package:dox_http_client/src/h2/h2.dart';

import '../../dox-http-server/fuzz/src/h2_frames.dart';
import '../../dox-io/fuzz/src/fuzz_target.dart';
import '../../dox-io/fuzz/src/hpack_blocks.dart';

/// The HTTP/2 frames of a server, for a connection with 3 open requests: a
/// GET, a POST with a body, and one with a body that never ends. The first
/// byte of an input is the size of the parts. The listener must hear the
/// same for all the bytes at once and for the parts, and in the right order.
/// The frames of the client must be whole.
class H2AnswerTarget extends FuzzTarget<Uint8List> {
  const H2AnswerTarget();

  @override
  String get name => 'h2_answer';

  @override
  String get library => 'package:dox_http_client/src/h2/h2.dart';

  @override
  List<Uint8List> get seeds {
    Uint8List settings = H2Frames.frame(4, 0, 0, const <int>[]);
    List<int> ok = _block(<String>['200', 'content-length', '6', 'x-a', '1']);
    List<int> coded = _block(<String>['200', 'content-encoding', 'gzip']);
    List<int> data(String text) => latin1.encode(text);
    return <Uint8List>[
      _seed(<Uint8List>[
        settings,
        H2Frames.frame(1, 4, 1, ok),
        H2Frames.frame(0, 8, 1, <int>[2, ...data('abc'), 0, 0]),
        H2Frames.frame(0, 1, 1, data('def')),
        H2Frames.frame(1, 5, 3, _block(<String>['204'])),
      ]),
      // 100 Continue, a head in 2 frames, trailers
      _seed(<Uint8List>[
        settings,
        H2Frames.frame(1, 4, 5, _block(<String>['100'])),
        H2Frames.frame(1, 0, 5, coded.sublist(0, 9)),
        H2Frames.frame(9, 4, 5, coded.sublist(9)),
        H2Frames.frame(0, 0, 5, data('part')),
        H2Frames.frame(1, 5, 5, HpackBlocks.literal('x-t', '1')),
      ]),
      // SETTINGS, WINDOW_UPDATE, PING, RST_STREAM, GOAWAY
      _seed(<Uint8List>[
        H2Frames.frame(4, 0, 0, <int>[0, 3, 0, 0, 0, 2, 0, 4, 0, 1, 0, 0]),
        H2Frames.frame(4, 1, 0, const <int>[]),
        H2Frames.frame(8, 0, 0, <int>[0, 1, 0, 0]),
        H2Frames.frame(8, 0, 3, <int>[0, 0, 0, 9]),
        H2Frames.frame(6, 0, 0, <int>[1, 2, 3, 4, 5, 6, 7, 8]),
        H2Frames.frame(3, 0, 5, <int>[0, 0, 0, 7]),
        H2Frames.frame(7, 0, 0, <int>[0, 0, 0, 1, 0, 0, 0, 0]),
        H2Frames.frame(1, 5, 1, _block(<String>['200'])),
      ]),
      // the dynamic table, Huffman, the priority fields
      _seed(<Uint8List>[
        settings,
        H2Frames.frame(1, 0x24, 1, <int>[
          ...<int>[0x80, 0, 0, 0, 15, 0x88],
          ...HpackBlocks.literal('x-b', 'two', kind: 0x40, huffman: true),
        ]),
        H2Frames.frame(1, 5, 3, <int>[0x3f, 0xe1, 0x1f, 0x88, 0x80 | 62]),
        H2Frames.frame(0x55, 0, 1, data('a frame type nobody knows')),
      ]),
    ];
  }

  /// What the listener must hear for each of [seeds].
  static const List<String> _heard = <String>[
    // the padding is no part of the body, also not of its length
    '1 head 200 "content-length:6\\nx-a:1\\n" 0 6\n'
        '1 data [97, 98, 99]\n'
        '1 data [100, 101, 102]\n'
        '1 end\n'
        // an answer that ends with its head has the length 0
        '3 head 204 "" 0 0\n'
        '3 end\n',
    '5 head 200 "content-encoding:gzip\\n" 1 -1\n'
        '5 data [112, 97, 114, 116]\n'
        '5 end\n',
    // REFUSED_STREAM, and over the last stream of the GOAWAY
    '5 reset false true\n'
        '3 reset false true\n'
        '1 head 200 "" 0 0\n'
        '1 end\n',
    '1 head 200 "x-b:two\\n" 0 -1\n'
        '3 head 200 "x-b:two\\n" 0 0\n'
        '3 end\n',
  ];

  /// The comparison in [check] does not see an error that is the same for the
  /// whole and for the parts. This does, for the seeds.
  void checkSeeds() {
    List<Uint8List> all = seeds;
    for (int i = 0; i < _heard.length || i < all.length; i++) {
      Uint8List bytes = Uint8List.sublistView(all[i], 1);
      String heard = _run(bytes, bytes.length + 1);
      if (heard != _heard[i]) {
        throw StateError('seed $i gives\n$heard\nand not\n${_heard[i]}');
      }
    }
  }

  static Uint8List _seed(List<Uint8List> frames) =>
      Uint8List.fromList(<int>[20, ...H2Frames.join(frames)]);

  /// The status, then the names and values.
  static List<int> _block(List<String> fields) => <int>[
    ...HpackBlocks.literal(':status', fields[0]),
    for (int i = 1; i < fields.length; i += 2)
      ...HpackBlocks.literal(fields[i], fields[i + 1]),
  ];

  @override
  Uint8List mutate(Uint8List seed, Random random) {
    if (seed.isEmpty || random.nextInt(3) == 0) {
      return mutateBytes(seed, random);
    }
    List<Uint8List>? frames = H2Frames.split(Uint8List.sublistView(seed, 1));
    if (frames == null || frames.isEmpty) return mutateBytes(seed, random);
    int i = random.nextInt(frames.length);
    Uint8List f = Uint8List.fromList(frames[i]);
    switch (random.nextInt(10)) {
      case 0:
        f[3] = random.nextInt(11);
      case 1:
        f[4] ^= 1 << random.nextInt(8);
      case 2:
        f[8] = random.nextInt(9);
      case 3:
        frames.insert(i, f);
      case 4:
        if (frames.length > 1) f = frames.removeAt(i);
        i = random.nextInt(frames.length);
      case 5:
        // a flood of one frame
        for (int k = random.nextInt(40); k > 0; k--) {
          frames.insert(i, f);
        }
      case 6 || 7:
        f = H2Frames.mutateFields(f, random) ?? f;
      case _:
        if (f.length > 9) {
          f[9 + random.nextInt(f.length - 9)] ^= 1 << random.nextInt(8);
        }
    }
    frames[i] = f;
    Uint8List bytes = H2Frames.join(frames);
    if (bytes.length > 1 << 16) return seed;
    return Uint8List.fromList(<int>[random.nextInt(256), ...bytes]);
  }

  @override
  void check(Uint8List input) {
    if (input.isEmpty) return;
    Uint8List bytes = Uint8List.sublistView(input, 1);
    String whole = _run(bytes, bytes.length + 1);
    String parts = _run(bytes, input[0] + 1);
    if (whole != parts) {
      throw StateError('not the same in parts:\n$whole\n--\n$parts');
    }
  }

  static final Uint8List _get = latin1.encode(
    'GET / HTTP/1.1\r\nhost: a.test\r\n\r\n',
  );
  static final Uint8List _post = Uint8List(90000)..setAll(0, _get);

  static String _run(Uint8List bytes, int size) {
    _Listener heard = _Listener();
    H2 h2 = heard.h2 = H2(heard);
    h2
      ..open(_Stream(), _get)
      ..open(_Stream(), _post)
      ..open(_Stream(), _get, more: true);
    List<int> held = <int>[];
    for (int at = 0; at < bytes.length; at += size) {
      Uint8List b = Uint8List.fromList(<int>[
        ...held,
        ...Uint8List.sublistView(bytes, at, min(at + size, bytes.length)),
      ]);
      int used = h2.recv(b, b.length);
      if (used > b.length) throw StateError('used $used of ${b.length}');
      if (used < 0) {
        heard.log.write('dead');
        break;
      }
      held = b.sublist(used);
    }
    _checkOut(Uint8List.sublistView(h2.out, h2.outAt + 24, h2.outEnd));
    return heard.log.toString();
  }

  static void _checkOut(Uint8List out) {
    List<Uint8List>? frames = H2Frames.split(out);
    if (frames == null) throw StateError('the client sent a part of a frame');
    for (Uint8List frame in frames) {
      int id = frame.buffer.asByteData(frame.offsetInBytes).getUint32(5);
      bool ofStream = const <int>[0, 1, 3, 9].contains(frame[3]);
      if (frame.length > 16384 + 9 ||
          id > 5 ||
          ofStream && id.isEven ||
          id.isEven && id != 0) {
        throw StateError('the client sent ${frame.take(9).toList()}');
      }
    }
  }
}

class _Stream with H2Stream {
  bool gotHead = false;
  bool isOver = false;
}

/// Writes down what it hears, and uses the data at once.
class _Listener implements H2Listener {
  late final H2 h2;
  final StringBuffer log = StringBuffer();

  _Stream _of(H2Stream s, {bool? head}) {
    _Stream stream = s as _Stream;
    if (stream.isOver) throw StateError('${s.id} was over');
    if (head != null && stream.gotHead != head) {
      throw StateError('${s.id}: the head is not first, or comes again');
    }
    return stream;
  }

  @override
  void onHead(H2Stream s, int status, Uint8List lines, int coding, int length) {
    _of(s, head: false).gotHead = true;
    if (status < 200 || status > 999) throw StateError('status $status');
    String text = latin1.decode(lines);
    if (text.isNotEmpty && !text.endsWith('\n') ||
        text.contains(RegExp(r'[\x00\r]|\n\n'))) {
      throw StateError('header lines: ${jsonEncode(text)}');
    }
    log.write('${s.id} head $status ${jsonEncode(text)} $coding $length\n');
  }

  @override
  void onData(H2Stream s, Uint8List b, int from, int to, bool last) {
    _of(s, head: true);
    log.write('${s.id} data ${b.sublist(from, to)}\n');
    h2.release(s, to - from);
  }

  @override
  void onEnd(H2Stream s) {
    _of(s, head: true).isOver = true;
    log.write('${s.id} end\n');
  }

  @override
  void onReset(H2Stream s, {required bool bad, required bool unused}) {
    _of(s).isOver = true;
    log.write('${s.id} reset $bad $unused\n');
  }

  @override
  void onWrote(H2Stream s, int total) => _of(s);
}

Future<void> main(List<String> args) {
  H2AnswerTarget target = const H2AnswerTarget()..checkSeeds();
  return target.run(args);
}
