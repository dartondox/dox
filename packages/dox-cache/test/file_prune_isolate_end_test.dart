import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// An isolate that ends while the file store lists its folder must not crash
/// the VM (an async `Directory.list()` does). The crash ends the whole
/// process, so the isolates run in one of their own, from a kernel file.
void main() {
  test('an isolate that ends during flush or prune does not crash', () async {
    Directory temp = Directory.systemTemp.createTempSync('prune-end-');
    addTearDown(() => temp.deleteSync(recursive: true));
    String kernel = '${temp.path}/prune_app.dill';
    ProcessResult compiled = await Process.run(
      Platform.resolvedExecutable,
      <String>[
        'compile',
        'kernel',
        'test/support/prune_app.dart',
        '-o',
        kernel,
      ],
    );
    expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    Process app = await Process.start(Platform.resolvedExecutable, <String>[
      kernel,
      '${temp.path}/cache',
      '40',
    ]);
    // a test that times out leaves no process
    addTearDown(() => app.kill(ProcessSignal.sigkill));
    Future<String> out = utf8.decodeStream(app.stdout);
    Future<String> errors = utf8.decodeStream(app.stderr);
    expect(await app.exitCode, 0, reason: '${await out}\n${await errors}');
    expect(await out, contains('rounds done: 40'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
