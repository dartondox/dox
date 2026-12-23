import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_cache/dox_cache.dart';

/// Ends many isolates, each of a group of its own, as a test file or a
/// `dox serve` reload has, while the file store lists its folder. For
/// file_prune_isolate_end_test: the process must live to the end.
Future<void> main(List<String> args, [Object? message]) async {
  if (message is SendPort) return _child(args, message);
  String folder = args[0];
  int rounds = int.parse(args[1]);
  Directory store = FileDriver(directory: Directory(folder)).storeDirectory
    ..createSync(recursive: true);
  // not files of the cache: `flush` and `prune` list them and keep them
  for (int i = 0; i < 2000; i++) {
    File('${store.path}/f$i').createSync();
  }
  RawReceivePort errors = RawReceivePort((Object? error) {
    stderr.writeln('$error');
    exit(1);
  });
  for (int i = 0; i < rounds; i++) {
    // even: the isolate exits. odd: it is killed.
    bool kill = i.isOdd;
    ReceivePort exit = ReceivePort();
    ReceivePort events = ReceivePort();
    Completer<void> reached = Completer<void>();
    events.listen((Object? _) => reached.complete());
    // a short and a different time each round, to hit many places
    int wait = (i ~/ 2 % 20) * 200;
    Isolate isolate = await Isolate.spawnUri(
      Platform.script,
      <String>[folder, '$kill', '$wait'],
      events.sendPort,
      onExit: exit.sendPort,
      // an isolate that fails did not do its work: the test must see it
      onError: errors.sendPort,
    );
    if (kill) {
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
  FileDriver driver = FileDriver(directory: Directory(args[0]));
  bool kill = args[1] == 'true';
  // many at once: one alone hits the fault of the VM too rarely
  for (int i = 0; i < 25; i++) {
    unawaited(driver.flush());
    unawaited(driver.prune());
  }
  if (kill) {
    parent.send(true);
    await Completer<void>().future;
  }
  await Future<void>.delayed(Duration(microseconds: int.parse(args[2])));
  Isolate.exit();
}
