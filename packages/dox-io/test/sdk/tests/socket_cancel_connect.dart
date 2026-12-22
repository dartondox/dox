// Copyright (c) 2018, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// VMOptions=
// VMOptions=--short_socket_read
// VMOptions=--short_socket_write
// VMOptions=--short_socket_read --short_socket_write

// From the Dart SDK 3.14.0 (tests/standalone/io). Only the imports are changed,
// and `dart format` ran.
// ignore_for_file: type=lint

import "dart:async";

import 'package:dox_io/dox_io.dart';

import '../expect.dart';

void main() {
  asyncStart();
  Duration timeout = new Duration(milliseconds: 20);
  Socket.startConnect("8.8.8.7", 80).then((task) {
    task.socket.timeout(
      timeout,
      onTimeout: () {
        task.cancel();
        return task.socket;
      },
    );
    task.socket
        .then((socket) {
          Expect.fail("Unexpected connection made.");
          asyncEnd();
        })
        .catchError((e) {
          print(e);
          Expect.isTrue(e is SocketException);
          asyncEnd();
        });
  });
}
