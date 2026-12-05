import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'src/async_fuzz_target.dart';
import 'src/h1_wire.dart';
import 'src/live_server.dart';

/// WebSocket frames from a client after a valid upgrade, through a live
/// server whose handler echoes each message (message limit 4096 bytes).
/// The frames the server sends must be valid (not masked, control frames
/// of at most 125 bytes, a valid close code, nothing after a close). One
/// input in 20 goes again and again (2 MiB) to a client that does not
/// read: the server's unsent bytes must stay under its backlog cap.
class WebSocketTarget extends AsyncFuzzTarget {
  WebSocketTarget();

  final LiveServer live = LiveServer();

  /// what DoxWebSocket allows to wait unsent: max(4 x 4096, 1 MiB), plus
  /// one frame that is past it
  static const int cap = 1024 * 1024 + 4096 + 14;

  @override
  String get name => 'websocket';

  @override
  Future<void> setUp() => live.start();

  @override
  Future<void> recover() => live.restart();

  static final Uint8List _upgrade = latin1.encode(
    'GET /ws HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n'
    'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
    'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
  );

  /// a client frame, masked with 1 2 3 4 unless [mask] is false
  static List<int> frame(int first, List<int> payload, {bool mask = true}) {
    int n = payload.length;
    List<int> out = <int>[first];
    int bit = mask ? 0x80 : 0;
    if (n < 126) {
      out.add(bit | n);
    } else if (n < 65536) {
      out.addAll(<int>[bit | 126, n >> 8, n & 0xff]);
    } else {
      out.add(bit | 127);
      for (int i = 7; i >= 0; i--) {
        out.add(n >> (8 * i) & 0xff);
      }
    }
    List<int> key = <int>[1, 2, 3, 4];
    if (mask) out.addAll(key);
    for (int i = 0; i < payload.length; i++) {
      out.add(mask ? payload[i] ^ key[i & 3] : payload[i]);
    }
    return out;
  }

  @override
  List<Uint8List> get seeds => <Uint8List>[
    for (List<int> s in <List<int>>[
      frame(0x81, utf8.encode('hello')),
      frame(0x82, List<int>.generate(300, _byte)),
      <int>[
        ...frame(0x01, utf8.encode('frag')),
        ...frame(0x89, utf8.encode('ping in between')),
        ...frame(0x80, utf8.encode('ment')),
      ],
      <int>[
        ...frame(0x89, const <int>[]),
        ...frame(0x8a, const <int>[1]),
      ],
      frame(0x88, <int>[0x03, 0xe8, ...utf8.encode('bye')]),
      frame(0x88, <int>[0x03, 0xed]),
      frame(0x88, const <int>[0x03]),
      frame(0x81, utf8.encode('unmasked'), mask: false),
      frame(0x81, const <int>[0xc3, 0x28]),
      frame(0xc1, utf8.encode('rsv1')),
      frame(0x82, List<int>.filled(5000, 7)),
      // a 64-bit length with the top bit set
      <int>[0x82, 0xff, 0x80, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4],
      <int>[for (int i = 0; i < 30; i++) ...frame(0x89, utf8.encode('p$i'))],
      <int>[
        ...frame(0x02, const <int>[1, 2]),
        ...frame(0x82, const <int>[3]),
      ],
    ])
      Uint8List.fromList(s),
  ];

  static int _byte(int i) => i & 0xff;

  @override
  List<String> get words => <String>[
    latin1.decode(frame(0x89, const <int>[])),
    latin1.decode(frame(0x88, const <int>[3, 0xe8])),
    latin1.decode(frame(0x80, utf8.encode('c'))),
    '\x82\xfe\xff\xff',
    '\x82\xff\x80\x00\x00\x00\x00\x00\x00\x00',
  ];

