// Sockets of dox_io against those of dart:io. `tool/bench.sh` runs all of it.
//
//   bench server <io|dox> <port>
//   bench client <io|dox> <port> <case> <connections> <seconds> <isolates>
//
// The cases: echo (64 bytes there and back, one after the other on each
// connection), download and upload (as much as goes), connect (connect, one
// byte there and back, close).
import 'dart:async';
import 'dart:io' as io;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_io/dox_io.dart' as dox;

const int _echo = 0;
const int _download = 1;
const int _upload = 2;

Future<void> main(List<String> args) async {
  if (args.length == 3 && args[0] == 'server') {
    await _Server(args[1]).run(int.parse(args[2]));
  } else if (args.length == 7 && args[0] == 'client') {
    await _load(args);
  } else {
    io.stderr.writeln('See the start of tool/bench.dart.');
    io.exitCode = 64;
  }
}

/// The first byte of a client says what it wants.
final class _Server {
  _Server(this._kind);

  final String _kind;

  Future<void> run(int port) async {
    Stream<io.Socket> clients = _kind == 'dox'
        ? await dox.ServerSocket.bind('127.0.0.1', port, backlog: 4096)
        : await io.ServerSocket.bind('127.0.0.1', port, backlog: 4096);
    await for (io.Socket client in clients) {
      _Session(client);
    }
  }
}

final class _Session {
  _Session(this._socket) {
    _socket.setOption(io.SocketOption.tcpNoDelay, true);
    unawaited(_socket.done.then<void>(_ignore, onError: _ignore));
    _socket.listen(_onData, onDone: _socket.destroy, onError: _ignore);
  }

  final io.Socket _socket;
  int _mode = -1;

  void _onData(Uint8List data) {
    if (_mode >= 0) {
      if (_mode == _echo) _socket.add(data);
      return;
    }
    _mode = data[0];
    if (_mode == _download) unawaited(_send());
    if (data.length > 1) _onData(Uint8List.sublistView(data, 1));
  }

  Future<void> _send() async {
    Uint8List part = Uint8List(64 * 1024);
    try {
      while (true) {
        _socket.add(part);
        await _socket.flush();
      }
    } on Object {
      // the client left
    }
  }

  static void _ignore(Object? _) {}
}

Future<void> _load(List<String> args) async {
  int seconds = int.parse(args[5]);
  int isolates = int.parse(args[6]);
  int connections = int.parse(args[4]);
  if (isolates > connections) isolates = connections;
  List<Future<int>> counts = <Future<int>>[
    for (int i = 0; i < isolates; i++)
      _spawn(args[1], int.parse(args[2]), args[3], (
        count: connections ~/ isolates + (i < connections % isolates ? 1 : 0),
        seconds: seconds,
      )),
  ];
  int total = 0;
  for (int count in await Future.wait(counts)) {
    total += count;
  }
  bool bytes = args[3] == 'download' || args[3] == 'upload';
  String rate = bytes
      ? '${total ~/ seconds ~/ 1000000} MB/s'
      : '${total ~/ seconds} per second';
  io.stdout.writeln('${args[3]} ${args[4]}: $rate');
}

Future<int> _spawn(
  String kind,
  int port,
  String name,
  ({int count, int seconds}) load,
) => Isolate.run(() => _Client(kind, port, name, load.seconds).run(load.count));

final class _Client {
  _Client(this._kind, this._port, this._case, this._seconds);

  final String _kind;
  final int _port;
  final String _case;
  final int _seconds;
  int _count = 0;
  bool _over = false;

  Future<io.Socket> _connect() async {
    io.Socket socket = _kind == 'dox'
        ? await dox.Socket.connect('127.0.0.1', _port)
        : await io.Socket.connect('127.0.0.1', _port);
    socket.setOption(io.SocketOption.tcpNoDelay, true);
    unawaited(
      socket.done.then<void>(_Session._ignore, onError: _Session._ignore),
    );
    return socket;
  }

  Future<int> run(int connections) async {
    List<io.Socket> sockets = <io.Socket>[];
    Future<void> work;
    if (_case == 'connect') {
      work = Future.wait(<Future<void>>[
        for (int i = 0; i < connections; i++) _reconnect(),
      ]);
    } else {
      for (int i = 0; i < connections; i++) {
        sockets.add(await _connect());
      }
      sockets.forEach(_start);
      work = Future<void>.value();
    }
    // a warm-up of one second
    await Future<void>.delayed(const Duration(seconds: 1));
    _count = 0;
    await Future<void>.delayed(Duration(seconds: _seconds));
    int count = _count;
    _over = true;
    for (io.Socket socket in sockets) {
      socket.destroy();
    }
    await work;
    return count;
  }

  void _start(io.Socket socket) {
    switch (_case) {
      case 'echo':
        Uint8List message = Uint8List(64);
        int left = 64;
        socket.listen((Uint8List data) {
          left -= data.length;
          if (left > 0) return;
          left = 64;
          _count++;
          socket.add(message);
        }, onError: _Session._ignore);
        socket
          ..add(<int>[_echo])
          ..add(message);
      case 'download':
        socket
          ..listen(
            (Uint8List data) => _count += data.length,
            onError: _Session._ignore,
          )
          ..add(<int>[_download]);
      case 'upload':
        socket.listen(null, onError: _Session._ignore);
        unawaited(_send(socket));
      default:
        throw ArgumentError.value(_case, 'case');
    }
  }

  Future<void> _send(io.Socket socket) async {
    socket.add(<int>[_upload]);
    Uint8List part = Uint8List(64 * 1024);
    try {
      while (!_over) {
        socket.add(part);
        await socket.flush();
        _count += part.length;
      }
    } on Object {
      // the end
    }
  }

  Future<void> _reconnect() async {
    while (!_over) {
      io.Socket socket = await _connect();
      socket.add(<int>[_echo, 1]);
      await socket.first;
      socket.destroy();
      _count++;
    }
  }
}
