import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_http_server/src/connection/out_buffer.dart';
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

part '../h2/session.dart';
part 'body_reader.dart';
part 'file_answer.dart';
part 'tls_channel.dart';
part 'answer_writer.dart';
part 'head_parser.dart';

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

/// Most connections of one server that linger at the same time. A
/// lingering connection keeps reading, so the kernel grows its receive
/// buffer: many clients that send without end after an error answer
/// (huge heads, huge bodies) would fill the memory with kernel buffers.
/// Past this, a closing connection closes at once: unread client bytes
/// then give a reset, and the client may lose the error answer. Only an
/// attack has this many at the same time. The cap is per server.
const int lingerSlots = 256;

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
class Connection
    with OutBuffer, BodyReader, TlsChannel, FileAnswer, AnswerWriter, HeadParser
    implements Exchange {
  Connection(this.server, this.fd, Uint8List address, this.lastActive)
    : _address = address,
      // the first head (after a TLS handshake, or the first HTTP/2
      // SETTINGS) must be whole within the idle timeout from the accept:
      // a client that drips one byte at a time is closed
      _headStart = lastActive,
      _wroteAt = lastActive;

  @override
  final DoxHttpServer server;
  @override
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
  @override
  int _headStart;

  /// ms of the last write progress, or of the start of a write that
  /// waits: a stall is timed from it (reads do not count)
  int _wroteAt;

  int _lingerStart = 0;

  /// the request whose answer is not done yet
  @override
  DoxHttpRequest? _req;

  /// after a WebSocket upgrade: the socket that reads the frames
  @override
  DoxWebSocket? ws;

  /// after [HttpResponse.detachSocket]: the socket that takes the bytes
  @override
  DoxDetachedSocket? detached;

  @override
  bool _readClosed = false;
  @override
  bool _closeAfter = false;
  @override
  bool _lingering = false;
  @override
  bool destroyed = false;

  /// a lingering close counts: the answer is out and the write side shut
  @override
  bool get socketClosed => destroyed || _lingering;

  Completer<void>? _room;

  int _interest = c.epollIn;

  /// the last send got EAGAIN: wait for EPOLLOUT
  bool _blocked = false;

  /// in the dirty list of the server
  bool queued = false;
  int _hops = 0;

  static final Uint8List _none = Uint8List(0);

  /// the HTTP/2 session, once the client sent the preface
  @override
  H2Session? h2;

  /// For the server: the events of this connection while it waits in the
  /// ready queue of the server, 0 when it is not there
  int readyEvents = 0;

  /// For the server: no events until it calls [onEvents] again (a
  /// handshake that waits for its turn)
  void park() {
    _interest = 0;
    server.modify(fd, 0);
  }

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
  int get unsent => outEnd - outStart + _cipherEnd - _cipherStart;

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
  @override
  void _take(Uint8List buf, int n) {
    if (_pendingLen == 0) {
      _parseAndKeep(buf, n);
    } else {
      _addPending(buf, 0, n);
      _parseAndKeep(_pending, _pendingLen);
    }
  }

  @override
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

  @override
  Connection get _self => this;

  @override
  void _dispatch(DoxHttpRequest req) {
    _req = req;
    server.dispatch(req);
  }

  // ---- the body ----

  /// The listener took body bytes (or left): read again.
  @override
  void bodyTaken() {
    if (!destroyed) server.markDirty(this);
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
    addAscii('HTTP/1.1 100 Continue\r\n\r\n');
    server.markDirty(this);
  }

  // ---- WebSocket and detached sockets ----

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
    addAscii(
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
    if (_held != 0) _releaseBody();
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
        addOut(AnswerWriter._lengthName);
        addDecimal(length);
        addOut(AnswerWriter._crlf);
      }
      addOut(AnswerWriter._crlf);
      res.headers.sent = true;
    }
    if (_inBody) {
      // the body bytes not parsed yet are the socket's: the body ends here
      _inBody = false;
      _chunked = false;
      req.bodyEnd();
    }
    _req = null;
    if (_held != 0) _releaseBody();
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
    addOut(data);
    server.markDirty(this);
  }

  /// One unmasked WebSocket frame with fin set.
  void wsFrame(int opcode, List<int> payload) {
    if (destroyed) return;
    ensureOut(10);
    _wsHead(0x80 | opcode, payload.length);
    if (payload.isNotEmpty) {
      addOut(payload is Uint8List ? payload : Uint8List.fromList(payload));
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
      ensureOut(2 + n);
      Uint8List o = outBytes;
      int start = outEnd;
      int i = 0;
      for (; i < n; i++) {
        int u = text.codeUnitAt(i);
        if (u > 127) break;
        o[start + 2 + i] = u;
      }
      if (i == n) {
        o[start] = 0x81;
        o[start + 1] = n;
        outEnd = start + 2 + n;
        server.markDirty(this);
        return true;
      }
    }
    // ASCII first: then the byte length is n
    int head = _wsHeadSize(n);
    ensureOut(head + n);
    int at = outEnd + head;
    int i = asciiInto(text, outBytes, at);
    if (i < n) return _wsTextUtf8(text, i, cap);
    _wsHead(0x81, n);
    outEnd += n;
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
      ensureOut(head + bound);
      int start = outEnd;
      int at = start + head;
      // again: a buffer that grew kept only the bytes before [outEnd]
      asciiInto(text, outBytes, at);
      length = utf8Into(text, i, n, outBytes, at + i) - at;
      if (unsent + length > cap) return false;
      int real = _wsHeadSize(length);
      if (real != head) {
        // fewer bytes than room for: a smaller head, the bytes move back
        outBytes.setRange(start + real, start + real + length, outBytes, at);
      }
      _wsHead(0x81, length);
      outEnd += length;
    } else {
      // 65536 units or more are 65536 bytes or more: the head has 10
      // bytes. The bytes go out in parts that grow the buffer as they
      // come, so a big text never takes 3 times its size.
      ensureOut(10 + i);
      outEnd += 10;
      asciiInto(text, outBytes, outEnd);
      outEnd += i;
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
        ensureOut(3 * (to - from));
        int end = utf8Into(text, from, to, outBytes, outEnd);
        length += end - outEnd;
        outEnd = end;
        from = to;
      }
      // a buffer that grew or moved its bytes changed the offsets: the
      // frame starts [length] + 10 bytes before the end
      int start = outEnd - length - 10;
      if (unsent - 10 > cap) {
        outEnd = start;
        return false;
      }
      _wsHeadAt(start, 0x81, length);
    }
    server.markDirty(this);
    return true;
  }

  static int _wsHeadSize(int n) => n < 126 ? 2 : (n < 65536 ? 4 : 10);

  /// The head of a frame with fin set and [n] payload bytes, at [outEnd]
  /// (room is there: [ensureOut] came first).
  void _wsHead(int b0, int n) {
    outEnd = _wsHeadAt(outEnd, b0, n);
  }

  /// The head of a frame at [at]. Returns where it ends.
  int _wsHeadAt(int at, int b0, int n) {
    Uint8List o = outBytes;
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

  // ---- the flush ----

  @override
  void _dirty() => server.markDirty(this);

  @override
  void _dirtyLater() => server.markDirtyLater(this);

  /// Closes once all is sent (a WebSocket close).
  @override
  void closeAfterSend() {
    _closeAfter = true;
    server.markDirty(this);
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
    if (_req != null && outEnd > outStart && _hops < 8 && !_streaming) {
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
    // after the stall clock: a pong added here is not a write that failed
    ws?.drained();
  }

  void _sendNow() {
    if (ssl != nullptr) {
      // the records that wait first, then new ones (256 KiB at a time, so
      // a full socket stops the encrypting early)
      if (!_sendCipher()) return _wakeRoom();
      while (outEnd > outStart) {
        int end = outEnd - outStart > 1 << 18 ? outStart + (1 << 18) : outEnd;
        Uint8List part = Uint8List.sublistView(outBytes, outStart, end);
        outStart = end;
        if (!_tlsWrite(part)) break;
      }
      if (destroyed) return;
    }
    while (outEnd > outStart && ssl == nullptr) {
      int n = c.send(fd, Uint8List.sublistView(outBytes, outStart, outEnd));
      if (n < 0) {
        int err = c.errno();
        if (err == c.eIntr) continue;
        if (err == c.eAgain) {
          _blocked = true;
          break;
        }
        return destroy();
      }
      outStart += n;
      lastActive = server.now;
    }
    if (outEnd == outStart && _cipherEnd == _cipherStart) {
      outStart = outEnd = 0;
      releaseOut();
      if (_fileFd < 0 || _pumpFile()) {
        _blocked = false;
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
    if (_readClosed || server.lingering >= lingerSlots) return destroy();
    _lingering = true;
    server.lingering++;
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
  @override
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

  @override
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
    }
    _interest = want;
    server.modify(fd, want);
  }

  /// Checks the timeouts, once a second.
  void sweep(int now) {
    if (destroyed) return;
    if (_lingering) {
      if (now - _lingerStart > lingerMs) destroy();
      return;
    }
    DoxWebSocket? socket = ws;
    if (socket != null) {
      // a write that makes no progress, or a close handshake that does
      // not finish: drop it
      // a frame that stopped half way (no byte for the idle timeout)
      // is dropped too; a quiet socket between frames stays, like dart:io
      if (unsent > 0 && now - _wroteAt > wsStallMs ||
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
      if (now - _wroteAt > server.idleMs) {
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
  @override
  void _releasePending() {
    if (_pending.isEmpty) return;
    server.giveBuffer(_pending);
    _pending = _none;
    _pendingLen = 0;
  }

  @override
  void destroy() {
    if (destroyed) return;
    destroyed = true;
    if (_lingering) server.lingering--;
    if (ssl != nullptr) {
      Tls.free(ssl);
      ssl = nullptr;
    }
    c.closeSocket(fd);
    outStart = outEnd = 0;
    releaseOut();
    _releasePending();
    _cipherStart = _cipherEnd = 0;
    if (_cipher.isNotEmpty) {
      server.giveBuffer(_cipher);
      _cipher = _none;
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
    if (_held != 0) _releaseBody();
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
