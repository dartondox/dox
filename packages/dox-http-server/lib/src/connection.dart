import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_server/src/detached.dart';
import 'package:dox_http_server/src/exchange.dart';
import 'package:dox_http_server/src/gzip.dart';
import 'package:dox_http_server/src/head_memo.dart';
import 'package:dox_http_server/src/h2/hpack.dart';
import 'package:dox_http_server/src/headers.dart';
import 'package:dox_http_server/src/target.dart';
import 'package:dox_http_server/src/libc.dart' as c;
import 'package:dox_http_server/src/request.dart';
import 'package:dox_http_server/src/response.dart';
import 'package:dox_http_server/src/server.dart';
import 'package:dox_http_server/src/syntax.dart';
import 'package:dox_http_server/src/tls.dart';
import 'package:dox_http_server/src/utf8.dart';
import 'package:dox_http_server/src/websocket.dart';

part 'h2/session.dart';

/// Max size of the request line plus headers. Bigger gets 431.
const int maxHead = 16 * 1024;

/// Most headers of one request. More gets 431.
const int maxHeaders = 100;

/// A body up to this size is read before the handler runs, into one list
/// of its exact size: the handler gets it as one part. A bigger body
/// streams.
const int bufferBody = 1024 * 1024;

/// A `Content-Length` body up to this size gets its list at the head. A
/// bigger one gets it when a quarter of the body came (the bytes before
/// wait in small lists): a head with a big `Content-Length` and no body
/// takes no memory, and a client must send a quarter of a list to get it.
const int _bodyAtHead = 64 * 1024;

/// Pipelined bytes kept while a request is in flight. Then the server
/// stops reading the connection until the answer is done.
const int maxPipelined = 64 * 1024;

/// How long a closing connection reads and drops what the client still
/// sends, so the client sees the last answer and not a reset.
const int lingerMs = 2000;

/// The fewest bytes a closing connection may read and drop. The cap is
/// this or the body limit, whichever is more, and up to 4 times that for
/// the rest of a declared Content-Length: a client that got an early
/// answer (404, 413, a file a bit too big) still sends its body, and must
/// see the answer, not a reset. A far bigger body is cut. [lingerMs]
/// bounds the time.
const int lingerMax = 1 << 20;

/// Over this many unsent bytes the connection reads and parses no more:
/// a client that sends requests but reads no answers can not make the
/// server hold its answers with no end.
const int outCap = 1 << 20;

/// a WebSocket whose writes make no progress this long is dropped
const int wsStallMs = 30 * 1000;

/// One HTTP/1.1 connection. The isolate's own thread reads, parses and
/// writes it, in the ticks of the server and in its flush microtask.
///
/// Requests on one connection run one at a time, like dart:io: the next
/// pipelined request is parsed when the answer of the one before is done.
class Connection with BodyHolder implements Exchange {
  Connection(this.server, this.fd, Uint8List address, this.lastActive)
    : _address = address,
      // the first head (after a TLS handshake, or the first HTTP/2
      // SETTINGS) must be whole within the idle timeout from the accept:
      // a client that drips one byte at a time is closed
      _headStart = lastActive,
      _wroteAt = lastActive;

  @override
  final DoxHttpServer server;
  final int fd;
  final Uint8List _address;

  // ---- HttpConnectionInfo ----

  @override
  late final InternetAddress remoteAddress = InternetAddress.fromRawAddress(
    _address[0] == c.afInet
        ? Uint8List.sublistView(_address, 4, 8)
        : Uint8List.sublistView(_address, 8, 24),
  );

  @override
  int get remotePort => _address[2] << 8 | _address[3];

  @override
  int get localPort => server.port;

  // ---- state ----

  /// ms of the server clock of the last read or write progress
  int lastActive;

  /// when the first byte of the current head came (the accept for the
  /// first head), -1: no partial head
  int _headStart;

  /// ms of the last write progress, or of the start of a write that
  /// waits: a stall is timed from it (reads do not count)
  int _wroteAt;

  /// ms of the last body byte while a body is read
  int _bodyActive = 0;

  /// bytes the socket took, all told, for the `minSendRate` check
  int _sentTotal = 0;

  /// while the socket stays full: the ms counted, [_sentTotal] at the
  /// start, and the sweep time counted to (0: the socket is not full)
  int _sendMs = 0;
  int _sendFrom = 0;
  int _sendAt = 0;

  /// ms of the body so far while the server read it, for the
  /// `minBodyRate` check, and the sweep time it last counted to
  int _rateMs = 0;
  int _rateAt = 0;

  /// `Expect: 100-continue` and no `100 Continue` sent yet: the client
  /// waits, its body is not too slow
  bool _waitsContinue = false;
  int _lingerStart = 0;

  /// bytes read and not parsed yet
  Uint8List _pending = _none;
  int _pendingLen = 0;

  /// the request whose answer is not done yet
  DoxHttpRequest? _req;

  /// after a WebSocket upgrade: the socket that reads the frames
  DoxWebSocket? ws;

  /// after [HttpResponse.detachSocket]: the socket that takes the bytes
  DoxDetachedSocket? detached;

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

  /// body bytes of the request in flight that count in
  /// [DoxHttpServer.buffered], until its answer is done
  int _bodyHeld = 0;

  bool _readClosed = false;
  bool _closeAfter = false;
  bool _lingering = false;
  bool destroyed = false;

  /// a lingering close counts: the answer is out and the write side shut
  @override
  bool get socketClosed => destroyed || _lingering;

  // the answer being written
  bool _outChunked = false;
  bool _headOnly = false;

  Uint8List _out = _none;
  int _outStart = 0;
  int _outEnd = 0;
  Completer<void>? _room;

  int _interest = c.epollIn;

  /// the last send got EAGAIN: wait for EPOLLOUT
  bool _blocked = false;

  /// in the dirty list of the server
  bool queued = false;
  int _hops = 0;

  static final Uint8List _none = Uint8List(0);

  /// the HTTP/2 session, once the client sent the preface
  H2Session? h2;

  /// the BoringSSL connection of an HTTPS port, else nullptr
  Pointer<Void> ssl = nullptr;

  /// For the server: the events of this connection while it waits in the
  /// ready queue of the server, 0 when it is not there
  int readyEvents = 0;

  /// the TLS handshake is not done yet
  bool shaking = false;

  /// handshake flights the server sent, and whether a step to come can
  /// still be costly (the certificate signature, an RSA decrypt)
  int _flights = 0;
  bool _costly = true;

  /// a handshake whose next step can be costly: the server rations those
  /// per tick (see [DoxHttpServer.tlsHandshakesPerTick])
  bool get greeting => shaking && _costly;

  /// For the server: no events until it calls [onEvents] again (a
  /// handshake that waits for its turn)
  void park() {
    _interest = 0;
    server.modify(fd, 0);
  }

  /// true until the first bytes show HTTP/1.1 or the HTTP/2 preface
  bool _fresh = true;

  /// the length of the preface line `PRI * HTTP/2.0\r\n`
  static const int _prefaceLine = 16;

  /// no request head came yet (later bytes may be WebSocket frames that
  /// wait for the upgrade)
  bool _firstHead = true;

