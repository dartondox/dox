import 'dart:convert';

// ignore: implementation_imports
import 'package:http2/src/hpack/huffman_table.dart' show http2HuffmanCodec;

/// Builds HPACK header blocks, for the seeds.
abstract final class HpackBlocks {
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
}
