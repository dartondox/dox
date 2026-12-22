// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// From the Dart SDK 3.14.0 (tests/standalone/io). The imports are changed, the end
// of the test is marked with `asyncEnd`, and `dart format` ran.
// ignore_for_file: type=lint

import '../expect.dart';

import 'package:dox_io/dox_io.dart';

void testHostAndPort() {
  ServerSocket.bind("127.0.0.1", 0).then((server) {
    Socket.connect("127.0.0.1", server.port).then((clientSocket) {
      server.listen((socket) {
        Expect.equals(socket.port, server.port);
        Expect.equals(clientSocket.port, socket.remotePort);
        Expect.equals(clientSocket.remotePort, socket.port);
        Expect.equals(socket.remoteAddress.address, "127.0.0.1");
        Expect.equals(socket.remoteAddress.type, InternetAddressType.IPv4);
        Expect.listEquals(socket.remoteAddress.rawAddress, [127, 0, 0, 1]);
        Expect.equals(clientSocket.remoteAddress.address, "127.0.0.1");
        Expect.equals(
          clientSocket.remoteAddress.type,
          InternetAddressType.IPv4,
        );
        Expect.listEquals(clientSocket.remoteAddress.rawAddress, [
          127,
          0,
          0,
          1,
        ]);
        socket.destroy();
        clientSocket.destroy();
        server.close();
        asyncEnd();
      });
    });
  });
}

void main() {
  asyncStart();
  testHostAndPort();
}
