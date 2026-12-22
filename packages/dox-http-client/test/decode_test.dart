import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dox_http_client/dox_http_client.dart';
import 'package:dox_http_client/src/native.dart' show Decoder;
import 'package:test/test.dart';

import 'edge_test.dart' show Peer, RawServer, collect, failsWith, wait;

// The decoding of answer bodies.

/// `hello brotli ` 20 times
final Uint8List brotliText = base64Decode(
  'GwMB+B2pU5+7cC1WhiYnQdjoki3tLQaMBo5lxi8=',
);
final String brotliPlain = 'hello brotli ' * 20;

/// 64 MiB of zeros in 54 bytes
final Uint8List brotliBomb = base64Decode(
  'z///f/gnAOKxQCD3/p/////wTwDEYQGA7v0/////4Z8AiMMiAN37f/7//8M/ARCHBQC69/8D',
);

final Uint8List plain = Uint8List.fromList(
  utf8.encode('zipped text, line by line. ' * 4000),
);
final Uint8List zipped = Uint8List.fromList(gzip.encode(plain));

/// What one request gives: the status, the headers and the body.
typedef Answer = ({int status, Map<String, String> headers, Uint8List body});

void main() {
  late DoxHttpClient client;

  setUp(() => client = DoxHttpClient(timeout: const Duration(seconds: 10)));
  tearDown(() => client.close());

  /// A server that answers each request with [body] and [headers]. [step] >
  /// 0: chunked, with that many bytes in each chunk.
  Future<RawServer> serve(
    List<int> body,
    List<String> headers, {
    int status = 200,
    int step = 0,
  }) {
    BytesBuilder answer = BytesBuilder()
      ..add(
        latin1.encode(
          <String>[
            'HTTP/1.1 $status X',
            ...headers,
            step == 0
                ? 'Content-Length: ${body.length}'
                : 'Transfer-Encoding: chunked',
            '\r\n',
          ].join('\r\n'),
        ),
      );
    if (step == 0) {
      answer.add(body);
    } else {
      for (int at = 0; at < body.length; at += step) {
        int end = at + step < body.length ? at + step : body.length;
        answer
          ..add(latin1.encode('${(end - at).toRadixString(16)}\r\n'))
          ..add(body.sublist(at, end))
          ..add(latin1.encode('\r\n'));
      }
      answer.add(latin1.encode('0\r\n\r\n'));
    }
    Uint8List bytes = answer.takeBytes();
    return RawServer.start((Peer peer) async {
      while (await peer.head() != null) {
        peer.socket.add(bytes);
      }
    });
  }

  Future<Answer> whole(Uri url, [Map<String, String>? headers]) async {
    DoxHttpClientResponse res = await client.get(url, headers: headers);
    return (status: res.statusCode, headers: res.headers, body: res.bodyBytes);
  }

  Future<Answer> streamed(Uri url, [Map<String, String>? headers]) async {
    DoxHttpClientStreamedResponse res = await client.sendStreamed(
      'GET',
      url,
      headers: headers,
      followRedirects: false,
    );
    return (
      status: res.statusCode,
      headers: res.headers,
      body: await collect(res.body),
    );
  }

  /// Runs [check] for a whole and for a streamed answer, with a
  /// content-length and with chunks of 1, 7 and 1000 bytes.
  Future<void> each(
    List<int> body,
    List<String> headers,
    Future<void> Function(Future<Answer> Function() get) check, {
    int status = 200,
  }) async {
    for (int step in <int>[0, 1, 7, 1000]) {
      if (step == 1 && body.length > 2000) continue;
      RawServer server = await serve(body, headers, status: status, step: step);
      await check(() => whole(server.url));
      await check(() => streamed(server.url));
    }
  }

  test('the size at the end of a gzip body is not trusted', () async {
    List<int> small = gzip.encode(utf8.encode('{"a":1}'));
    // 4 bytes after it say 4 GB
    for (List<int> end in <List<int>>[
      <int>[],
      <int>[0xff, 0xff, 0xff, 0xff],
    ]) {
      RawServer server = await serve(
        <int>[...small, ...end],
        <String>['Content-Encoding: gzip'],
      );
      Uint8List body = (await client.get(server.url)).bodyBytes;
      expect(utf8.decode(body), '{"a":1}');
      expect(body.buffer.lengthInBytes, lessThan(100));
    }
    // a body that packs very well still comes whole
    Uint8List zeros = Uint8List(5000000);
    RawServer server = await serve(gzip.encode(zeros), <String>[
      'Content-Encoding: gzip',
    ]);
    expect((await client.get(server.url)).bodyBytes, zeros);
  });

  test('a small body does not hold a big buffer', () async {
    Map<String, List<String>> answers = <String, List<String>>{
      'chunked': <String>[
        'Transfer-Encoding: chunked\r\n\r\n',
        '5\r\nhello\r\n',
        '5\r\nworld\r\n0\r\n\r\n',
      ],
      'to the end': <String>['Connection: close\r\n\r\n', 'hello', 'world'],
    };
    for (MapEntry<String, List<String>> answer in answers.entries) {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        await peer.part('HTTP/1.1 200 OK\r\n${answer.value[0]}');
        await peer.part(answer.value[1]);
        await peer.part(answer.value[2]);
        await peer.socket.close();
      });
      Uint8List body = (await client.get(server.url)).bodyBytes;
      expect(utf8.decode(body), 'helloworld', reason: answer.key);
      expect(body.buffer.lengthInBytes, 10, reason: answer.key);
    }
  });

  test('gzip and Brotli are asked for and decoded', () async {
    String? asked;
    RawServer server = await RawServer.start((Peer peer) async {
      asked = await peer.head();
      peer.write('HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n');
    });
    await client.get(server.url);
    expect(asked, contains('\r\naccept-encoding: gzip, br\r\n'));
    Map<String, List<int>> bodies = <String, List<int>>{
      'gzip': zipped,
      'X-GZip': zipped,
      'br': brotliText,
      'BR': brotliText,
    };
    for (MapEntry<String, List<int>> of in bodies.entries) {
      await each(of.value, <String>['Content-Encoding: ${of.key}', 'X-A: 1'], (
        Future<Answer> Function() get,
      ) async {
        Answer res = await get();
        expect(
          utf8.decode(res.body),
          of.key.toLowerCase() == 'br' ? brotliPlain : utf8.decode(plain),
        );
        expect(res.headers, isNot(contains('content-encoding')));
        expect(res.headers, isNot(contains('content-length')));
        expect(res.headers['x-a'], '1');
      });
    }
  });

  test('other codings, and more than one, stay as they are', () async {
    Uint8List rawDeflate = Uint8List.fromList(
      ZLibEncoder(raw: true).convert(plain),
    );
    for (List<String> headers in <List<String>>[
      <String>['Content-Encoding: deflate'],
      <String>['Content-Encoding: zstd'],
      <String>['Content-Encoding: identity'],
      <String>['Content-Encoding: gzip, br'],
      <String>['Content-Encoding: gzip', 'Content-Encoding: br'],
      <String>['Content-Encoding: gzip', 'Content-Encoding: gzip'],
    ]) {
      await each(rawDeflate, headers, (Future<Answer> Function() get) async {
        Answer res = await get();
        expect(res.body, rawDeflate);
        expect(res.headers['content-encoding'], isNotNull);
      });
    }
  });

  test('a request for its own coding or a range gets the bytes', () async {
    RawServer server = await serve(zipped, <String>['Content-Encoding: gzip']);
    for (Map<String, String> headers in <Map<String, String>>[
      <String, String>{'accept-encoding': 'gzip'},
      <String, String>{'range': 'bytes=0-'},
    ]) {
      expect((await whole(server.url, headers)).body, zipped);
      expect((await streamed(server.url, headers)).body, zipped);
    }
  });

  test('an empty body is not coded', () async {
    for (String coding in <String>['gzip', 'br']) {
      await each(<int>[], <String>['Content-Encoding: $coding'], (
        Future<Answer> Function() get,
      ) async {
        expect((await get()).body, isEmpty);
      });
    }
    // but a coded body can be empty
    await each(gzip.encode(<int>[]), <String>['Content-Encoding: gzip'], (
      Future<Answer> Function() get,
    ) async {
      expect((await get()).body, isEmpty);
    });
    await each(<int>[0x3b], <String>['Content-Encoding: br'], (
      Future<Answer> Function() get,
    ) async {
      expect((await get()).body, isEmpty);
    });
  });

  test('gzip members follow each other, padding is dropped', () async {
    List<int> one = gzip.encode(utf8.encode('one '));
    List<int> two = gzip.encode(utf8.encode('two'));
    List<int> none = gzip.encode(<int>[]);
    for (List<int> body in <List<int>>[
      <int>[...one, ...two],
      <int>[...one, ...none, ...two],
      <int>[...one, ...two, 0, 0, 0, 0],
      <int>[...one, ...two, 0x1f],
      <int>[...one, ...two, 0x1f, 0, 0x1f, 0x8b],
    ]) {
      await each(body, <String>['Content-Encoding: gzip'], (
        Future<Answer> Function() get,
      ) async {
        expect(utf8.decode((await get()).body), 'one two');
      });
    }
  });

  test('a cut or wrong body fails, and the next request works', () async {
    List<int> small = gzip.encode(utf8.encode('some text'));
    List<int> crc = small.toList()..[small.length - 6] ^= 1;
    List<int> length = small.toList()..[small.length - 1] ^= 1;
    Map<List<int>, String> bodies = <List<int>, String>{
      small.sublist(0, 1): 'gzip',
      small.sublist(0, 9): 'gzip',
      small.sublist(0, small.length - 9): 'gzip',
      small.sublist(0, small.length - 1): 'gzip',
      crc: 'gzip',
      length: 'gzip',
      utf8.encode('this is not gzip'): 'gzip',
      <int>[...small, ...small.sublist(0, 12)]: 'gzip',
      brotliText.sublist(0, 1): 'br',
      brotliText.sublist(0, brotliText.length - 1): 'br',
      utf8.encode('\xff\xff this is not brotli'): 'br',
    };
    for (MapEntry<List<int>, String> of in bodies.entries) {
      await each(of.key, <String>['Content-Encoding: ${of.value}'], (
        Future<Answer> Function() get,
      ) async {
        await expectLater(
          get(),
          failsWith(DoxHttpFailure.badResponse),
          reason: '${of.key}',
        );
      });
      // a redirect is read for its location, not for its body
      await each(of.key, <String>['Content-Encoding: ${of.value}', 'X-A: 1'], (
        Future<Answer> Function() get,
      ) async {
        Answer res = await get();
        expect(res.status, 300);
        expect(res.headers['x-a'], '1');
      }, status: 300);
    }
  });

  test('bytes after a Brotli body fail only a streamed answer', () async {
    RawServer server = await serve(
      <int>[...brotliText, 0],
      <String>['Content-Encoding: br'],
    );
    expect(utf8.decode((await whole(server.url)).body), brotliPlain);
    await expectLater(
      streamed(server.url),
      failsWith(DoxHttpFailure.badResponse),
    );
  });

  group('the decoder', () {
    /// All the output for [coded] in pieces of [size] bytes, or null when it
    /// is bad.
    List<int>? all(int coding, List<int> coded, int size) {
      Decoder decoder = Decoder(coding);
      Uint8List data = Uint8List.fromList(coded);
      Uint8List out = Uint8List(100);
      List<int> got = <int>[];
      try {
        for (int from = 0; from < data.length;) {
          int to = min(from + size, data.length);
          int end = to == data.length ? Decoder.last : Decoder.part;
          int result;
          do {
            result = decoder.step(data, from, to, end, out, 0, out.length);
            from += decoder.used;
            got.addAll(out.take(decoder.made));
          } while (result == Decoder.full);
          if (result == Decoder.bad) return null;
          if (result == Decoder.done) return got;
          expect((result, from), (Decoder.wait, to));
        }
        return null;
      } finally {
        decoder.close();
      }
    }

    test('gives the same bytes of gzip for each split', () {
      List<int> text = List<int>.generate(5000, (int i) => i % 251);
      List<int> coded = <int>[
        ...gzip.encode(text),
        ...gzip.encode(utf8.encode('second')),
        ...<int>[0, 0, 0, 10],
      ];
      for (int size in <int>[1, 2, 3, 7, 100, coded.length]) {
        expect(all(Decoder.gzip, coded, size), <int>[
          ...text,
          ...utf8.encode('second'),
        ], reason: '$size');
        expect(all(Decoder.gzip, coded.sublist(0, 40), size), isNull);
      }
    });

    test('gives the same bytes of Brotli for each split', () {
      List<int> more = <int>[...brotliText, ...utf8.encode('more')];
      for (int size in <int>[1, 2, 3, 7, more.length]) {
        expect(
          all(Decoder.brotli, brotliText, size),
          utf8.encode(brotliPlain),
          reason: '$size',
        );
        expect(all(Decoder.brotli, brotliText.sublist(0, 10), size), isNull);
        expect(all(Decoder.brotli, more, size), isNull, reason: '$size');
      }
    });
  });

  test('a paused listener of a big coded body stops the server', () async {
    // text that does not pack well: the coded body is big too
    Random random = Random(1);
    Uint8List text = Uint8List(48 << 20);
    for (int i = 0; i < text.length; i++) {
      text[i] = 97 + random.nextInt(16);
    }
    Uint8List coded = Uint8List.fromList(GZipCodec(level: 1).encode(text));
    int written = 0;
    RawServer server = await RawServer.start((Peer peer) async {
      await peer.head();
      peer.write(
        'HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\n'
        'Content-Length: ${coded.length}\r\n\r\n',
      );
      while (written < coded.length) {
        int end = min(written + 65536, coded.length);
        peer.socket.add(Uint8List.sublistView(coded, written, end));
        await peer.socket.flush();
        written = end;
      }
    });
    DoxHttpClientStreamedResponse res = await client.sendStreamed(
      'GET',
      server.url,
    );
    await wait(500);
    int before = written;
    expect(before, lessThan(coded.length ~/ 2));
    await wait(200);
    expect(written, before);
    Uint8List body = await collect(res.body);
    expect(body.length, text.length);
    expect(sha256.convert(body), sha256.convert(text));
  });

  group('a small body that decodes to 64 MiB', () {
    late List<(String, List<int>)> bombs;
    setUpAll(() {
      bombs = <(String, List<int>)>[
        ('gzip', gzip.encode(Uint8List(64 << 20))),
        ('br', brotliBomb),
      ];
    });

    test('stops at maxResponseSize', () async {
      DoxHttpClient small = DoxHttpClient(
        maxResponseSize: 1 << 20,
        timeout: const Duration(seconds: 10),
      );
      addTearDown(small.close);
      for ((String, List<int>) bomb in bombs) {
        RawServer server = await serve(bomb.$2, <String>[
          'Content-Encoding: ${bomb.$1}',
        ]);
        await expectLater(
          small.get(server.url),
          failsWith(DoxHttpFailure.responseTooBig),
        );
        DoxHttpClientStreamedResponse res = await small.sendStreamed(
          'GET',
          server.url,
        );
        int got = 0;
        await expectLater(
          res.body.forEach((Uint8List part) => got += part.length),
          failsWith(DoxHttpFailure.responseTooBig),
        );
        expect(got, lessThanOrEqualTo(1 << 20));
      }
    });

    test('waits for a listener that is paused', () async {
      int before = ProcessInfo.currentRss;
      for ((String, List<int>) bomb in bombs) {
        RawServer server = await serve(bomb.$2, <String>[
          'Content-Encoding: ${bomb.$1}',
        ]);
        List<StreamIterator<Uint8List>> all = <StreamIterator<Uint8List>>[];
        for (int i = 0; i < 8; i++) {
          DoxHttpClientStreamedResponse res = await client.sendStreamed(
            'GET',
            server.url,
          );
          StreamIterator<Uint8List> parts = StreamIterator<Uint8List>(res.body);
          expect(await parts.moveNext(), isTrue);
          all.add(parts);
        }
        await wait(200);
        // 8 bodies of 64 MiB, and none of them is in memory
        expect(ProcessInfo.currentRss - before, lessThan(300 << 20));
        int got = 0;
        do {
          got += all.first.current.length;
        } while (await all.first.moveNext());
        expect(got, 64 << 20);
        for (StreamIterator<Uint8List> parts in all.skip(1)) {
          await parts.cancel();
        }
      }
    });

    test('comes whole with no limit', () async {
      for ((String, List<int>) bomb in bombs) {
        RawServer server = await serve(bomb.$2, <String>[
          'Content-Encoding: ${bomb.$1}',
        ]);
        expect((await whole(server.url)).body.length, 64 << 20);
      }
    });
  });

  test('a body at the limit is not too big', () async {
    for (int limit in <int>[plain.length, plain.length - 1]) {
      DoxHttpClient made = DoxHttpClient(maxResponseSize: limit);
      addTearDown(made.close);
      RawServer server = await serve(zipped, <String>[
        'Content-Encoding: gzip',
      ]);
      Future<DoxHttpClientResponse> answer = made.get(server.url);
      if (limit == plain.length) {
        expect((await answer).bodyBytes, plain);
      } else {
        await expectLater(answer, failsWith(DoxHttpFailure.responseTooBig));
      }
    }
  });

  test('the connection is used again after a decoded body', () async {
    RawServer server = await serve(zipped, <String>['Content-Encoding: gzip']);
    for (int i = 0; i < 4; i++) {
      expect((await whole(server.url)).body, plain);
      expect((await streamed(server.url)).body, plain);
    }
    expect(server.count, 1);
  });

  test('a coded body that ends with the connection', () async {
    for (bool cut in <bool>[false, true]) {
      RawServer server = await RawServer.start((Peer peer) async {
        await peer.head();
        peer.write('HTTP/1.0 200 OK\r\nContent-Encoding: gzip\r\n\r\n');
        peer.socket.add(cut ? zipped.sublist(0, zipped.length - 5) : zipped);
        await peer.socket.flush();
        await peer.socket.close();
      });
      for (Future<Answer> Function(Uri) get in <Future<Answer> Function(Uri)>[
        whole,
        streamed,
      ]) {
        if (cut) {
          await expectLater(
            get(server.url),
            failsWith(DoxHttpFailure.badResponse),
          );
        } else {
          expect((await get(server.url)).body, plain);
        }
      }
    }
  });
}
