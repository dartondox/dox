// One port in N isolates: requests per second and the share of each
// isolate. Not a test, and not in CI. For Windows (one shared listening
// socket), but it runs on every OS.
//
//   dart run tool/shared_port_bench.dart [isolates] [connections] [seconds]
//
// The load runs in a second process (this script with `load`): keep-alive
// clients, one request in flight each, a new connection every 100
// requests (so the accept path counts too).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_http_server/dox_http_server.dart';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && args[0] == 'load') {
    await Load(
      int.parse(args[1]),
      int.parse(args[2]),
      int.parse(args[3]),
    ).run();
    return;
  }
  int isolates = args.isNotEmpty
      ? int.parse(args[0])
      : Platform.numberOfProcessors;
  int connections = args.length > 1 ? int.parse(args[1]) : 64;
  int seconds = args.length > 2 ? int.parse(args[2]) : 10;
  ServerSocket probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  int port = probe.port;
  await probe.close();

  ReceivePort counts = ReceivePort();
  List<int> served = List<int>.filled(isolates, 0);
  int ready = 0;
  Completer<void> allReady = Completer<void>();
  counts.listen((Object? m) {
    List<int> pair = m! as List<int>;
    if (pair[1] < 0) {
      if (++ready == isolates) allReady.complete();
      return;
    }
    served[pair[0]] = pair[1];
  });
  for (int i = 0; i < isolates; i++) {
    await Isolate.spawn(serve, <Object>[port, i, counts.sendPort]);
  }
  await allReady.future;

  Process load = await Process.start(Platform.resolvedExecutable, <String>[
    Platform.script.toFilePath(),
    'load',
    '$port',
    '$connections',
    '$seconds',
  ]);
  unawaited(stderr.addStream(load.stderr));
  String result = await load.stdout.transform(utf8.decoder).join();
  await load.exitCode;
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  int total = served.fold(0, (int a, int b) => a + b);
  stdout.writeln(
    'isolates $isolates, connections $connections: ${result.trim()}',
  );
  for (int i = 0; i < isolates; i++) {
    double share = total == 0 ? 0 : served[i] * 100 / total;
    stdout.writeln('  isolate $i: ${served[i]} (${share.toStringAsFixed(1)}%)');
  }
  exit(0);
}

/// a server isolate: sends [id, -1] once bound, then [id, count] each second
Future<void> serve(List<Object> args) async {
  int port = args[0] as int;
  int id = args[1] as int;
  SendPort out = args[2] as SendPort;
  DoxHttpServer server = await DoxHttpServer.bind(
    port,
    address: InternetAddress.loopbackIPv4,
  );
  int count = 0;
  server.listen((HttpRequest req) {
    count++;
    req.response.write('ok');
    req.response.close();
  });
  out.send(<int>[id, -1]);
  Timer.periodic(
    const Duration(seconds: 1),
    (Timer _) => out.send(<int>[id, count]),
  );
}

/// keep-alive clients for [seconds]: prints the requests per second
class Load {
  Load(this.port, this.connections, this.seconds);

  final int port;
  final int connections;
  final int seconds;
  int done = 0;
  bool stop = false;

  static final List<int> request = latin1.encode(
    'GET / HTTP/1.1\r\nHost: x\r\n\r\n',
  );

  Future<void> run() async {
    Stopwatch clock = Stopwatch()..start();
    Timer(Duration(seconds: seconds), () => stop = true);
    await Future.wait(<Future<void>>[
      for (int i = 0; i < connections; i++) client(),
    ]);
    double rate = done * 1000 / clock.elapsedMilliseconds;
    stdout.writeln('${rate.toStringAsFixed(0)} req/s');
  }

  Future<void> client() async {
    while (!stop) {
      Socket s = await Socket.connect(InternetAddress.loopbackIPv4, port);
      StreamIterator<List<int>> it = StreamIterator<List<int>>(s);
      for (int k = 0; k < 100 && !stop; k++) {
        s.add(request);
        // the answer is small: one read holds it
        if (!await it.moveNext()) break;
        done++;
      }
      await it.cancel();
      s.destroy();
    }
  }
}
