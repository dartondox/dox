import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/app.dart';
import 'package:dox_core/isolate/dox_isolate_groups.dart';
import 'package:dox_core/isolate/group_identity.dart';

/// Runs the app of `dox serve`, so a saved file goes live with no restart
/// of the process.
///
/// The first isolate of the process stays here and never runs app code.
/// It runs `main()` of the app in another isolate. After a change, `dox
/// serve` compiles the app to a kernel file and calls [startMethod] with
/// it. The new code then starts in an isolate group of its own, like after
/// a restart: the config, every static, the container, the providers and
/// the routes are new. When it serves, `dox serve` calls [stopMethod]: the
/// open requests of the old code end, then its providers shut down.
///
/// New code that does not start changes nothing: the old one goes on.
///
/// This is no hot reload of the Dart VM. That one keeps memory of the old
/// code at each reload. Here the memory of a group is free again when the
/// group ends.
///
/// Internal, and only for `dox serve`: it starts a small file that calls
/// [run] with the `main` of `bin/server.dart`. An app without that file
/// (production, tests) never runs this.
class LiveServer {
  LiveServer(this.main, this.args);

  /// The service extension that starts the app from the kernel file in the
  /// parameter `kernel`.
  static const String startMethod = 'ext.dox.live.start';

  /// The service extension that stops the app that ran before the last
  /// start.
  static const String stopMethod = 'ext.dox.live.stop';

  /// The most time for `main()` of the app to start the server.
  static Duration startTimeout = const Duration(seconds: 30);

  /// The most time for open requests and `shutdown()` of the providers.
  /// It is the time that `dox serve` gives a server before a restart.
  static Duration stopTimeout = const Duration(seconds: 5);

  /// In the isolate that runs the app: where it says that it serves
  static SendPort? _supervisor;

  /// In the isolate that runs the app: `main()`
  static Function? _main;
  static List<String> _args = const <String>[];

  /// `main()` of the app: with or without the list of arguments
  final Function main;
  final List<String> args;

  /// the app that serves, and the one before it until it stopped
  _LiveApp? _app;
  _LiveApp? _old;

  /// the first start, a change must wait for it
  Future<String?>? _first;

  /// Runs the app. [message] is null in the first isolate of the process.
  /// In an isolate that [start] made from a kernel file it is the port of
  /// the first isolate.
  static Future<void> run(
    Function main,
    List<String> args, [
    Object? message,
  ]) async {
    if (message is SendPort) return _runApp((main, args, message));
    // an isolate with no open port ends, and with this one the process
    ReceivePort();
    LiveServer live = LiveServer(main, args);
    registerExtension(startMethod, live._onStart);
    registerExtension(stopMethod, live._onStop);
    live._first = live.start();
    String? error = await live._first;
    if (error != null) _LiveApp.crash(error);
  }

  /// `startServer()` calls it when the server listens. It does nothing
  /// when the app does not run in a [LiveServer].
  static void serving() {
    _supervisor?.send(true);
  }

  /// The isolates of `CoreFlags.isolateGroups`. In a [LiveServer] they all
  /// share the group of the app: one hot reload then reaches all of them.
  static DoxIsolateGroups isolateGroups(Uri snapshot) {
    Function? main = _main;
    if (main == null) return DoxIsolateGroups(snapshot);
    return _LiveGroups(snapshot, main, _args);
  }

  /// Runs the app in a new isolate and waits until it serves: from
  /// [kernel], or the code of this group when it is null. Gives the error
  /// when it does not serve. Then nothing of it runs any more, and the app
  /// that serves now goes on.
  Future<String?> start([Uri? kernel]) async {
    await stopOld();
    _LiveApp app = _LiveApp();
    String? error = await app.start(this, kernel, startTimeout);
    if (error != null) {
      await app.stop(stopTimeout);
      return error;
    }
    _old = _app;
    _app = app;
    return null;
  }

  /// Stops the app that ran before the last [start]: no new requests, the
  /// open ones end, the providers shut down. After [stopTimeout] it is
  /// killed.
  Future<void> stopOld() async {
    _LiveApp? old = _old;
    _old = null;
    await old?.stop(stopTimeout);
  }

  /// Stops every app.
  Future<void> stop() async {
    await stopOld();
    _old = _app;
    _app = null;
    await stopOld();
  }

  Future<ServiceExtensionResponse> _onStart(
    String method,
    Map<String, String> parameters,
  ) async {
    await _first;
    return _answer(await start(Uri.file(parameters['kernel']!)));
  }

