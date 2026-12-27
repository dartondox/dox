import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_client/dox_http_client.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

/// Reads a whole stream of bytes.
Future<Uint8List> collect(Stream<List<int>> stream) async {
  BytesBuilder out = BytesBuilder(copy: false);
  await for (List<int> part in stream) {
    out.add(part);
  }
  return out.takeBytes();
}

/// The boundary of a `multipart/form-data` content type.
String boundaryOf(String type) => type.split('boundary=').last;

/// The same form for package:http and for dox: fields with a quote, a line
/// break, a non-ASCII value and an empty value, then files.
void fillHttp(http.MultipartRequest req) {
  req.fields['plain'] = 'value';
  req.fields['na"me\r\nx'] = 'line\nbreak';
  req.fields['unicode'] = 'café ☕';
  req.fields['empty'] = '';
  req.files
    ..add(
      http.MultipartFile.fromBytes('image', <int>[
        0,
        1,
        2,
        255,
      ], filename: 'a"b\nc.png'),
    )
    ..add(http.MultipartFile.fromBytes('raw', <int>[7, 8]))
    ..add(http.MultipartFile.fromString('note', 'héllo'))
    ..add(http.MultipartFile.fromString('page', '<p>', filename: 'p.html'))
    ..add(
      http.MultipartFile(
        'big',
        Stream<List<int>>.fromIterable(<List<int>>[
          <int>[1, 2, 3],
          <int>[4, 5],
        ]),
        5,
        filename: 'big.bin',
      ),
    );
}

void fillDox(DoxHttpMultipartRequest req) {
  req.fields['plain'] = 'value';
  req.fields['na"me\r\nx'] = 'line\nbreak';
  req.fields['unicode'] = 'café ☕';
  req.fields['empty'] = '';
  req.files
    ..add(
      DoxHttpMultipartFile.fromBytes('image', <int>[
        0,
        1,
        2,
        255,
      ], filename: 'a"b\nc.png'),
    )
    ..add(DoxHttpMultipartFile.fromBytes('raw', <int>[7, 8]))
    ..add(DoxHttpMultipartFile.fromString('note', 'héllo'))
    ..add(DoxHttpMultipartFile.fromString('page', '<p>', filename: 'p.html'))
    ..add(
      DoxHttpMultipartFile(
        'big',
        Stream<List<int>>.fromIterable(<List<int>>[
          <int>[1, 2, 3],
          <int>[4, 5],
        ]),
        5,
        filename: 'big.bin',
      ),
    );
}

