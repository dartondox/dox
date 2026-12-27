import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_io/hpack.dart';

/// The bytes of one HTTP/2 frame.
Uint8List frame(int type, int flags, int stream, [List<int> payload = none]) {
  int n = payload.length;
  return Uint8List.fromList(<int>[
    ...<int>[n >> 16, n >> 8, n, type, flags],
    ...be32(stream),
    ...payload,
  ]);
}

const List<int> none = <int>[];

List<int> be32(int n) => <int>[
  for (int shift in <int>[24, 16, 8, 0]) (n >> shift) & 0xff,
];

int read32(List<int> b, [int at = 0]) =>
    b[at] << 24 | b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3];

/// A SETTINGS frame.
Uint8List settings([Map<int, int> values = const <int, int>{}]) =>
    frame(4, 0, 0, <int>[
      for (MapEntry<int, int> one in values.entries) ...<int>[
        ...<int>[0, one.key],
        ...be32(one.value),
      ],
    ]);

/// The header block of [fields], as `name: value`.
Uint8List block(List<String> fields) {
  Uint8List out = Uint8List(200000);
  int at = 0;
  for (String field in fields) {
    // not the colon at the start of `:status`
    int colon = field.indexOf(': ', 1);
    Uint8List text = utf8.encode(field);
    at = HpackBytes.writeField(out, at, text, 0, colon, colon + 2, text.length);
  }
  return Uint8List.sublistView(out, 0, at);
}

/// Reads header blocks: `name: value` for each field.
class BlockReader {
  final HpackDecoder _decoder = HpackDecoder();
  final HpackFields _fields = HpackFields();

  List<String> read(List<int> block) {
    _fields.clear();
    Uint8List bytes = Uint8List.fromList(block);
    _decoder.decode(bytes, 0, bytes.length, _fields);
    return <String>[
      for (int i = 0; i < _fields.count; i++)
        '${_text(i * 4)}: ${_text(i * 4 + 2)}',
    ];
  }

  String _text(int at) => utf8.decode(
    Uint8List.sublistView(
      _fields.bytes,
      _fields.offsets[at],
      _fields.offsets[at + 1],
    ),
  );
}
