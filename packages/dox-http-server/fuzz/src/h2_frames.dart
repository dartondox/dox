import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

// ignore: implementation_imports
import 'package:http2/src/hpack/hpack.dart' show HPackDecoder, Header;
// ignore: implementation_imports
import 'package:http2/src/hpack/huffman_table.dart' show http2HuffmanCodec;

/// Builds, splits and checks HTTP/2 frames.
abstract final class H2Frames {
  static Uint8List frame(int type, int flags, int id, List<int> payload) {
    Uint8List f = Uint8List(9 + payload.length);
    ByteData d = f.buffer.asByteData();
    d
      ..setUint8(0, payload.length >> 16)
      ..setUint16(1, payload.length & 0xffff)
      ..setUint8(3, type)
      ..setUint8(4, flags)
      ..setUint32(5, id);
    f.setRange(9, f.length, payload);
    return f;
  }

  /// [frames] split at the lengths of their headers; null when the bytes
  /// are not whole frames
  static List<Uint8List>? split(Uint8List bytes) {
    List<Uint8List> out = <Uint8List>[];
    int at = 0;
    while (at < bytes.length) {
      if (bytes.length - at < 9) return null;
      int n = bytes[at] << 16 | bytes[at + 1] << 8 | bytes[at + 2];
      if (at + 9 + n > bytes.length) return null;
      out.add(Uint8List.sublistView(bytes, at, at + 9 + n));
      at += 9 + n;
    }
    return out;
  }

  static Uint8List join(List<Uint8List> frames) {
    BytesBuilder out = BytesBuilder(copy: false);
    for (Uint8List f in frames) {
      out.add(f);
    }
    return out.takeBytes();
  }

  /// an HPACK integer with an [prefix]-bit prefix and [flags] above it
  static List<int> integer(int value, int prefix, int flags) {
    int mask = (1 << prefix) - 1;
    if (value < mask) return <int>[flags | value];
    List<int> out = <int>[flags | mask];
    value -= mask;
    while (value >= 0x80) {
      out.add(0x80 | value & 0x7f);
      value >>= 7;
    }
    return out..add(value);
  }

  static List<int> string(String s, {bool huffman = false}) {
    List<int> bytes = latin1.encode(s);
    if (huffman) bytes = http2HuffmanCodec.encode(bytes);
    return <int>[...integer(bytes.length, 7, huffman ? 0x80 : 0), ...bytes];
  }

  /// a literal field with a new name: with incremental indexing (0x40) or
  /// without (0x00), never indexed (0x10)
  static List<int> literal(
    String name,
    String value, {
    int kind = 0,
    bool huffman = false,
  }) => <int>[
    kind,
    ...string(name, huffman: huffman),
    ...string(value, huffman: huffman),
  ];

  static List<int> request(
    String method,
    String path, {
    List<List<String>> extra = const <List<String>>[],
    bool huffman = false,
  }) => <int>[
    ...literal(':method', method, huffman: huffman),
    ...literal(':scheme', 'http'),
    ...literal(':authority', 'localhost', kind: 0x40, huffman: huffman),
    ...literal(':path', path, huffman: huffman),
    for (List<String> h in extra) ...literal(h[0], h[1], huffman: huffman),
  ];

  static List<Uint8List> seeds() {
    const int headers = 1, data = 0, endStream = 1, endHeaders = 4;
    List<int> get = request('GET', '/a?b=c');
    List<int> post = request(
      'POST',
      '/up',
      extra: <List<String>>[
        <String>['content-length', '3'],
        <String>['cookie', 'a=1'],
        <String>['cookie', 'b=2'],
      ],
    );
    return <Uint8List>[
      frame(headers, endStream | endHeaders, 1, get),
      join(<Uint8List>[
        frame(headers, endHeaders, 1, post),
        frame(data, endStream, 1, latin1.encode('abc')),
      ]),
      // CONTINUATION
      join(<Uint8List>[
        frame(headers, endStream, 1, get.sublist(0, 5)),
        frame(9, 0, 1, get.sublist(5, 12)),
        frame(9, endHeaders, 1, get.sublist(12)),
      ]),
      // PADDED and PRIORITY
      frame(headers, endStream | endHeaders | 0x8 | 0x20, 1, <int>[
        3,
        0x80,
        0,
        0,
        0,
        15,
        ...get,
        0,
        0,
        0,
      ]),
      // trailers, a padded DATA
      join(<Uint8List>[
        frame(headers, endHeaders, 3, request('PUT', '/big')),
        frame(data, 0x8, 3, <int>[2, ...latin1.encode('xy'), 0, 0]),
        frame(headers, endStream | endHeaders, 3, literal('x-t', '1')),
      ]),
      // RST_STREAM after HEADERS
      join(<Uint8List>[
        frame(headers, endHeaders, 1, post),
        frame(3, 0, 1, <int>[0, 0, 0, 8]),
        frame(headers, endStream | endHeaders, 3, get),
      ]),
      // the dynamic table and Huffman: an indexed field from stream 1 in 3
      join(<Uint8List>[
        frame(headers, endStream | endHeaders, 1, <int>[
          ...integer(256, 5, 0x20),
          ...request(
            'GET',
            '/stream',
            huffman: true,
            extra: <List<String>>[
              <String>['accept-encoding', 'gzip'],
            ],
          ),
        ]),
        frame(headers, endStream | endHeaders, 3, <int>[
          ...literal(':method', 'HEAD', huffman: true),
          ...literal(':scheme', 'http'),
          0x80 | 62,
          ...literal(':path', '/stream', huffman: true),
        ]),
      ]),
      // control frames
      join(<Uint8List>[
        frame(8, 0, 0, <int>[0, 0, 0x10, 0]),
        frame(4, 0, 0, <int>[0, 1, 0, 0, 0, 0, 0, 4, 0, 0, 0, 10]),
        frame(6, 0, 0, <int>[1, 2, 3, 4, 5, 6, 7, 8]),
        frame(2, 0, 1, <int>[0, 0, 0, 3, 7]),
        frame(headers, endStream | endHeaders, 1, get),
        frame(8, 0, 1, <int>[0, 0, 0, 1]),
        frame(4, 1, 0, const <int>[]),
        frame(7, 0, 0, <int>[0, 0, 0, 1, 0, 0, 0, 0]),
      ]),
      // many streams, one body without END_STREAM
      join(<Uint8List>[
        for (int id = 1; id < 12; id += 2)
          frame(headers, endHeaders | (id == 5 ? 0 : endStream), id, get),
        frame(data, 0, 5, latin1.encode('part')),
      ]),
    ];
  }

