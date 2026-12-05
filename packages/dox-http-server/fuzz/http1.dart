import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'src/async_fuzz_target.dart';
import 'src/h1_wire.dart';
import 'src/live_server.dart';

/// HTTP/1.1 request heads and bodies, through a live server on a loopback
/// socket: the parser needs the socket, the poller and the flush of the
/// server. Each input goes in one write and again in random parts, then
/// the client half closes, resets or stays until the idle timeout. The
/// answers must be valid and the same both times.
class Http1Target extends AsyncFuzzTarget {
  Http1Target();

  final LiveServer live = LiveServer();

  @override
  String get name => 'http1';

  @override
  Future<void> setUp() => live.start();

  @override
  Future<void> recover() => live.restart();

  @override
  List<Uint8List> get seeds => <Uint8List>[
    for (String s in _seeds) latin1.encode(s),
  ];

  static const List<String> _seeds = <String>[
    'GET / HTTP/1.1\r\nHost: localhost\r\n\r\n',
    'GET /a/b?x=1&y=%41 HTTP/1.1\r\nHost: example.com:8080\r\n'
        'Cookie: a=1; b=two; c\r\nAccept: */*\r\n\r\n',
    'POST /form HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n'
        'Content-Type: application/x-www-form-urlencoded\r\n\r\na=1&b',
    'POST /up HTTP/1.1\r\nHost: x\r\nContent-Length: 100000\r\n\r\nabc',
    'POST http://example.com/up HTTP/1.1\r\nHost: example.com\r\n'
        'Content-Length: 100000\r\n\r\nabc',
    'POST /chunk HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n'
        '3;ext=1\r\nabc\r\n2\r\nde\r\n0\r\nx-trailer: 1\r\n\r\n',
    'PUT /c HTTP/1.1\r\nHost: x\r\nExpect: 100-continue\r\n'
        'Content-Length: 4\r\n\r\nbody',
    'GET /1 HTTP/1.1\r\nHost: x\r\n\r\nGET /2/big HTTP/1.1\r\nHost: x\r\n'
        'Accept-Encoding: gzip;q=1, br\r\n\r\nHEAD /3 HTTP/1.1\r\nHost: x\r\n\r\n',
    'GET /stream HTTP/1.1\r\nHost: x\r\nAccept-Encoding: gzip\r\n\r\n'
        'GET /s204 HTTP/1.1\r\nHost: x\r\n\r\nGET /s304 HTTP/1.1\r\nHost: x\r\n\r\n',
    'GET /close HTTP/1.0\r\nHost: [::1]:80\r\nConnection: keep-alive\r\n\r\n'
        'GET / HTTP/1.0\r\n\r\n',
    'GET /ws HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n'
        'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
        'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n'
        '\x81\x85\x01\x02\x03\x04ignmn',
    'OPTIONS * HTTP/1.1\r\nHost: x\r\n\r\n',
    'GET http://example.com/abs?q HTTP/1.1\r\nHost: example.com\r\n\r\n',
    'DELETE /big HTTP/1.1\r\nHost: x\r\nConnection: close\r\n'
        'If-Modified-Since: Sun, 06 Nov 1994 08:49:37 GMT\r\n\r\n',
  ];

  @override
  List<String> get words => const <String>[
    '\r\n',
    '\r\n\r\n',
    ' ',
    ':',
    '/',
    '?',
    '#',
    '%',
    '%2',
    '[',
    ']',
    '@',
    '\\',
    '\x00',
    '\t',
    '\n',
    '\r',
    '..',
    '//',
    'http://',
    ';',
    ',',
    '=',
    '0',
    '1',
    '9999999999999999999',
    'ffffffff',
    '-1',
    'Host: ',
    'Host: a:b\r\n',
    'Content-Length: ',
    'Content-Length: 3\r\n',
    'Transfer-Encoding: chunked\r\n',
    'chunked',
    '0\r\n\r\n',
    ';ext="v"',
    'Expect: 100-continue\r\n',
    'Connection: close\r\n',
    'Connection: keep-alive, Upgrade\r\n',
    'Upgrade: websocket\r\n',
    'Cookie: a=b; ;=c; d="e"\r\n',
    'Accept-Encoding: gzip;q=0\r\n',
    'HTTP/1.0',
    'HTTP/1.1',
    'HEAD',
    'POST',
    'GET /big HTTP/1.1\r\nHost: x\r\n\r\n',
  ];

  @override
  Future<void> check(Uint8List input, Random random) async {
    int pick = random.nextInt(100);
    if (pick < 3) {
      // the idle or body timeout must close the connection
      await live.send(<Uint8List>[input], ClientEnd.stay);
      live.check();
      return;
    }
    if (pick < 20) {
      await live.send(chunks(input, random), ClientEnd.reset);
      live.check();
      return;
    }
    Uint8List whole = await live.send(<Uint8List>[input], ClientEnd.halfClose);
    live.check();
    H1Wire(whole).check();
    Uint8List parts = await live.send(
      chunks(input, random),
      ClientEnd.halfClose,
    );
    live.check();
    String a = H1Wire.normal(whole);
    String b = H1Wire.normal(parts);
    if (a != b) {
      throw StateError(
        'one write and parts give other answers:\n'
        '${AsyncFuzzTarget.printable(latin1.encode(a))}\n'
        '${AsyncFuzzTarget.printable(latin1.encode(b))}',
      );
    }
  }
}

Future<void> main(List<String> args) => Http1Target().run(args);
