import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/app.dart';
import 'package:dox_core/isolate/isolate_bus.dart';
import 'package:dox_core/isolate/stream_directory.dart';
import 'package:dox_core/middleware/rate_limit_counter.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_core/session/session_memory_store.dart';

/// Starts, watches and stops the server isolates (all but the main one).
/// `DoxIsolate` starts them in the group of the main isolate.
/// `DoxIsolateGroups` starts each one in its own isolate group.
///
/// Internal: `Dox().startServer()` picks one. Apps do not use it.
abstract class IsolateSpawner {
  /// the running isolates, isolate id -> isolate
  final Map<int, Isolate> isolates = <int, Isolate>{};
  final Map<int, List<ReceivePort>> receivePorts = <int, List<ReceivePort>>{};

  /// isolate id -> the port to send the stop message to, for the isolates
  /// that serve
  final Map<int, SendPort> sendPorts = <int, SendPort>{};

  /// [sendPorts], and also those of the isolates that still start
  final Map<int, SendPort> _stopPorts = <int, SendPort>{};
  bool stopped = false;

  /// The number of stops. A new start sets [stopped] to false again, and a
  /// restart that waits since before the stop must still not run.
  int _run = 0;

  /// True when the app of this isolate is over: nothing may start any
  /// more. `LiveServer` and [takeStop] set it, just before the isolate is
  /// killed. An isolate that starts after that would serve the old code for
  /// ever.
  static bool ended = false;

  /// Never completes when the app is [ended]. A start that is still on its
  /// way waits here for the kill.
  static Future<void> parkIfEnded() async {
    if (ended) await Completer<void>().future;
  }

  /// In a server isolate, before its providers start: sends its stop port
  /// to [control]. Send true to [control] when it serves. The isolate can
  /// still end on its own until `keepIsolateAlive` of the port is true.
  static RawReceivePort takeStop(SendPort? control) {
    RawReceivePort commands = RawReceivePort()..keepIsolateAlive = false;
    commands.handler = (Object? reply) async {
      // also when the app closed the server of this isolate itself
      bool served = commands.keepIsolateAlive;
      commands.close();
      ended = true;
      // else it still starts: `shutdown()` of a provider must not run
      // before its `setup()` is done
      if (served || DoxServer().hasPorts) await Dox().stopIsolate();
      (reply as SendPort).send(true);
    };
    control?.send(commands.sendPort);
    return commands;
  }

  /// the isolates that the VM starts now: not in [isolates] yet
  final Set<Future<Isolate>> _starting = <Future<Isolate>>{};

  /// wait before a dead isolate is started again,
  /// so a crash loop does not burn the CPU
  Duration restartDelay = const Duration(seconds: 1);

  /// How many times in a row an isolate may end before it serves, until
  /// it is not started again. Null: no limit.
  int? get maxEarlyExits => null;

  /// True while [spawn] waits for the first start of the isolates. An
  /// isolate that ends then is not started again: [spawn] fails.
  bool firstStart = false;

  /// isolate id -> true when it serves, false when it ended before that
  final Map<int, Completer<bool>> ready = <int, Completer<bool>>{};

  /// isolate id -> how many times in a row it ended before it served
  final Map<int, int> _earlyExits = <int, int>{};

  /// start the isolates 2 to [count]
  Future<void> spawn(int count);

  /// Start the isolate [isolateId]. It sends its stop port to [control]
  /// ([takeStop]), and true when it serves. It sends its errors to [error] and tells [exit] when it ends. [ports] are
  /// closed when the isolate ends.
  Future<Isolate> start(
    int isolateId,
    SendPort control,
    SendPort error,
    SendPort exit,
    List<ReceivePort> ports,
  );

  /// Stop every isolate gracefully: each stops taking connections, lets
  /// open requests finish (up to [timeout]) and runs `shutdown()` of its
  /// providers. Isolates still busy after that are killed.
  Future<void> stopAll(Duration timeout) async {
    await stopServing(timeout);
    killAll();
  }

  /// The first part of [stopAll]: every isolate stops gracefully, also one
  /// that still starts. They are not killed, but one with no stop port is.
  Future<void> stopServing(Duration timeout) async {
    stopped = true;
    _run++;
    // `killAll` only knows the isolates that are there
    for (Future<Isolate> isolate in _starting.toList()) {
      try {
        await isolate;
      } catch (_) {
        // `spawnOne` throws it
      }
    }
    // the stop ports that are on their way come in
    await Future<void>.delayed(Duration.zero);
    // No stop port: it has no open port yet. It ends at its next event, and
    // that is before it opens one.
    isolates.forEach((int id, Isolate isolate) {
      if (!_stopPorts.containsKey(id)) {
        isolate.kill();
      }
    });
    List<Future<void>> waits = <Future<void>>[];
    _stopPorts.forEach((int id, SendPort port) {
      ReceivePort reply = ReceivePort();
      // one that ends on an error, eg. of its bind, does not answer
      isolates[id]?.addOnExitListener(reply.sendPort);
      port.send(reply.sendPort);
      waits.add(
        reply.first
            // ponytail: one extra second for the provider shutdowns
            .timeout(timeout + const Duration(seconds: 1), onTimeout: _no)
            .whenComplete(reply.close),
      );
    });
    await Future.wait(waits);
  }

