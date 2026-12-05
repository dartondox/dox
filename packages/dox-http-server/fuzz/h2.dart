import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'src/async_fuzz_target.dart';
import 'src/h2_frames.dart';
import 'src/live_server.dart';

/// HTTP/2 frames after the client preface and an empty SETTINGS, through
/// a live server (h2c with prior knowledge). The changes know the frame
/// layout: they change the type, flags, length, stream id or payload of
/// one frame, repeat, drop, move or splice frames, or change raw bytes.
/// The frames the server sends back must be whole and their header blocks
/// must decode.
class H2Target extends AsyncFuzzTarget {
  H2Target();

  final LiveServer live = LiveServer();

  @override
  String get name => 'h2';

  @override
  Future<void> setUp() => live.start();

  @override
  Future<void> recover() => live.restart();

  static final Uint8List _start = Uint8List.fromList(<int>[
    ...latin1.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'),
    ...H2Frames.frame(4, 0, 0, const <int>[]),
  ]);

  @override
  List<Uint8List> get seeds => H2Frames.seeds();

  @override
  List<String> get words => const <String>[
    '\x00\x00\x00\x01\x00\x00\x00\x00\x00',
    '\x00\x00\x04\x08\x00\x00\x00\x00\x00\x7f\xff\xff\xff',
    '\x00\x00\x04\x03\x00\x00\x00\x00\x01\x00\x00\x00\x08',
    ':path',
    '\x3f\xe1\x1f',
  ];

  @override
  Uint8List mutate(List<Uint8List> pool, Random random) {
    if (random.nextInt(3) == 0) return super.mutate(pool, random);
    List<Uint8List>? frames = H2Frames.split(pool[random.nextInt(pool.length)]);
    if (frames == null || frames.isEmpty) return super.mutate(pool, random);
    int i = random.nextInt(frames.length);
    Uint8List f = Uint8List.fromList(frames[i]);
    switch (random.nextInt(14)) {
      case 11 || 12 || 13:
        f = H2Frames.mutateFields(f, random) ?? f;
      case 0:
        f[3] = random.nextInt(11);
      case 1:
        f[4] ^= 1 << random.nextInt(8);
      case 2:
        f.buffer.asByteData().setUint32(
          5,
          <int>[0, 1, 2, 3, 5, 0x7fffffff, random.nextInt(9)][random.nextInt(
            7,
          )],
        );
      case 3:
        // a length that does not match the payload
        int n = f[0] << 16 | f[1] << 8 | f[2];
        n = max(0, n + random.nextInt(9) - 4);
        f
          ..[1] = n >> 8 & 0xff
          ..[2] = n & 0xff;
      case 4:
        frames.insert(i, f);
      case 5:
        frames.removeAt(i);
        return H2Frames.join(frames);
      case 6:
        if (frames.length > 1) {
          int j = random.nextInt(frames.length);
          Uint8List t = frames[j];
          frames[j] = f;
          f = t;
        }
      case 7:
        List<Uint8List>? other = H2Frames.split(
          pool[random.nextInt(pool.length)],
        );
        if (other != null && other.isNotEmpty) {
          frames.insert(i, other[random.nextInt(other.length)]);
        }
      case 8:
        // a flood of one frame
        for (int k = random.nextInt(40); k > 0; k--) {
          frames.insert(i, f);
        }
      default:
        if (f.length > 9) {
          int at = 9 + random.nextInt(f.length - 9);
          f[at] = random.nextBool() ? random.nextInt(256) : f[at] ^ 1;
        }
    }
    frames[i] = f;
    Uint8List out = H2Frames.join(frames);
    return out.length > 64 * 1024 ? pool.first : out;
  }

  @override
  Future<void> check(Uint8List input, Random random) async {
    Uint8List all = Uint8List(_start.length + input.length)
      ..setRange(0, _start.length, _start)
      ..setRange(_start.length, _start.length + input.length, input);
    int pick = random.nextInt(100);
    ClientEnd end = pick < 2
        ? ClientEnd.stay
        : pick < 25
        ? ClientEnd.reset
        : ClientEnd.halfClose;
    Uint8List answer = await live.sendAndWait(chunks(all, random), end);
    live.check();
    if (end != ClientEnd.reset) H2Frames.checkAnswer(answer);
  }
}

Future<void> main(List<String> args) => H2Target().run(args);
