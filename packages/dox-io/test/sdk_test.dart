import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'sdk/expect.dart' show endMark, startMark;

/// The socket tests of `dart:io` in the Dart SDK (`tests/standalone/io`), with
/// the import of `package:dox_io/dox_io.dart`.
///
/// Each one is a process of its own: it passes only when its isolate also ends
/// by itself, with no socket that keeps it alive, and after its last `asyncEnd`.
///
/// Not here: the tests of what `dox_io` exports from `dart:io` (HTTP,
/// WebSocket, datagrams, `RawSynchronousSocket`, address lookup), and those that
/// need the build of the SDK (`socket_finalizer`, `socket_sigpipe`,
/// `socket_connect_dwarf_stacktrace`).
void main() {
  Directory tests = Directory('test/sdk/tests');
  List<String> names = <String>[
    for (FileSystemEntity file in tests.listSync())
      if (file.path.endsWith('.dart')) file.uri.pathSegments.last,
  ]..sort();

  // parts of other tests
  for (String part in <String>[
    'secure_unauthorized_client.dart',
    'test_utils.dart',
    'testing_server.dart',
  ]) {
    names.remove(part);
  }

  group('the tests of dart:io |', () {
    for (String name in names) {
      test(
        name,
        () => runSdkTest('${tests.path}/$name'),
        // 200 connects at once: macOS resets some when the server is slow,
        // because its longest queue is 128
        retry: name == 'socket_many_connections.dart' ? 2 : 0,
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  });
}

Future<void> runSdkTest(String path) async {
  Process process = await Process.start(Platform.resolvedExecutable, <String>[
    path,
  ]);
  addTearDown(process.kill);
  List<String> output = await Future.wait(<Future<String>>[
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ]);
  expect(await process.exitCode, 0, reason: output.join());
  expect(
    endMark.allMatches(output.first).length,
    startMark.allMatches(output.first).length,
    reason: 'it ended too early: ${output.join()}',
  );
}