  @override
  Future<void> check(Uint8List input, Random random) async {
    Uint8List all = Uint8List(_upgrade.length + input.length)
      ..setRange(0, _upgrade.length, _upgrade)
      ..setRange(_upgrade.length, _upgrade.length + input.length, input);
    int pick = random.nextInt(100);
    if (pick < 5) return _flood(all, input);
    ClientEnd end = pick < 25 ? ClientEnd.reset : ClientEnd.halfClose;
    Uint8List answer = await live.send(chunks(all, random), end);
    live.check();
    if (end == ClientEnd.halfClose) _checkFrames(answer);
  }

  /// [input] again and again to a client that reads nothing
  Future<void> _flood(Uint8List all, Uint8List input) async {
    live.app
      ..wsConn = null
      ..maxWsBacklog = 0;
    Socket socket = await live.connect();
    // a small receive buffer: the kernel then holds few pongs, so the
    // server's own backlog grows
    socket.setRawOption(
      RawSocketOption.fromInt(
        RawSocketOption.levelSocket,
        Platform.isMacOS ? 0x1002 : 8,
        4096,
      ),
    );
    // a paused listener: no read at all (backpressure to the kernel)
    StreamSubscription<Uint8List> reads = socket.listen(null)..pause();
    try {
      socket.add(all);
      if (input.isNotEmpty) {
        for (int sent = 0; sent < 2 * 1024 * 1024; sent += input.length) {
          socket.add(input);
        }
      }
      await socket.flush().timeout(const Duration(milliseconds: 200));
    } on Object {
      // the server closed, or the client's buffers are full: both end it
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
    int unsent = live.app.wsConn?.destroyed ?? true
        ? 0
        : live.app.wsConn!.unsent;
    socket.destroy();
    await reads.cancel();
    await live.settle();
    live.check();
    int most = max(unsent, live.app.maxWsBacklog);
    if (most > cap) {
      throw StateError('$most bytes unsent to a client that does not read');
    }
  }

  static void _checkFrames(Uint8List bytes) {
    H1Wire head = H1Wire(bytes)..check();
    if (!head.upgraded) return;
    String text = latin1.decode(bytes);
    int at = text.indexOf('\r\n\r\n') + 4;
    if (text.startsWith('HTTP/', at)) {
      throw StateError(
        'an HTTP answer after the 101: frame bytes were read as a request',
      );
    }
    bool closed = false;
    while (at < bytes.length) {
      if (closed) throw StateError('a frame after the close frame');
      if (bytes.length - at < 2) throw StateError('a cut frame head');
      int b0 = bytes[at];
      int b1 = bytes[at + 1];
      int opcode = b0 & 0x0f;
      if (b1 & 0x80 != 0) throw StateError('a masked server frame');
      if (b0 & 0x70 != 0) throw StateError('reserved bits set');
      int n = b1 & 0x7f;
      int head = 2;
      if (n == 126) {
        n = bytes[at + 2] << 8 | bytes[at + 3];
        head = 4;
      } else if (n == 127) {
        n = 0;
        for (int i = 2; i < 10; i++) {
          n = n << 8 | bytes[at + i];
        }
        head = 10;
      }
      if (at + head + n > bytes.length) throw StateError('a cut frame');
      if (opcode >= 8 && (n > 125 || b0 & 0x80 == 0)) {
        throw StateError('a bad control frame');
      }
      if (opcode == 8) {
        closed = true;
        if (n == 1) throw StateError('a close frame of 1 byte');
        if (n >= 2) {
          int code = bytes[at + head] << 8 | bytes[at + head + 1];
          if (code < 1000 ||
              code == 1004 ||
              code == 1005 ||
              code == 1006 ||
              (code > 1014 && code < 3000) ||
              code > 4999) {
            throw StateError('close code $code');
          }
        }
      }
      if (!<int>[0, 1, 2, 8, 9, 10].contains(opcode)) {
        throw StateError('opcode $opcode');
      }
      at += head + n;
    }
  }
}

Future<void> main(List<String> args) => WebSocketTarget().run(args);
