// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
// Ported from dart-lang/sdk tests/standalone/io/http_server_response_test.dart.
// ignore_for_file: unawaited_futures
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/dox_http_server.dart';
import 'package:test/test.dart';

import 'util.dart';

final File scriptSource = File('test/dart_io/http_server_response_test.dart');

/// Runs [handler] for one request. The handler calls `finish` where the SDK
/// test closes the server.
Future<void> run(
  void Function(DoxHttpServer, HttpRequest, void Function()) handler, {
  int? bytes,
  bool closeClient = false,
}) async {
  Completer<void> finished = Completer<void>();
  late DoxHttpServer server;
  server = await serve(
    (HttpRequest r) => handler(server, r, () {
      if (!finished.isCompleted) finished.complete();
    }),
  );
  server.defaultResponseHeaders.clear();
  HttpClient client = newClient();
  Completer<void> clientDone = Completer<void>();
  client
      .get('127.0.0.1', server.port, '/')
      .then((HttpClientRequest r) => r.close())
      .then((HttpClientResponse response) {
        int received = 0;
        late StreamSubscription<List<int>> sub;
        sub = response.listen(
          (List<int> data) {
            if (closeClient) {
              sub.cancel();
              client.close();
            } else {
              received += data.length;
            }
          },
          onDone: () {
            if (bytes != null) expect(received, bytes);
            client.close();
            clientDone.complete();
          },
          onError: (Object e) => expect(e, isA<HttpException>()),
        );
        if (closeClient) clientDone.complete();
      })
      .catchError((Object e) {
        if (!clientDone.isCompleted) clientDone.complete();
      }, test: (Object e) => e is HttpException);
  await Future.wait(<Future<void>>[finished.future, clientDone.future])
      .timeout(const Duration(seconds: 20));
}