  /// true when nothing is in flight and nothing waits: a graceful close
  /// can close it now
  bool get isIdle =>
      ws == null &&
      detached == null &&
      (h2?.isEmpty ?? true) &&
      _req == null &&
      _collecting == null &&
      _pendingLen == 0 &&
      unsent == 0;

  /// bytes of the answer not sent yet
  @override
  int get unsent => _outEnd - _outStart + _cipherEnd - _cipherStart;

  // ---- events ----

  /// For tests only: runs at the start of [onEvents], in an assert (so a
  /// release build has no call). A throw here stands for a bug in the
  /// serving of one connection.
  static void Function(Connection conn)? testHook;

  void onEvents(int events) {
    if (destroyed) return;
    assert(_runTestHook());
    if (events & c.epollErr != 0) return destroy();
    if (events & c.epollOut != 0) _send();
    if (destroyed) return;
    if (events & (c.epollIn | c.epollHup) != 0) read();
    if (!destroyed) _updateInterest();
  }

  bool _runTestHook() {
    testHook?.call(this);
    return true;
  }

  /// Reads what the socket has (at most 4 reads, so one busy client does
  /// not hold the isolate) and parses it.
  void read() {
    if (ssl != nullptr) return _readTls();
    Uint8List buf = server.readBuffer;
    for (int turn = 0; turn < 4 && !destroyed; turn++) {
      int n = c.recv(fd, buf, buf.length);
      if (n < 0) {
        int err = c.errno();
        if (err == c.eAgain) return;
        if (err == c.eIntr) continue;
        return destroy();
      }
      if (n == 0) return _eof();
      // HTTP/2 counts whole frames only (see H2Session.parse)
      if (h2 == null) lastActive = server.now;
      if (_lingering) {
        if (!_dropped(n)) return;
        continue;
      }
      _take(buf, n);
      if (!_wantRead()) return;
      if (n < buf.length) return;
    }
  }

  /// parses buf[0, n), after the bytes left over from before
  void _take(Uint8List buf, int n) {
    if (_pendingLen == 0) {
      _parseAndKeep(buf, n);
    } else {
      _addPending(buf, 0, n);
      _parseAndKeep(_pending, _pendingLen);
    }
  }

  // ---- TLS ----

  /// [read] for TLS: one recv of records, then all of them decrypted (the
  /// in BIO of the isolate must be empty when this returns)
  void _readTls() {
    Uint8List raw = server.tlsIn;
    Uint8List buf = server.readBuffer;
    try {
      for (int turn = 0; turn < 4 && !destroyed; turn++) {
        int n = c.recv(fd, raw, raw.length);
        if (n < 0) {
          int err = c.errno();
          if (err == c.eAgain) return;
          if (err == c.eIntr) continue;
          return destroy();
        }
        if (n == 0) return _eof();
        // HTTP/2 counts whole frames only (see H2Session.parse)
        if (h2 == null) lastActive = server.now;
        if (_lingering && !_dropped(n)) return;
        Tls.feed(raw, n);
        if (shaking) {
          int rc = Tls.handshake(ssl);
          // each step that may be costly and answered uses one unit
          if (_costly && Tls.outLength > 0) {
            server.handshakeBudget--;
            _costly = Tls.costlyAhead(ssl, ++_flights);
          }
          _tlsFlush();
          if (destroyed) return;
          if (rc != 1 && rc != Tls.wait) return destroy();
          if (rc == Tls.wait) continue;
          shaking = false;
        }
        while (!destroyed) {
          int got = Tls.read(ssl, buf, buf.length);
          if (got == Tls.wait) break;
          if (got <= 0) {
            _tlsFlush();
            return got == Tls.closed ? _eof() : destroy();
          }
          if (!_lingering) _take(buf, got);
        }
        // a key update or a ticket may want an answer
        _tlsFlush();
        if (!_wantRead() || n < raw.length) return;
      }
    } finally {
      Tls.dropIn();
    }
  }

  /// encrypted bytes not sent yet (the socket was full): they go before
  /// any new record
  Uint8List _cipher = _none;
  int _cipherStart = 0;
  int _cipherEnd = 0;

  /// Sends the records in the out BIO of the isolate (it is empty after).
  /// What the socket does not take waits in [_cipher].
  void _tlsFlush() {
    int n = Tls.outLength;
    if (n == 0) return;
    Pointer<Uint8> data = Tls.outData;
    int at = 0;
    bool failed = false;
    if (_cipherEnd == _cipherStart) {
      while (at < n) {
        int sent = c.sendNative(fd, data + at, n - at);
        if (sent < 0) {
          int err = c.errno();
          if (err == c.eIntr) continue;
          if (err != c.eAgain) failed = true;
          break;
        }
        at += sent;
        _sentTotal += sent;
        lastActive = server.now;
      }
    }
    if (!failed && at < n) {
      _blocked = true;
      _keepCipher(data.asTypedList(n), at, n);
    }
    Tls.outClear(); // the BIO must be empty for the next connection
    if (failed) destroy();
  }

  void _keepCipher(Uint8List src, int from, int to) {
    int n = to - from;
    if (_cipher.isEmpty) _cipher = server.takeBuffer();
    if (_cipherEnd + n > _cipher.length) {
      int live = _cipherEnd - _cipherStart;
      Uint8List grown = live + n > _cipher.length
          ? server.grownBuffer(_cipher.length, live + n)
          : _cipher;
      grown.setRange(0, live, _cipher, _cipherStart);
      if (!identical(grown, _cipher)) server.giveBuffer(_cipher);
      _cipher = grown;
      _cipherStart = 0;
      _cipherEnd = live;
    }
    _cipher.setRange(_cipherEnd, _cipherEnd + n, src, from);
    _cipherEnd += n;
    _countOut();
  }

  /// sends [_cipher]: true when it is all out
  bool _sendCipher() {
    while (_cipherEnd > _cipherStart) {
      int n = c.send(
        fd,
        Uint8List.sublistView(_cipher, _cipherStart, _cipherEnd),
      );
      if (n < 0) {
        int err = c.errno();
        if (err == c.eIntr) continue;
        if (err == c.eAgain) {
          _blocked = true;
          return false;
        }
        destroy();
        return false;
      }
      _cipherStart += n;
      _sentTotal += n;
      lastActive = server.now;
    }
    _cipherStart = _cipherEnd = 0;
    if (_cipher.isNotEmpty) {
      server.giveBuffer(_cipher);
      _cipher = _none;
      _countOut();
    }
    return true;
  }

  /// Encrypts [bytes] and sends the records: false when the connection
  /// failed or the socket is full (the rest waits in [_cipher]).
  bool _tlsWrite(Uint8List bytes) {
    if (!Tls.write(ssl, bytes)) {
      _tlsFlush();
      destroy();
      return false;
    }
    _tlsFlush();
    return !destroyed && _cipherEnd == _cipherStart;
  }