void main() {
  late HttpServer server;
  late Uri base;

  /// `/redirect` answers 302, all other paths give the request back as
  /// JSON.
  Future<void> onRequest(HttpRequest req) async {
    if (req.uri.path == '/redirect') {
      req.response
        ..statusCode = 302
        ..headers.set('location', '/echo');
      await req.drain<void>();
      await req.response.close();
      return;
    }
    Uint8List body;
    try {
      body = await collect(req);
    } on HttpException {
      // tests that fail an upload on purpose close the connection
      return;
    }
    req.response.headers.contentType = ContentType.json;
    req.response.write(
      jsonEncode(<String, Object?>{
        'method': req.method,
        'path': req.uri.path,
        'type': req.headers.value('content-type'),
        'length': req.headers.value('content-length'),
        'chunked': req.headers.chunkedTransferEncoding,
        'x-a': req.headers.value('x-a'),
        'x-hook': req.headers.value('x-hook'),
        'connection': req.headers.value('connection'),
        'body': base64.encode(body),
      }),
    );
    await req.response.close();
  }

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(onRequest);
    base = Uri.parse('http://127.0.0.1:${server.port}');
  });

  tearDownAll(() => server.close(force: true));

  tearDown(() {
    DoxHttpClient.requestHeaders = null;
    DoxHttpClient.requestListener = null;
  });

  /// Waits until the server has no open connection: the client closed.
  Future<void> noConnections() async {
    for (int i = 0; i < 100; i++) {
      if (server.connectionsInfo().total == 0) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('a connection is still open: the client did not close');
  }

  group('DoxHttpMultipartRequest', () {
    test('gives the same bytes as package:http', () async {
      http.MultipartRequest theirs = http.MultipartRequest('POST', base);
      fillHttp(theirs);
      int theirLength = theirs.contentLength;
      Uint8List theirBytes = await collect(theirs.finalize());
      String theirType = theirs.headers['content-type']!;

      DoxHttpMultipartRequest ours = DoxHttpMultipartRequest(
        'POST',
        base,
        boundary: boundaryOf(theirType),
      );
      fillDox(ours);
      expect(ours.contentLength, theirLength);
      Uint8List ourBytes = await collect(ours.finalize());
      expect(ours.headers['Content-Type'], theirType);
      expect(latin1.decode(ourBytes), latin1.decode(theirBytes));
      expect(ourBytes, theirBytes);
      expect(ourBytes.length, theirLength);
    });

    test('an empty form is the same as in package:http', () async {
      http.MultipartRequest theirs = http.MultipartRequest('POST', base);
      Uint8List theirBytes = await collect(theirs.finalize());
      DoxHttpMultipartRequest ours = DoxHttpMultipartRequest(
        'POST',
        base,
        boundary: boundaryOf(theirs.headers['content-type']!),
      );
      expect(ours.contentLength, theirBytes.length);
      expect(await collect(ours.finalize()), theirBytes);
    });

    test('a random boundary is like the one of package:http', () {
      String a = DoxHttpMultipartRequest('POST', base).boundary;
      String b = DoxHttpMultipartRequest('POST', base).boundary;
      expect(a.length, 70);
      expect(a, startsWith('dart-http-boundary-'));
      expect(a, matches(RegExp(r'^[+_\-.0-9A-Za-z]+$')));
      expect(a, isNot(b));
    });

    test('contentLength can not be set, a file is read once', () async {
      DoxHttpMultipartRequest req = DoxHttpMultipartRequest('POST', base);
      expect(() => req.contentLength = 3, throwsUnsupportedError);
      DoxHttpMultipartFile file = DoxHttpMultipartFile.fromBytes('f', <int>[1]);
      expect(file.isFinalized, isFalse);
      await collect(file.finalize());
      expect(file.isFinalized, isTrue);
      expect(file.finalize, throwsStateError);
    });

    test('a file takes a content type', () async {
      DoxHttpMultipartRequest req = DoxHttpMultipartRequest('POST', base)
        ..files.add(
          DoxHttpMultipartFile.fromBytes('a', <int>[
            1,
          ], contentType: 'image/png'),
        )
        ..files.add(
          DoxHttpMultipartFile.fromString('b', 'x', contentType: 'text/html'),
        )
        ..files.add(
          DoxHttpMultipartFile.fromString(
            'c',
            'x',
            contentType: 'text/csv; charset=latin1; header=present',
          ),
        );
      String body = utf8.decode(await collect(req.finalize()));
      expect(body, contains('content-type: image/png\r\n'));
      expect(body, contains('content-type: text/html; charset=utf-8\r\n'));
      expect(
        body,
        contains(
          'content-type: text/csv; charset=iso-8859-1; header=present\r\n',
        ),
      );
    });

    test('fromPath reads a file', () async {
      Directory dir = await Directory.systemTemp.createTemp('dox_multipart');
      addTearDown(() => dir.delete(recursive: true));
      File file = File('${dir.path}/cat.txt');
      await file.writeAsString('meow');
      DoxHttpMultipartFile part = await DoxHttpMultipartFile.fromPath(
        'f',
        file.path,
      );
      expect(part.filename, 'cat.txt');
      expect(part.length, 4);
      expect(part.contentType, 'application/octet-stream');
      expect(utf8.decode(await collect(part.finalize())), 'meow');
    });

    test('goes out with send(client:)', () async {
      DoxHttpClient client = DoxHttpClient();
      addTearDown(client.close);
      http.MultipartRequest theirs = http.MultipartRequest('POST', base);
      fillHttp(theirs);
      Uint8List theirBytes = await collect(theirs.finalize());

      DoxHttpMultipartRequest req = DoxHttpMultipartRequest(
        'POST',
        base.resolve('/upload'),
        boundary: boundaryOf(theirs.headers['content-type']!),
      )..headers['x-a'] = 'a';
      fillDox(req);
      DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
        await req.send(client: client),
      );
      Map<String, dynamic> got = await res.json();
      expect(res.statusCode, 200);
      expect(got['type'], theirs.headers['content-type']);
      expect(got['length'], '${theirBytes.length}');
      expect(got['chunked'], isFalse);
      expect(got['x-a'], 'a');
      expect(base64.decode(got['body'] as String), theirBytes);
    });

    test(
      'the code of package:http works with only the names changed',
      () async {
        List<int> bytes = <int>[1, 2, 3];
        String name = 'cat.png';
        DoxHttpMultipartRequest req =
            DoxHttpMultipartRequest('POST', base.resolve('/api/upload'))
              ..files.add(
                DoxHttpMultipartFile.fromBytes('image', bytes, filename: name),
              );
        DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
          await req.send(),
        );
        expect(res.statusCode, 200);
        expect(res.headers['content-type'], contains('application/json'));
        Map<String, dynamic> got = await res.json();
        expect(got['path'], '/api/upload');
        expect(
          utf8.decode(base64.decode(got['body'] as String)),
          contains('filename="cat.png"'),
        );
        await noConnections();
      },
    );

    test('a zero-length file goes out whole', () async {
      DoxHttpMultipartRequest req = DoxHttpMultipartRequest(
        'POST',
        base.resolve('/m'),
      )..files.add(DoxHttpMultipartFile.fromBytes('f', <int>[]));
      int length = req.contentLength;
      Map<String, dynamic> got = await (await DoxHttpClientResponse.fromStream(
        await req.send(),
      )).json();
      expect(got['length'], '$length');
      expect(base64.decode(got['body'] as String).length, length);
      await noConnections();
    });

    test('a file stream that fails midway fails the request', () async {
      StreamController<List<int>> file = StreamController<List<int>>();
      DoxHttpMultipartRequest req = DoxHttpMultipartRequest(
        'POST',
        base.resolve('/m'),
      )..files.add(DoxHttpMultipartFile('f', file.stream, 10));
      Future<DoxHttpClientStreamedResponse> answer = req.send();
      file.add(<int>[1, 2, 3]);
      file.addError(StateError('disk gone'));
      await file.close();
      await expectLater(answer, throwsStateError);
      await noConnections();
    });

    test('a file stream shorter than its length fails', () async {
      DoxHttpMultipartRequest req =
          DoxHttpMultipartRequest('POST', base.resolve('/m'))
            ..files.add(
              DoxHttpMultipartFile(
                'f',
                Stream<List<int>>.value(<int>[1, 2, 3]),
                10,
              ),
            );
      await expectLater(
        req.send(),
        throwsA(
          isA<DoxHttpClientException>().having(
            (DoxHttpClientException e) => e.failure,
            'failure',
            DoxHttpFailure.badRequestBody,
          ),
        ),
      );
      await noConnections();
    });

    test('fromString uses the charset of the content type', () {
      DoxHttpMultipartFile file = DoxHttpMultipartFile.fromString(
        'f',
        'café',
        contentType: 'text/plain; charset=iso-8859-1',
      );
      expect(file.contentType, 'text/plain; charset=iso-8859-1');
      expect(file.length, 4);
    });

    test('the client hooks get it', () async {
      List<String> seen = <String>[];
      DoxHttpClient.requestHeaders = addHook;
      DoxHttpClient.requestListener =
          (
            String method,
            Uri url,
            Map<String, String> headers,
            DoxHttpClientResponseHead? res,
            Duration elapsed,
          ) {
            seen.add(
              '$method ${url.path} ${headers['x-hook']} ${res?.statusCode}',
            );
          };
      DoxHttpMultipartRequest req = DoxHttpMultipartRequest(
        'POST',
        base.resolve('/m'),
      )..fields['a'] = 'b';
      DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
        await req.send(),
      );
      expect((await res.json())['x-hook'], 'yes');
      expect(seen, <String>['POST /m yes 200']);
      await noConnections();
    });
  });

  group('DoxHttpRequest', () {
    test('body sets a text content type, like package:http', () {
      DoxHttpRequest ours = DoxHttpRequest('POST', base)..body = 'héllo';
      http.Request theirs = http.Request('POST', base)..body = 'héllo';
      expect(ours.headers['content-type'], theirs.headers['content-type']);
      expect(ours.bodyBytes, theirs.bodyBytes);
      expect(ours.contentLength, theirs.contentLength);

      DoxHttpRequest xml = DoxHttpRequest('POST', base)
        ..headers['Content-Type'] = 'application/xml'
        ..body = '<a/>';
      expect(xml.headers['content-type'], 'application/xml; charset=utf-8');

      DoxHttpRequest json = DoxHttpRequest('POST', base)
        ..headers['content-type'] = 'application/json'
        ..body = '{}';
      expect(json.headers['content-type'], 'application/json');
    });

    test('bodyFields encodes a form, like package:http', () {
      Map<String, String> fields = <String, String>{
        'name': 'a b&c',
        'city': 'Zürich',
      };
      DoxHttpRequest ours = DoxHttpRequest('POST', base)..bodyFields = fields;
      http.Request theirs = http.Request('POST', base)..bodyFields = fields;
      expect(ours.headers['content-type'], theirs.headers['content-type']);
      expect(ours.body, theirs.body);
      expect(ours.bodyFields, fields);

      DoxHttpRequest json = DoxHttpRequest('POST', base)
        ..headers['content-type'] = 'application/json';
      expect(() => json.bodyFields = fields, throwsStateError);
      expect(() => json.bodyFields, throwsStateError);
    });

    test('goes out with its body and headers', () async {
      DoxHttpRequest req = DoxHttpRequest('PUT', base.resolve('/r'))
        ..headers['X-A'] = 'a'
        ..headers['content-length'] = '999'
        ..bodyFields = <String, String>{'q': '1'};
      DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
        await req.send(),
      );
      Map<String, dynamic> got = await res.json();
      expect(got['method'], 'PUT');
      expect(got['type'], 'application/x-www-form-urlencoded');
      expect(got['length'], '3');
      expect(got['x-a'], 'a');
      expect(utf8.decode(base64.decode(got['body'] as String)), 'q=1');
      expect(() => req.body = 'x', throwsStateError);
      expect(() => req.followRedirects = false, throwsStateError);
      expect(req.send, throwsStateError);
      await noConnections();
    });

    test('a GET with no body follows a redirect', () async {
      DoxHttpClient client = DoxHttpClient();
      addTearDown(client.close);
      DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
        await DoxHttpRequest(
          'GET',
          base.resolve('/redirect'),
        ).send(client: client),
      );
      expect((await res.json())['path'], '/echo');

      DoxHttpRequest stay = DoxHttpRequest('GET', base.resolve('/redirect'))
        ..followRedirects = false;
      DoxHttpClientResponse redirect = await DoxHttpClientResponse.fromStream(
        await stay.send(client: client),
      );
      expect(redirect.statusCode, 302);
    });

    test('only GET and HEAD follow a redirect, like dart:io', () async {
      DoxHttpClient client = DoxHttpClient();
      addTearDown(client.close);
      DoxHttpClientResponse empty = await DoxHttpClientResponse.fromStream(
        await DoxHttpRequest(
          'POST',
          base.resolve('/redirect'),
        ).send(client: client),
      );
      expect(empty.statusCode, 302);
      DoxHttpRequest withBody = DoxHttpRequest(
        'POST',
        base.resolve('/redirect'),
      )..body = 'x';
      DoxHttpClientResponse full = await DoxHttpClientResponse.fromStream(
        await withBody.send(client: client),
      );
      expect(full.statusCode, 302);
    });

    test('the body uses the charset of the content type', () async {
      DoxHttpRequest req = DoxHttpRequest('POST', base.resolve('/latin'))
        ..headers['content-type'] = 'text/plain; charset=iso-8859-1'
        ..body = 'café';
      http.Request ref = http.Request('POST', base.resolve('/latin'))
        ..headers['content-type'] = 'text/plain; charset=iso-8859-1'
        ..body = 'café';
      expect(req.bodyBytes, ref.bodyBytes);
      expect(req.encoding, latin1);
      expect(req.body, 'café');
      Map<String, dynamic> got = await (await DoxHttpClientResponse.fromStream(
        await req.send(),
      )).json();
      expect(base64.decode(got['body'] as String), latin1.encode('café'));
      await noConnections();
    });

    test('encoding sets the charset like package:http', () {
      DoxHttpRequest req = DoxHttpRequest('POST', base)
        ..encoding = latin1
        ..body = 'é';
      http.Request ref = http.Request('POST', base)
        ..encoding = latin1
        ..body = 'é';
      expect(req.headers['content-type'], ref.headers['content-type']);
      expect(req.bodyBytes, ref.bodyBytes);
      DoxHttpRequest bad = DoxHttpRequest('POST', base)
        ..headers['content-type'] = 'text/plain; charset=nope';
      expect(() => bad.body = 'x', throwsFormatException);
    });

    test('persistentConnection false sends connection: close', () async {
      DoxHttpClient client = DoxHttpClient();
      addTearDown(client.close);
      DoxHttpRequest req = DoxHttpRequest('GET', base.resolve('/c'))
        ..persistentConnection = false;
      Map<String, dynamic> got = await (await DoxHttpClientResponse.fromStream(
        await req.send(client: client),
      )).json();
      expect(got['connection'], 'close');
      await noConnections();
    });

    test('a bad method throws', () {
      expect(() => DoxHttpRequest('BAD METHOD', base), throwsArgumentError);
    });
  });

  group('DoxHttpStreamedRequest', () {
    test('bytes with contentLength 0 fail, not dropped', () async {
      DoxHttpStreamedRequest req = DoxHttpStreamedRequest(
        'PUT',
        base.resolve('/z'),
      )..contentLength = 0;
      // listen for the error first: the sink is sync
      Future<void> check = expectLater(
        req.send(),
        throwsA(
          isA<DoxHttpClientException>().having(
            (DoxHttpClientException e) => e.failure,
            'failure',
            DoxHttpFailure.badRequestBody,
          ),
        ),
      );
      req.sink.add(<int>[1, 2, 3]);
      await req.sink.close();
      await check;
    });

    test('sends the sink with a contentLength', () async {
      DoxHttpStreamedRequest req = DoxHttpStreamedRequest(
        'POST',
        base.resolve('/s'),
      )..contentLength = 5;
      Future<DoxHttpClientStreamedResponse> answer = req.send();
      req.sink.add(utf8.encode('hel'));
      req.sink.add(utf8.encode('lo'));
      unawaited(req.sink.close());
      DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
        await answer,
      );
      Map<String, dynamic> got = await res.json();
      expect(got['length'], '5');
      expect(got['chunked'], isFalse);
      expect(utf8.decode(base64.decode(got['body'] as String)), 'hello');
      await noConnections();
    });

    test('sends the sink chunked with no contentLength', () async {
      DoxHttpClient client = DoxHttpClient();
      addTearDown(client.close);
      DoxHttpStreamedRequest req = DoxHttpStreamedRequest(
        'POST',
        base.resolve('/s'),
      );
      Future<DoxHttpClientStreamedResponse> answer = req.send(client: client);
      req.sink.add(utf8.encode('abc'));
      unawaited(req.sink.close());
      Map<String, dynamic> got = await (await DoxHttpClientResponse.fromStream(
        await answer,
      )).json();
      expect(got['chunked'], isTrue);
      expect(utf8.decode(base64.decode(got['body'] as String)), 'abc');
    });
  });

  group('send() with no client', () {
    test('closes the client when the body is canceled', () async {
      // a server that sends a head and part of a body, and then waits
      ServerSocket raw = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(raw.close);
      Completer<void> socketClosed = Completer<void>();
      raw.listen((Socket socket) {
        socket.write(
          'HTTP/1.1 200 OK\r\ncontent-length: 100000\r\n\r\n${'x' * 100}',
        );
        socket.listen(
          null,
          onDone: socketClosed.complete,
          onError: (Object _) => socketClosed.complete(),
          cancelOnError: true,
        );
      });
      DoxHttpClientStreamedResponse res = await DoxHttpRequest(
        'GET',
        Uri.parse('http://127.0.0.1:${raw.port}/'),
      ).send();
      Completer<void> first = Completer<void>();
      StreamSubscription<Uint8List> sub = res.body.listen(null);
      sub.onData((Uint8List part) {
        if (!first.isCompleted) first.complete();
      });
      await first.future;
      await sub.cancel();
      await socketClosed.future.timeout(const Duration(seconds: 5));
    });

    test('closes the client when the request fails', () async {
      ServerSocket closed = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      int port = closed.port;
      await closed.close();
      await expectLater(
        DoxHttpRequest('GET', Uri.parse('http://127.0.0.1:$port/')).send(),
        throwsA(isA<DoxHttpClientException>()),
      );
    });
  });
}

Map<String, String>? addHook(
  String method,
  Uri url,
  Map<String, String>? headers,
) {
  return <String, String>{...?headers, 'x-hook': 'yes'};
}
