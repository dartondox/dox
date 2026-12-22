// Copyright (c) 2021, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// From the Dart SDK 3.14.0 (tests/standalone/io). The imports are changed, the end
// of the test is marked with `asyncEnd`, and `dart format` ran.
// ignore_for_file: type=lint

import 'package:dox_io/dox_io.dart';

import 'test_utils.dart' show withTempDir;
import 'unix_socket.dart' show testListenCloseListenClose;

import '../expect.dart';

Future<void> _main() async {
  if (!Platform.isMacOS && !Platform.isLinux && !Platform.isAndroid) {
    return;
  }
  final futures = <Future>[];
  for (int i = 0; i < 10; ++i) {
    futures.add(
      withTempDir('unix_socket_test', (Directory dir) async {
        await testListenCloseListenClose('${dir.path}');
      }),
    );
  }
  await Future.wait(futures);
}

void main() => asyncTest(_main);
