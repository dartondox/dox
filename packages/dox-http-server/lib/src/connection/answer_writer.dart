part of 'connection.dart';

/// The answers of an HTTP/1.1 connection: a whole answer, an answer in
/// parts (chunked or with a length), the error answers of the server, and
/// the head of an answer (status line, header lines, the framing).
///
/// A mixin: its fields stay in the connection object (see [OutBuffer]).
mixin AnswerWriter on OutBuffer, BodyReader {
  // what the answers use of the connection
  bool get destroyed;
  bool get _readClosed;
  bool get _closeAfter;
  set _pendingLen(int value);
  int get unsent;
  void closeAfterSend();
  void _dirty();

  /// like [_dirty], but the flush waits for the end of the turn of the
  /// event loop (see DoxHttpServer.markDirtyLater)
  void _dirtyLater();

  // the answer being written
  bool _outChunked = false;
  bool _headOnly = false;

  /// Answers with [status] and no body, then closes: a bad request.
  @override
  void _fail(int status) {
    _stopReading();
    if (_req != null) return; // an answer is in flight: just close after
    addAscii(
      'HTTP/1.1 $status ${_reason(status)}\r\n'
      'content-length: 0\r\nconnection: close\r\n'
      'date: ${server.dateHeader}\r\n\r\n',
    );
    _dirty();
  }

  /// Closes with no answer: a peer that would not read one.
  void _closeQuietly() {
    _stopReading();
    if (_req == null) closeAfterSend();
  }

  /// No more requests or body bytes are read: the connection closes
  /// after the answer in flight (if any).
  void _stopReading() {
    _inBody = false;
    _closeAfter = true;
    _pendingLen = 0;
  }

  static String _reason(int status) => switch (status) {
    100 => 'Continue',
    101 => 'Switching Protocols',
    200 => 'OK',
    201 => 'Created',
    202 => 'Accepted',
    203 => 'Non-Authoritative Information',
    204 => 'No Content',
    205 => 'Reset Content',
    206 => 'Partial Content',
    207 => 'Multi-Status',
    208 => 'Already Reported',
    226 => 'IM Used',
    300 => 'Multiple Choices',
    301 => 'Moved Permanently',
    302 => 'Found',
    303 => 'See Other',
    304 => 'Not Modified',
    305 => 'Use Proxy',
    307 => 'Temporary Redirect',
    308 => 'Permanent Redirect',
    400 => 'Bad Request',
    401 => 'Unauthorized',
    402 => 'Payment Required',
    403 => 'Forbidden',
    404 => 'Not Found',
    405 => 'Method Not Allowed',
    406 => 'Not Acceptable',
    407 => 'Proxy Authentication Required',
    408 => 'Request Timeout',
    409 => 'Conflict',
    410 => 'Gone',
    411 => 'Length Required',
    412 => 'Precondition Failed',
    413 => 'Payload Too Large',
    414 => 'URI Too Long',
    415 => 'Unsupported Media Type',
    416 => 'Range Not Satisfiable',
    417 => 'Expectation Failed',
    418 => "I'm a teapot",
    421 => 'Misdirected Request',
    422 => 'Unprocessable Entity',
    423 => 'Locked',
    424 => 'Failed Dependency',
    425 => 'Too Early',
    426 => 'Upgrade Required',
    428 => 'Precondition Required',
    429 => 'Too Many Requests',
    431 => 'Request Header Fields Too Large',
    451 => 'Unavailable For Legal Reasons',
    500 => 'Internal Server Error',
    501 => 'Not Implemented',
    502 => 'Bad Gateway',
    503 => 'Service Unavailable',
    504 => 'Gateway Timeout',
    505 => 'HTTP Version Not Supported',
    506 => 'Variant Also Negotiates',
    507 => 'Insufficient Storage',
    508 => 'Loop Detected',
    510 => 'Not Extended',
    511 => 'Network Authentication Required',
    _ => 'Status',
  };

  /// true when [res] is the answer this connection waits for
  bool _owns(DoxHttpResponse res) => !destroyed && identical(_req, res.request);

  /// A whole answer (not streamed).
  void finish(DoxHttpResponse res) {
    if (!_owns(res)) return;
    Uint8List body = res.takeBody();
    int status = res.statusCode;
    bool noBody =
        (status >= 100 && status < 200) || status == 204 || status == 304;
    bool head = res.request.method == 'HEAD';
    if (server.autoCompress &&
        !res.noGzip &&
        body.length > 256 &&
        !noBody &&
        Connection._gzip(res.request, res)) {
      // a view of the gzip buffer: copied into the out buffer below
      body = Gzip.compress(body, server.compressLevel);
    }
    int length = body.length;
    // a 1xx is no final answer: the client still waits, so close after it
    if (status < 200) _closeAfter = true;
    // a HEAD answer keeps the length the handler set
    if (head && length == 0 && res.headers.contentLength > 0) {
      length = res.headers.contentLength;
    }
    _writeHead(res, noBody ? -2 : length);
    if (!head && !noBody) addOut(body);
    _answered();
  }

  /// The head of a streamed answer, and its first part.
  void startStream(DoxHttpResponse res, Uint8List first) {
    if (!_owns(res)) return;
    int status = res.statusCode;
    bool noBody =
        (status >= 100 && status < 200) || status == 204 || status == 304;
    _headOnly = noBody || res.request.method == 'HEAD';
    if (status < 200) _closeAfter = true;
    int length = res.headers.contentLength;
    bool http10 = res.request.protocolVersion == '1.0';
    _outChunked = !noBody && length < 0 && !http10;
    // HTTP/1.0 with no length: the end of the body is the close
    if (!noBody && length < 0 && http10) _closeAfter = true;
    _writeHead(res, noBody ? -2 : length, chunked: _outChunked);
    // with a first part the head goes out with it (and the parts that
    // follow in this turn); with none it goes now (SSE, HEAD, 204)
    if (_headOnly || first.isEmpty) {
      _dirty();
    } else {
      streamPart(res, first);
    }
  }

  void streamPart(DoxHttpResponse res, List<int> part) {
    if (!_owns(res) || _headOnly || part.isEmpty) return;
    // a typed copy: the plain List case is rare, and setRange from a
    // Uint8List is a memmove
    Uint8List data = part is Uint8List ? part : Uint8List.fromList(part);
    if (_outChunked) {
      addAscii('${data.length.toRadixString(16)}\r\n');
      addOut(data);
      addAscii('\r\n');
    } else {
      addOut(data);
    }
    // Parts of one turn go out together; a full buffer goes out at once,
    // else many streams pile up tens of MB and the server idles. Cost: a
    // lone part under heavy stream load waits for the turn end (~0.5 ms).
    if (unsent < DoxHttpServer.sendNow) {
      _dirtyLater();
    } else {
      _dirty();
    }
  }

  void endStream(DoxHttpResponse res, {required bool ok}) {
    if (!_owns(res)) return;
    if (!ok) {
      // the client must see that the body is not whole: close
      _closeAfter = true;
    } else if (_outChunked && !_headOnly) {
      addAscii('0\r\n\r\n');
    }
    _outChunked = false;
    _headOnly = false;
    _answered();
  }

  /// the answer of [_req] is all in the out buffer
  void _answered() {
    _working(false);
    DoxHttpRequest req = _req!;
    _req = null;
    if (_held != 0) _releaseBody();
    if (_inBody || !req.bodyEnded && req.isStreamed) {
      // the rest of the body is not read: drop it with the connection
      _inBody = false;
      _closeAfter = true;
      req.bodyEnd(
        HttpException('answer sent before the body was read', uri: uriOf(req)),
      );
    }
    _dirty();
  }

  /// [length] -1: none (chunked or close), -2: no body at all
  void _writeHead(DoxHttpResponse res, int length, {bool chunked = false}) {
    DoxHttpRequest req = res.request;
    bool keep =
        !_closeAfter &&
        !_readClosed &&
        !server.closing &&
        req.persistentConnection &&
        res.persistentConnection &&
        !(_inBody || (req.isStreamed && !req.bodyEnded));
    if (!keep) _closeAfter = true;
    _writeLines(res);
    if (length >= 0) {
      addOut(_lengthName);
      addDecimal(length);
      addOut(_crlf);
    }
    if (chunked) addOut(_chunkedLine);
    if (!keep) {
      addOut(_closeLine);
    } else if (req.protocolVersion == '1.0') {
      addOut(_keepAliveLine);
    }
    addOut(_crlf);
    res.headers.sent = true;
  }

  /// the status line and the header lines of [res], with no framing.
  /// [raw]: the `connection` header goes out as the app set it (the head
  /// of a detached socket: the server frames nothing).
  void _writeLines(DoxHttpResponse res, {bool raw = false}) {
    DoxHttpHeaders headers = res.headers;
    String? type = headers.type;
    if (headers.shared && !raw) {
      // status, type, default lines and date: one cached copy
      addOut(server.headPrefix(_statusLine(res), type, headers.lines));
    } else {
      addOut(_statusLine(res));
      if (type != null) addOut(_typeLine(type));
      _addLines(headers, raw: raw);
      if (headers.lines[HttpHeaders.dateHeader] == null) {
        addOut(server.dateLine);
      }
    }
    String? serverHeader = server.serverHeader;
    if (serverHeader != null) addAscii('server: $serverHeader\r\n');
    if (res.hasCookies) {
      for (Cookie cookie in res.cookies) {
        addAscii('set-cookie: $cookie\r\n');
      }
    }
  }

  static final Uint8List _colon = Uint8List.fromList(': '.codeUnits);
  static final Uint8List _crlf = Uint8List.fromList('\r\n'.codeUnits);
  static final Uint8List _lengthName = Uint8List.fromList(
    'content-length: '.codeUnits,
  );
  static final Uint8List _chunkedLine = Uint8List.fromList(
    'transfer-encoding: chunked\r\n'.codeUnits,
  );
  static final Uint8List _closeLine = Uint8List.fromList(
    'connection: close\r\n'.codeUnits,
  );
  static final Uint8List _keepAliveLine = Uint8List.fromList(
    'connection: keep-alive\r\n'.codeUnits,
  );

  void _addLines(DoxHttpHeaders headers, {bool raw = false}) {
    for (MapEntry<String, List<String>> e in headers.lines.entries) {
      String name = e.key;
      if (name == 'transfer-encoding') continue;
      List<String> values = e.value;
      if (values.length > 1 && name != 'connection' && headers.folds(name)) {
        // one line, like dart:io
        values = <String>[values.join(', ')];
      }
      for (String value in values) {
        // the server writes close and keep-alive itself; other tokens
        // (headers the app marks hop-by-hop) go out, like dart:io
        if (name == 'connection' && !raw) {
          value = DoxHttpHeaders.connectionTokens(value);
          if (value.isEmpty) continue;
        }
        addAscii(name);
        addOut(_colon);
        addAscii(value);
        addOut(_crlf);
      }
    }
  }

  static String _lastType = '';
  static Uint8List _lastTypeLine = Uint8List(0);

  /// `content-type: <type>\r\n`, kept for the last type (most answers of
  /// a server share a few types)
  static Uint8List _typeLine(String type) {
    if (!identical(type, _lastType)) {
      _lastTypeLine = Uint8List.fromList('content-type: $type\r\n'.codeUnits);
      _lastType = type;
    }
    return _lastTypeLine;
  }

  /// `HTTP/1.1 <code> <reason>\r\n`, cached per code for the default
  /// reason
  static final Map<int, Uint8List> _status = <int, Uint8List>{};

  static int _lastCode = -1;
  static Uint8List _lastStatus = Uint8List(0);

  static Uint8List _statusLine(DoxHttpResponse res) {
    int code = res.statusCode;
    String reason = res.reasonPhrase;
    if (reason.isEmpty && code == _lastCode) return _lastStatus;
    if (reason.isEmpty || reason == _reason(code)) {
      _lastCode = code;
      return _lastStatus = _status[code] ??= Uint8List.fromList(
        'HTTP/1.1 $code ${_reason(code)}\r\n'.codeUnits,
      );
    }
    return Uint8List.fromList('HTTP/1.1 $code $reason\r\n'.codeUnits);
  }
}
