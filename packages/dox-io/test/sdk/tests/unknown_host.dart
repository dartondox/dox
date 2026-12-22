// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// Tests socket exceptions.

// From the Dart SDK 3.14.0 (tests/standalone/io). Only the imports are changed,
// and `dart format` ran.
// ignore_for_file: type=lint

import "dart:async";

import 'package:dox_io/dox_io.dart';

import '../expect.dart';

void unknownHostTest() {
  asyncStart();
  Socket.connect("hede.hule.hest", 1234)
      .then((socket) => Expect.fail("Connection completed"))
      .catchError((e) => asyncEnd(), test: (e) => e is SocketException);
}

main() {
  asyncStart();
  unknownHostTest();
  asyncEnd();
}
