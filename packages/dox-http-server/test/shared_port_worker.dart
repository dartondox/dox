// A server for the tests of one port in many isolates. It runs in an
// isolate of the test's group (Isolate.spawn, see [startWorker]) or in its
// own group (Isolate.spawnUri runs main).
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_http_server/dox_http_server.dart';

/// args: port, id, then optional: certificate path, key path,
/// maxConnections ('' for none). Sends its command port (or 'error: ...'
/// when the bind fails) to [out]. The command 'close' closes the server
/// and sends 'closed'. The command 'crash' ends the isolate.
Future<void> main(List<String> args, SendPort out) async {
  int port = int.parse(args[0]);
  String id = args[1];
  DoxTlsOptions? tls;
  if (args.length > 3 && args[2].isNotEmpty) {
    tls = DoxTlsOptions(certificatePath: args[2], keyPath: args[3]);
  }
  int? max = args.length > 4 ? int.tryParse(args[4]) : null;
  DoxHttpServer server;
  try {
    server = await DoxHttpServer.bind(
      port,
      address: InternetAddress.loopbackIPv4,
      tls: tls,
      maxConnections: max,
    );
  } catch (e) {
    out.send('error: $e');
    return;
  }
  _Worker worker = _Worker(id, server, out);
  server.listen(worker.answer);
  out.send(worker.commands.sendPort);
}

/// [main] for Isolate.spawn: [message] is the args and the reply port
Future<void> startWorker(List<Object> message) =>
    main(message[0] as List<String>, message[1] as SendPort);

class _Worker {
  _Worker(this.id, this.server, this.out) {
    commands.listen(_onCommand);
  }

  final String id;
  final DoxHttpServer server;
  final SendPort out;
  final ReceivePort commands = ReceivePort();

  /// the `?n=` tags of the requests that came, for a failure message
  final List<String> seen = <String>[];

  /// answers with the id; `?work=<ms>` holds the isolate that long first,
  /// so the other isolates take the next clients
  void answer(HttpRequest req) {
    String? tag = req.uri.queryParameters['n'];
    if (tag != null) seen.add(tag);
    int work = int.tryParse(req.uri.queryParameters['work'] ?? '') ?? 0;
    Stopwatch busy = Stopwatch()..start();
    while (busy.elapsedMilliseconds < work) {}
    req.response.write(id);
    req.response.close();
  }

  Future<void> _onCommand(Object? message) async {
    if (message == 'stats') {
      HttpConnectionsInfo info = server.connectionsInfo();
      out.send(
        '$id: open ${info.total}, requests ${seen.length}: ${seen.join(',')}',
      );
      return;
    }
    if (message == 'crash') {
      // uncaught: the isolate dies with its sockets open
      Timer.run(() => throw StateError('crash'));
    }
    if (message != 'close') return;
    await server.close(force: true);
    commands.close();
    out.send('closed');
  }
}

/// A server in another isolate: [id] answers, [close] closes it.
class Worker {
  Worker._(this.id, this._replies, this._commands);

  /// the isolate dies of an uncaught error, with no close
  void crash() => _commands.send('crash');

  final String id;
  final StreamIterator<Object?> _replies;
  final SendPort _commands;

  /// [groups]: in its own isolate group (Isolate.spawnUri), else in this
  /// group. Throws the bind error of the worker.
  static Future<Worker> start(
    int port,
    String id, {
    bool groups = false,
    String cert = '',
    String key = '',
    int? maxConnections,
  }) async {
    ReceivePort replies = ReceivePort();
    List<String> args = <String>[
      '$port',
      id,
      cert,
      key,
      maxConnections == null ? '' : '$maxConnections',
    ];
    if (groups) {
      await Isolate.spawnUri(
        File('test/shared_port_worker.dart').absolute.uri,
        args,
        replies.sendPort,
        packageConfig: await Isolate.packageConfig,
      );
    } else {
      await Isolate.spawn(startWorker, <Object>[args, replies.sendPort]);
    }
    StreamIterator<Object?> it = StreamIterator<Object?>(replies);
    if (!await it.moveNext().timeout(const Duration(seconds: 60))) {
      throw StateError('worker $id sent nothing');
    }
    Object? first = it.current;
    if (first is! SendPort) {
      replies.close();
      throw StateError('worker $id: $first');
    }
    return Worker._(id, it, first);
  }

  /// what the worker served (see _Worker.seen)
  Future<String> stats() async {
    _commands.send('stats');
    if (!await _replies.moveNext().timeout(const Duration(seconds: 20))) {
      return '$id: gone';
    }
    return '${_replies.current}';
  }

  Future<void> close() async {
    _commands.send('close');
    await _replies.moveNext().timeout(const Duration(seconds: 20));
    await _replies.cancel();
  }
}

/// a port no socket holds now
Future<int> freePort() async {
  while (true) {
    ServerSocket s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    int port = s.port;
    await s.close();
    // the OS can give one port two times
    if (_given.add(port)) return port;
  }
}

final Set<int> _given = <int>{};
