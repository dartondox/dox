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
/// There are two isolate groups: one serves, the other one waits. For a
/// change, `dox serve` hot reloads only the group that waits and calls
/// [startMethod] there. A new isolate of that group runs `main()` of the
/// app, like a restart does: the config, every static, the container, the
/// providers and the routes are new. When it serves, `dox serve` calls
/// [stopMethod] in the other group: its open requests end on the old code,
/// then its providers shut down.
///
/// When the new code does not compile or does not start, the group that
/// serves did not change, so it goes on.
///
/// The Dart VM keeps some memory of the old code at each hot reload. So a
/// group is used [maxRuns] times, then a new one takes its place.
///
/// Internal, and only for `dox serve`: it starts a small file that calls
/// [run] with the `main` of `bin/server.dart`. An app without that file
/// (production, tests) never runs this.
class LiveServer {
  LiveServer(this.main, this.args);

  /// The service extension that starts the app in an isolate group.
  static const String startMethod = 'ext.dox.live.start';

  /// The service extension that stops the app of an isolate group.
  static const String stopMethod = 'ext.dox.live.stop';

  /// The service extension that says what an isolate group does: it
  /// `serves`, it `waits`, or it is `retired` and never serves again.
  static const String stateMethod = 'ext.dox.live.state';

  /// How many times a group runs the app before a new group replaces it.
  static int maxRuns = 10;

  /// The most time for open requests and `shutdown()` of the providers.
  /// It is the time that `dox serve` gives a server before a restart.
  static Duration stopTimeout = const Duration(seconds: 5);

  /// the name of the first isolate of every group but the first one
  static const String _groupName = 'dox-live';

  /// In the isolate that runs the app: where it says that it serves
  static SendPort? _supervisor;

  /// In the isolate that runs the app: `main()`
  static Function? _main;
  static List<String> _args = const <String>[];

  /// `main()` of the app: with or without the list of arguments
  final Function main;
  final List<String> args;

  _LiveApp? _app;
  int _runs = 0;
  bool _retired = false;

  /// an isolate with no open port ends, and this one must stay when it has
  /// no app
  final ReceivePort _alive = ReceivePort();

  /// Starts the app and the second isolate group. The first isolate of
  /// each group stays here and never runs app code.
  static Future<void> run(Function main, List<String> args) async {
    LiveServer live = LiveServer(main, args);
    registerExtension(startMethod, live._onStart);
    registerExtension(stopMethod, live._onStop);
    registerExtension(stateMethod, live._onState);
    if (!live._isFirst) return;
    String? error = await live.start();
    if (error != null) _LiveApp.crash(error);
    await live._startGroup();
  }

  /// true in the first isolate of the process, which must never end
  bool get _isFirst => Isolate.current.debugName != _groupName;

  /// Starts one more group that waits. False when it does not compile: a
  /// file was saved with an error right now. When this is the start of the
  /// process, `dox serve` then restarts it at the next change.
  Future<bool> _startGroup() async {
    try {
      await Isolate.spawnUri(
        Platform.script,
        args,
        null,
        debugName: _groupName,
      );
      return true;
    } on IsolateSpawnException {
      return false;
    }
  }

  /// Starts a new group in the place of this one. The first isolate of the
  /// process stays, with nothing to do.
  Future<void> _retire() async {
    _retired = true;
    if (!await _startGroup()) {
      _retired = false;
    } else if (!_isFirst) {
      _alive.close();
      Isolate.exit();
    }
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

  /// Runs the app in a new isolate and waits until it serves. Gives the
  /// error when it does not, and then nothing of it runs any more.
  Future<String?> start() async {
    await stop();
    _LiveApp app = _LiveApp();
    _app = app;
    _runs++;
    await app.spawn(_runApp, main, args);
    String? error = await app.served.future;
    if (error != null) await stop();
    return error;
  }

  /// Stops the app of this group: no new requests, the open ones end, the
  /// providers shut down. After [stopTimeout] it is killed.
  Future<void> stop() async {
    _LiveApp? app = _app;
    _app = null;
    await app?.stop(stopTimeout);
  }

  Future<ServiceExtensionResponse> _onStart(
    String method,
    Map<String, String> parameters,
  ) async {
    return _answer(await start());
  }

  Future<ServiceExtensionResponse> _onStop(
    String method,
    Map<String, String> parameters,
  ) async {
    await stop();
    if (_runs >= maxRuns) unawaited(_retire());
    return _answer(null);
  }

  Future<ServiceExtensionResponse> _onState(
    String method,
    Map<String, String> parameters,
  ) async {
    return _answer(null);
  }

  ServiceExtensionResponse _answer(String? error) {
    String state = _app != null ? 'serves' : 'waits';
    return ServiceExtensionResponse.result(
      jsonEncode(<String, Object?>{
        'state': _retired ? 'retired' : state,
        'error': error,
      }),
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

  Future<void> spawn(
    void Function((Function, List<String>, SendPort)) run,
    Function main,
    List<String> args,
  ) async {
    _events.listen(_onEvent);
    // an error does not end the isolate: it still has to stop the
    // isolates and providers that it started
    _isolate = await Isolate.spawn(
      run,
      (main, args, _events.sendPort),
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
