// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// VMOptions=
// VMOptions=--short_socket_read
// VMOptions=--short_socket_write
// VMOptions=--short_socket_read --short_socket_write

// From the Dart SDK 3.14.0 (tests/standalone/io). The imports are changed, the end
// of the test is marked with `asyncEnd`, and `dart format` ran.
// ignore_for_file: type=lint

import "dart:async";

import 'package:dox_io/dox_io.dart';

import "dart:isolate";

import '../expect.dart';

const SERVER_ADDRESS = "127.0.0.1";

void testWriteDestroyServer() {
  int WROTE = 100000;
  RawServerSocket.bind(SERVER_ADDRESS, 0).then((server) {
    server.listen((socket) {
      socket.writeEventsEnabled = false;

      var buffer = new List.filled(WROTE, 0);
      int offset = 0;
      void write() {
        int n = socket.write(buffer, offset, buffer.length - offset);
        offset += n;
        socket.writeEventsEnabled = true;
      }

      socket.listen((e) {
        if (e == RawSocketEvent.write) {
          if (offset == buffer.length) {
            socket.close();
          } else {
            write();
          }
        }
      });
      write();
    });
    RawSocket.connect(SERVER_ADDRESS, server.port).then((socket) {
      var bytes = 0;
      socket.listen((e) {
        if (e == RawSocketEvent.read) {
          bytes += socket.read()!.length;
        } else if (e == RawSocketEvent.readClosed) {
          Expect.equals(WROTE, bytes);
          socket.close();
          server.close();
          asyncEnd();
        }
      });
    });
  });
}

void testWriteDestroyClient() {
  int WROTE = 100000;
  RawServerSocket.bind(SERVER_ADDRESS, 0).then((server) {
    server.listen((socket) {
      var bytes = 0;
      socket.listen((e) {
        if (e == RawSocketEvent.read) {
          bytes += socket.read()!.length;
        } else if (e == RawSocketEvent.readClosed) {
          Expect.equals(WROTE, bytes);
          socket.close();
          server.close();
          asyncEnd();
        }
      });
    });
    RawSocket.connect(SERVER_ADDRESS, server.port).then((socket) {
      socket.writeEventsEnabled = false;

      var buffer = new List.filled(WROTE, 0);
      int offset = 0;
      void write() {
        int n = socket.write(buffer, offset, buffer.length - offset);
        offset += n;
        socket.writeEventsEnabled = true;
      }

      socket.listen((e) {
        if (e == RawSocketEvent.write) {
          if (offset == buffer.length) {
            socket.close();
          } else {
            write();
          }
        }
      });
      write();
    });
  });
}

void main() {
  asyncStart(2);
  testWriteDestroyServer();
  testWriteDestroyClient();
}