  Future<ServiceExtensionResponse> _onStop(
    String method,
    Map<String, String> parameters,
  ) async {
    await stopOld();
    return _answer(null);
  }

  ServiceExtensionResponse _answer(String? error) {
    return ServiceExtensionResponse.result(
      jsonEncode(<String, Object?>{'error': error}),
    );
  }

  static Future<void> _runApp((Function, List<String>, SendPort) app) async {
    _main = app.$1;
    _args = app.$2;
    _supervisor = app.$3;
    // the isolate still ends on its own when `main()` starts no server
    RawReceivePort stops = RawReceivePort(_stopApp)..keepIsolateAlive = false;
    app.$3.send(stops.sendPort);
    await _callMain(app.$1, app.$2);
  }

  static Future<void> _stopApp(SendPort reply) async {
    try {
      await Dox().stop();
    } finally {
      reply.send(true);
    }
  }

  static Future<void> _runWorker((Function, List<String>) app) async {
    await _callMain(app.$1, app.$2);
  }

  static Future<void> _callMain(Function main, List<String> args) async {
    dynamic ended = main is Function(List<String>)
        ? main(args)
        : (main as Function())();
    if (ended is Future) await ended;
  }
}

/// One run of the app: the isolate that runs `main()`, seen from the
/// [LiveServer] of its group.
class _LiveApp {
  final ReceivePort _events = ReceivePort();
  final Completer<void> _gone = Completer<void>();

  /// Completes with null when the app serves, or with the error.
  final Completer<String?> served = Completer<String?>();

  Isolate? _isolate;
  SendPort? _stop;
  bool _stopping = false;

  /// Starts `main()` of [server] and waits until it serves. Gives the error
  /// when it does not.
  Future<String?> start(LiveServer server, Uri? kernel, Duration limit) async {
    _events.listen(_onEvent);
    try {
      _isolate = await _spawn(server, kernel);
    } on IsolateSpawnException catch (error) {
      _events.close();
      _gone.complete();
      return error.message;
    }
    Timer timer = Timer(limit, _late);
    String? error = await served.future;
    timer.cancel();
    return error;
  }

  void _late() => _failed('the server did not start in time');

  /// An error does not end the isolate: it still has to stop the isolates
  /// and providers that it started.
  Future<Isolate> _spawn(LiveServer server, Uri? kernel) {
    if (kernel == null) {
      return Isolate.spawn(
        LiveServer._runApp,
        (server.main, server.args, _events.sendPort),
        debugName: 'main',
        errorsAreFatal: false,
        onError: _events.sendPort,
        onExit: _events.sendPort,
      );
    }
    return Isolate.spawnUri(
      kernel,
      server.args,
      _events.sendPort,
      debugName: 'main',
      errorsAreFatal: false,
      onError: _events.sendPort,
      onExit: _events.sendPort,
    );
  }

  void _onEvent(Object? event) {
    if (event is SendPort) {
      _stop = event;
    } else if (event == true) {
      if (!served.isCompleted) served.complete(null);
    } else if (event is List<Object?>) {
      _failed('${event[0]}\n${event[1]}');
    } else {
      // null: the isolate ended
      _events.close();
      _gone.complete();
      _failed('main() ended and the server did not start');
    }
  }

  void _failed(String error) {
    if (_stopping) return;
    if (!served.isCompleted) {
      served.complete(error);
    } else {
      crash(error);
    }
  }

  /// Ends the process, like an error that `main()` does not catch.
  static Never crash(String error) {
    stderr.writeln('Unhandled exception:\n$error');
    exit(255);
  }

  Future<void> stop(Duration timeout) async {
    _stopping = true;
    SendPort? stop = _stop;
    if (stop != null && !_gone.isCompleted) {
      ReceivePort reply = ReceivePort();
      stop.send(reply.sendPort);
      await Future.any(<Future<Object?>>[reply.first, _gone.future])
          .timeout(timeout, onTimeout: _nothing);
      reply.close();
    }
    _isolate?.kill(priority: Isolate.immediate);
    await _gone.future;
  }

  static void _nothing() {}
}

/// `DoxIsolateGroups` for a [LiveServer]: each isolate runs `main()` too,
/// but all of them in one isolate group.
class _LiveGroups extends DoxIsolateGroups {
  _LiveGroups(super.snapshot, this.main, this.args);

  final Function main;
  final List<String> args;

  @override
  Future<Isolate> launch(
    GroupIdentity identity,
    SendPort error,
    SendPort exit,
  ) {
    return Isolate.spawn(
      LiveServer._runWorker,
      (main, args),
      debugName: identity.debugName,
      onError: error,
      onExit: exit,
    );
  }
}