  static bool _no() => false;

  /// kill all the isolate. With [now] they stop at once, not at their
  /// next event.
  void killAll({bool now = false}) {
    killIsolates(now: now);
    RateLimitCounter.instance.close();
    SessionMemoryStore.instance.close();
    StreamDirectory.instance.close();
    IsolateBus.instance.close();
  }

  /// [killAll] for the isolates and their ports only. The counter, the
  /// session store and the bus of this isolate stay as they are.
  void killIsolates({bool now = false}) {
    stopped = true;
    _run++;
    isolates.forEach((int id, Isolate isolate) {
      isolate.kill(priority: now ? Isolate.immediate : Isolate.beforeNextEvent);
    });

    receivePorts.forEach((int id, List<ReceivePort> ports) {
      for (ReceivePort port in ports) {
        port.close();
      }
    });
    // the exit ports are closed, so the bus is told here
    for (int id in receivePorts.keys) {
      IsolateBus.instance.drop(id);
      StreamDirectory.instance.drop(id);
    }
    isolates.clear();
    receivePorts.clear();
    sendPorts.clear();
    _stopPorts.clear();
    // a `spawn` that still waits for them ends
    for (Completer<bool> isReady in ready.values) {
      if (!isReady.isCompleted) isReady.complete(false);
    }
    ready.clear();
  }

  /// create a thread.
  /// when it dies, the error is printed and the isolate is started again.
  /// the main isolate (id 1) is not watched here: if it dies the process
  /// exits with a non-zero code, and your supervisor (docker, systemd)
  /// restarts it.
  Future<void> spawnOne(int isolateId) async {
    await parkIfEnded();
    ReceivePort errorPort = ReceivePort();
    ReceivePort exitPort = ReceivePort();
    ReceivePort controlPort = ReceivePort();
    List<ReceivePort> ports = <ReceivePort>[errorPort, exitPort, controlPort];
    receivePorts[isolateId] = ports;

    Completer<bool> isReady = Completer<bool>();
    ready[isolateId] = isReady;

    controlPort.listen((dynamic message) {
      if (message is SendPort) {
        _stopPorts[isolateId] = message;
        return;
      }
      sendPorts[isolateId] = _stopPorts[isolateId]!;
      _earlyExits.remove(isolateId);
      if (!isReady.isCompleted) isReady.complete(true);
    });

    errorPort.listen((dynamic message) {
      List<dynamic> error = message as List<dynamic>;
      stderr.writeln('[server] isolate $isolateId error: ${error.first}');
      stderr.writeln(error.last);
    });

    exitPort.listen((dynamic _) async {
      for (ReceivePort port in ports) {
        port.close();
      }
      isolates.remove(isolateId);
      sendPorts.remove(isolateId);
      _stopPorts.remove(isolateId);
      IsolateBus.instance.drop(isolateId);
      StreamDirectory.instance.drop(isolateId);
      bool early = !isReady.isCompleted;
      if (early) isReady.complete(false);
      if (stopped || (firstStart && early)) return;
      int? limit = maxEarlyExits;
      if (early && limit != null) {
        int count = (_earlyExits[isolateId] ?? 0) + 1;
        _earlyExits[isolateId] = count;
        if (count >= limit) {
          stderr.writeln(
            '[server] isolate $isolateId ended $count times before it '
            'served. It is not started again.',
          );
          return;
        }
      }
      stderr.writeln('[server] isolate $isolateId exited, restarting');
      int run = _run;
      await Future<void>.delayed(restartDelay);
      if (stopped || run != _run) return;
      try {
        await spawnOne(isolateId);
      } on IsolateSpawnException catch (error) {
        if (maxEarlyExits == null) rethrow;
        // ponytail: no more tries. The app runs with one isolate less.
        stderr.writeln('[server] isolate $isolateId did not start: $error');
      }
    });

    Future<Isolate>? starting;
    try {
      starting = start(
        isolateId,
        controlPort.sendPort,
        errorPort.sendPort,
        exitPort.sendPort,
        ports,
      );
      _starting.add(starting);
      isolates[isolateId] = await starting;
    } catch (_) {
      for (ReceivePort port in ports) {
        port.close();
      }
      receivePorts.remove(isolateId);
      ready.remove(isolateId);
      rethrow;
    } finally {
      _starting.remove(starting);
    }
  }
}
