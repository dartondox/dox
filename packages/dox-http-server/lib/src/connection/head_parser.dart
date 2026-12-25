part of 'connection.dart';

/// The HTTP/1.1 request heads of a connection: the bytes that wait for a
/// whole head, the request line and the header lines, their checks, and
/// the request that goes to the body reader. The first bytes also show an
/// HTTP/2 preface.
///
/// A mixin: its fields stay in the connection object (see [OutBuffer]).
mixin HeadParser on OutBuffer, BodyReader, AnswerWriter {
  // what the parser uses of the connection

  /// the connection itself: in a mixin `this` is not a [Connection]
  Connection get _self;
  int get _headStart;
  set _headStart(int value);
  H2Session? get h2;
  set h2(H2Session? value);
  DoxWebSocket? get ws;
  void _releasePending();

  /// bytes read and not parsed yet
  Uint8List _pending = Connection._none;
  int _pendingLen = 0;

  /// true until the first bytes show HTTP/1.1 or the HTTP/2 preface
  bool _fresh = true;

  /// the length of the preface line `PRI * HTTP/2.0\r\n`
  static const int _prefaceLine = 16;

  /// no request head came yet (later bytes may be WebSocket frames that
  /// wait for the upgrade)
  bool _firstHead = true;

  void _addPending(Uint8List src, int from, int to) {
    int n = to - from;
    // only a connection with bytes left over holds a buffer (lent)
    if (_pending.isEmpty) _pending = server.takeBuffer();
    if (_pendingLen + n > _pending.length) {
      Uint8List grown = server.grownBuffer(_pending.length, _pendingLen + n)
        ..setRange(0, _pendingLen, _pending);
      server.giveBuffer(_pending);
      _pending = grown;
    }
    _pending.setRange(_pendingLen, _pendingLen + n, src, from);
    _pendingLen += n;
  }

  /// parses buf[0, end) and keeps what is left in [_pending]
  void _parseAndKeep(Uint8List buf, int end) {
    int at = _parse(buf, 0, end);
    if (destroyed) return;
    if (identical(buf, _pending)) {
      if (at > 0) {
        _pending.setRange(0, end - at, _pending, at);
        _pendingLen = end - at;
      }
      if (_pendingLen == 0) _releasePending();
    } else if (at < end) {
      _addPending(buf, at, end);
    }
  }

  /// false when the bytes of a head that is not whole yet can not start
  /// a request: the method (up to the first space) has a non-token byte
  static bool _methodSoFar(Uint8List buf, int at, int end) {
    for (; at < end && buf[at] != 32; at++) {
      if (!HttpSyntax.isToken(buf[at])) return false;
    }
    return true;
  }

  /// Parses heads and bodies from buf[at, end). Returns where it stopped.
  int _parse(Uint8List buf, int at, int end) {
    DoxWebSocket? socket = ws;
    if (socket != null) return _closeAfter ? end : socket.parse(buf, at, end);
    DoxDetachedSocket? raw = detached;
    if (raw != null) return _closeAfter ? end : raw.parse(buf, at, end);
    if (_fresh && server.http2) {
      // prior knowledge h2c: the client preface picks HTTP/2
      int n = end - at < _preface.length ? end - at : _preface.length;
      for (int i = 0; i < n; i++) {
        if (buf[at + i] != _preface[i]) {
          _fresh = false;
          // `PRI * HTTP/2.0` came whole: an HTTP/2 client with a broken
          // preface. It would read an HTTP/1.1 answer as a frame, so the
          // connection closes with no answer (RFC 9113 3.4)
          if (i >= _prefaceLine) {
            _closeQuietly();
            return end;
          }
          break;
        }
      }
      if (_fresh) {
        if (n < _preface.length) return at;
        _fresh = false;
        h2 = H2Session(_self);
        _working(true); // until it closes
        at += _preface.length;
      }
    }
    _fresh = false;
    H2Session? session = h2;
    if (session != null) return _closeAfter ? end : session.parse(buf, at, end);
    // a close after the answer still reads the body that the handler
    // takes: an answer can start before the body is read
    while (!destroyed && (!_closeAfter || _inBody)) {
      if (_inBody) {
        at = _readBody(buf, at, end);
        if (_inBody || destroyed) return at;
        continue;
      }
      // one request at a time: the next waits for this answer, and for
      // room in the out buffer
      if (_req != null || at >= end || unsent > outCap) return at;
      // the handler upgraded at once: the bytes after the upgrade request
      // are frames, never a next request
      socket = ws;
      if (socket != null) return socket.parse(buf, at, end);
      raw = detached;
      if (raw != null) return raw.parse(buf, at, end);
      // empty lines before a request line are skipped (RFC 9112 2.2: eg.
      // a CRLF a client sent after a body); the head timer runs
      if (buf[at] == 13 || buf[at] == 10) {
        while (at < end && (buf[at] == 13 || buf[at] == 10)) {
          at++;
        }
        if (_headStart < 0) _headStart = server.now;
        if (at >= end) return at;
      }
      // one pass: the lines are checked as they come, -1 while the empty
      // line that ends the head is not here yet
      int headEnd = _head(buf, at, end);
      if (headEnd == _failed) return end;
      if (headEnd < 0) {
        // the checks of [_head], in its order: the method, then the size.
        // Eg. a TLS hello on a plain port: no head ever comes, say so now
        if (!_methodSoFar(buf, at, end)) {
          _notHttp1();
          return end;
        }
        if (end - at > maxHead) {
          _tooBig(buf, at);
          return end;
        }
        if (_headStart < 0) _headStart = server.now;
        return at;
      }
      _headStart = -1;
      _firstHead = false;
      at = headEnd;
    }
    return at;
  }

  /// [_head] failed: the error answer is queued
  static const int _failed = -2;

  int _bad(int status) {
    _fail(status);
    return _failed;
  }

  /// The first bytes are no HTTP/1 request line. On a port that speaks
  /// HTTP/2 they may come from an HTTP/2 client with a broken preface,
  /// which would read an HTTP/1.1 answer as a frame: the connection
  /// closes with no answer (RFC 9113 3.4). Else a 400.
  int _notHttp1() {
    if (server.http2 && _firstHead) {
      _closeQuietly();
      return _failed;
    }
    return _bad(HttpStatus.badRequest);
  }

  /// The head at b[at] is past the head limit: see
  /// [HttpSyntax.oversizedStatus]. A line with no space is no HTTP/1
  /// request line.
  int _tooBig(Uint8List b, int at) {
    int status = HttpSyntax.oversizedStatus(b, at, maxHead);
    return status == HttpStatus.badRequest ? _notHttp1() : _bad(status);
  }

  /// Parses the head at b[at]: the index after it, -1 when its end is not
  /// in b[at, end) yet, or [_failed]. b[end] on may be more requests.
  int _head(Uint8List b, int at, int end) {
    ByteData d = HttpSyntax.dataOf(b);
    HeadMemo memo = _memo;
    if (memo.matches(b, d, at, end)) return _memoRequest(memo, at);
    int lineEnd = HttpSyntax.newline(b, d, at, end);
    if (lineEnd < 0) return -1;
    int textEnd = lineEnd > at && b[lineEnd - 1] == 13 ? lineEnd - 1 : lineEnd;

    // request line: method SP target SP HTTP-version (8 bytes). The
    // method first, then the size: as [_parse] does for a part of a head
    int sp1 = at;
    while (sp1 < textEnd && b[sp1] != 32) {
      if (!HttpSyntax.isToken(b[sp1])) return _notHttp1();
      sp1++;
    }
    if (lineEnd - at > maxHead) return _tooBig(b, at);
    int sp2 = textEnd - 9;
    bool version = sp2 >= at && HttpSyntax.isVersion(b, sp2 + 1, textEnd);
    if (sp1 == at || sp2 <= sp1 + 1 || b[sp2] != 32) {
      // a version but no target is a bad HTTP/1 request, not another
      // protocol
      return version ? _bad(HttpStatus.badRequest) : _notHttp1();
    }
    bool http10;
    if (HttpSyntax.bytesExact(b, sp2 + 1, textEnd, 'HTTP/1.1')) {
      http10 = false;
    } else if (HttpSyntax.bytesExact(b, sp2 + 1, textEnd, 'HTTP/1.0')) {
      http10 = true;
    } else if (!version ||
        (server.http2 &&
            _firstHead &&
            HttpSyntax.bytesExact(b, sp2 + 1, textEnd, 'HTTP/2.0'))) {
      // no version, or an HTTP/2 client with a broken preface line
      return _notHttp1();
    } else {
      return _bad(HttpStatus.httpVersionNotSupported);
    }
    String method = HttpSyntax.method(b, at, sp1);
    String? target = HttpSyntax.requestTarget(b, sp1 + 1, sp2);
    if (target == null) return _bad(HttpStatus.badRequest);

    // header lines: offsets only, no strings
    Uint16List offs = _offsetScratch;
    int count = 0;
    bool sawConnection = false;
    bool sawClose = false;
    bool sawKeepAlive = false;
    int hostStart = -1;
    int hostEnd = -1;
    int contentLength = -1;
    bool chunked = false;
    bool expect = false;
    bool form = false;
    int i = lineEnd + 1;
    int headEnd;
    while (true) {
      int le = HttpSyntax.newline(b, d, i, end);
      if (le < 0) return -1;
      // offsets are 16 bit: the limit holds them
      if (le - at > maxHead) return _tooBig(b, at);
      int te = le > i && b[le - 1] == 13 ? le - 1 : le;
      if (te == i) {
        headEnd = le + 1; // the empty line
        break;
      }
      if (b[i] == 32 || b[i] == 9) return _bad(HttpStatus.badRequest);
      if (++count > maxHeaders) {
        return _bad(HttpStatus.requestHeaderFieldsTooLarge);
      }
      int colon = i;
      while (colon < te && b[colon] != 58) {
        if (!HttpSyntax.isToken(b[colon])) return _bad(HttpStatus.badRequest);
        colon++;
      }
      if (colon == i || colon == te) return _bad(HttpStatus.badRequest);
      int vs = HttpSyntax.skipOws(b, colon + 1, te);
      int ve = HttpSyntax.trimOwsEnd(b, vs, te);
      if (!HttpSyntax.cleanValue(b, d, vs, ve)) {
        return _bad(HttpStatus.badRequest);
      }
      int o = (count - 1) * 4;
      offs[o] = i - at;
      offs[o + 1] = colon - at;
      offs[o + 2] = vs - at;
      offs[o + 3] = ve - at;
      switch (HttpSyntax.headerId(b, i, colon)) {
        case HttpSyntax.contentLength:
          // two lines with the same length are fine (RFC 9112 6.3)
          int? n = HttpSyntax.digitsOf(b, vs, ve);
          if (n == null || (contentLength >= 0 && n != contentLength)) {
            return _bad(HttpStatus.badRequest);
          }
          contentLength = n;
        case HttpSyntax.transferEncoding:
          // only `chunked` is read. Another coding, a list, a second line
          // or HTTP/1.0 (no chunked there) is a 400: a proxy in front must
          // not frame the body in another way (RFC 9112 6.1)
          if (http10 || chunked || !HttpSyntax.bytesAre(b, vs, ve, 'chunked')) {
            return _bad(HttpStatus.badRequest);
          }
          chunked = true;
        case HttpSyntax.expect:
          // an HTTP/1.0 client gets no 1xx (RFC 9110 15.2)
          expect |= !http10 && HttpSyntax.bytesAre(b, vs, ve, '100-continue');
        case HttpSyntax.contentType:
          int semi = vs;
          while (semi < ve && b[semi] != 59) {
            semi++;
          }
          semi = HttpSyntax.trimOwsEnd(b, vs, semi);
          form = HttpSyntax.bytesAre(b, vs, semi, 'multipart/form-data');
        case HttpSyntax.connection:
          sawConnection = true;
          sawClose |= HttpSyntax.hasBytes(b, vs, ve, 'close');
          sawKeepAlive |= HttpSyntax.hasBytes(b, vs, ve, 'keep-alive');
        case HttpSyntax.host:
          // one host[:port] (RFC 9112 3.2): with two, a proxy and the app
          // could each take another one. Empty is a 400 too: this server
          // always has an authority, so the client must name it.
          if (hostStart >= 0 || !HttpSyntax.hostOk(b, vs, ve)) {
            return _bad(HttpStatus.badRequest);
          }
          hostStart = vs;
          hostEnd = ve;
      }
      i = le + 1;
    }
    // a length and chunked: a request smuggling try (RFC 9112 6.1)
    if (chunked && contentLength >= 0) return _bad(HttpStatus.badRequest);
    // HTTP/1.1 must send Host (RFC 9112 3.2). HTTP/1.0 may leave it out
    if (!http10 && hostStart < 0) return _bad(HttpStatus.badRequest);
    // a target that is not a plain path: req.uri and requestedUri must
    // read it without a throw (a throw outside the handler would stop the
    // server), so it is checked now. A plain path costs nothing here.
    int plain = plainScan(b, sp1 + 1, sp2);
    if (plain < 0 &&
        !HttpSyntax.targetOk(method, target, b, hostStart, hostEnd)) {
      return _bad(HttpStatus.badRequest);
    }

    _bodyLimit = form ? server.maxMultipartSize : server.maxBodySize;
    if (contentLength > _bodyLimit) {
      // the closing linger may drop the body the client still sends
      _bodyLeft = contentLength;
      return _bad(HttpStatus.requestEntityTooLarge);
    }
    // a body the server would read whole, and the budget for such bodies
    // is full: 503 now, the body is not read
    if ((chunked || contentLength > 0) &&
        contentLength <= bufferBody &&
        !expect &&
        server.bodiesFull) {
      _bodyLeft = contentLength > 0 ? contentLength : 0;
      return _bad(HttpStatus.serviceUnavailable);
    }
    Uint8List packed = _packHead(b, at, headEnd, offs, count);
    bool persistent = sawConnection
        ? !sawClose && (!http10 || sawKeepAlive)
        : !http10;
    // no body, and the body limit of [_memoRequest] (a form has its own)
    if (!chunked && contentLength <= 0 && !expect && !form) {
      memo.remember(
        packed,
        headEnd - at,
        count,
        method,
        target,
        plain,
        http10: http10,
        persistent: persistent,
      );
    }
    DoxHttpRequest req = DoxHttpRequest(
      _self,
      method,
      target,
      DoxHttpHeaders.packed(
        packed,
        headEnd - at,
        count,
        http10: http10,
        persistent: persistent,
      ),
      http10 ? '1.0' : '1.1',
      expectsContinue: expect,
      plain: plain,
    );
    _startBody(req, chunked, contentLength, expect);
    return headEnd;
  }

  /// the last head with no body, for this isolate
  static final HeadMemo _memo = HeadMemo();

  /// The request of a head that matched [memo] at [at]: the index after
  /// the head. It has no body, so it goes to the app now.
  int _memoRequest(HeadMemo memo, int at) {
    _bodyLimit = server.maxBodySize;
    DoxHttpRequest req = DoxHttpRequest(
      _self,
      memo.method,
      memo.target,
      DoxHttpHeaders.packed(
        memo.packed!,
        memo.length,
        memo.count,
        http10: memo.http10,
        persistent: memo.persistent,
      ),
      memo.http10 ? '1.0' : '1.1',
      plain: memo.plain,
    );
    _startBody(req, false, -1, false);
    return at + memo.length;
  }

  /// the head bytes b[at, end) and the line offsets in one list
  static Uint8List _packHead(
    Uint8List b,
    int at,
    int end,
    Uint16List offs,
    int count,
  ) {
    int n = end - at;
    Uint8List bytes = Uint8List(n + count * 8)..setRange(0, n, b, at);
    DoxHttpHeaders.packOffsets(bytes, n, offs, count * 4);
    return bytes;
  }

  /// 4 offsets per header line, for [DoxHttpHeaders.raw]
  static final Uint16List _offsetScratch = Uint16List(maxHeaders * 4);
}
