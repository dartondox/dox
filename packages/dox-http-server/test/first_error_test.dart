@TestOn('linux')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  late Directory dir;

  setUpAll(() => dir = Directory.systemTemp.createTempSync('dox_first_error'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  // The VM looks up a symbol at its first call, and that can change errno. A
  // library before libc does it here at each lookup.
  test('the first error of a process: the port of a bind is taken', () async {
    File('${dir.path}/code.c').writeAsStringSync('''
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stddef.h>
typedef void *(*Lookup)(void *, const char *);
void *dlsym(void *library, const char *name) {
  static Lookup next;
  static const char *const versions[] = {"GLIBC_2.34", "GLIBC_2.17",
                                         "GLIBC_2.2.5"};
  for (int i = 0; next == NULL && i < 3; i++) {
    next = (Lookup)dlvsym(RTLD_NEXT, "dlsym", versions[i]);
  }
  void *symbol = next(library, name);
  errno = EINVAL;
  return symbol;
}
''');
    try {
      ProcessResult built = await Process.run('cc', <String>[
        ...<String>['-shared', '-fPIC', '-o', '${dir.path}/code.so'],
        '${dir.path}/code.c',
      ]);
      expect(built.exitCode, 0, reason: '${built.stderr}');
    } on ProcessException {
      return markTestSkipped('no C compiler');
    }
    Directory('.dart_tool/dox_first_error').createSync(recursive: true);
    File program = File('.dart_tool/dox_first_error/program_$pid.dart')
      ..writeAsStringSync('''
import 'dart:io';
import 'package:dox_http_server/dox_http_server.dart';
Future<void> main() async {
  ServerSocket taken = await ServerSocket.bind('127.0.0.1', 0);
  try {
    await DoxHttpServer.bind(taken.port, address: '127.0.0.1');
    print('bound');
  } on SocketException catch (error) {
    print(error.osError?.errorCode);
  }
  exit(0);
}
''');
    addTearDown(program.deleteSync);
    ProcessResult result = await Process.run(
      Platform.resolvedExecutable,
      <String>[program.path],
      environment: <String, String>{'LD_PRELOAD': '${dir.path}/code.so'},
    );
    // EADDRINUSE
    expect('${result.stdout}${result.stderr}', '98\n');
  });
}