  /// small changes of a field: the bytes of a request target and a host
  static const List<String> _bits = <String>[
    '/',
    '[',
    ']',
    ':',
    '%',
    '@',
    '?',
    '#',
    '\\',
    ' ',
    '\x00',
    '\r\n',
    '\x80',
    'a',
    '9999999999',
  ];

  /// A HEADERS frame (END_HEADERS, no padding or priority) with one field
  /// changed, one added or one dropped, written again as literals. Null
  /// when the frame is not such a frame or its block does not decode alone.
  static Uint8List? mutateFields(Uint8List frame, Random random) {
    if (frame[3] != 1 || frame[4] & 0x2c != 0x04) return null;
    List<Header> fields;
    try {
      fields = (HPackDecoder()..updateMaxReceivingHeaderTableSize(4096)).decode(
        Uint8List.sublistView(frame, 9),
      );
    } on Object {
      return null;
    }
    List<List<int>> names = <List<int>>[for (Header h in fields) h.name];
    List<List<int>> values = <List<int>>[for (Header h in fields) h.value];
    int i = names.isEmpty ? 0 : random.nextInt(names.length);
    switch (random.nextInt(6)) {
      case 0:
        names.insert(
          i,
          latin1.encode(
            <String>['host', ':path', ':authority', 'cookie', ''][random
                .nextInt(5)],
          ),
        );
        values.insert(i, latin1.encode('x'));
      case 1:
        if (names.isNotEmpty) {
          names.removeAt(i);
          values.removeAt(i);
        }
      case 2:
        if (names.isNotEmpty) values[i] = <int>[];
      default:
        if (names.isNotEmpty) {
          List<int> v = List<int>.of(values[i]);
          int at = random.nextInt(v.length + 1);
          if (random.nextInt(4) == 0 && v.isNotEmpty) {
            v.removeAt(min(at, v.length - 1));
          } else {
            v.insertAll(at, latin1.encode(_bits[random.nextInt(_bits.length)]));
          }
          values[i] = v;
        }
    }
    List<int> block = <int>[];
    for (int k = 0; k < names.length; k++) {
      block
        ..add(0)
        ..addAll(integer(names[k].length, 7, 0))
        ..addAll(names[k])
        ..addAll(integer(values[k].length, 7, 0))
        ..addAll(values[k]);
    }
    int id = frame.buffer.asByteData(frame.offsetInBytes).getUint32(5);
    return H2Frames.frame(1, frame[4], id, block);
  }

  /// The server's frames must be whole, on the right streams, and every
  /// header block must decode with an answer status.
  static void checkAnswer(Uint8List bytes) {
    HPackDecoder decoder = HPackDecoder()
      ..updateMaxReceivingHeaderTableSize(4096);
    int at = 0;
    List<int>? block;
    int blockId = 0;
    Set<int> answered = <int>{};
    while (bytes.length - at >= 9) {
      int n = bytes[at] << 16 | bytes[at + 1] << 8 | bytes[at + 2];
      int type = bytes[at + 3];
      int flags = bytes[at + 4];
      int id =
          (bytes[at + 5] << 24 |
              bytes[at + 6] << 16 |
              bytes[at + 7] << 8 |
              bytes[at + 8]) &
          0x7fffffff;
      if (at + 9 + n > bytes.length) break;
      Uint8List payload = Uint8List.sublistView(bytes, at + 9, at + 9 + n);
      at += 9 + n;
      if (block != null && (type != 9 || id != blockId)) {
        throw StateError('header block of stream $blockId not ended');
      }
      // a stream error answers on the client's stream id, even or odd
      if ((type == 0 || type == 1) && (id == 0 || id.isEven) ||
          type == 3 && id == 0) {
        throw StateError('frame type $type on stream $id');
      }
      if (type == 1 || type == 9) {
        if (type == 9 && block == null) {
          throw StateError('CONTINUATION with no HEADERS');
        }
        block = <int>[...?block, ...payload];
        blockId = id;
        if (flags & 4 == 0) continue;
        List<Header> fields = decoder.decode(block);
        block = null;
        if (answered.add(id)) {
          if (fields.isEmpty ||
              ascii.decode(fields.first.name) != ':status' ||
              !RegExp(r'^\d{3}$').hasMatch(ascii.decode(fields.first.value))) {
            throw StateError('answer on stream $id with no :status first');
          }
        }
        for (Header h in fields) {
          for (int b in <int>[...h.name, ...h.value]) {
            if (b == 0 || b == 10 || b == 13) {
              throw StateError('NUL, CR or LF in an answer field');
            }
          }
        }
      }
    }
  }
}
