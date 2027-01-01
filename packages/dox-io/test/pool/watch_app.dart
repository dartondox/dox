// Run by watch_test in a process of its own. A watch with an open socket, and
// then the end of main: the process must end too.
import 'dart:io';
import 'dart:isolate';

import 'fake_driver.dart';

Future<void> main() async {
  ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
  ReceivePort said = ReceivePort();
  FakeListener listener = FakeListener(said.sendPort);
  engine.openWatch('app ${numberOf(said.sendPort)}', listener);
  listener.say('connect ${FakeSettings(server.port).key}');
  await said.firstWhere((Object? line) => line == 'connected');
  await server.close();
  print('ok');
}
