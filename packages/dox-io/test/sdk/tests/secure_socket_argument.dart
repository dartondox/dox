// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// From the Dart SDK 3.14.0 (tests/standalone/io). The imports are changed, the end
// of the test is marked with `asyncEnd`, and `dart format` ran.
// ignore_for_file: type=lint

import '../expect.dart';

import 'package:dox_io/dox_io.dart';

const SERVER_ADDRESS = "127.0.0.1";

void testServerSocketArguments() {
  Expect.throws(() => SecureServerSocket.bind(SERVER_ADDRESS, 65536, null));
  Expect.throws(() => SecureServerSocket.bind(SERVER_ADDRESS, -1, null));
  Expect.throws(
    () =>
        SecureServerSocket.bind(SERVER_ADDRESS, 0, "not a context" as dynamic),
  );
}

void main() {
  asyncStart();
  testServerSocketArguments();
  asyncEnd();
}
