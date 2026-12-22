import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_http_client/src/answer.dart';
import 'package:test/test.dart';

/// The parsers of the Dart engine: the cases of `head_*` and `chunked_*` in
/// native/src/client/tests.rs.
void main() {
  AnswerHead head = AnswerHead();

  int parse(String text, {bool headOnly = false, int max = noLimit}) {
    Uint8List bytes = latin1.encode(text);
    return head.parse(bytes, bytes.length, headOnly, max);
  }

  String lines() => latin1.decode(head.lines);

  group('head', () {
    test('folded values and a reason', () {
      String text =
          'HTTP/1.1 404 Not Found\r\nX-A: one  \t \r\n \t two\r\n\tthree\r\n'
          'X-B: b\r\n\r\n';
      expect(parse(text), text.length);
      expect(lines(), ':Not Found\nx-a:one two three\nx-b:b\n');
      // no reason phrase: no line for it
      expect(parse('HTTP/1.1 200\r\nX-A: 1\r\n\r\n'), 24);
      expect(lines(), 'x-a:1\n');
      expect(parse('HTTP/1.1 200 \r\nX-A:\r\n \r\n\r\n'), greaterThan(0));
      expect(lines(), 'x-a:\n');
      expect(parse('HTTP/1.1 200 caf\xe9\r\nX: \xe9 \r\n\r\n'), 28);
      expect(lines(), 'x:\xe9\n');
      // a length must be on one line
      expect(
        parse('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n 0\r\n\r\n'),
        answerBad,
      );
      expect(
        parse('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n \r\n\r\n'),
        answerBad,
      );
    });

    test('a length', () {
      expect(
        parse(
          'HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-Name: A b\r\n\r\nhello',
        ),
        51,
      );
      expect(head.status, 200);
      expect(head.keep, isTrue);
      expect(head.length, 5);
      expect(lines(), ':OK\ncontent-length:5\nx-name:A b\n');
    });

    test('each cut of a head is not whole', () {
      String text =
          '\r\nHTTP/1.1 100 Continue\r\nA: b\r\n\r\nHTTP/1.1 201 Created\r\n'
          'content-length: 0\r\nx: a\r\n b\r\n\r\n';
      for (int n = 0; n < text.length; n++) {
        expect(parse(text.substring(0, n)), 0, reason: '$n');
      }
      expect(parse(text), text.length);
      expect(head.status, 201);
      expect(lines(), ':Created\ncontent-length:0\nx:a b\n');
    });

    test('keep-alive rules', () {
      bool keep(String version, String headers) {
        expect(parse('HTTP/$version 200 OK\r\n$headers\r\n'), greaterThan(0));
        return head.keep;
      }

      String empty = 'content-length: 0\r\n';
      expect(keep('1.1', empty), isTrue);
      expect(keep('1.1', 'Connection: Close\r\n$empty'), isFalse);
      expect(keep('1.0', empty), isFalse);
      expect(keep('1.0', 'Connection: keep-alive\r\n$empty'), isTrue);
      expect(keep('1.0', 'Connection: keep-alive, close\r\n$empty'), isFalse);
      expect(
        keep('1.1', 'Connection: close\r\nConnection: keep-alive\r\n$empty'),
        isFalse,
      );
      // no length: the body ends with the connection
      expect(keep('1.1', ''), isFalse);
      expect(head.length, -1);
      expect(head.chunked, isFalse);
    });

    test('body rules', () {
      String ok = 'HTTP/1.1 200 OK\r\n';
      parse('${ok}Transfer-Encoding: gzip, Chunked\r\n\r\n');
      expect((head.chunked, head.keep), (true, true));
      // chunked is not the last coding: read to the end of the connection
      parse('${ok}Transfer-Encoding: chunked, gzip\r\n\r\n');
      expect((head.chunked, head.keep, head.length), (false, false, -1));
      // a length next to chunked: chunked wins and the connection closes
      parse('${ok}Transfer-Encoding: chunked\r\nContent-Length: 3\r\n\r\n');
      expect((head.chunked, head.keep, head.length), (true, false, -1));
      parse('${ok}Content-Length: 3\r\nTransfer-Encoding: x\r\n\r\n');
      expect((head.chunked, head.keep, head.length), (false, false, -1));
      for (int status in <int>[204, 304]) {
        parse('HTTP/1.1 $status X\r\nContent-Length: 9\r\n\r\n', max: 5);
        expect((head.length, head.keep), (0, true));
      }
      parse('${ok}Content-Length: 9\r\n\r\n', headOnly: true);
      expect(head.length, 0);
    });

    test('content codings', () {
      bool coded(String headers) {
        parse('HTTP/1.1 200 OK\r\n$headers\r\n');
        return head.coding != 0;
      }

      expect(coded('Content-Encoding: GZIP\r\n'), isTrue);
      expect(coded('Content-Encoding: x-gzip\r\n'), isTrue);
      expect(coded('Content-Encoding: br\r\n'), isTrue);
      expect(coded('Content-Encoding: identity\r\n'), isFalse);
      expect(coded('Content-Encoding: gzip, br\r\n'), isFalse);
      expect(
        coded('Content-Encoding: gzip\r\nContent-Encoding: br\r\n'),
        isFalse,
      );
    });

    test('bad answers', () {
      String ok = 'HTTP/1.1 200 OK\r\n';
      List<String> bad = <String>[
        '${ok}Content-Length: +5\r\n\r\n',
        '${ok}Content-Length: 5, 5\r\n\r\n',
        '${ok}Content-Length: \r\n\r\n',
        '${ok}Content-Length: 0x5\r\n\r\n',
        '${ok}Content-Length: 5\r\nContent-Length: 6\r\n\r\n',
        '${ok}Content-Length: 99999999999999999999x\r\n\r\n',
        // a space before the colon, no name, no colon, a bad name
        '${ok}Content-Length : 5\r\n\r\n',
        '$ok: 5\r\n\r\n',
        '${ok}nothing\r\n\r\n',
        '${ok}a(b: 5\r\n\r\n',
        // a line that starts with a space, and has no header before
        '$ok a: b\r\n\r\n',
        // control bytes and a lone CR
        '${ok}a: b\x00c\r\n\r\n',
        '${ok}a: b\x7f\r\n\r\n',
        '${ok}a: b\rc: d\r\n\r\n',
        'HTTP/1.1 200 O\x01K\r\n\r\n',
        'HTTP/1.1 200 OK\rX\r\n\r\n',
        '$ok\rX',
        'HTTP/1.1 101 Switching\r\n\r\n',
        'HTTP/1.1 099 X\r\n\r\n',
        'HTTP/1.1 20 OK\r\n\r\n',
        'HTTP/1.1 2000 OK\r\n\r\n',
        'HTTP/2.0 200 OK\r\n\r\n',
        'HTTP/1.2 200 OK\r\n\r\n',
        'http/1.1 200 OK\r\n\r\n',
        'nonsense\r\n\r\n',
        'nons',
      ];
      for (String text in bad) {
        expect(parse(text), answerBad, reason: jsonEncode(text));
      }
      expect(
        parse('${ok}Content-Length: 99999999999999999999999\r\n\r\n'),
        answerTooBig,
      );
      expect(parse('${ok}Content-Length: 11\r\n\r\n', max: 10), answerTooBig);
      // the same length two times is no conflict
      expect(
        parse('${ok}Content-Length: 5\r\nContent-Length: 05\r\n\r\n'),
        greaterThan(0),
      );
    });

    test('limits', () {
      String ok = 'HTTP/1.1 200 OK\r\n';
      expect(parse('$ok${'a: b\r\n' * 100}\r\n'), greaterThan(0));
      expect(parse('$ok${'a: b\r\n' * 101}\r\n'), answerBad);
      expect(parse('${ok}a: ${'x' * 60000}\r\n\r\n'), greaterThan(0));
      expect(parse('${ok}a: ${'x' * 60000}'), 0);
      expect(parse('${ok}a: ${'x' * 70000}'), answerBad);
      expect(parse('HTTP/1.1 100 \r\n\r\n' * 5000), answerBad);
    });
  });

  group('chunked', () {
    /// Reads [wire] in steps of [size] bytes: the body, and the bytes that
    /// came after it. Or the error.
    (String, int) read(String wire, int size, {int max = noLimit}) {
      ChunkReader chunks = ChunkReader();
      Uint8List all = latin1.encode(wire);
      BytesBuilder out = BytesBuilder();
      List<int> held = <int>[];
      for (int at = 0; at < all.length; at += size) {
        int to = at + size < all.length ? at + size : all.length;
        Uint8List b = Uint8List.fromList(<int>[
          ...held,
          ...all.sublist(at, to),
        ]);
        int result = chunks.step(b, 0, b.length, max - out.length);
        if (result < 0) return ('error', result);
        out.add(b.sublist(0, chunks.end));
        held = b.sublist(chunks.read);
        if (result == 1) {
          return (
            latin1.decode(out.takeBytes()),
            held.length + all.length - to,
          );
        }
      }
      return ('partial', 0);
    }

    void check(String wire, (String, int) want, {int max = noLimit}) {
      for (int size in <int>[1, 2, 3, 7, wire.length]) {
        expect(
          read(wire, size, max: max),
          want,
          reason: '${jsonEncode(wire)} by $size',
        );
      }
    }

    test('a body in any split', () {
      check('4\r\nWiki\r\n5;ext=1\r\npedia\r\n0\r\nTrailer: 1\r\n\r\nNEXT', (
        'Wikipedia',
        4,
      ));
      check('3;a=\tb\r\nabc\r\n0\r\nX:\t1\r\n\r\n', ('abc', 0));
      check(' 0A \r\n0123456789\r\n000\r\n\r\n', ('0123456789', 0));
      check('5\r\nabc', ('partial', 0));
    });

    test('bad bodies', () {
      for (String wire in <String>[
        'zz\r\n',
        '\r\n',
        '-1\r\n',
        '1@\r\n',
        '1 1\r\n',
        ';a\r\n',
        '2\r\nabXX',
        'fffffffffffffffff\r\n',
        // a lone LF or CR, or a control byte, in a size or trailer line
        '3\nabc\r\n0\r\n\r\n',
        '3;a\nb\r\nabc\r\n0\r\n\r\n',
        '3;a\rb\r\nabc\r\n0\r\n\r\n',
        '3;a\x00\r\nabc\r\n0\r\n\r\n',
        '3\r\nabc\r\n0\r\nX: a\n\r\n',
        '3\r\nabc\r\n0\r\n\n',
      ]) {
        check(wire, ('error', answerBad));
      }
      check('1' * 1026, ('error', answerBad));
      expect(read('0\r\nx: ${'y' * 66000}', 1000), ('error', answerBad));
    });

    test('the limit, in one chunk and in two', () {
      check('b\r\n', ('error', answerTooBig), max: 10);
      check('6\r\nabcdef\r\n5\r\n', ('error', answerTooBig), max: 10);
      check('ffffffffffffffff\r\n', ('error', answerTooBig));
      check('a\r\n0123456789\r\n0\r\n\r\n', ('0123456789', 0), max: 10);
    });
  });
}
