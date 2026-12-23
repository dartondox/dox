import 'dart:io';

import 'package:test/test.dart';

/// The start sweeps the temp folder. An isolate that ends during or right
/// after it must not crash the VM (an async `Directory.list()` does).
/// The crash ends the whole process, so the app runs in one of its own.
void main() {
  test(
    'an isolate that ends during or after the sweep does not crash',
    () async {
      Directory temp = Directory.systemTemp.createTempSync('sweep-end-');
      addTearDown(() => temp.deleteSync(recursive: true));
      for (int i = 0; i < 2000; i++) {
        File('${temp.path}/f$i').createSync();
      }
      ProcessResult result = await Process.run(
        Platform.resolvedExecutable,
        <String>['run', 'test/integration/requirements/sweep_app.dart', '45'],
        environment: <String, String>{'TMPDIR': temp.path},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(result.stdout, contains('rounds done: 45'));
    },
    timeout: const Timeout(Duration(minutes: 3)),
    // TMPDIR moves the temp folder on Linux and macOS
    testOn: '!windows',
  );
}
