@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

Future<void> _bind((int, SendPort) start) async {
  start.$2.send(null);
  await DoxHttpServer.bind(start.$1, address: InternetAddress.loopbackIPv4);
}

Future<bool> _isOpen(int port) async {
  try {
    (await Socket.connect('127.0.0.1', port)).destroy();
    return true;
  } on SocketException {
    return false;
  } on OSError {
    // a reset: the port closed during the connect. The next look tells.
    return true;
  }
}

/// `Isolate.immediate` also ends an isolate between two lines with no
/// await. A socket that is open but not in the table of the helper then
/// stays open until the process ends, and its clients get no answer.
void main() {
  test('an isolate that is killed in its bind leaves no open port', () async {
    // the kill comes 0 to 6 ms after the isolate starts
    Set<int> ports = <int>{};
    for (int i = 0; i < 100; i++) {
      ServerSocket free = await ServerSocket.bind('127.0.0.1', 0);
      int port = free.port;
      await free.close();
      ports.add(port);
      ReceivePort started = ReceivePort();
      ReceivePort ended = ReceivePort();
      Isolate isolate = await Isolate.spawn(_bind, (
        port,
        started.sendPort,
      ), onExit: ended.sendPort);
      await started.first;
      Stopwatch wait = Stopwatch()..start();
      while (wait.elapsedMicroseconds < i * 60) {}
      isolate.kill(priority: Isolate.immediate);
      await ended.first;
    }
    // the helper of each isolate needs up to a second or two
    for (int i = 0; i < 50 && ports.isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (int port in ports.toList()) {
        if (!await _isOpen(port)) ports.remove(port);
      }
    }
    expect(ports, isEmpty);
    // macOS: a bind takes a lock that all Dart processes share, so the kills
    // would slow down the other tests
  }, skip: Platform.isLinux ? false : 'only for Linux');
}
