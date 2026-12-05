import 'dart:math';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';
import 'package:dox_http_server/src/h2/hpack.dart';
import 'package:dox_http_server/src/h2/huffman.dart';
// ignore: implementation_imports
import 'package:http2/src/hpack/hpack.dart' show HPackDecoder, Header;
// ignore: implementation_imports
import 'package:http2/src/hpack/huffman_table.dart' show http2HuffmanCodec;

import 'src/fuzz_target.dart';
import 'src/h2_frames.dart';

/// The HPACK decoder and the Huffman decoder, against the decoder of
/// package:http2. The first byte of an input cuts the rest into two header
/// blocks. One decoder of each kind reads the blocks in the order 1, 2, 2:
/// the dynamic table carries over, and the third read hits the repeat
/// cache of the Huffman strings. Each block the server decoder accepts must
/// give the same fields as package:http2. The input as one Huffman string
/// must decode the same in both, and encode then decode to itself.
class HpackTarget extends FuzzTarget<Uint8List> {
  const HpackTarget();

  @override
  String get name => 'hpack';

  @override
  String get library => 'package:dox_http_server/src/h2/hpack.dart';

  @override
  List<Uint8List> get seeds => <Uint8List>[
    _two(
      H2Frames.request('GET', '/a?b=c'),
      H2Frames.request('GET', '/a?b=c', huffman: true),
    ),
    _two(
      <int>[
        ...H2Frames.integer(100, 5, 0x20),
        ...H2Frames.literal('x-a', 'one', kind: 0x40, huffman: true),
        ...H2Frames.literal('cookie', 'a=b', kind: 0x10),
      ],
      <int>[
        0x80 | 62,
        0x80 | 2,
        0x40 | 1,
        ...H2Frames.string('h', huffman: true),
      ],
    ),
    _two(
      <int>[
        ...H2Frames.literal('a' * 40, 'b' * 60, kind: 0x40, huffman: true),
        ...H2Frames.literal('c', 'd' * 3000, kind: 0x40),
      ],
      <int>[0x20, 0x80 | 62, ...H2Frames.integer(4096, 5, 0x20)],
    ),
  ];

  static Uint8List _two(List<int> a, List<int> b) =>
      Uint8List.fromList(<int>[a.length & 0xff, ...a, ...b]);

  @override
  Uint8List mutate(Uint8List seed, Random random) => mutateBytes(seed, random);

  @override
  void check(Uint8List input) {
    if (input.isEmpty) return;
    Uint8List data = Uint8List.sublistView(input, 1);
    int cut = min(input[0], data.length);
    List<Uint8List> blocks = <Uint8List>[
      Uint8List.sublistView(data, 0, cut),
      Uint8List.sublistView(data, cut),
    ];
    blocks.add(blocks[1]);
    HpackDecoder dox = HpackDecoder();
    HPackDecoder reference = HPackDecoder()
      ..updateMaxReceivingHeaderTableSize(4096);
    HpackFields fields = HpackFields();
    for (Uint8List block in blocks) {
      fields.clear();
      try {
        dox.decode(block, 0, block.length, fields);
      } on HpackException {
        // a connection error: the session ends, no more blocks
        break;
      }
      List<Header> expected;
      try {
        expected = reference.decode(block);
      } on Object catch (e) {
        throw StateError(
          'the server decoder accepts a block that '
          'package:http2 rejects ($e)',
        );
      }
      _same(fields, expected);
    }
    _huffman(data);
  }

  static void _same(HpackFields fields, List<Header> expected) {
    if (fields.count != expected.length) {
      throw StateError(
        '${fields.count} fields, package:http2 has '
        '${expected.length}',
      );
    }
    for (int i = 0; i < fields.count; i++) {
      Uint16List o = fields.offsets;
      List<int> name = fields.bytes.sublist(o[4 * i], o[4 * i + 1]);
      List<int> value = fields.bytes.sublist(o[4 * i + 2], o[4 * i + 3]);
      if (!_equal(name, expected[i].name) ||
          !_equal(value, expected[i].value)) {
        throw StateError('field $i differs from package:http2');
      }
    }
  }

  static void _huffman(Uint8List data) {
    Uint8List out = Uint8List(data.length * 2);
    int n = huffmanDecode(data, 0, data.length, out, 0);
    List<int>? expected;
    try {
      expected = http2HuffmanCodec.decode(data);
    } on Object {
      expected = null;
    }
    if ((n < 0) != (expected == null)) {
      throw StateError(
        'Huffman: the server decoder ${n < 0 ? 'rejects' : 'accepts'}'
        ', package:http2 does not',
      );
    }
    if (expected != null && !_equal(out.sublist(0, n), expected)) {
      throw StateError('Huffman: other bytes than package:http2');
    }
    Uint8List encoded = Uint8List.fromList(http2HuffmanCodec.encode(data));
    Uint8List back = Uint8List(encoded.length * 2);
    int m = huffmanDecode(encoded, 0, encoded.length, back, 0);
    if (m != data.length || !_equal(back.sublist(0, m), data)) {
      throw StateError('Huffman: decode(encode(x)) is not x');
    }
  }

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

Future<void> main(List<String> args) => const HpackTarget().run(args);
