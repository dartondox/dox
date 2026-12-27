import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/tls.dart';

/// What an isolate must do with a connection that it borrows.
typedef Task = ({
  SendPort reply,
  // hears when the isolate is about to borrow
  SendPort? ready,
  int ticket,
  int fd,
  bool shake,
  int rounds,
  int size,
  bool reversed,
  bool stay,
});

/// A client on a socket and a [Tls] that both have an owner elsewhere.
class Line {
  Line(this.tls, this._fd);

  final Tls tls;
  final int _fd;
  final Uint8List _raw = Uint8List(1 << 16);
  final Uint8List _data = Uint8List(1 << 16);

  static Future<void> _pause() =>
      Future<void>.delayed(const Duration(microseconds: 200));

  Future<int> _receive() async {
    while (true) {
      int got = c.recvAt(_fd, _raw, 0, _raw.length);
      if (got >= 0) return got;
      if (!c.isWait(c.errno())) throw StateError('recv: ${c.errno()}');
      await _pause();
    }
  }

  Future<void> _sendOut() async {
    Uint8List out = Uint8List.fromList(Tls.outBytes);
    Tls.outClear();
    int at = 0;
    while (at < out.length) {
      int sent = c.sendPartAt(_fd, out, at, out.length - at);
      if (sent > 0) at += sent;
      if (sent >= 0) continue;
      if (!c.isWait(c.errno())) throw StateError('send: ${c.errno()}');
      await _pause();
    }
  }

  Future<void> shake() async {
    int from = 0;
    int to = 0;
    while (true) {
      int result = tls.handshake(_raw, from, to);
      from += Tls.used;
      await _sendOut();
      if (result == 1 && from == to) return;
      if (result != Tls.wait) throw StateError('handshake: $result');
      from = 0;
      to = await _receive();
      if (to == 0) throw StateError('the end in the handshake');
    }
  }

  /// Sends [size] bytes, and checks the answer: the same bytes, or with
  /// [reversed] those of `openssl s_server -rev`.
  Future<void> echo(int size, {required bool reversed}) async {
    Random random = Random();
    Uint8List data = Uint8List(size);
    for (int i = 0; i < size; i++) {
      data[i] = 97 + random.nextInt(26);
    }
    if (reversed) data[size - 1] = 10;
    if (!tls.write(data)) throw StateError('write: ${tls.failure}');
    // at the same time: the other side stops to read when no one reads its
    // answer
    Future<void> sent = _sendOut();
    int count = 0;
    while (count < size) {
      int from = 0;
      int to = await _receive();
      if (to == 0) throw StateError('the end in the data');
      while (true) {
        int n = tls.read(_raw, from, to, _data);
        from += Tls.used;
        if (n == Tls.wait) break;
        if (n <= 0) throw StateError('read: $n ${tls.failure}');
        for (int i = 0; i < n; i++, count++) {
          int at = reversed && count < size - 1 ? size - 2 - count : count;
          if (_data[i] != data[at]) throw StateError('byte $count is wrong');
        }
      }
    }
    await sent;
  }

  /// Borrows, does the [task] and gives back: 'ok', or what was wrong.
  static Future<void> run(Task task) async {
    String result = 'ok';
    try {
      c.startup();
      // It makes the output of this isolate, with its finalizer. A kill while a
      // finalizer is made can crash the VM: `Isolate.kill` can stop
      // `List.add` in the SDK between its two steps.
      Tls.outClear();
      task.ready?.send(null);
      Tls tls = Tls.borrow(task.ticket);
      Line line = Line(tls, task.fd);
      if (task.shake) await line.shake();
      for (int i = 0; i < task.rounds; i++) {
        await line.echo(i.isEven ? task.size : 1 + i, reversed: task.reversed);
      }
      if (!tls.idle) result = 'not idle';
      if (!task.stay) tls.close();
    } on Object catch (error, stack) {
      result = '$error\n$stack';
    }
    task.reply.send(result);
    // an open port keeps the isolate alive
    if (task.stay) await ReceivePort().first;
  }
}

/// For `Isolate.spawnUri`, whose messages have only simple types.
Future<void> main(List<String> args, List<Object?> task) => Line.run((
  reply: task[0] as SendPort,
  ready: task[1] as SendPort?,
  ticket: task[2] as int,
  fd: task[3] as int,
  shake: task[4] as bool,
  rounds: task[5] as int,
  size: task[6] as int,
  reversed: task[7] as bool,
  stay: task[8] as bool,
)).whenComplete(() => stdout.flush());
