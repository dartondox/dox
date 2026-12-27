import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/upload_temp_files.dart';

import '../../utils/test_app_key.dart';
import 'config/app.dart';

/// Ends many isolates, each of a group of its own, as a test file or a
/// `dox serve` reload has, while or right after they sweep the temp folder.
/// For sweep_isolate_end_test: the process must live to the end.
Future<void> main(List<String> args, [Object? message]) async {
  if (message is SendPort) return _child(args, message);
  int rounds = int.parse(args.single);
  RawReceivePort errors = RawReceivePort((Object? error) {
    stderr.writeln('$error');
    exit(1);
  });
  for (int i = 0; i < rounds; i++) {
    // 0: the app starts, then the isolate exits. 1: many sweeps, then it
    // exits. 2: it is killed while it sweeps.
    int way = i % 3;
    ReceivePort exit = ReceivePort();
    ReceivePort events = ReceivePort();
    Completer<void> reached = Completer<void>();
    events.listen((Object? _) => reached.complete());
    // a short and a different time each round, to hit many places
    int wait = (i ~/ 3 % 10) * 200;
    Isolate isolate = await Isolate.spawnUri(
      Platform.script,
      <String>['$way', '$wait'],
      events.sendPort,
      onExit: exit.sendPort,
      // an isolate that fails did not do its work: the test must see it
      onError: errors.sendPort,
    );
    if (way == 2) {
      await reached.future;
      await Future<void>.delayed(Duration(microseconds: wait));
      isolate.kill(priority: Isolate.immediate);
    }
    await exit.first;
    events.close();
  }
  stdout.writeln('rounds done: $rounds');
  exit(0);
}

Future<void> _child(List<String> args, SendPort parent) async {
  String way = args[0];
  if (way == '0') {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        cache: config.cache,
      ),
    );
    await Dox().startServer();
  } else {
    if (way == '2') parent.send(true);
    // many at once: one alone hits the fault of the VM too rarely
    for (int i = 0; i < 50; i++) {
      sweepOldTempFiles();
    }
    if (way == '2') await Completer<void>().future;
  }
  await Future<void>.delayed(Duration(microseconds: int.parse(args[1])));
  Isolate.exit();
}
