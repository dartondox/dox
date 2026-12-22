// Copyright (c) 2017, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// From the Dart SDK 3.14.0 (tests/standalone/io). Only the imports are changed,
// and `dart format` ran.
// ignore_for_file: type=lint

// This test checks that stdin is *not* closed when an Isolate leaks it.

import 'dart:async';

import 'package:dox_io/dox_io.dart';

import 'dart:isolate';

import '../expect.dart';

void ConnectorIsolate(Object sendPortObj) {
  SendPort sendPort = sendPortObj as SendPort;
  stdin;
  sendPort.send(true);
}

main() async {
  asyncStart();
  ReceivePort receivePort = new ReceivePort();
  Isolate isolate = await Isolate.spawn(ConnectorIsolate, receivePort.sendPort);
  Completer<Null> completer = new Completer<Null>();
  receivePort.listen((msg) {
    Expect.isTrue(msg is bool);
    Expect.isTrue(msg);
    isolate.kill();
    completer.complete(null);
  });
  await completer.future;
  stdin.listen((_) {}).cancel();
  receivePort.close();
  asyncEnd();
}
