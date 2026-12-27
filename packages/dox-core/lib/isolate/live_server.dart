import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/app.dart';
import 'package:dox_core/isolate/dox_isolate_groups.dart';
import 'package:dox_core/isolate/group_identity.dart';
import 'package:dox_core/isolate/isolate_spawner.dart';
import 'package:dox_core/isolate/live_hold.dart';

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

  /// The service extension that stops an app that did not serve yet,
  /// because newer code is there. The call of [startMethod] then gives an
  /// error.
  static const String cancelMethod = 'ext.dox.live.cancel';

  /// The service extensions for [hold] and [release].
  static const String holdMethod = 'ext.dox.live.hold';
  static const String releaseMethod = 'ext.dox.live.release';

  /// The most time for the open requests ([drainLimit]) and for
  /// `shutdown()` of the providers together. Then the app is killed.
  static Duration stopTimeout = const Duration(seconds: 7);

  /// The most time for open requests under `dox serve`, null without it.
  /// It is short: a developer waits for it, and an open event stream never
  /// ends on its own.
  static Duration? drainLimit = Platform.environment['DOX_SERVE'] == '1'
      ? const Duration(seconds: 3)
      : null;

  /// How long open requests may take at a stop: [timeout] of the config, or
  /// [drainLimit] when that is shorter.
  static Duration drainTime(Duration timeout) {
    Duration? limit = drainLimit;
    return limit == null || timeout < limit ? timeout : limit;
  }

  /// How long a change waits for the first start of the app.
  static const Duration _firstLimit = Duration(seconds: 3);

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

  /// the app that starts now and does not serve yet
  _LiveApp? _starting;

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
    registerExtension(cancelMethod, live._onCancel);
    registerExtension(holdMethod, live._onHold);
    registerExtension(releaseMethod, live._onHold);
    live._watchSignals();
    String? error = await live.startFirst();
    if (error != null) _LiveApp.crash(error);
  }

  /// True in the isolate of the app that a [LiveServer] runs. Its first
  /// isolate handles SIGTERM and SIGINT, also for an app that just starts or
  /// stops.
  static bool get handlesSignals => _supervisor != null;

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
  /// that serves now goes on. There is no time limit: an app can need
  /// minutes to start, and only the developer knows if it hangs.
  Future<String?> start([Uri? kernel]) async {
    int cancels = _cancels;
    await stopOld();
    if (_cancels != cancels) return _LiveApp.replaced;
    _LiveApp app = _starting = _LiveApp();
    String? error = await app.start(this, kernel);
    _starting = null;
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
    await old?.stop(stopTimeout, moved: true);
    // only now: a Ctrl+C during the stop must wait for it too
    if (identical(_old, old)) _old = null;
  }

  /// New requests wait for the next [start], see [LiveHold].
  void hold() => _tell('hold');

  /// No newer code comes: the requests that wait get an answer.
  void release() => _tell('release');

  void _tell(String command) {
    _app?.tell(command);
    // the app that starts now holds too: a newer save replaces it soon
    _starting?.tell(command);
  }

  /// Stops the app that starts now, so [start] gives an error.
  void cancel() {
    // also while start() waits for the old app
    _cancels++;
    _starting?.cancel();
  }

  int _cancels = 0;

  /// The [start] of the process itself.
  Future<String?> startFirst() => _first = start();

  /// A [start] for newer code. It waits for the first one. Null in the
  /// result: there is no error. It throws when nothing serves yet.
  Future<String?> startNext([Uri? kernel]) async {
    int cancels = _cancels;
    // Its error does not matter here: it ends the process
    await _first?.timeout(_firstLimit, onTimeout: _nothing);
    if (_cancels != cancels) return _LiveApp.replaced;
    // Nothing serves yet, so nothing is lost when `dox serve` restarts the
    // process. This one may hold a lock, eg. for a migration.
    if (_app == null) throw StateError('the app did not serve yet');
    return start(kernel);
  }

  /// Ends a [startNext]. The first start goes on: without it nothing serves,
  /// and it may run a migration now.
  void cancelNext() {
    if (_app != null) return cancel();
    _cancels++;
  }

  /// Stops every app, also one that just starts.
  Future<void> stop() async {
    List<_LiveApp> apps = <_LiveApp>[?_old, ?_app, ?_starting];
    _old = _app = null;
    await Future.wait(<Future<void>>[
      for (_LiveApp app in apps) app.stop(stopTimeout),
    ]);
  }

  final List<StreamSubscription<ProcessSignal>> _signals =
      <StreamSubscription<ProcessSignal>>[];

  void _watchSignals() {
    for (ProcessSignal signal in <ProcessSignal>[
      ProcessSignal.sigint,
      // Windows can not watch SIGTERM
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ]) {
      _signals.add(signal.watch().listen(_onSignal));
    }
  }

  Future<void> _onSignal(ProcessSignal signal) async {
    // the next signal does the default, it ends the process
    for (StreamSubscription<ProcessSignal> watch in _signals) {
      unawaited(watch.cancel());
    }
    stdout.writeln('[server] $signal: stopping, open requests can finish');
    await stop();
    exit(0);
  }

  Future<ServiceExtensionResponse> _onStart(
    String method,
    Map<String, String> parameters,
  ) async {
    try {
      return _answer(await startNext(Uri.file(parameters['kernel']!)));
    } on StateError catch (error) {
      return _failed(error.message);
    }
  }

  static String? _nothing() => null;

  /// An error of the call itself: `dox serve` restarts the process.
  ServiceExtensionResponse _failed(String why) {
    return ServiceExtensionResponse.error(
      ServiceExtensionResponse.extensionError,
      why,
    );
  }

  Future<ServiceExtensionResponse> _onHold(
    String method,
    Map<String, String> parameters,
  ) async {
    method == holdMethod ? hold() : release();
    return _answer(null);
  }

  Future<ServiceExtensionResponse> _onCancel(
    String method,
    Map<String, String> parameters,
  ) async {
    cancelNext();
    return _answer(null);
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

  static Future<void> _stopApp(Object message) async {
    if (message is String) return LiveHold.tell(message);
    SendPort reply = message as SendPort;
    IsolateSpawner.ended = true;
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

  Future<Isolate>? _isolate;
  final Completer<SendPort> _stop = Completer<SendPort>();
  bool _stopping = false;

  /// Starts `main()` of [server] and waits until it serves. Gives the error
  /// when it does not.
  Future<String?> start(LiveServer server, Uri? kernel) async {
    _events.listen(_onEvent);
    try {
      await (_isolate = _spawn(server, kernel));
    } on IsolateSpawnException catch (error) {
      _events.close();
      _gone.complete();
      return error.message;
    }
    return served.future;
  }

  static const String replaced = 'newer code replaced it';

  void cancel() => _failed(replaced);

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
      _stop.complete(event);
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

  Future<void>? _stopped;

  /// A second call waits for the first one.
  Future<void> stop(Duration timeout, {bool moved = false}) {
    if (_stopped == null && moved) tell('moved');
    return _stopped ??= _end(timeout);
  }

  /// Sends a command of [LiveHold] to the app.
  void tell(String command) {
    unawaited(_stop.future.then((SendPort port) => port.send(command)));
  }

  Future<void> _end(Duration timeout) async {
    _stopping = true;
    Isolate? isolate;
    try {
      // a stop can come before the isolate is there
      isolate = await _isolate;
    } on IsolateSpawnException {
      return;
    }
    ReceivePort reply = ReceivePort();
    // The port comes first, before `main()`. Without this wait the kill can
    // hit an app that starts its other isolates now, and those stay.
    unawaited(_stop.future.then((SendPort stop) => stop.send(reply.sendPort)));
    await Future.any(<Future<Object?>>[reply.first, _gone.future])
        .timeout(timeout, onTimeout: _nothing);
    reply.close();
    isolate?.kill(priority: Isolate.immediate);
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
