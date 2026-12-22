import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';

/// A program for the idle test of `server_test.dart`: it prints the CPU ticks
/// that a server with one idle connection used in 2 seconds. 100 ticks are one
/// second.
///
/// It is a process of its own, because the OS counts the CPU time of a process:
/// in the one of the tests, the other test files run at the same time.
Future<void> main() async {
  DoxHttpServer server = await DoxHttpServer.bind(
    0,
    address: InternetAddress.loopbackIPv4,
  );
  server.listen((HttpRequest req) => req.response.close());
  // an idle keep-alive connection is open too
  Socket idle = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  // the start of the VM is not idle
  await Future<void>.delayed(const Duration(seconds: 1));
  int before = cpuTicks();
  await Future<void>.delayed(const Duration(seconds: 2));
  print(cpuTicks() - before);
  idle.destroy();
  await server.close(force: true);
}

/// CPU ticks (utime + stime, 100 a second) of this process
int cpuTicks() {
  if (Platform.isMacOS) {
    // no /proc: ps gives the CPU time as [h:]m:ss.cc
    String t =
        (Process.runSync('ps', <String>['-o', 'time=', '-p', '$pid']).stdout
                as String)
            .trim();
    List<String> parts = t.split(':');
    double seconds = 0;
    for (String part in parts) {
      seconds = seconds * 60 + double.parse(part);
    }
    return (seconds * 100).round();
  }
  List<String> f = File('/proc/self/stat')
      .readAsStringSync()
      .split(') ')[1]
      .split(' ');
  return int.parse(f[11]) + int.parse(f[12]);
}
