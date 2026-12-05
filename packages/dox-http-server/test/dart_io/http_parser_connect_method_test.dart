// Copyright (c) 2021, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
// Ported from dart-lang/sdk tests/standalone/io/http_parser_connect_method_test.dart.
// ignore_for_file: unawaited_futures
// The SDK test is about the client parser. Server side: dox_http_server is
// no proxy, so an authority-form target (CONNECT host:port) gets 400 and
// never reaches the handler (dart:io and dox_http_native pass it on).
// CONNECT with an origin-form target still reaches the handler.
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

import 'util.dart';

void main() {
  const Map<String, String> cases = <String, String>{
    'content-length': '0',
    'transfer-encoding': 'chunked',
    'testHeader': 'testValue',
  };
  cases.forEach((String header, String value) {
    test('CONNECT host:port gets 400 (answer with $header)', () async {
      int seen = 0;
      DoxHttpServer server = await serve((HttpRequest request) {
        seen++;
        request.response.headers.add(header, value);
        request.response.close();
      });
      String text = await raw(
        server.port,
        'CONNECT 127.0.0.1:80 HTTP/1.1\r\nHost: 127.0.0.1:80\r\nConnection: close\r\n\r\n',
      );
      expect(statusOf(text), 400);
      expect(seen, 0);
    });
  });

  test('CONNECT with the HttpClient (origin form)', () async {
    DoxHttpServer server = await serve((HttpRequest request) {
      expect(request.method, 'CONNECT');
      request.response.close();
    });
    HttpClient client = newClient();
    HttpClientRequest request = await client.open(
      'CONNECT',
      '127.0.0.1',
      server.port,
      '/',
    );
    expect((await request.close()).statusCode, 200);
  });
}
