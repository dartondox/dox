part of 'connection.dart';

/// The request body of an HTTP/1.1 connection: a small body is collected
/// whole before the handler runs, a big one streams to the handler. Reads
/// `Content-Length` and chunked bodies, and counts the bodies it holds in
/// the budget of the server.
///
/// A mixin: its fields stay in the connection object (see [OutBuffer]).
mixin BodyReader {
  // what the body reader uses of the connection
  DoxHttpServer get server;
  DoxHttpRequest? get _req;
  set _req(DoxHttpRequest? value);
  set _closeAfter(bool value);
  DoxDetachedSocket? get detached;
  void _dispatch(DoxHttpRequest req);
  void _working(bool on);
  void _fail(int status);

  /// ms of the last body byte while a body is read
  int _bodyActive = 0;

  /// ms of the body so far while the server read it, for the
  /// `minBodyRate` check, and the sweep time it last counted to
  int _rateMs = 0;
  int _rateAt = 0;

  /// `Expect: 100-continue` and no `100 Continue` sent yet: the client
  /// waits, its body is not too slow
  bool _waitsContinue = false;

  /// the head of a request whose body is read before the handler runs
  DoxHttpRequest? _collecting;
  BytesBuilder? _collected;

  /// a body of known length, read into one list of its size
  Uint8List? _fixed;
  int _fixedLen = 0;

  /// the `Content-Length` of a body that waits in [_collected] until a
  /// quarter of it came (see [_bodyAtHead]); 0 for a chunked body
  int _fixedWant = 0;

  // the body of the request being read
  bool _inBody = false;
  int _bodyLeft = 0; // content-length (or chunk) bytes still to come
  bool _chunked = false;
  int _chunkState = 0; // 0 size line, 1 data, 2 CRLF after data, 3 trailers
  int _chunkLeft = 0;
  int _bodyTotal = 0;
  int _bodyLimit = 0;

  /// Dispatches [req], or first reads its body: a small one is collected,
  /// a big one (or one that waits for a 100) streams to the handler.
  void _startBody(
    DoxHttpRequest req,
    bool chunked,
    int contentLength,
    bool expect,
  ) {
    if (!chunked && contentLength <= 0) {
      req.fullBody = Connection._none;
      _dispatch(req);
      return;
    }
    _inBody = true;
    _chunked = chunked;
    _chunkState = 0;
    _bodyLeft = chunked ? 0 : contentLength;
    _bodyTotal = 0;
    _bodyActive = server.now;
    _rateMs = 0;
    _rateAt = server.now;
    _waitsContinue = expect;
    if (expect || contentLength > bufferBody) {
      _dispatch(req); // streams from the start
      return;
    }
    _collecting = req;
    _fixedLen = 0;
    _fixedWant = 0;
    if (chunked) {
      _collected = BytesBuilder();
    } else if (contentLength <= _bodyAtHead) {
      _fixed = Uint8List(contentLength);
    } else {
      _collected = BytesBuilder();
      _fixedWant = contentLength;
    }
  }

  /// Reads body bytes from buf[at, end). Returns where it stopped.
  int _readBody(Uint8List b, int at, int end) {
    DoxHttpRequest? streaming = _collecting == null ? _req : null;
    while (at < end && _inBody) {
      if (streaming != null && !streaming.wantsBody) return at;
      if (!_chunked) {
        int n = end - at < _bodyLeft ? end - at : _bodyLeft;
        _bodyData(Uint8List.sublistView(b, at, at + n));
        at += n;
        _bodyLeft -= n;
        if (_bodyLeft == 0) _bodyEnd();
        continue;
      }
      switch (_chunkState) {
        case 0 || 2 || 3:
          int le = HttpSyntax.newline(b, HttpSyntax.dataOf(b), at, end);
          if (le < 0) le = end;
          // a line that does not end: too long is an error (a whole line
          // too, so the answer does not hang on how the bytes came)
          int most = _chunkState == 3 ? maxHead - _chunkLeft : 1024;
          if (le - at > most) {
            _bodyFailed(
              _chunkState == 3 ? HttpStatus.requestHeaderFieldsTooLarge : 400,
              'bad chunk',
            );
            return end;
          }
          if (le == end) return at;
          // CRLF only: a proxy that ends a line at a lone LF (or CR) would
          // see another body end (request smuggling, as CVE-2025-55315)
          if (le == at || b[le - 1] != 13) {
            _bodyFailed(400, 'bad chunk');
            return end;
          }
          int te = le - 1;
          if (_chunkState == 2) {
            if (te != at) {
              _bodyFailed(400, 'bad chunk');
              return end;
            }
            _chunkState = 0;
          } else if (_chunkState == 3) {
            // trailers are dropped, the empty line ends the body;
            // [_chunkLeft] counts their bytes
            if (te == at) {
              _bodyEnd();
            } else if (!HttpSyntax.trailerLine(b, at, te)) {
              _bodyFailed(400, 'bad chunk');
              return end;
            } else {
              _chunkLeft += le + 1 - at;
            }
          } else {
            int size = 0;
            int k = at;
            for (; k < te; k++) {
              int ch = b[k];
              int d = ch >= 48 && ch <= 57
                  ? ch - 48
                  : (ch | 32) >= 97 && (ch | 32) <= 102
                  ? (ch | 32) - 87
                  : -1;
              if (d < 0) break;
              size = size * 16 + d;
              if (size > 0xffffffffff) {
                _bodyFailed(400, 'bad chunk');
                return end;
              }
            }
            // the size, then only whitespace before an extension (`3 3`
            // is no size); an extension has no control byte
            int ext = HttpSyntax.skipOws(b, k, te);
            if (k == at ||
                (ext == te && ext > k) ||
                (ext < te && !HttpSyntax.chunkExtOk(b, ext, te))) {
              _bodyFailed(400, 'bad chunk');
              return end;
            }
            // a chunk that can not fit: 413 now, not after its bytes. Its
            // size is a declared length too: the lingering close may drop
            // it (see lingerMax), so the client still sees the 413. 7: the
            // end of the chunk and the last chunk (`\r\n0\r\n\r\n`)
            if (_bodyTotal + size > _bodyLimit) {
              _bodyLeft = size + 7;
              _bodyFailed(HttpStatus.requestEntityTooLarge, 'body too big');
              return end;
            }
            if (size == 0) {
              _chunkLeft = 0;
              _chunkState = 3;
            } else {
              _chunkLeft = size;
              _chunkState = 1;
            }
          }
          at = le + 1;
        case 1:
          int n = end - at < _chunkLeft ? end - at : _chunkLeft;
          _bodyData(Uint8List.sublistView(b, at, at + n));
          // a handler that detached the socket: the rest is the socket's
          if (!_inBody) return detached != null ? at + n : end;
          at += n;
          _chunkLeft -= n;
          if (_chunkLeft == 0) _chunkState = 2;
      }
    }
    return at;
  }

  void _bodyData(Uint8List view) {
    if (view.isEmpty) return;
    _bodyActive = server.now;
    _bodyTotal += view.length;
    if (_bodyTotal > _bodyLimit) {
      return _bodyFailed(HttpStatus.requestEntityTooLarge, 'body too big');
    }
    if (_collecting != null) {
      // a body read whole counts in the budget of the server
      _held += view.length;
      server.bodiesHeld += view.length;
      int budget = server.requestBodyBudget;
      if (budget > 0 && server.bodiesHeld > budget) {
        return _bodyFailed(
          HttpStatus.serviceUnavailable,
          'too many request bodies',
        );
      }
    }
    Uint8List? fixed = _fixed;
    if (fixed != null) {
      // the length is known and fits (_bodyLeft stops at its end)
      fixed.setRange(_fixedLen, _fixedLen + view.length, view);
      _fixedLen += view.length;
      return;
    }
    BytesBuilder? collected = _collected;
    if (collected != null) {
      collected.add(view);
      int want = _fixedWant;
      if (want > 0) {
        // a quarter came: the list of the whole body, then the rest goes
        // straight in (the last part of the body makes it at the latest)
        if (collected.length * 4 >= want) {
          int n = collected.length;
          _fixed = Uint8List(want)..setRange(0, n, collected.takeBytes());
          _fixedLen = n;
          _collected = null;
          _fixedWant = 0;
        }
        return;
      }
      if (collected.length > bufferBody) {
        // too big to wait for: the handler runs, the body streams
        DoxHttpRequest req = _collecting!;
        _collecting = null;
        _collected = null;
        // a body that streams is not held: the handler takes it
        _releaseBody();
        req.bodyPart(collected.takeBytes());
        _dispatch(req);
      }
      return;
    }
    _req?.bodyPart(Uint8List.fromList(view));
  }

  void _bodyEnd() {
    _inBody = false;
    DoxHttpRequest? collecting = _collecting;
    if (collecting != null) {
      _collecting = null;
      collecting.fullBody = _fixed ?? _collected!.takeBytes();
      _collected = null;
      _fixed = null;
      _dispatch(collecting);
      return;
    }
    _req?.bodyEnd();
  }

  /// the body failed: before the handler runs the client gets [status],
  /// after it the body stream gets an error. The connection closes.
  void _bodyFailed(int status, String why) {
    _inBody = false;
    if (_collecting != null) {
      _collecting = null;
      _collected = null;
      _fixed = null;
      _releaseBody();
      return _fail(status);
    }
    DoxHttpRequest? req = _req;
    _closeAfter = true;
    if (req == null) return;
    DoxHttpResponse res = req.response;
    if (status != HttpStatus.badRequest && !res.headSent && !res.isClosed) {
      // like dox_http_native: the server answers 413 or 408 itself, and a
      // later answer of the handler is dropped
      _req = null;
      res.markGone();
      _fail(status);
    }
    req.bodyEnd(HttpException(why, uri: uriOf(req)));
  }

  /// bytes of the body of this request in [DoxHttpServer.bodiesHeld]
  int _held = 0;

  /// The request of the held body is over (or the body streams now).
  void _releaseBody() {
    server.bodiesHeld -= _held;
    _held = 0;
  }
}
