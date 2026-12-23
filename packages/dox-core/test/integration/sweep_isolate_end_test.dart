import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The start sweeps the temp folder. An isolate that ends during or right
/// after it must not crash the VM (an async `Directory.list()` does).
/// The crash ends the whole process, so the app runs in one of its own. It
/// runs from a kernel file: each isolate then starts with no compile.
void main() {
  test(
    'an isolate that ends during or after the sweep does not crash',
    () async {
      Directory temp = Directory.systemTemp.createTempSync('sweep-end-');
      addTearDown(() => temp.deleteSync(recursive: true));
      for (int i = 0; i < 2000; i++) {
        File('${temp.path}/f$i').createSync();
      }
      String kernel = '${temp.path}/sweep_app.dill';
      ProcessResult compiled = await Process.run(
        Platform.resolvedExecutable,
        <String>[
          'compile',
          'kernel',
          'test/integration/requirements/sweep_app.dart',
          '-o',
          kernel,
        ],
      );
      expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
      Process app = await Process.start(
        Platform.resolvedExecutable,
        <String>[kernel, '45'],
        environment: <String, String>{'TMPDIR': temp.path},
      );
      // a test that times out leaves no process
      addTearDown(() => app.kill(ProcessSignal.sigkill));
      Future<String> out = utf8.decodeStream(app.stdout);
      Future<String> errors = utf8.decodeStream(app.stderr);
      expect(await app.exitCode, 0, reason: '${await out}\n${await errors}');
      expect(await out, contains('rounds done: 45'));
    },
    timeout: const Timeout(Duration(minutes: 3)),
    // TMPDIR moves the temp folder on Linux and macOS
    testOn: '!windows',
  );
}
