import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'src/async_fuzz_target.dart';
import 'src/h1_wire.dart';
import 'src/live_server.dart';

/// The answer side: values an app takes from a client and puts in its
/// answer (status, reason, a header, a cookie, a redirect location, a
/// connection token). An input is these values split at `|`. A setter may
/// reject a value with an error. What it takes must go out as exactly one
/// valid answer, with no header line that the app did not set: a CR or LF
/// in a value must never start a new line.
class ResponseTarget extends AsyncFuzzTarget {
  ResponseTarget();

  final ResponseApp app = ResponseApp();
  late final LiveServer live = LiveServer(app);

  @override
  String get name => 'response';

  @override
  Future<void> setUp() => live.start();

  @override
  Future<void> recover() => live.restart();

  @override
  List<Uint8List> get seeds => <Uint8List>[
    for (String s in const <String>[
      '200|OK|x-a|1|sid|abc||keep-alive',
      '404|Not Found|cache-control|no-store|a|b|/login?next=%2F|close',
      '302|Found|x-b|v|c|d|https://example.com/a b|upgrade',
      '201||vary|Accept|e|f||content-length',
      '500|Oops|link|</a>; rel=next|g|h|//other/x|x-a',
    ])
      latin1.encode(s),
  ];

  @override
  List<String> get words => const <String>[
    '\r\n',
    '\r',
    '\n',
    '\x00',
    '\x7f',
    '\xff',
    '|',
    ':',
    ';',
    ',',
    'Set-Cookie: x=1',
    'HTTP/1.1 200 OK',
    'content-length',
    'transfer-encoding',
    '-1',
    '1000',
    '101',
    '304',
  ];

  static const Set<String> _server = <String>{
    'content-type',
    'x-frame-options',
    'x-content-type-options',
    'x-xss-protection',
    'date',
    'content-length',
    'transfer-encoding',
    'connection',
    'set-cookie',
    'location',
    'vary',
    'content-encoding',
  };

  static final Uint8List _request = latin1.encode(
    'GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n',
  );

  @override
  Future<void> check(Uint8List input, Random random) async {
    app.values = latin1.decode(input).split('|');
    Uint8List answer = await live.send(<Uint8List>[
      _request,
    ], ClientEnd.halfClose);
    live.check();
    H1Wire wire = H1Wire(answer)..check();
    if (wire.statuses.length != 1) {
      throw StateError('${wire.statuses.length} answers: ${wire.statuses}');
    }
    String head = latin1.decode(answer);
    int end = head.indexOf('\r\n\r\n');
    for (String line in head.substring(0, end).split('\r\n').skip(1)) {
      String name = line.substring(0, line.indexOf(':')).toLowerCase();
      if (!_server.contains(name) && name != app.header) {
        throw StateError('a header the app did not set: $line');
      }
    }
  }
}

/// Sets the values of the input on its answer.
class ResponseApp extends App {
  List<String> values = const <String>[];

  /// the header name the app set, lower case
  String header = '';

  String _at(int i) => i < values.length ? values[i] : '';

  @override
  Future<void> handle(HttpRequest req) async {
    active++;
    try {
      await req.drain<void>();
      HttpResponse res = req.response;
      header = _at(2).toLowerCase();
      _try(_status, res);
      _try(_reason, res);
      _try(_header, res);
      _try(_cookie, res);
      _try(_connection, res);
      Uri? location = Uri.tryParse(_at(6));
      if (_at(6).isNotEmpty && location != null) {
        try {
          await res.redirect(location);
          return;
        } on FormatException {
          // rejected: the answer goes on below
        } on ArgumentError {
          // rejected
        }
      }
      res.write('body');
      await res.close();
    } on Object catch (e, s) {
      problems.add('handler: ${e.runtimeType}: $e\n$s');
      try {
        await req.response.close();
      } on Object {
        // gone
      }
    } finally {
      active--;
    }
  }

  /// runs [set]; a setter may reject a value
  static void _try(void Function(HttpResponse res) set, HttpResponse res) {
    try {
      set(res);
    } on FormatException {
      // rejected
    } on ArgumentError {
      // rejected
    } on HttpException {
      // rejected
    }
  }

  void _status(HttpResponse res) {
    int? code = int.tryParse(_at(0));
    if (code != null) res.statusCode = code;
  }

  void _reason(HttpResponse res) => res.reasonPhrase = _at(1);

  void _header(HttpResponse res) => res.headers.add(_at(2), _at(3));

  void _cookie(HttpResponse res) => res.cookies.add(Cookie(_at(4), _at(5)));

  void _connection(HttpResponse res) =>
      res.headers.add(HttpHeaders.connectionHeader, _at(7));
}

Future<void> main(List<String> args) => ResponseTarget().run(args);