  void _eof() {
    DoxDetachedSocket? raw = detached;
    if (raw != null) {
      // a half close: the app may still write
      raw.readEnded();
      if (_lingering) return destroy();
      // after a close the send ends it (see [_linger])
      _readClosed = true;
      return;
    }
    if (ws != null || h2 != null) return destroy();
    if (_lingering || isIdle) return destroy();
    _readClosed = true;
    if (_inBody) _bodyFailed(400, 'the client closed the connection');
    // a half close: the answer still goes out, then the connection closes
    _closeAfter = true;
    if (_req == null) server.markDirty(this);
  }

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
        h2 = H2Session(this);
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
      // the server is full and this client does not read its answers:
      // drop it, its unsent bytes go with it
      if (unsent > DoxHttpServer.outSize &&
          server.full &&
          sendStuck(server.now)) {
        destroy();
        return end;
      }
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
        // a part of a head waits in a buffer: none while the server is
        // full of requests (answers do not count: see fullOfRequests)
        if (server.fullOfRequests) {
          _bad(HttpStatus.serviceUnavailable);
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
    if ((chunked || contentLength > 0) &&
        server.full &&
        !server.makeRoom(this)) {
      // the server holds all the bytes it may: a body would take more.
      // The closing linger may drop the body the client still sends
      _bodyLeft = contentLength;
      return _bad(HttpStatus.serviceUnavailable);
    }
    if (contentLength > _bodyLimit) {
      // the closing linger may drop the body the client still sends
      _bodyLeft = contentLength;
      return _bad(HttpStatus.requestEntityTooLarge);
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
      this,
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
      this,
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

  /// Dispatches [req], or first reads its body: a small one is collected,
  /// a big one (or one that waits for a 100) streams to the handler.
  void _startBody(
    DoxHttpRequest req,
    bool chunked,
    int contentLength,
    bool expect,
  ) {
    if (!chunked && contentLength <= 0) {
      req.fullBody = _none;
      _dispatch(req);
      return;
    }
    _inBody = true;
    _chunked = chunked;
    _chunkState = 0;
    _bodyLeft = chunked ? 0 : contentLength;
    _bodyTotal = 0;
    _bodyActive = server.now;
    _readAgainAt = 0;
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
      _holdBody(contentLength);
      _roomForWhole();
    } else {
      _collected = BytesBuilder();
      _fixedWant = contentLength;
    }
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

  void _dispatch(DoxHttpRequest req) {
    _req = req;
    server.dispatch(req);
  }

  // ---- the body ----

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
      // a body that waits for its end is held here: it counts. A body
      // that streams goes to the handler at once, which reads it at its
      // own pace (the read pauses while it does not). [_fixed] counts
      // whole when it is made.
      // a body that started goes on while only answers fill the server.
      // [_fixed] was counted whole when the server said yes to it: its
      // bytes take no more
      if (_fixed == null) {
        _holdBody(view.length);
        if (server.fullOfRequests &&
            !server.makeRoom(this, requestsOnly: true)) {
          return _bodyFailed(HttpStatus.serviceUnavailable, 'server busy');
        }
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
          // the whole list is held now, not only the bytes that came
          _holdBody(want - _bodyHeld);
          _fixedLen = n;
          _collected = null;
          _fixedWant = 0;
          _roomForWhole();
        }
        return;
      }
      if (collected.length > bufferBody) {
        // too big to wait for: the handler runs, the body streams
        DoxHttpRequest req = _collecting!;
        _collecting = null;
        _collected = null;
        req.bodyPart(collected.takeBytes());
        // the body streams now: no longer held as a whole. The part waits
        // for the listener, and counts as such
        _releaseBody();
        _dispatch(req);
        _syncWait();
      }
      return;
    }
    DoxHttpRequest? req = _req;
    if (req == null) return;
    req.bodyPart(Uint8List.fromList(view));
    // a listener that waits leaves the part held here
    if (req.waitingBytes != _waitHeld) _syncWait();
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
      // the handler never saw the body: its bytes go now
      _collecting = null;
      _collected = null;
      _fixed = null;
      _releaseBody();
      return _fail(status);
    }
    DoxHttpRequest? req = _req;
    _closeAfter = true;
    // the body fails: the bytes kept of it count no more
    _releaseBody();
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

  /// The listener took body bytes (or left): read again.
  @override
  void bodyTaken() {
    if (destroyed) return;
    if (_waitHeld > 0) _syncWait();
    server.markDirty(this);
  }

  /// `100 Continue` for a client that waits for it
  @override
  void sendContinue() {
    if (destroyed || !_inBody) return;
    // the client waited for this: its body clocks start now
    _bodyActive = server.now;
    _rateMs = 0;
    _rateAt = server.now;
    _waitsContinue = false;
    _addAscii('HTTP/1.1 100 Continue\r\n\r\n');
    server.markDirty(this);
  }

  // ---- answers ----

  /// Answers with [status] and no body, then closes: a bad request.
  void _fail(int status) {
    _stopReading();
    if (_req != null) return; // an answer is in flight: just close after
    _addAscii(
      'HTTP/1.1 $status ${_reason(status)}\r\n'
      'content-length: 0\r\nconnection: close\r\n'
      'date: ${server.dateHeader}\r\n\r\n',
    );
    server.markDirty(this);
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
    204 => 'No Content',
    206 => 'Partial Content',
    301 => 'Moved Permanently',
    302 => 'Found',
    303 => 'See Other',
    304 => 'Not Modified',
    307 => 'Temporary Redirect',
    308 => 'Permanent Redirect',
    400 => 'Bad Request',
    401 => 'Unauthorized',
    403 => 'Forbidden',
    404 => 'Not Found',
    405 => 'Method Not Allowed',
    408 => 'Request Timeout',
    409 => 'Conflict',
    413 => 'Payload Too Large',
    415 => 'Unsupported Media Type',
    416 => 'Range Not Satisfiable',
    422 => 'Unprocessable Entity',
    429 => 'Too Many Requests',
    431 => 'Request Header Fields Too Large',
    500 => 'Internal Server Error',
    501 => 'Not Implemented',
    502 => 'Bad Gateway',
    503 => 'Service Unavailable',
    505 => 'HTTP Version Not Supported',
    _ => 'Status',
  };

  /// true when [res] is the answer this connection waits for
  bool _owns(DoxHttpResponse res) => !destroyed && identical(_req, res.request);

  /// A whole answer (not streamed).
  @override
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
        _gzip(res.request, res)) {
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
    if (!head && !noBody) _add(body);
    _answered();
  }

  /// The head of a streamed answer, and its first part.
  @override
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
      server.markDirty(this);
    } else {
      streamPart(res, first);
    }
  }

  @override
  void streamPart(DoxHttpResponse res, List<int> part) {
    if (!_owns(res) || _headOnly || part.isEmpty) return;
    // a typed copy: the plain List case is rare, and setRange from a
    // Uint8List is a memmove
    Uint8List data = part is Uint8List ? part : Uint8List.fromList(part);
    if (_outChunked) {
      _addAscii('${data.length.toRadixString(16)}\r\n');
      _add(data);
      _addAscii('\r\n');
    } else {
      _add(data);
    }
    // Parts of one turn go out together; a full buffer goes out at once,
    // else many streams pile up tens of MB and the server idles. Cost: a
    // lone part under heavy stream load waits for the turn end (~0.5 ms).
    if (unsent < DoxHttpServer.sendNow) {
      server.markDirtyLater(this);
    } else {
      server.markDirty(this);
    }
  }

  @override
  void endStream(DoxHttpResponse res, {required bool ok}) {
    if (!_owns(res)) return;
    if (!ok) {
      // the client must see that the body is not whole: close
      _closeAfter = true;
    } else if (_outChunked && !_headOnly) {
      _addAscii('0\r\n\r\n');
    }
    _outChunked = false;
    _headOnly = false;
    _answered();
  }

  /// For the WebSocket: the app takes messages again, read again.
  void readAgain() {
    if (!destroyed) _updateInterest();
  }

  /// Accepts the WebSocket upgrade of [req]: the `101` answer goes out
  /// and the bytes from now on are frames for [socket].
  void upgrade(
    DoxHttpRequest req,
    DoxWebSocket socket,
    String accept,
    String? protocol,
  ) {
    if (destroyed || !identical(_req, req)) return socket.gone();
    _addAscii(
      'HTTP/1.1 101 Switching Protocols\r\n'
      'upgrade: websocket\r\n'
      'connection: Upgrade\r\n'
      'sec-websocket-accept: $accept\r\n'
      '${protocol == null ? '' : 'sec-websocket-protocol: $protocol\r\n'}'
      '\r\n',
    );
    if (_inBody) {
      // the bytes after the head are frames: a body of the upgrade request
      // ends here
      _inBody = false;
      _chunked = false;
      req.bodyEnd();
    }
    _req = null;
    // the request is done with: a body it had counts no more
    _releaseBody();
    ws = socket;
    server.markDirty(this);
  }

  /// [HttpResponse.detachSocket]: the bytes from now on are for [socket].
  /// With [writeHeaders] the head of [res] goes out first, as the app set
  /// it. The rest of an unread body goes to [socket] too.
  void detach(
    DoxHttpResponse res,
    DoxDetachedSocket socket, {
    required bool writeHeaders,
  }) {
    DoxHttpRequest req = res.request;
    if (!_owns(res)) return socket.gone();
    if (writeHeaders) {
      _writeLines(res, raw: true);
      int length = res.headers.contentLength;
      if (length >= 0) {
        _add(_lengthName);
        _addDecimal(length);
        _add(_crlf);
      }
      _add(_crlf);
      res.headers.sent = true;
    }
    if (_inBody) {
      // the body bytes not parsed yet are the socket's: the body ends here
      _inBody = false;
      _chunked = false;
      req.bodyEnd();
    }
    _req = null;
    _releaseBody();
    detached = socket;
    if (_readClosed) {
      // a half close of the client that came before ends only the input
      // (it set the close after the answer). The bytes that wait after the
      // head go first.
      _closeAfter = false;
      if (_pendingLen > 0) {
        socket.parse(_pending, 0, _pendingLen);
        _releasePending();
      }
      socket.readEnded();
    }
    server.detachedOne();
    // bytes that wait after the head go to the socket in the flush
    server.markDirty(this);
  }

  /// Raw bytes of a detached socket.
  void writeRaw(Uint8List data) {
    if (destroyed) return;
    _add(data);
    server.markDirty(this);
  }

  /// One unmasked WebSocket frame with fin set.
  void wsFrame(int opcode, List<int> payload) {
    if (destroyed) return;
    _ensureOut(10);
    _wsHead(0x80 | opcode, payload.length);
    if (payload.isNotEmpty) {
      _add(payload is Uint8List ? payload : Uint8List.fromList(payload));
    }
    server.markDirty(this);
  }

  /// A text frame with fin set: [text] is encoded as UTF-8 straight into
  /// the out buffer, with no encoded copy (2 to 3 times faster than
  /// `utf8.encode` and a copy, at any size). A lone surrogate becomes
  /// U+FFFD, like `utf8.encode`. Returns false, and writes nothing, when
  /// the unsent bytes would go over [cap].
  bool wsText(String text, int cap) {
    if (destroyed) return true;
    int n = text.length;
    if (unsent + n > cap) return false;
    if (n < 126) {
      // short ASCII text (most messages): one straight loop, a 2-byte head
      _ensureOut(2 + n);
      Uint8List o = _out;
      int start = _outEnd;
      int i = 0;
      for (; i < n; i++) {
        int u = text.codeUnitAt(i);
        if (u > 127) break;
        o[start + 2 + i] = u;
      }
      if (i == n) {
        o[start] = 0x81;
        o[start + 1] = n;
        _outEnd = start + 2 + n;
        server.markDirty(this);
        return true;
      }
    }
    // ASCII first: then the byte length is n
    int head = _wsHeadSize(n);
    _ensureOut(head + n);
    int at = _outEnd + head;
    int i = asciiInto(text, _out, at);
    if (i < n) return _wsTextUtf8(text, i, cap);
    _wsHead(0x81, n);
    _outEnd += n;
    server.markDirty(this);
    return true;
  }

  /// [wsText] for text with a code unit over 127 at [i]: one pass, no
  /// count of the bytes first.
  bool _wsTextUtf8(String text, int i, int cap) {
    int n = text.length;
    int length;
    if (n < 65536) {
      // room for 3 bytes a unit after the ASCII part (at most ~192 KiB)
      int bound = i + 3 * (n - i);
      int head = _wsHeadSize(bound);
      _ensureOut(head + bound);
      int start = _outEnd;
      int at = start + head;
      // again: a buffer that grew kept only the bytes before [_outEnd]
      asciiInto(text, _out, at);
      length = utf8Into(text, i, n, _out, at + i) - at;
      if (unsent + length > cap) return false;
      int real = _wsHeadSize(length);
      if (real != head) {
        // fewer bytes than room for: a smaller head, the bytes move back
        _out.setRange(start + real, start + real + length, _out, at);
      }
      _wsHead(0x81, length);
      _outEnd += length;
    } else {
      // 65536 units or more are 65536 bytes or more: the head has 10
      // bytes. The bytes go out in parts that grow the buffer as they
      // come, so a big text never takes 3 times its size.
      _ensureOut(10 + i);
      _outEnd += 10;
      asciiInto(text, _out, _outEnd);
      _outEnd += i;
      length = i;
      for (int from = i; from < n;) {
        int to = from + 16384 < n ? from + 16384 : n;
        // a surrogate pair stays in one part (only a real pair: a lone
        // high surrogate before a pair must not take its high half)
        if (to < n &&
            text.codeUnitAt(to - 1) & 0xfc00 == 0xd800 &&
            text.codeUnitAt(to) & 0xfc00 == 0xdc00) {
          to++;
        }
        _ensureOut(3 * (to - from));
        int end = utf8Into(text, from, to, _out, _outEnd);
        length += end - _outEnd;
        _outEnd = end;
        from = to;
      }
      // a buffer that grew or moved its bytes changed the offsets: the
      // frame starts [length] + 10 bytes before the end
      int start = _outEnd - length - 10;
      if (unsent - 10 > cap) {
        _outEnd = start;
        return false;
      }
      _wsHeadAt(start, 0x81, length);
    }
    server.markDirty(this);
    return true;
  }

  static int _wsHeadSize(int n) => n < 126 ? 2 : (n < 65536 ? 4 : 10);

  /// The head of a frame with fin set and [n] payload bytes, at [_outEnd]
  /// (room is there: [_ensureOut] came first).
  void _wsHead(int b0, int n) {
    _outEnd = _wsHeadAt(_outEnd, b0, n);
  }

  /// The head of a frame at [at]. Returns where it ends.
  int _wsHeadAt(int at, int b0, int n) {
    Uint8List o = _out;
    o[at++] = b0;
    if (n < 126) {
      o[at++] = n;
    } else if (n < 65536) {
      o[at++] = 126;
      o[at++] = n >> 8;
      o[at++] = n & 0xff;
    } else {
      o[at++] = 127;
      for (int shift = 56; shift >= 0; shift -= 8) {
        o[at++] = (n >> shift) & 0xff;
      }
    }
    return at;
  }

  // ---- a file answer ----

  /// the file being sent after the out buffer, -1: none
  int _fileFd = -1;
  int _filePos = 0;
  int _fileLeft = 0;
  String _filePath = '';
  Completer<void>? _fileSent;
  static final Int64List _offset = Int64List(1);

  /// The head of [res], then [length] bytes of the file [fd] from [start]
  /// with sendfile. [sent] completes when all is sent.
  @override
  void sendFile(
    DoxHttpResponse res,
    int fd,
    String path,
    int start,
    int length,
    Completer<void> sent,
  ) {
    if (!_owns(res)) {
      c.close(fd);
      sent.completeError(
        const HttpException('The client is gone before the file was sent'),
      );
      return;
    }
    int status = res.statusCode;
    bool noBody =
        (status >= 100 && status < 200) || status == 204 || status == 304;
    _writeHead(res, noBody ? -2 : length);
    _fileFd = fd;
    _filePath = path;
    _filePos = start;
    _fileLeft = noBody || res.request.method == 'HEAD' ? 0 : length;
    _fileSent = sent;
    if (_fileLeft == 0) _fileDone(null);
    server.markDirty(this);
  }

  /// Sends file bytes until the socket is full. true when the file is
  /// all sent (or failed): the answer is done.
  bool _pumpFile() {
    if (ssl != nullptr || c.isWindows) return _pumpFileTls();
    Int64List offset = _offset;
    while (_fileLeft > 0) {
      offset[0] = _filePos;
      int n = c.sendfile(
        fd,
        _fileFd,
        offset,
        _fileLeft < 1 << 20 ? _fileLeft : 1 << 20,
      );
      if (n < 0) {
        int err = c.errno();
        if (err == c.eIntr) continue;
        if (err == c.eAgain) {
          _blocked = true;
          return false;
        }
        destroy();
        return false;
      }
      if (n == 0) {
        // the file got shorter: the client must see a cut answer
        _closeAfter = true;
        _fileDone(FileSystemException('The file could not be sent', _filePath));
        return true;
      }
      _filePos += n;
      _fileLeft -= n;
      _sentTotal += n;
      lastActive = _wroteAt = server.now;
    }
    _fileDone(null);
    return true;
  }

  /// Windows (no sendfile): sends [part], keeps what did not go in the out
  /// buffer. false when the socket is full (or the connection failed).
  bool _sendPart(Uint8List part) {
    int at = 0;
    while (at < part.length) {
      int n = c.send(fd, Uint8List.sublistView(part, at));
      if (n < 0) {
        int err = c.errno();
        if (err == c.eIntr) continue;
        if (err != c.eAgain) {
          destroy();
          return false;
        }
        _blocked = true;
        _add(Uint8List.sublistView(part, at));
        return false;
      }
      at += n;
      lastActive = server.now;
    }
    return true;
  }

  /// [_pumpFile] for TLS and Windows: no sendfile, the bytes are read
  /// (and go through BoringSSL with TLS)
  bool _pumpFileTls() {
    Uint8List buf = server.fileBuffer;
    while (_fileLeft > 0) {
      int want = _fileLeft < buf.length ? _fileLeft : buf.length;
      int n = c.pread(_fileFd, buf, want, _filePos);
      if (n < 0 && c.errno() == c.eIntr) continue;
      if (n <= 0) {
        // the file got shorter or can not be read: a cut answer
        _closeAfter = true;
        _fileDone(FileSystemException('The file could not be sent', _filePath));
        return true;
      }
      _filePos += n;
      _fileLeft -= n;
      lastActive = _wroteAt = server.now;
      // the socket is full: the next EPOLLOUT sends the rest
      Uint8List part = Uint8List.sublistView(buf, 0, n);
      if (ssl != nullptr ? !_tlsWrite(part) : !_sendPart(part)) return false;
    }
    _fileDone(null);
    return true;
  }

  void _fileDone(Object? error) {
    if (_fileFd >= 0) c.close(_fileFd);
    _fileFd = -1;
    _fileLeft = 0;
    Completer<void>? sent = _fileSent;
    _fileSent = null;
    if (sent != null) {
      if (error == null) {
        sent.complete();
      } else {
        sent.completeError(error);
      }
    }
    if (_req != null) _answered();
  }

  /// Closes once all is sent (a WebSocket close).
  void closeAfterSend() {
    _closeAfter = true;
    server.markDirty(this);
  }

  /// the answer of [_req] is all in the out buffer
  void _answered() {
    DoxHttpRequest req = _req!;
    _req = null;
    _releaseBody();
    if (_inBody || !req.bodyEnded && req.isStreamed) {
      // the rest of the body is not read: drop it with the connection
      _inBody = false;
      _closeAfter = true;
      req.bodyEnd(
        HttpException('answer sent before the body was read', uri: uriOf(req)),
      );
    }
    server.markDirty(this);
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
      _add(_lengthName);
      _addDecimal(length);
      _add(_crlf);
    }
    if (chunked) _add(_chunkedLine);
    if (!keep) {
      _add(_closeLine);
    } else if (req.protocolVersion == '1.0') {
      _add(_keepAliveLine);
    }
    _add(_crlf);
    res.headers.sent = true;
  }

  /// the status line and the header lines of [res], with no framing.
  /// [raw]: the `connection` header goes out as the app set it (the head
  /// of a detached socket: the server frames nothing).
  void _writeLines(DoxHttpResponse res, {bool raw = false}) {
    DoxHttpHeaders headers = res.headers;
    String? type = headers.type;
    if (headers.shared) {
      // status, type, default lines and date: one cached copy
      _add(server.headPrefix(_statusLine(res), type, headers.lines));
    } else {
      _add(_statusLine(res));
      if (type != null) _add(_typeLine(type));
      _addLines(headers, raw: raw);
      if (headers.lines[HttpHeaders.dateHeader] == null) {
        _add(server.dateLine);
      }
    }
    String? serverHeader = server.serverHeader;
    if (serverHeader != null) _addAscii('server: $serverHeader\r\n');
    if (res.hasCookies) {
      for (Cookie cookie in res.cookies) {
        _addAscii('set-cookie: $cookie\r\n');
      }
    }
  }

  /// true when the client takes gzip and the body may be gzipped. Adds
  /// `vary` and `content-encoding`, like dox_http_native.
  /// For a file answer: true when it gets gzip, so it is read and sent
  /// like a buffered body. Adds `vary` like a buffered body.
  @override
  bool gzipFile(DoxHttpResponse res) => _gzipWanted(res.request, res);

  static bool _gzip(DoxHttpRequest req, DoxHttpResponse res) {
    if (!_gzipWanted(req, res)) return false;
    res.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
    return true;
  }

  /// true when [res] may get gzip; adds `vary` when its type could
  static bool _gzipWanted(DoxHttpRequest req, DoxHttpResponse res) {
    if (res.statusCode == HttpStatus.partialContent) return false;
    DoxHttpHeaders headers = res.headers;
    if (headers.value(HttpHeaders.contentRangeHeader) != null) return false;
    if (headers.value(HttpHeaders.contentEncodingHeader) != null) return false;
    if (_compressed(headers.value(HttpHeaders.contentTypeHeader))) {
      return false;
    }
    List<String>? vary = headers[HttpHeaders.varyHeader];
    bool varies =
        vary != null &&
        vary.any(
          (String v) =>
              v.toLowerCase().contains('accept-encoding') || v.trim() == '*',
        );
    if (!varies) headers.add(HttpHeaders.varyHeader, 'Accept-Encoding');
    return _acceptsGzip(req.headers.value(HttpHeaders.acceptEncodingHeader));
  }

  static bool _acceptsGzip(String? accept) {
    if (accept == null || !accept.contains('gzip')) return false;
    for (String part in accept.split(',')) {
      List<String> params = part.split(';');
      String name = params[0].trim().toLowerCase();
      if (name != 'gzip' && name != 'x-gzip') continue;
      for (int i = 1; i < params.length; i++) {
        String p = params[i].trim().toLowerCase();
        if (p.startsWith('q=')) {
          double? q = double.tryParse(p.substring(2).trim());
          if (q != null && q <= 0) return false;
        }
      }
      return true;
    }
    return false;
  }

  static bool _compressed(String? contentType) {
    if (contentType == null) return false;
    String t = contentType.toLowerCase().split(';').first.trim();
    if (t.startsWith('image/')) return t != 'image/svg+xml';
    if (t.startsWith('audio/') || t.startsWith('video/')) return true;
    return const <String>{
      'application/zip',
      'application/gzip',
      'application/x-gzip',
      'application/x-bzip2',
      'application/x-7z-compressed',
      'application/x-rar-compressed',
      'application/x-xz',
      'application/zstd',
      'application/pdf',
      'application/wasm',
      'font/woff',
      'font/woff2',
    }.contains(t);
  }

  // ---- the out buffer ----

  /// Room for [extra] more bytes in the out buffer. Called for each
  /// write, so the check is inlined and the rare growth is not.
  @pragma('vm:prefer-inline')
  void _ensureOut(int extra) {
    if (_outEnd + extra <= _out.length) return;
    _growOut(extra);
  }

  @pragma('vm:never-inline')
  void _growOut(int extra) {
    // an idle connection holds no buffer: take one from the server pool
    if (_out.isEmpty) {
      _out = server.takeBuffer();
      if (extra <= _out.length) return _countOut();
    }
    int live = _outEnd - _outStart;
    if (live + extra <= _out.length && _outStart > 0) {
      _out.setRange(0, live, _out, _outStart);
    } else {
      Uint8List grown = server.grownBuffer(_out.length, live + extra)
        ..setRange(0, live, _out, _outStart);
      server.giveBuffer(_out);
      _out = grown;
    }
    _outStart = 0;
    _outEnd = live;
    _countOut();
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
          value = _otherTokens(value);
          if (value.isEmpty) continue;
        }
        _addAscii(name);
        _add(_colon);
        _addAscii(value);
        _add(_crlf);
      }
    }
  }

  /// the tokens of a connection value but close and keep-alive
  /// (and no framing header: a proxy that drops the headers a Connection
  /// line names would frame the answer again)
  static String _otherTokens(String value) => <String>[
    for (String token in value.split(','))
      if (!_framingName(token.trim().toLowerCase())) token.trim(),
  ].join(', ');

  static bool _framingName(String token) =>
      token.isEmpty ||
      token == 'close' ||
      token == 'keep-alive' ||
      token == 'content-length' ||
      token == 'transfer-encoding' ||
      token == 'upgrade';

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

  void _addDecimal(int n) {
    _ensureOut(20);
    Uint8List out = _out;
    int at = _outEnd;
    if (n == 0) {
      out[at] = 0x30;
      _outEnd = at + 1;
      return;
    }
    int digits = 0;
    for (int v = n; v > 0; v ~/= 10) {
      digits++;
    }
    for (int i = at + digits - 1; i >= at; i--) {
      out[i] = 0x30 + n % 10;
      n ~/= 10;
    }
    _outEnd = at + digits;
  }

  @pragma('vm:prefer-inline')
  void _add(Uint8List data) {
    int n = data.length;
    _ensureOut(n);
    Uint8List out = _out;
    int at = _outEnd;
    if (n <= 16) {
      // a byte loop: setRange costs more for a few bytes
      for (int i = 0; i < n; i++) {
        out[at + i] = data[i];
      }
    } else {
      out.setRange(at, at + n, data);
    }
    _outEnd = at + n;
  }

  void _addAscii(String s) {
    _ensureOut(s.length);
    Uint8List out = _out;
    int at = _outEnd;
    for (int i = 0; i < s.length; i++) {
      out[at + i] = s.codeUnitAt(i);
    }
    _outEnd += s.length;
  }

  /// For the server's flush microtask: go on with pipelined requests, then
  /// write. While an answer that this flush started runs (a few microtask
  /// hops for an async handler), the write waits, so pipelined answers
  /// go out in one send.
  void flush() {
    if (destroyed) return;
    if (_req == null &&
        !_closeAfter &&
        _pendingLen > 0 &&
        !_lingering &&
        unsent <= outCap) {
      _parseAndKeep(_pending, _pendingLen);
      if (destroyed) return;
    } else if (_inBody && _pendingLen > 0) {
      // a paused body listener took its parts: feed the rest
      _parseAndKeep(_pending, _pendingLen);
      if (destroyed) return;
    }
    if (_req != null && _outEnd > _outStart && _hops < 8 && !_streaming) {
      _hops++;
      server.markDirty(this);
      return;
    }
    _hops = 0;
    _send();
    if (!destroyed) _updateInterest();
  }

  bool get _streaming => _req?.response.headSent ?? false;

  void _send() {
    // the socket took all last time: a stall starts now
    if (!_blocked) _wroteAt = server.now;
    int before = unsent;
    _sendNow();
    if (destroyed) return;
    int after = unsent;
    if (after < before) {
      _wroteAt = server.now;
      // room again: the requests that wait are parsed
      if (before > outCap && after <= outCap && _pendingLen > 0) {
        server.markDirty(this);
      }
    }
  }

  void _sendNow() {
    if (ssl != nullptr) {
      // the records that wait first, then new ones (256 KiB at a time, so
      // a full socket stops the encrypting early)
      if (!_sendCipher()) return _wakeRoom();
      while (_outEnd > _outStart) {
        int end = _outEnd - _outStart > 1 << 18
            ? _outStart + (1 << 18)
            : _outEnd;
        Uint8List part = Uint8List.sublistView(_out, _outStart, end);
        _outStart = end;
        if (!_tlsWrite(part)) break;
      }
      if (destroyed) return;
    }
    while (_outEnd > _outStart && ssl == nullptr) {
      int n = c.send(fd, Uint8List.sublistView(_out, _outStart, _outEnd));
      if (n < 0) {
        int err = c.errno();
        if (err == c.eIntr) continue;
        if (err == c.eAgain) {
          _blocked = true;
          break;
        }
        return destroy();
      }
      _outStart += n;
      _sentTotal += n;
      lastActive = server.now;
    }
    if (_outEnd == _outStart && _cipherEnd == _cipherStart) {
      _outStart = _outEnd = 0;
      _releaseOut();
      if (_fileFd < 0 || _pumpFile()) {
        _blocked = false;
        // the next answer that waits on the client starts a new count
        _sendAt = 0;
        if (destroyed) return;
        h2?.drained();
        if (_closeAfter && _req == null && !_lingering) _linger();
      }
    }
    _wakeRoom();
  }

  void _wakeRoom() {
    Completer<void>? room = _room;
    if (room != null && (destroyed || unsent <= DoxHttpResponse.window)) {
      _room = null;
      room.complete();
    }
  }

  /// completes when the out buffer has room (or the connection is gone)
  @override
  Future<void> room() {
    if (destroyed || unsent <= DoxHttpResponse.window) {
      return Future<void>.value();
    }
    return (_room ??= Completer<void>()).future;
  }

  /// All is sent and the connection must close: close the sending side,
  /// then read and drop what the client still sends, for a while.
  void _linger() {
    if (_readClosed) return destroy();
    _lingering = true;
    _lingerStart = server.now;
    // the body is done: its count now counts the dropped bytes
    _bodyTotal = 0;
    _releasePending();
    if (ssl != nullptr) {
      Tls.shutdown(ssl);
      _tlsFlush();
      if (destroyed) return;
    }
    c.shutdownWrite(fd);
  }

  /// While lingering: counts [n] dropped bytes; false (and the connection
  /// is closed) past the cap of [lingerMax].
  bool _dropped(int n) {
    _bodyTotal += n;
    int cap = _bodyLimit > lingerMax ? _bodyLimit : lingerMax;
    if (_bodyTotal <= cap ||
        (_bodyLeft <= 4 * cap && _bodyTotal <= _bodyLeft)) {
      return true;
    }
    destroy();
    return false;
  }

  /// The body came slower than `minBodyRate` on average, once the grace
  /// time is over. Only the time while the server read counts: a paused
  /// body or a full out buffer is not the client's fault.
  bool _tooSlow(int now) {
    int rate = server.minBodyRate;
    if (rate <= 0) return false;
    if (_wantRead() && !_waitsContinue) _rateMs += now - _rateAt;
    _rateAt = now;
    return _rateMs > server.minBodyGraceMs &&
        _bodyTotal * 1000 < rate * _rateMs;
  }

  /// The client read slower than `minSendRate` on average while the
  /// socket stayed full, once the grace time is over: it holds the
  /// answer in the server, and the system's socket buffers, at almost no
  /// cost to itself. A socket that was not full at a sweep starts over.
  bool _sendTooSlow(int now) {
    int rate = server.minSendRate;
    if (rate <= 0 || _sendAt == 0) return false;
    return _sendMs > server.minBodyGraceMs &&
        (_sentTotal - _sendFrom) * 1000 < rate * _sendMs;
  }

  /// Once a sweep: the time the socket stayed full and the bytes the
  /// client took meanwhile, for [_sendTooSlow] and [sendStuck], whatever
  /// `minSendRate` and the kind of connection. A socket that was not
  /// full at a sweep starts over.
  void _trackSend(int now) {
    if (!_blocked) {
      _sendAt = 0;
      return;
    }
    if (_sendAt == 0) {
      _sendAt = now;
      _sendMs = 0;
      _sendFrom = _sentTotal;
      return;
    }
    _sendMs += now - _sendAt;
    _sendAt = now;
  }

  bool _wantRead() {
    if (_readClosed) return false;
    if (_lingering) return true;
    if (_closeAfter && !_inBody) return false;
    DoxWebSocket? socket = ws;
    if (socket != null) return !socket.holding;
    DoxDetachedSocket? raw = detached;
    if (raw != null) return !raw.holding;
    if (unsent > outCap) return false;
    if (h2 != null) return true;
    DoxHttpRequest? req = _req;
    if (_inBody) return req == null || _collecting != null || req.wantsBody;
    if (req != null) return _pendingLen < maxPipelined;
    return true;
  }

  void _updateInterest() {
    // EPOLLOUT only once the socket was full: bytes that wait for the
    // flush microtask go out with no epoll_ctl at all
    int want = (_wantRead() ? c.epollIn : 0) | (_blocked ? c.epollOut : 0);
    if (want == _interest) return;
    // the read stops or starts in a body: count the time up to here with
    // the old state, so a resume just before the sweep does not count the
    // pause. `now` can be a second old after a pause, so read the clock.
    if (_inBody && (want ^ _interest) & c.epollIn != 0) {
      int t = server.clockMs;
      if (_interest & c.epollIn != 0 && !_waitsContinue) _rateMs += t - _rateAt;
      _rateAt = t;
      // the read starts again: the client gets a second from now
      if (want & c.epollIn != 0) _readAgainAt = t;
    }
    _interest = want;
    server.modify(fd, want);
  }

  /// The client does not read its answers: its socket stays full and it
  /// took no byte for [stuckMs], or, measured over [stuckMs] or more, it
  /// reads too slowly to take the rest within 30 seconds (and at least 4
  /// times `minSendRate`). A client that reads at a fair speed is not
  /// stuck, however big its answer. Only for the rare full path and the
  /// sweep: no cost per request.
  bool sendStuck(int now) {
    if (!_blocked) return false;
    if (now - _wroteAt >= stuckMs) return true;
    // _sendMs and _sendFrom of an earlier full socket are stale until the
    // sweep starts a new count
    if (_sendAt == 0 || _sendMs < stuckMs) return false;
    int need = unsent ~/ 30;
    int least = 4 * server.minSendRate;
    if (need < least) need = least;
    return (_sentTotal - _sendFrom) * 1000 < need * _sendMs;
  }

  /// The answer bytes of this connection that wait for a client that does
  /// not read (see [sendStuck]); HTTP/2 DATA that waits for windows too
  /// (see [H2Session.answersStuck]). Else 0.
  int stuckAnswers(int now) {
    int n = _outCounted > 0 && sendStuck(now) ? _outCounted : 0;
    H2Session? session = h2;
    if (session != null && (n > 0 || session.answersStuck(now))) {
      n += session.queued;
    }
    return _stuckCounted = n;
  }

  /// the bytes of the last [stuckAnswers]: a destroy takes them out of
  /// [DoxHttpServer.stuckAnswers] at once, not at the next sweep
  int _stuckCounted = 0;
  int get stuckCounted => _stuckCounted;

  /// Not a second, as for a body: the system's send buffer of a socket
  /// can take megabytes at once (8 MiB on macOS loopback, 4 MiB on Linux)
  /// and is writable again only when a part of it is free, so a client
  /// that reads 1 MB a second can give the server no room for a second.
  static const int stuckMs = 5000;

  /// Checks the timeouts, once a second.
  void sweep(int now) {
    if (destroyed) return;
    if (_lingering) {
      if (now - _lingerStart > lingerMs) destroy();
      return;
    }
    _trackSend(now);
    DoxWebSocket? socket = ws;
    if (socket != null) {
      // a write that makes no progress, or a close handshake that does
      // not finish: drop it
      // a frame that stopped half way (no byte for the idle timeout)
      // is dropped too; a quiet socket between frames stays, like dart:io
      if (unsent > 0 && now - _wroteAt > wsStallMs ||
          _sendTooSlow(now) ||
          socket.closingSince > 0 && now - socket.closingSince > 5000 ||
          _pendingLen > 0 &&
              !socket.holding &&
              now - lastActive > server.idleMs) {
        destroy();
      }
      return;
    }
    // the app owns a detached socket: no timeout, like dart:io. After its
    // close, a client that does not read is dropped like an HTTP answer.
    DoxDetachedSocket? raw = detached;
    if (raw != null) {
      if (raw.isClosed && unsent > 0 && now - _wroteAt > server.idleMs) {
        destroy();
      }
      return;
    }
    // a write that makes no progress: the client does not read
    if (unsent > 0 || _fileFd >= 0) {
      if (now - _wroteAt > server.idleMs || _sendTooSlow(now)) {
        destroy();
      } else if (!_wantRead()) {
        // the server does not read while the answer waits for the client:
        // the body clocks wait too
        if (_inBody) {
          _bodyActive = now;
          _rateAt = now;
        }
        h2?.readPaused(now);
      }
      return;
    }
    H2Session? session = h2;
    if (session != null) {
      // no whole SETTINGS within the idle timeout from the accept
      if (_headStart >= 0 && now - _headStart > server.idleMs) {
        return destroy();
      }
      session.sweep(now);
      // GOAWAY first (RFC 9113 9.1), so the client does not send a request
      // into a closing socket; the close follows the send
      if (session.isEmpty && now - lastActive > server.idleMs) {
        session.goAway();
      }
      return;
    }
    if (_inBody) {
      if (now - _bodyActive > server.bodyMs) {
        _bodyFailed(HttpStatus.requestTimeout, 'body timeout');
        server.markDirty(this);
      } else if (_tooSlow(now)) {
        _bodyFailed(HttpStatus.requestTimeout, 'body too slow');
        server.markDirty(this);
      }
      return;
    }
    if (_req != null) {
      // a half-closed client waits at most the idle timeout
      if (_readClosed && now - lastActive > server.idleMs) destroy();
      return;
    }
    if (_headStart >= 0 && now - _headStart > server.idleMs) return destroy();
    if (now - lastActive > server.idleMs) destroy();
  }

  /// Closes the socket now. An open answer is gone, a body stream fails.
  /// nothing is left over: the buffer goes back to the pool
  void _releasePending() {
    if (_pending.isEmpty) return;
    server.giveBuffer(_pending);
    _pending = _none;
    _pendingLen = 0;
  }

  /// the body of the request is done with: its bytes count no more
  void _releaseBody() {
    if (_bodyHeld == 0) return;
    server.hold(-_bodyHeld);
    _bodyHeld = 0;
    _waitHeld = 0;
    server.removeHolder(this);
  }

  /// [n] more body bytes of the request are held: they count until the
  /// answer (see [_releaseBody])
  void _holdBody(int n) {
    if (n <= 0) return;
    if (_bodyHeld == 0) server.addHolder(this);
    _bodyHeld += n;
    server.hold(n);
  }

  /// The app keeps body bytes of the request that streamed (eg. dox_core
  /// reads a JSON body whole): they count like a held body.
  @override
  bool keepBody(int n) {
    if (destroyed || _req == null) return false;
    _holdBody(n);
    return !server.fullOfRequests || server.makeRoom(this, requestsOnly: true);
  }

  /// The whole list of the body is counted now: old bodies that still
  /// come in make room for it, else it gets 503. Its later bytes are
  /// not checked again.
  void _roomForWhole() {
    if (server.fullOfRequests && !server.makeRoom(this, requestsOnly: true)) {
      _bodyFailed(HttpStatus.serviceUnavailable, 'server busy');
    }
  }

  @override
  int get heldBody => _bodyHeld;

  /// the clock when the server started to read the body again (after the
  /// handler took bytes, or the out buffer drained)
  int _readAgainAt = 0;

  /// streamed body bytes that wait for the listener, in [_bodyHeld]
  int _waitHeld = 0;

  /// While the server does not read (the handler takes slowly, or a 100
  /// is not sent), the body is not stalled: the client can not send.
  @override
  bool get bodyStalled =>
      _inBody &&
      !_waitsContinue &&
      _wantRead() &&
      server.bodyStalled(
        _bodyActive > _readAgainAt ? _bodyActive : _readAgainAt,
        _rateMs,
        _bodyTotal,
      );

  /// [_bodyHeld] follows the streamed body bytes that wait for the
  /// listener: they are held here until it takes them
  void _syncWait() {
    DoxHttpRequest? r = _req;
    int w = r == null ? 0 : r.waitingBytes;
    int d = w - _waitHeld;
    if (d == 0) return;
    _waitHeld = w;
    if (d > 0) return _holdBody(d);
    _bodyHeld += d;
    server.hold(d);
    if (_bodyHeld == 0) server.removeHolder(this);
  }

  /// the server needs room: this body gets 503 (see
  /// [DoxHttpServer.makeRoom])
  @override
  void dropBody() => _bodyFailed(HttpStatus.serviceUnavailable, 'server busy');

  /// all is sent: the buffer goes back to the pool
  void _releaseOut() {
    if (_out.isEmpty) return;
    server.giveBuffer(_out);
    _out = _none;
    _countOut();
  }

  /// the bytes of [_out] and [_cipher] in [DoxHttpServer.answers]
  int _outCounted = 0;

  /// [_out] or [_cipher] changed: [DoxHttpServer.answers] follows
  void _countOut() {
    // a buffer of outSize does not count (see [DoxHttpServer.takeBuffer])
    int n =
        (_out.length > DoxHttpServer.outSize ? _out.length : 0) +
        (_cipher.length > DoxHttpServer.outSize ? _cipher.length : 0);
    server.holdAnswers(n - _outCounted);
    _outCounted = n;
  }

  void destroy() {
    if (destroyed) return;
    destroyed = true;
    if (_stuckCounted > 0) {
      server.unstuck(_stuckCounted);
      _stuckCounted = 0;
    }
    if (ssl != nullptr) {
      Tls.free(ssl);
      ssl = nullptr;
    }
    c.closeSocket(fd);
    _outStart = _outEnd = 0;
    _releaseOut();
    _releasePending();
    _releaseBody();
    _cipherStart = _cipherEnd = 0;
    if (_cipher.isNotEmpty) {
      server.giveBuffer(_cipher);
      _cipher = _none;
      _countOut();
    }
    if (_fileFd >= 0) {
      c.close(_fileFd);
      _fileFd = -1;
      _fileLeft = 0;
      _fileSent?.completeError(
        const HttpException('The client is gone before the file was sent'),
      );
      _fileSent = null;
    }
    DoxHttpRequest? req = _req;
    _req = null;
    _collecting = null;
    _collected = null;
    _fixed = null;
    if (req != null) {
      req.bodyEnd(HttpException('connection closed', uri: uriOf(req)));
      req.response.markGone();
    }
    ws?.gone();
    detached?.gone();
    h2?.gone();
    _wakeRoom();
    server.removed(this);
  }
}