void main() {
  group('response done', () {
    test(
      'close',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response.close();
        r.response.done.then<void>((Object? response) {
          expect(response, r.response);
          finish();
        });
      }),
    );
    test(
      'pipe of a missing file',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        File('__nonexistent_file_')
            .openRead()
            .cast<List<int>>()
            .pipe(r.response)
            .catchError((Object e) => finish());
      }),
    );
    test(
      'content length 0',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response.done.then((_) => finish());
        r.response.contentLength = 0;
        r.response.close();
      }),
    );
  });

  group('addStream', () {
    int bytes = scriptSource.lengthSync();
    test(
      'one file',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response.addStream(scriptSource.openRead()).then((Object? response) {
          (response as HttpResponse).close();
          response.done.then((_) => finish());
        });
      }, bytes: bytes),
      skip: 'like dox_http_native: addStream completes with null, not the response',
    );
    test(
      'one file (no result used)',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response.addStream(scriptSource.openRead()).then((_) {
          r.response.close();
          r.response.done.then((_) => finish());
        });
      }, bytes: bytes),
    );
    test(
      'two files',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response.addStream(scriptSource.openRead()).then((_) {
          r.response.addStream(scriptSource.openRead()).then((_) {
            r.response.close();
            r.response.done.then((_) => finish());
          });
        });
      }, bytes: bytes * 2),
    );
    test(
      'empty sync stream',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        StreamController<List<int>> c = StreamController<List<int>>(sync: true);
        r.response.addStream(c.stream).then((_) {
          r.response.close();
          r.response.done.then((_) => finish());
        });
        c.close();
      }, bytes: 0),
    );
    test(
      'missing file',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response
            .addStream(File('__nonexistent_file_').openRead())
            .catchError((Object e) => finish());
      }),
    );
  });

  group('addStream, client closed', () {
    test(
      'one file',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response.addStream(scriptSource.openRead()).then((_) {
          r.response.close();
          r.response.done.then((_) => finish());
        });
      }, closeClient: true),
    );
    test(
      '1000 files',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        int count = 0;
        void write() {
          r.response.addStream(scriptSource.openRead()).then((_) {
            r.response.write('sync data');
            if (++count < 1000) {
              write();
            } else {
              r.response.close();
              r.response.done.then((_) => finish());
            }
          });
        }

        write();
      }, closeClient: true),
    );
  });

  group('add, client closed', () {
    test(
      'one add',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        r.response.add(scriptSource.readAsBytesSync());
        r.response.close();
        r.response.done.then((_) => finish());
      }, closeClient: true),
    );
    test(
      '1000 adds',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        for (int i = 0; i < 1000; i++) {
          r.response.add(scriptSource.readAsBytesSync());
        }
        r.response.close();
        r.response.done.then((_) => finish());
      }, closeClient: true),
    );
    test(
      '1000 adds, one for each turn',
      () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
        int count = 0;
        void write() {
          r.response.add(scriptSource.readAsBytesSync());
          Timer.run(() {
            if (++count < 1000) {
              write();
            } else {
              r.response.close();
              r.response.done.then((_) => finish());
            }
          });
        }

        write();
      }, closeClient: true),
    );
  });

  group('bad content length', () {
    void bad(String name, void Function(HttpResponse) body) {
      test(
        name,
        () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
          body(r.response);
          r.response.close();
          r.response.done.catchError(
            (Object e) => finish(),
            test: (Object e) => e is HttpException,
          );
        }),
        skip:
            'like dox_http_native: a buffered body goes out with its real length, '
            'done completes with no error',
      );
    }

    bad(
      '0 and one byte',
      (HttpResponse r) => r
        ..contentLength = 0
        ..add(<int>[0]),
    );
    bad(
      '5 and 6 bytes',
      (HttpResponse r) => r
        ..contentLength = 5
        ..add(<int>[0, 0, 0])
        ..add(<int>[0, 0, 0]),
    );
    bad(
      '0 and 192 KiB',
      (HttpResponse r) => r
        ..contentLength = 0
        ..add(Uint8List(64 * 1024))
        ..add(Uint8List(64 * 1024))
        ..add(Uint8List(64 * 1024)),
    );
    bad('5 and no bytes', (HttpResponse r) => r.contentLength = 5);
    bad(
      '5 and one byte',
      (HttpResponse r) => r
        ..contentLength = 5
        ..add(<int>[0]),
    );
  });

  test('request data is ignored', () async {
    DoxHttpServer server = await serve((HttpRequest request) {
      request.response.write('all-okay');
      request.response.close();
    });
    HttpClient client = newClient();
    HttpClientRequest request = await client.get('127.0.0.1', server.port, '/');
    request.contentLength = 1024 * 1024;
    request.add(Uint8List(1024 * 1024));
    HttpClientResponse response = await request.close();
    expect(
      await response.fold<int>(0, (int s, List<int> b) => s + b.length),
      8,
    );
  });

  test(
    'writeCharCode is latin-1 without a content type',
    () => run((DoxHttpServer s, HttpRequest r, void Function() finish) {
      r.response.writeCharCode(0xFF);
      r.response.writeCharCode(0xFF);
      r.response.close().then((_) => finish());
    }, bytes: 2),
  );

  test('add refuses a value that is not a byte', () async {
    Completer<List<Object?>> got = Completer<List<Object?>>();
    DoxHttpServer server = await serve((HttpRequest request) {
      List<Object?> errors = <Object?>[];
      for (List<int> bad in <List<int>>[
        <int>[256],
        <int>[-1],
        Uint16List(1)..[0] = 300,
      ]) {
        try {
          request.response.add(bad);
        } on ArgumentError catch (e) {
          errors.add(e);
        }
      }
      request.response.add(Uint8ClampedList.fromList(<int>[1, 2]));
      request.response.close();
      got.complete(errors);
    });
    String text = await raw(
      server.port,
      'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
    );
    expect((await got.future).length, 3);
    expect(text, endsWith('\u0001\u0002'));
  });

  test(
    'a failed addStream before the head: 500, then close does nothing',
    () async {
      DoxHttpServer server = await serve((HttpRequest r) async {
        r.response
          ..headers.contentType = ContentType.binary
          ..contentLength = 100
          ..add(<int>[1, 2, 3]);
        try {
          await r.response.addStream(File('__nonexistent_file_').openRead());
        } on FileSystemException {
          // like dox_core: report it, then close
        }
        await r.response.close();
      });
      String text = await raw(
        server.port,
        'GET / HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n',
      );
      expect(statusOf(text), 500);
      expect(text.toLowerCase(), contains('content-length: 0'));
      expect(text.toLowerCase(), isNot(contains('application/octet-stream')));
      await server.close();
    },
  );
}
