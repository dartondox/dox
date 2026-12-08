part of '../connection.dart';

// HTTP/2 over cleartext TCP ("h2c" with prior knowledge, RFC 9113), the
// same protocol as dox_http_native: the client preface picks HTTP/2 on a
// port bound with `http2: true`. Each stream is one request, with the
// same DoxHttpRequest and DoxHttpResponse as HTTP/1.1 ([H2Stream] is their
// [Exchange]). Frames go into the out buffer of the connection.

/// writes [v] as 2 bytes (little endian) at b[k]: the next index
int _put16(Uint8List b, int k, int v) {
  b[k] = v & 0xff;
  b[k + 1] = v >> 8;
  return k + 2;
}

/// The client preface (RFC 9113 3.4).
final Uint8List _preface = Uint8List.fromList(
  'PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'.codeUnits,
);

// frame types and flags
const int _fData = 0;
const int _fHeaders = 1;
const int _fPriority = 2;
const int _fRst = 3;
const int _fSettings = 4;
const int _fPush = 5;
const int _fPing = 6;
const int _fGoAway = 7;
const int _fWindow = 8;
const int _fContinuation = 9;
const int _endStream = 0x1;
const int _ack = 0x1;
const int _endHeaders = 0x4;
const int _padded = 0x8;
const int _priorityFlag = 0x20;

// error codes
const int _noError = 0x0;
const int _protocolError = 0x1;
const int _internalError = 0x2;
const int _flowControlError = 0x3;
const int _streamClosed = 0x5;
const int _frameSizeError = 0x6;
const int _refusedStream = 0x7;
const int _cancel = 0x8;
const int _compressionError = 0x9;
const int _enhanceYourCalm = 0xb;

/// our SETTINGS_MAX_FRAME_SIZE (the default)
const int _maxFrame = 16 * 1024;

/// our SETTINGS_INITIAL_WINDOW_SIZE: bytes a client may send on one stream
/// before our WINDOW_UPDATE
const int _streamWindow = 1 << 20;

/// our connection receive window, raised to this after our SETTINGS
const int _connWindow = 16 << 20;
const int _defaultWindow = 65535;
const int _maxWindow = 0x7fffffff;

/// the encoded header block of one request, with its CONTINUATIONs
const int _maxBlock = 4 * maxHead;

/// a body up to this many bytes is read before the handler runs
const int _wholeBody = 64 * 1024;

/// answer bytes in the out buffer before more DATA frames are added: the
/// rest waits in its stream, so streams take turns
const int _hold = DoxHttpServer.sendNow;

/// floods: per second, and frames in a row that carry no work
const int _maxSettings = 100;

/// answer bytes not read by the client: past this a ping is a flood
const int _maxBacklog = 4 * 1024 * 1024;
const int _maxEmpty = 100;

/// reset stream ids we remember, so late frames on them are dropped
const int _resets = 64;

/// One HTTP/2 connection.
final class H2Session {
  H2Session(this.conn)
    : _bucket = _Bucket(
        conn.server.http2ResetBurst ??
            max(2 * conn.server.maxConcurrentStreams, 1000),
        conn.server.http2ResetRate,
        conn.server.now,
      ) {
    // our SETTINGS, then the bigger connection window
    DoxHttpServer server = conn.server;
    _frameHead(18, _fSettings, 0, 0);
    _setting(3, server.maxConcurrentStreams);
    _setting(4, _streamWindow);
    _setting(6, maxHead);
    _windowUpdate(0, _connWindow - _defaultWindow);
    server.markDirty(conn);
  }

  final Connection conn;
  DoxHttpServer get server => conn.server;

  final Map<int, H2Stream> _streams = <int, H2Stream>{};

  /// the highest stream id the client opened
  int _lastId = 0;

  /// resets of closed streams in this second (see [_rstIn])
  int _closedRsts = 0;
  int _closedRstsAt = 0;

  /// the last stream id of our GOAWAY NO_ERROR: higher ones were ignored
  int _goAwayId = _maxWindow;

  /// ids of streams that closed with a reset, newest last
  final LinkedHashSet<int> _reset = LinkedHashSet<int>();

  bool _gotSettings = false;
  bool _goingAway = false;

  /// the reset bucket ran out once: we drain (GOAWAY NO_ERROR). Out again:
  /// ENHANCE_YOUR_CALM.
  bool _calm = false;
  bool _dead = false;

  // the client's settings
  int _peerFrame = _maxFrame;
  int _peerWindow = _defaultWindow;

  /// our send window of the connection
  int _sendWindow = _defaultWindow;

  /// bytes of DATA the client sent that we did not give back yet
  int _recvUsed = 0;

  /// body bytes of the open streams that no handler took yet (a running
  /// total, see [_giveConnWindow])
  int _unread = 0;

  /// the answer bytes of all streams that wait to go out
  int queued = 0;

  /// when the last DATA went out, or [queued] went up from 0
  int _dataAt = 0;

  /// since [queued] went up from 0: the start, and the answer bytes that
  /// left [queued] since
  int _queuedFrom = 0;
  int _dataOut = 0;

  /// Answers wait for a client that does not take them: no DATA went out
  /// for [Connection.stuckMs], or, after [Connection.stuckMs], the DATA
  /// goes out too slowly to send the rest within 30 seconds (and at
  /// least 4 times `minSendRate`), eg. a client that gives a tiny window
  /// now and then. The same rule as [Connection.sendStuck], for windows.
  bool answersStuck(int now) {
    if (queued <= 0) return false;
    if (now - _dataAt >= Connection.stuckMs) return true;
    int ms = now - _queuedFrom;
    if (ms < Connection.stuckMs) return false;
    int need = queued ~/ 30;
    int least = 4 * server.minSendRate;
    if (need < least) need = least;
    return _dataOut * 1000 < need * ms;
  }

  /// The client does not take its answers (its socket, or its windows):
  /// a full server refuses its new streams. A client that reads, in the
  /// middle of a big download, is not refused.
  bool _stuck(int now) => conn.sendStuck(now) || answersStuck(now);

  // a header block that waits for its CONTINUATION
  int _blockId = 0;
  int _blockFlags = 0;
  BytesBuilder? _block;

  /// the bytes of [_block], in the server's buffered bytes
  int _blockHeld = 0;

  void _holdBlock(int n) {
    _blockHeld += n;
    server.hold(n);
  }

  final HpackDecoder _decoder = HpackDecoder();

  /// our side of the client's table for our answers
  final HpackTable _table = HpackTable();

  // fields most answers repeat, encoded through [_table]
  final _Encoded _type = _Encoded();
  final _Encoded _defaults = _Encoded();
  final _Encoded _serverName = _Encoded();
  final _Encoded _trailerLines = _Encoded();
  static final HpackFields _fields = HpackFields();

  /// The last request block, as bytes, and the table generation it was
  /// decoded on. A client sends the same block again and again (the same
  /// request, its fields indexed): the same bytes on the same table decode
  /// to the same fields, so [_memo] is the checked result again.
  final Uint8List _memoBlock = Uint8List(_memoMax);
  int _memoLength = -1;
  int _memoGeneration = 0;
  _Head? _memo;

  /// blocks past this are not remembered
  static const int _memoMax = 256;

  /// streams with DATA to send, in turn
  final ListQueue<H2Stream> _ready = ListQueue<H2Stream>();

  final _Bucket _bucket;
  int _rateAt = 0;
  int _settingsSeen = 0;
  int _empty = 0;

  /// true when no stream is open
  bool get isEmpty => _streams.isEmpty;

  // ---- frames in ----

  /// Parses frames from b[at, end). Returns where it stopped: a frame that
  /// is not whole waits for more bytes.
  int parse(Uint8List b, int at, int end) {
    at = _parse(b, at, end);
    if (_waiting.isNotEmpty) _startWaiting();
    return at;
  }

  /// gRPC streams that wait for the end of this read, see [H2Stream._open]
  final List<H2Stream> _waiting = <H2Stream>[];

  /// The read is over, and the body of these gRPC calls is not whole: they
  /// stream (a client stream, or a client that sends the body later).
  void _startWaiting() {
    for (int i = 0; i < _waiting.length; i++) {
      H2Stream s = _waiting[i];
      if (!s._closed && !s._dispatched) s._streamNow();
    }
    _waiting.clear();
  }

  int _parse(Uint8List b, int at, int end) {
    while (end - at >= 9 && !_dead && !conn.destroyed) {
      int len = b[at] << 16 | b[at + 1] << 8 | b[at + 2];
      int type = b[at + 3];
      int flags = b[at + 4];
      int id =
          (b[at + 5] & 0x7f) << 24 |
          b[at + 6] << 16 |
          b[at + 7] << 8 |
          b[at + 8];
      if (len > _maxFrame) {
        _fail(_frameSizeError);
        return end;
      }
      if (end - at < 9 + len) return at;
      int p = at + 9;
      at = p + len;
      // only a whole frame counts as activity: a client that drips
      // bytes reaches the idle timeout
      conn.lastActive = server.now;
      _frame(type, flags, id, b, p, at);
    }
    return _dead ? end : at;
  }

  void _frame(int type, int flags, int id, Uint8List b, int p, int e) {
    if (_block != null && (type != _fContinuation || id != _blockId)) {
      return _fail(_protocolError);
    }
    if (!_gotSettings && (type != _fSettings || flags & _ack != 0)) {
      return _fail(_protocolError);
    }
    switch (type) {
      case _fData:
        return _data(flags, id, b, p, e);
      case _fHeaders:
        return _headers(flags, id, b, p, e);
      case _fPriority:
        return _priority(id, b, p, e);
      case _fRst:
        return _rstIn(id, b, p, e);
      case _fSettings:
        return _settings(flags, id, b, p, e);
      case _fPush:
        return _fail(_protocolError);
      case _fPing:
        return _ping(flags, id, b, p, e);
      case _fGoAway:
        if (id != 0) return _fail(_protocolError);
        // the client leaves: open streams still get their answers, later
        // ones are ignored (their frames dropped, see [_goAwayId])
        if (!_goingAway) _goAwayId = _lastId;
        _goingAway = true;
        if (_streams.isEmpty) conn.closeAfterSend();
        return;
      case _fWindow:
        return _windowIn(id, b, p, e);
      case _fContinuation:
        return _continuation(flags, id, b, p, e);
      default:
        // unknown types are ignored (RFC 9113 4.1)
        _noWork();
    }
  }

  /// a frame that carries no work: many in a row are a flood
  void _noWork() {
    if (++_empty > _maxEmpty) _fail(_enhanceYourCalm);
  }

  /// true when the per-second counts start again
  void _tickRate() {
    int now = server.now;
    if (now - _rateAt >= 1000) {
      _rateAt = now;
      _settingsSeen = 0;
    }
  }

  void _settings(int flags, int id, Uint8List b, int p, int e) {
    if (id != 0) return _fail(_protocolError);
    int len = e - p;
    if (flags & _ack != 0) {
      if (len != 0) return _fail(_frameSizeError);
      return;
    }
    if (len % 6 != 0) return _fail(_frameSizeError);
    _tickRate();
    if (++_settingsSeen > _maxSettings) return _fail(_enhanceYourCalm);
    _gotSettings = true;
    conn._headStart = -1;
    for (int i = p; i < e; i += 6) {
      int key = b[i] << 8 | b[i + 1];
      int value = b[i + 2] << 24 | b[i + 3] << 16 | b[i + 4] << 8 | b[i + 5];
      switch (key) {
        case 2: // ENABLE_PUSH
          if (value > 1) return _fail(_protocolError);
        case 4: // INITIAL_WINDOW_SIZE
          if (value > _maxWindow) return _fail(_flowControlError);
          int delta = value - _peerWindow;
          _peerWindow = value;
          for (H2Stream s in _streams.values) {
            s._sendWindow += delta;
            if (s._sendWindow > _maxWindow) return _fail(_flowControlError);
            if (delta > 0 && s._hasData) _wake(s);
          }
        case 5: // MAX_FRAME_SIZE
          if (value < _maxFrame || value > 0xffffff) {
            return _fail(_protocolError);
          }
          _peerFrame = value;
        case 1: // HEADER_TABLE_SIZE
          _table.setMax(value);
        default:
        // the others do not change what we send
      }
    }
    _frameHead(0, _fSettings, _ack, 0);
    _pump();
  }

  void _ping(int flags, int id, Uint8List b, int p, int e) {
    if (id != 0) return _fail(_protocolError);
    if (e - p != 8) return _fail(_frameSizeError);
    // a ping is no work: many in a row are a flood. Not a count per
    // second: a gRPC client sends one per burst of DATA it gets (BDP),
    // over 100 a second on a busy call. A client that sends pings but reads no
    // acks fills the out buffer: that is a flood too (CVE-2019-9512).
    _noWork();
    if (flags & _ack != 0 || _dead) return;
    if (conn.unsent > _maxBacklog) return _fail(_enhanceYourCalm);
    _frameHead(8, _fPing, _ack, 0);
    conn._add(Uint8List.sublistView(b, p, e));
    server.markDirty(conn);
  }

  void _priority(int id, Uint8List b, int p, int e) {
    if (id == 0) return _fail(_protocolError);
    if (e - p != 5) return _streamError(id, _frameSizeError);
    int dep = (b[p] & 0x7f) << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3];
    if (dep == id) return _streamError(id, _protocolError);
    _noWork();
  }

  void _rstIn(int id, Uint8List b, int p, int e) {
    if (id == 0) return _fail(_protocolError);
    if (e - p != 4) return _fail(_frameSizeError);
    if (id > _lastId) return _fail(_protocolError);
    H2Stream? s = _streams[id];
    if (s == null) {
      // Like dox_http_native: a closed stream, the reset cancels no work
      // (a proxy's cancel crossed our answer, or our refusal after
      // GOAWAY). Up to one burst of them a second take no token, so they
      // can not cut the other users of the connection. Past that each
      // takes a token: a flood (also rapid reset on a sync handler, whose
      // stream is closed when its reset comes) drains, then is cut.
      int now = server.now;
      if (now - _closedRstsAt >= 1000) {
        _closedRstsAt = now;
        _closedRsts = 0;
      }
      if (++_closedRsts > _bucket.burst) _spend(1);
      return;
    }
    if (!_spend(1)) return;
    // not remembered: frames in flight are only allowed after OUR reset,
    // the client must send nothing after its own (STREAM_CLOSED)
    _close(s, HttpException('the client reset the stream', uri: uriOf(s.req)));
  }

  void _windowIn(int id, Uint8List b, int p, int e) {
    if (e - p != 4) return _fail(_frameSizeError);
    int inc = (b[p] & 0x7f) << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3];
    if (id == 0) {
      if (inc == 0) return _fail(_protocolError);
      _sendWindow += inc;
      if (_sendWindow > _maxWindow) return _fail(_flowControlError);
      _empty = 0;
      return _pump();
    }
    H2Stream? s = _streams[id];
    if (s == null) {
      if (id > _lastId) return _fail(_protocolError);
      return; // closed
    }
    if (inc == 0) return _streamError(id, _protocolError);
    s._sendWindow += inc;
    if (s._sendWindow > _maxWindow) return _streamError(id, _flowControlError);
    if (s._hasData) _wake(s);
    _pump();
  }

  void _data(int flags, int id, Uint8List b, int p, int e) {
    if (id == 0) return _fail(_protocolError);
    int size = e - p;
    if (flags & _padded != 0) {
      if (p >= e) return _fail(_protocolError);
      int pad = b[p];
      p++;
      if (pad > e - p) return _fail(_protocolError);
      e -= pad;
    }
    // the whole frame counts against the windows, padding too
    _recvUsed += size;
    if (_recvUsed > _connWindow) return _fail(_flowControlError);
    // the connection window comes back at once (an unread body only holds
    // its own stream), while the bodies not read yet stay under it
    H2Stream? s = _streams[id];
    if (s == null) {
      if (id > _lastId) return _fail(_protocolError);
      // a stream we reset, or one we ignored after our GOAWAY (its client
      // sent it before it saw the GOAWAY): dropped
      if (id > _goAwayId || _reset.contains(id)) {
        if (size == 0) _noWork(); // an empty one is no work: a flood
        return _giveConnWindow();
      }
      return _fail(_streamClosed);
    }
    if (s._remoteDone) return _streamError(id, _streamClosed);
    if (size > s._recvWindow) return _streamError(id, _flowControlError);
    int pad = size - (e - p);
    if (s._dispatched &&
        _unread + size - pad > _connWindow &&
        !_evict(s, size - pad)) {
      return _giveConnWindow(); // this stream held the most: it is reset
    }
    // padding is no body: its stream window comes back at once
    s._recvWindow -= size - pad;
    s._held += size - pad;
    _unread += size - pad;
    // the body counts in the server's buffered bytes until the handler
    // takes it or the stream ends
    s._charge(size - pad);
    if (server.fullOfRequests &&
        size > pad &&
        !server.makeRoom(s, requestsOnly: true)) {
      // the server holds all the bytes it may: this body stops
      _giveConnWindow();
      _close(s, HttpException('server busy', uri: uriOf(s.req)));
      return _rstOut(id, _enhanceYourCalm);
    }
    if (pad > 0) {
      _windowUpdate(id, pad);
      server.markDirty(conn);
    }
    _giveConnWindow();
    if (e == p && flags & _endStream == 0) {
      _noWork();
    } else {
      _empty = 0;
    }
    s._body(b, p, e, flags & _endStream != 0);
  }

  void _headers(int flags, int id, Uint8List b, int p, int e) {
    if (id == 0 || id.isEven) return _fail(_protocolError);
    if (flags & _padded != 0) {
      if (p >= e) return _fail(_protocolError);
      int pad = b[p];
      p++;
      if (pad > e - p) return _fail(_protocolError);
      e -= pad;
    }
    bool selfDependent = false;
    if (flags & _priorityFlag != 0) {
      if (e - p < 5) return _fail(_frameSizeError);
      int dep = (b[p] & 0x7f) << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3];
      selfDependent = dep == id;
      p += 5;
    }
    if (flags & _endHeaders == 0) {
      if (e - p > _maxBlock || server.fullOfRequests) {
        return _fail(_enhanceYourCalm);
      }
      _holdBlock(e - p);
      _blockId = id;
      _blockFlags = flags | (selfDependent ? 0x100 : 0);
      _block = BytesBuilder()..add(Uint8List.sublistView(b, p, e));
      return;
    }
    _empty = 0;
    _headerBlock(id, flags, selfDependent, b, p, e);
  }

  void _continuation(int flags, int id, Uint8List b, int p, int e) {
    BytesBuilder? block = _block;
    if (block == null || id != _blockId) return _fail(_protocolError);
    if (block.length + e - p > _maxBlock || server.fullOfRequests) {
      return _fail(_enhanceYourCalm);
    }
    if (e == p && flags & _endHeaders == 0) _noWork();
    _holdBlock(e - p);
    block.add(Uint8List.sublistView(b, p, e));
    if (flags & _endHeaders == 0) return;
    _block = null;
    _holdBlock(-_blockHeld);
    Uint8List all = block.takeBytes();
    _headerBlock(id, _blockFlags, _blockFlags & 0x100 != 0, all, 0, all.length);
  }

  /// A whole header block: a new request, or the trailers of one.
  void _headerBlock(
    int id,
    int flags,
    bool selfDependent,
    Uint8List b,
    int p,
    int e,
  ) {
    HpackFields fields = _fields..clear();
    bool tooBig = false;
    bool end = flags & _endStream != 0;
    H2Stream? s = _streams[id];
    int generation = _decoder.generation;
    // a hit decodes nothing: the block did not change the table before
    _Head? memo = s == null && _repeats(b, p, e, generation) ? _memo : null;
    if (memo == null) {
      try {
        // always decode: the table must stay in step with the client
        _decoder.decode(b, p, e, fields, maxListSize: maxHead);
      } on HpackTooLarge {
        tooBig = true;
      } on HpackException {
        return _fail(_compressionError);
      }
    }
    if (s != null) {
      // trailers: they end the body
      if (s._remoteDone) return _streamError(id, _streamClosed);
      if (!end) return _streamError(id, _protocolError);
      for (int i = 0; i < fields.count; i++) {
        if (fields.bytes[fields.offsets[4 * i]] == 0x3a) {
          return _streamError(id, _protocolError);
        }
      }
      return s._body(b, p, p, true);
    }
    if (id <= _lastId) {
      if (id > _goAwayId || _reset.contains(id)) return;
      return _fail(_streamClosed);
    }
    _lastId = id;
    // a refused stream still cost an HPACK decode (a flood after the
    // drain ends in ENHANCE_YOUR_CALM)
    if (_goingAway) {
      _spend(1);
      return;
    }
    if (selfDependent) return _streamError(id, _protocolError);
    // too many streams, or the server holds all the bytes it may: the
    // client may try the stream again (RFC 9113 8.7). A full server
    // refuses a stream with a body (like HTTP/1.1 503), unless old bodies
    // that still come in make room, and every stream of a client that
    // does not read its answers. A stream with no body is served.
    if (_streams.length >= server.maxConcurrentStreams ||
        (server.full &&
            (queued > DoxHttpServer.outSize && _stuck(server.now) ||
                !end && !server.makeRoom(null)))) {
      if (!_spend(1)) return;
      return _rstOut(id, _refusedStream);
    }
    if (tooBig) {
      return _answerNow(id, HttpStatus.requestHeaderFieldsTooLarge);
    }
    _Head? head = memo ?? _check(fields);
    // a body length, but the request ends here: malformed (RFC 9113 8.1.1)
    if (head == null || end && head.length > 0) {
      return _streamError(id, _protocolError);
    }
    if (memo == null &&
        generation == _decoder.generation &&
        e - p <= _memoMax) {
      _memoBlock.setRange(0, e - p, b, p);
      _memoLength = e - p;
      _memoGeneration = generation;
      _memo = head;
    }
    H2Stream stream = H2Stream._(this, id);
    stream._length = head.length;
    stream._limit = head.form ? server.maxMultipartSize : server.maxBodySize;
    stream._open(head.request(stream), end);
  }

  /// true when b[p, e) is the remembered block and the table is the same
  bool _repeats(Uint8List b, int p, int e, int generation) {
    int n = _memoLength;
    if (e - p != n || generation != _memoGeneration) return false;
    Uint8List m = _memoBlock;
    for (int i = 0; i < n; i++) {
      if (b[p + i] != m[i]) return false;
    }
    return true;
  }

  /// The checked head of [fields], or null when they break RFC 9113 8.3.
  _Head? _check(HpackFields f) {
    Uint8List bytes = f.bytes;
    Uint16List o = f.offsets;
    int method = -1, path = -1, scheme = -1, authority = -1;
    int first = f.count;
    int host = -1;
    int length = -1;
    bool form = false;
    int cookies = 0;
    for (int i = 0; i < f.count; i++) {
      int ns = o[4 * i],
          ne = o[4 * i + 1],
          vs = o[4 * i + 2],
          ve = o[4 * i + 3];
      // RFC 9113 8.2.1: no NUL, CR or LF (nor other controls), no white
      // space at the ends. A value with a line break would split the head
      // of an HTTP/1.1 request that an app sends on.
      if (ne == ns || !_fieldValue(bytes, vs, ve)) return null;
      if (bytes[ns] == 0x3a) {
        if (first < f.count) return null; // a pseudo field after a field
        if (HttpSyntax.bytesExact(bytes, ns, ne, ':method')) {
          if (method >= 0) return null;
          method = i;
        } else if (HttpSyntax.bytesExact(bytes, ns, ne, ':path')) {
          if (path >= 0 || ve == vs) return null;
          path = i;
        } else if (HttpSyntax.bytesExact(bytes, ns, ne, ':scheme')) {
          if (scheme >= 0) return null;
          scheme = i;
        } else if (HttpSyntax.bytesExact(bytes, ns, ne, ':authority')) {
          if (authority >= 0) return null;
          authority = i;
        } else {
          return null;
        }
        continue;
      }
      if (first == f.count) first = i;
      for (int j = ns; j < ne; j++) {
        int ch = bytes[j];
        if (ch >= 0x41 && ch <= 0x5a) return null; // upper case
        if (!HttpSyntax.isToken(ch)) return null;
      }
      switch (ne - ns) {
        case 2:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'te') &&
              !HttpSyntax.bytesExact(bytes, vs, ve, 'trailers')) {
            return null;
          }
        case 4:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'host')) {
            // one host, a real one (the app reads it)
            if (host >= 0 || !HttpSyntax.hostOk(bytes, vs, ve)) return null;
            host = i;
          }
        case 6:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'cookie')) cookies++;
        case 7:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'upgrade')) return null;
        case 10:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'connection') ||
              HttpSyntax.bytesExact(bytes, ns, ne, 'keep-alive')) {
            return null;
          }
        case 12:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'content-type')) {
            form =
                HttpSyntax.bytesAre(bytes, vs, ve, 'multipart/form-data') ||
                HttpSyntax.hasBytes(bytes, vs, ve, 'multipart/form-data');
          }
        case 14:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'content-length')) {
            int? n = HttpSyntax.digitsOf(bytes, vs, ve);
            if (n == null || (length >= 0 && n != length)) return null;
            length = n;
          }
        case 16:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'proxy-connection')) {
            return null;
          }
        case 17:
          if (HttpSyntax.bytesExact(bytes, ns, ne, 'transfer-encoding')) {
            return null;
          }
      }
    }
    if (method < 0 || path < 0 || scheme < 0) return null;
    int ss = o[4 * scheme + 2], se = o[4 * scheme + 3];
    if (!HttpSyntax.bytesExact(bytes, ss, se, 'http') &&
        !HttpSyntax.bytesExact(bytes, ss, se, 'https')) {
      return null;
    }
    if (authority >= 0) {
      int as = o[4 * authority + 2], ae = o[4 * authority + 3];
      if (!HttpSyntax.hostOk(bytes, as, ae)) return null;
      // a host field that is not :authority: the app would see another
      // host than the one the request was routed by
      if (host >= 0 &&
          !HttpSyntax.bytesAre(
            bytes,
            o[4 * host + 2],
            o[4 * host + 3],
            String.fromCharCodes(bytes, as, ae).toLowerCase(),
          )) {
        return null;
      }
    }
    for (int j = o[4 * method + 2]; j < o[4 * method + 3]; j++) {
      if (!HttpSyntax.isToken(bytes[j])) return null;
    }
    if (o[4 * method + 3] == o[4 * method + 2]) return null;
    // origin form, or `*` for OPTIONS (RFC 9113 8.3.1)
    int ps = o[4 * path + 2];
    if (bytes[ps] != 0x2f &&
        !(o[4 * path + 3] - ps == 1 &&
            bytes[ps] == 0x2a &&
            HttpSyntax.bytesExact(
              bytes,
              o[4 * method + 2],
              o[4 * method + 3],
              'OPTIONS',
            ))) {
      return null;
    }
    String? target = HttpSyntax.requestTarget(
      bytes,
      o[4 * path + 2],
      o[4 * path + 3],
    );
    if (target == null) return null;
    String verb = HttpSyntax.method(
      bytes,
      o[4 * method + 2],
      o[4 * method + 3],
    );
    // like HTTP/1.1: the path and query are scanned as bytes, so reading
    // the path makes no second pass over the text; a target that is not
    // plain must read through req.uri and requestedUri with no throw
    int plain = plainScan(bytes, o[4 * path + 2], o[4 * path + 3]);
    if (plain < 0 && !HttpSyntax.targetOk(verb, target, bytes, -1, -1)) {
      return null;
    }
    // the fields after the pseudo ones are back to back in [bytes]: one
    // copy, and `host` from `:authority` when there is none
    int base = first < f.count ? o[4 * first] : f.length;
    bool addHost = host < 0 && authority >= 0;
    int as = addHost ? o[4 * authority + 2] : 0;
    int ae = addHost ? o[4 * authority + 3] : 0;
    // RFC 9113 8.2.3: the cookie fields reach the app as one, joined with
    // "; ". They leave the offsets, and one joined field goes at the end.
    Uint8List? cookie = cookies > 1 ? _joinedCookie(f, first) : null;
    int count = f.count - first + (addHost ? 1 : 0);
    int size = f.length - base + (addHost ? 4 + ae - as : 0);
    if (cookie != null) {
      count += 1 - cookies;
      size += 6 + cookie.length;
    }
    // the head bytes, then the offsets (2 bytes each): one list
    Uint8List head = Uint8List(size + count * 8)
      ..setRange(0, f.length - base, bytes, base);
    int k = size;
    for (int i = first; i < f.count; i++) {
      if (cookie != null && _isCookie(bytes, o[4 * i], o[4 * i + 1])) continue;
      for (int j = 0; j < 4; j++) {
        k = _put16(head, k, o[4 * i + j] - base);
      }
    }
    if (addHost) {
      int at = f.length - base;
      head.setRange(at, at + 4, _hostName);
      head.setRange(at + 4, at + 4 + ae - as, bytes, as);
      k = _put16(head, k, at);
      k = _put16(head, k, at + 4);
      k = _put16(head, k, at + 4);
      k = _put16(head, k, at + 4 + ae - as);
    }
    if (cookie != null) {
      int at = f.length - base + (addHost ? 4 + ae - as : 0);
      head.setRange(at, at + 6, _cookieName);
      head.setRange(at + 6, at + 6 + cookie.length, cookie);
      k = _put16(head, k, at);
      k = _put16(head, k, at + 6);
      k = _put16(head, k, at + 6);
      _put16(head, k, at + 6 + cookie.length);
    }
    return _Head(verb, target, head, size, count, plain, length, form);
  }

  static bool _isCookie(Uint8List b, int ns, int ne) =>
      HttpSyntax.bytesExact(b, ns, ne, 'cookie');

  /// the values of the cookie fields of [f] from [first], joined with "; "
  static Uint8List _joinedCookie(HpackFields f, int first) {
    Uint8List b = f.bytes;
    Uint16List o = f.offsets;
    BytesBuilder out = BytesBuilder(copy: false);
    for (int i = first; i < f.count; i++) {
      if (!_isCookie(b, o[4 * i], o[4 * i + 1])) continue;
      if (out.isNotEmpty) out.add(_cookieJoin);
      out.add(Uint8List.sublistView(b, o[4 * i + 2], o[4 * i + 3]));
    }
    return out.takeBytes();
  }

  /// a field value b[at, end): no control byte but tab, no white space
  /// at either end
  static bool _fieldValue(Uint8List b, int at, int end) {
    if (end == at) return true;
    int first = b[at];
    int last = b[end - 1];
    if (first == 32 || first == 9 || last == 32 || last == 9) return false;
    return HttpSyntax.cleanValue(b, HttpSyntax.dataOf(b), at, end);
  }

  // ---- errors and limits ----

  /// Takes [cost] reset tokens. Like dox_http_native: the first time the
  /// bucket is empty the connection drains (GOAWAY NO_ERROR), so the open
  /// streams (other users behind a proxy) still get their answers and new
  /// ones are refused. The bucket gets one more burst for the frames in
  /// flight. Empty again: ENHANCE_YOUR_CALM, and false.
  bool _spend(double cost) {
    if (_bucket.take(server.now, cost)) return true;
    if (_calm) {
      _fail(_enhanceYourCalm);
      return false;
    }
    _calm = true;
    _bucket.refill(cost);
    goAway();
    return true;
  }

  /// A stream error: RST_STREAM, and the stream is gone.
  void _streamError(int id, int code) {
    if (!_spend(1)) return;
    H2Stream? s = _streams[id];
    if (s != null) {
      _close(s, HttpException('HTTP/2 stream error $code', uri: uriOf(s.req)));
    }
    _rstOut(id, code);
  }

  void _rstOut(int id, int code) {
    _frameHead(4, _fRst, 0, id);
    _u32(code);
    _remember(id);
    server.markDirty(conn);
  }

  void _remember(int id) {
    if (_reset.length >= max(_resets, server.maxConcurrentStreams)) {
      _reset.remove(_reset.first);
    }
    _reset.add(id);
  }

  /// A connection error: GOAWAY, then the connection closes.
  void _fail(int code) {
    if (_dead) return;
    _dead = true;
    _goAwayOut(code);
    for (H2Stream s in List<H2Stream>.of(_streams.values)) {
      _close(s, HttpException('HTTP/2 connection error $code'));
    }
    conn.closeAfterSend();
  }

  void _goAwayOut(int code) {
    _frameHead(8, _fGoAway, 0, 0);
    _u32(_lastId);
    _u32(code);
    server.markDirty(conn);
  }

  /// The server stops: GOAWAY, open streams still get their answers.
  void goAway() {
    if (_goingAway || _dead) return;
    _goingAway = true;
    _goAwayId = _lastId;
    _goAwayOut(_noError);
    if (_streams.isEmpty) conn.closeAfterSend();
  }

  /// The connection is gone: every stream ends.
  void gone() {
    _dead = true;
    _block = null;
    _holdBlock(-_blockHeld);
    for (H2Stream s in List<H2Stream>.of(_streams.values)) {
      _close(s, HttpException('connection closed', uri: uriOf(s.req)));
    }
  }

  /// [s] ends with no more frames: the handler sees [error] on the body,
  /// and its answer goes nowhere.
  void _close(H2Stream s, HttpException error) {
    if (s._closed) return;
    s._closed = true;
    _unread -= s._held;
    s._held = 0;
    s._release();
    _streams.remove(s.id);
    _ready.remove(s);
    s._ended(error);
    if (_goingAway && _streams.isEmpty) conn.closeAfterSend();
    _giveConnWindow();
  }

  /// [s] is done both ways
  void _done(H2Stream s) {
    if (s._closed) return;
    s._closed = true;
    _unread -= s._held;
    s._held = 0;
    s._release();
    _streams.remove(s.id);
    if (_goingAway && _streams.isEmpty) conn.closeAfterSend();
    _giveConnWindow();
  }

  /// Like dox_http_native: [n] more body bytes for [s] would pass
  /// [_connWindow] of unread bodies. Resets the streams that hold the most
  /// (ties: the oldest) until they fit, with ENHANCE_YOUR_CALM (gRPC maps
  /// it to RESOURCE_EXHAUSTED). So one user of a proxy connection that
  /// pins the cap with slow handlers loses its own streams, not the next
  /// user's. No reset token: the client broke no rule. False when [s]
  /// itself was reset.
  bool _evict(H2Stream s, int n) {
    while (_unread + n > _connWindow) {
      H2Stream? victim;
      int most = 0;
      for (H2Stream o in _streams.values) {
        int owed = o._held;
        if (owed > most || owed == most && victim != null && o.id < victim.id) {
          if (owed == 0) continue;
          most = owed;
          victim = o;
        }
      }
      if (victim == null) break;
      _close(
        victim,
        HttpException('too many unread body bytes', uri: uriOf(victim.req)),
      );
      _rstOut(victim.id, _enhanceYourCalm);
      if (identical(victim, s)) return false;
    }
    return true;
  }

  /// Gives back the connection window at once, so an unread body only
  /// holds its own stream. The unread bodies stay under [_connWindow]
  /// (see [_evict]). In steps of 1 MiB or more.
  void _giveConnWindow() {
    if (_dead) return;
    int give = _recvUsed;
    if (give < _connWindow ~/ 16) return;
    _windowUpdate(0, give);
    _recvUsed -= give;
    server.markDirty(conn);
  }

  /// The connection does not read (its out buffer is full): the body
  /// clocks of the streams wait.
  void readPaused(int now) {
    for (H2Stream s in _streams.values) {
      if (s._remoteDone) continue;
      s._bodyActive = now;
      s._rateAt = now;
    }
  }

  /// Checks the body timeout of the streams, once a second.
  void sweep(int now) {
    for (H2Stream s in List<H2Stream>.of(_streams.values)) {
      if (!s._remoteDone) {
        if (now - s._bodyActive > server.bodyMs) {
          s._timeout();
        } else if (s._tooSlow(now)) {
          s._failBody(HttpStatus.requestTimeout, 'body too slow');
        }
      } else if (s._unsentBody > 0 &&
          (s._sendWindow <= 0 || _sendWindow <= 0) &&
          now - s._bodyActive > server.idleMs) {
        // the client gives no window: the answer can not go on, and the
        // stream would hold the connection open forever
        s._sendStalled();
      }
    }
  }

  // ---- frames out ----

  void _frameHead(int len, int type, int flags, int id) {
    conn._ensureOut(9 + len);
    Uint8List o = conn._out;
    int at = conn._outEnd;
    o[at] = len >> 16;
    o[at + 1] = len >> 8 & 0xff;
    o[at + 2] = len & 0xff;
    o[at + 3] = type;
    o[at + 4] = flags;
    o[at + 5] = id >> 24 & 0x7f;
    o[at + 6] = id >> 16 & 0xff;
    o[at + 7] = id >> 8 & 0xff;
    o[at + 8] = id & 0xff;
    conn._outEnd = at + 9;
  }

  void _u32(int v) {
    Uint8List o = conn._out;
    int at = conn._outEnd;
    o[at] = v >> 24 & 0xff;
    o[at + 1] = v >> 16 & 0xff;
    o[at + 2] = v >> 8 & 0xff;
    o[at + 3] = v & 0xff;
    conn._outEnd = at + 4;
  }

  void _setting(int key, int value) {
    Uint8List o = conn._out;
    int at = conn._outEnd;
    o[at] = key >> 8;
    o[at + 1] = key & 0xff;
    conn._outEnd = at + 2;
    _u32(value);
  }

  void _windowUpdate(int id, int inc) {
    _frameHead(4, _fWindow, 0, id);
    _u32(inc);
  }

  /// header block scratch, grown as needed
  static Uint8List _scratch = Uint8List(4096);

  static void _room(int at, int n) {
    if (at + n <= _scratch.length) return;
    int size = _scratch.length * 2;
    while (size < at + n) {
      size *= 2;
    }
    _scratch = Uint8List(size)..setRange(0, at, _scratch);
  }

  /// HEADERS (and CONTINUATIONs) of a block in _scratch[0, len)
  void _headerFrames(int id, int len, bool end) {
    int at = 0;
    bool first = true;
    while (true) {
      int n = len - at < _peerFrame ? len - at : _peerFrame;
      bool last = at + n == len;
      _frameHead(
        n,
        first ? _fHeaders : _fContinuation,
        (last ? _endHeaders : 0) | (first && end ? _endStream : 0),
        id,
      );
      conn._out.setRange(conn._outEnd, conn._outEnd + n, _scratch, at);
      conn._outEnd += n;
      at += n;
      first = false;
      if (last) break;
    }
    server.markDirty(conn);
  }

  /// the trailers as the last HEADERS, with END_STREAM
  void _trailerFrames(int id, DoxHttpHeaders trailers) {
    int at = _table.start(_scratch, 0);
    Map<String, List<String>> lines = trailers.lines;
    if (trailers.shared) {
      // the same trailers on every answer (the OK status of gRPC)
      _headerFrames(id, _sharedLines(at, lines, _trailerLines), true);
      return;
    }
    for (String name in lines.keys) {
      if (_connectionSpecific(name)) continue;
      for (String value in lines[name]!) {
        at = _field(at, name, value);
      }
    }
    _headerFrames(id, at, true);
  }

  /// An answer with no handler: [status] and no body.
  void _answerNow(int id, int status) {
    int at = HpackEncoder.writeStatus(
      _scratch,
      _table.start(_scratch, 0),
      status,
    );
    _headerFrames(id, at, true);
    _remember(id);
    server.markDirty(conn);
  }

  /// The head of [res] as one header block in _scratch: the length of it.
  int _encodeHead(DoxHttpResponse res, int length) {
    // before the table changes: a throw after an insert would leave the
    // client with a table that is not ours
    List<String>? cookies = res.hasCookies
        ? <String>[for (Cookie cookie in res.cookies) cookie.toString()]
        : null;
    int at = HpackEncoder.writeStatus(
      _scratch,
      _table.start(_scratch, 0),
      res.statusCode,
    );
    DoxHttpHeaders headers = res.headers;
    String? type = headers.type;
    if (type != null) {
      if (_type.holds(type, _table.generation)) {
        at = _type.copy(at);
      } else {
        int from = at;
        int generation = _table.generation;
        at = _tableField(at, 'content-type', type);
        _type.keep(type, generation, from, at, _table.generation);
      }
    }
    if (headers.shared) {
      at = _sharedLines(at, headers.lines, _defaults);
    } else {
      // a loop, not forEach: a closure that writes `at` makes a context
      // on every call, even when this branch does not run
      Map<String, List<String>> lines = headers.lines;
      for (String name in lines.keys) {
        if (_connectionSpecific(name)) continue;
        for (String value in lines[name]!) {
          at = _field(at, name, value);
        }
      }
    }
    if (headers.lines[HttpHeaders.dateHeader] == null) {
      Uint8List date = _dateField();
      _room(at, date.length);
      _scratch.setRange(at, at + date.length, date);
      at += date.length;
    }
    String? serverHeader = server.serverHeader;
    if (serverHeader != null) {
      if (_serverName.holds(serverHeader, _table.generation)) {
        at = _serverName.copy(at);
      } else {
        int from = at;
        int generation = _table.generation;
        at = _tableField(at, 'server', serverHeader);
        _serverName.keep(serverHeader, generation, from, at, _table.generation);
      }
    }
    if (cookies != null) {
      for (String cookie in cookies) {
        at = _field(at, 'set-cookie', cookie);
      }
    }
    if (length >= 0) {
      _room(at, 23);
      at = HpackEncoder.writeLength(_scratch, at, length);
    }
    return at;
  }

  /// [lines] that many answers share, through [_table], kept in [cache]
  int _sharedLines(int at, Map<String, List<String>> lines, _Encoded cache) {
    if (cache.holds(lines, _table.generation)) return cache.copy(at);
    int from = at;
    int generation = _table.generation;
    for (String name in lines.keys) {
      if (_connectionSpecific(name)) continue;
      for (String value in lines[name]!) {
        at = _tableField(at, name, value);
      }
    }
    cache.keep(lines, generation, from, at, _table.generation);
    return at;
  }

  /// [name]: [value] through [_table]: one byte once the client keeps it
  int _tableField(int at, String name, String value) {
    _room(at, HpackEncoder.fieldBound(name, value));
    return _table.writeField(_scratch, at, name, value);
  }

  int _field(int at, String name, String value) {
    _room(at, HpackEncoder.fieldBound(name, value));
    return HpackEncoder.writeField(_scratch, at, name, value);
  }

  static bool _connectionSpecific(String name) =>
      name == 'connection' ||
      name == 'transfer-encoding' ||
      name == 'keep-alive' ||
      name == 'upgrade' ||
      name == 'proxy-connection';

  String? _dateOf;
  Uint8List _date = Uint8List(0);

  Uint8List _dateField() {
    String d = server.dateHeader;
    if (!identical(d, _dateOf)) {
      _dateOf = d;
      _date = Uint8List(HpackEncoder.fieldBound('date', d));
      _date = Uint8List.sublistView(
        _date,
        0,
        HpackEncoder.writeField(_date, 0, 'date', d),
      );
    }
    return _date;
  }

  /// [s] has DATA to send: it gets a turn
  void _wake(H2Stream s) {
    if (s._inTurn || s._closed) return;
    s._inTurn = true;
    _ready.add(s);
  }

  /// Adds DATA frames of the streams in turn, under the windows, while
  /// the out buffer holds less than [_hold] bytes. With [later] the send
  /// waits for the end of the event loop turn (see
  /// DoxHttpServer.markDirtyLater).
  void _pump({bool later = false}) {
    while (_ready.isNotEmpty && conn.unsent < _hold && !conn.destroyed) {
      H2Stream s = _ready.removeFirst();
      s._inTurn = false;
      if (s._closed) continue;
      int left = s._unsentBody;
      int n = left;
      if (n > s._sendWindow) n = s._sendWindow;
      if (n > _sendWindow) n = _sendWindow;
      if (n > _peerFrame) n = _peerFrame;
      if (n <= 0 && left > 0) {
        // blocked by a window: a WINDOW_UPDATE wakes it again
        if (_sendWindow <= 0) {
          _ready.addFirst(s);
          s._inTurn = true;
          break;
        }
        continue;
      }
      bool end = s._endQueued && n == left;
      DoxHttpHeaders? trailers = end ? s._trailers : null;
      // with trailers END_STREAM goes on them, not on the DATA
      if (trailers == null || n > 0) {
        _frameHead(n, _fData, end && trailers == null ? _endStream : 0, s.id);
      }
      s._writeBody(n);
      // the body is done: its clock now times the answer's progress
      if (n > 0 && s._remoteDone) s._bodyActive = server.now;
      s._sendWindow -= n;
      _sendWindow -= n;
      if (end) {
        if (trailers != null) _trailerFrames(s.id, trailers);
        s._sentEnd();
      } else if (s._hasData) {
        _wake(s);
      }
    }
    // nothing to send (all blocked by windows): no flush, else the flush
    // calls drained() and this again, a microtask loop
    if (conn.unsent <= 0) return;
    // Parts of one turn go out together; a full buffer goes out at once,
    // else many streams pile up tens of MB and the server idles. Cost: a
    // lone part under heavy stream load waits for the turn end (~0.5 ms).
    if (later && conn.unsent < _hold) {
      server.markDirtyLater(conn);
    } else {
      server.markDirty(conn);
    }
  }

  /// For the connection: the out buffer was sent
  void drained() {
    if (_ready.isNotEmpty) _pump();
  }
}

/// A checked request head. It holds no state of one request: the head
/// bytes are shared, request headers can not change.
final class _Head {
  final String method;
  final String target;
  final Uint8List packed;
  final int size;
  final int count;
  final int plain;

  /// content-length, or -1
  final int length;

  /// multipart/form-data: its own body limit
  final bool form;

  _Head(
    this.method,
    this.target,
    this.packed,
    this.size,
    this.count,
    this.plain,
    this.length,
    this.form,
  );

  DoxHttpRequest request(H2Stream stream) => DoxHttpRequest(
    stream,
    method,
    target,
    DoxHttpHeaders.packed(packed, size, count, http10: false, persistent: true),
    '2.0',
    plain: plain,
  );
}

/// Encoded fields of [H2Session._scratch], for the next answer with the
/// same fields ([of]) on the same table.
final class _Encoded {
  Object? of;
  int generation = -1;
  Uint8List bytes = Uint8List(0);

  bool holds(Object fields, int generation) =>
      generation == this.generation &&
      (identical(fields, of) || fields is String && fields == of);

  /// copies the bytes to _scratch[at]: the new end
  int copy(int at) {
    H2Session._room(at, bytes.length);
    H2Session._scratch.setRange(at, at + bytes.length, bytes);
    return at + bytes.length;
  }

  /// Keeps _scratch[from, to) for [fields]. Not when the encode changed the
  /// table ([before] is not [after]): the next encode gives other bytes.
  void keep(Object fields, int before, int from, int to, int after) {
    if (before != after) return;
    of = fields;
    generation = after;
    bytes = Uint8List.fromList(
      Uint8List.sublistView(H2Session._scratch, from, to),
    );
  }
}

/// A token bucket for resets (see dox_http_native `http2ResetBurst`).
final class _Bucket {
  _Bucket(int burst, int rate, int now)
    : _burst = burst.toDouble(),
      _rate = rate.toDouble(),
      _tokens = burst.toDouble(),
      _at = now;

  final double _burst;
  final double _rate;

  double get burst => _burst;
  double _tokens;
  int _at;

  bool take(int now, double cost) {
    _tokens += (now - _at) * _rate / 1000;
    if (_tokens > _burst) _tokens = _burst;
    _at = now;
    if (_tokens < cost) return false;
    _tokens -= cost;
    return true;
  }

  /// one more burst, less [cost]
  void refill(double cost) {
    _tokens = max(_burst - cost, 0);
  }

  void give(double n) {
    _tokens += n;
    if (_tokens > _burst) _tokens = _burst;
  }
}

/// One stream of an [H2Session]: the [Exchange] of its request.
final Uint8List _hostName = Uint8List.fromList('host'.codeUnits);
final Uint8List _cookieName = Uint8List.fromList('cookie'.codeUnits);
final Uint8List _cookieJoin = Uint8List.fromList('; '.codeUnits);

/// the body of a request with no body (shared: a Uint8List(0) is immutable)
final Uint8List _emptyBody = Uint8List(0);

final class H2Stream with BodyHolder implements Exchange {
  H2Stream._(this.session, this.id) : _sendWindow = session._peerWindow;

  final H2Session session;
  final int id;
  DoxHttpRequest? req;

  Connection get _conn => session.conn;

  @override
  DoxHttpServer get server => session.server;

  @override
  InternetAddress get remoteAddress => _conn.remoteAddress;
  @override
  int get remotePort => _conn.remotePort;
  @override
  int get localPort => _conn.localPort;
  @override
  bool get socketClosed => _conn.destroyed;

  bool _closed = false;
  bool _inTurn = false;

  // the request body
  bool _remoteDone = false;
  bool _dispatched = false;
  int _length = -1;
  int _limit = 0;
  int _received = 0;
  int _recvWindow = _streamWindow;
  int _bodyActive = 0;
  BytesBuilder? _whole;

  /// gRPC: a stream that may wait for its next message, no `minBodyRate`
  bool _grpc = false;

  /// ms of the body so far while the client could send (see [_tooSlow])
  int _rateMs = 0;
  int _rateAt = 0;

  /// streamed body bytes given to the request, and given back as window
  int _delivered = 0;
  int _credited = 0;

  /// streamed body bytes the handler took, no longer in [_charged]
  int _untaken = 0;

  /// body bytes of this stream in [H2Session._unread]: came in, and the
  /// handler did not take them yet
  int _held = 0;

  /// body bytes of this stream in [DoxHttpServer.buffered], until the
  /// handler takes them or the stream ends
  int _charged = 0;

  /// The app keeps body bytes it took (eg. dox_core reads a JSON body
  /// whole): they count until the stream ends.
  @override
  bool keepBody(int n) {
    if (_closed) return false;
    _charge(n);
    return !server.fullOfRequests || server.makeRoom(this, requestsOnly: true);
  }

  /// [n] more body bytes held for this stream
  void _charge(int n) {
    if (n <= 0) return;
    if (_charged == 0) server.addHolder(this);
    _charged += n;
    server.hold(n);
  }

  @override
  int get heldBody => _charged;

  /// [server.now] when the handler last gave window back: the client can
  /// send again from then
  int _readAgainAt = 0;

  /// A gRPC stream may be quiet for long by design, and while the server
  /// does not read (no window: the handler takes slowly; or a full out
  /// buffer) the client can not send: then the body is not stalled.
  @override
  bool get bodyStalled =>
      !_remoteDone &&
      !_closed &&
      !_grpc &&
      _recvWindow > 0 &&
      _conn._wantRead() &&
      server.bodyStalled(
        _bodyActive > _readAgainAt ? _bodyActive : _readAgainAt,
        _rateMs,
        _received,
      );

  /// the server needs room: this body fails with 503 (see
  /// [DoxHttpServer.makeRoom])
  @override
  void dropBody() => _failBody(HttpStatus.serviceUnavailable, 'server busy');

  /// the handler took [n] body bytes: the server no longer holds them
  void _untake(int n) {
    int taken = n < _charged ? n : _charged;
    _charged -= taken;
    session.server.hold(-taken);
    if (_charged == 0) session.server.removeHolder(this);
  }

  void _release() {
    if (_charged == 0) return;
    session.server.hold(-_charged);
    _charged = 0;
    session.server.removeHolder(this);
  }

  // the answer
  int _sendWindow;
  bool _endQueued = false;

  /// sent after the body, with END_STREAM (see DoxHttpResponse.trailers)
  DoxHttpHeaders? _trailers;

  /// the body part that goes out first; the others wait in [_more] (a
  /// queue only for a body in parts: most answers are one)
  Uint8List? _part;
  ListQueue<Uint8List>? _more;
  int _partAt = 0;
  int _queued = 0;

  /// the pool buffer under [_part], back to the pool when it is sent
  Uint8List? _pooled;

  /// [n] answer bytes more (or fewer) wait in [_queued]. Only bytes
  /// [sent] as DATA show that the client takes its answers: bytes of a
  /// stream that ends (eg. a reset) go, but do not count as sent, else a
  /// client that resets a stream now and then would never be stuck.
  void _countQueued(int n, {bool sent = false}) {
    server.hold(n);
    server.holdAnswers(n);
    H2Session s = session;
    if (sent) {
      s._dataAt = server.now;
      s._dataOut -= n;
    } else if (s.queued == 0) {
      s._dataAt = s._queuedFrom = server.now;
      s._dataOut = 0;
    }
    s.queued += n;
  }

  void _givePooled() {
    Uint8List? b = _pooled;
    if (b == null) return;
    _pooled = null;
    // its bytes count as [_queued]: the pool must not count them again
    server.hold(b.length);
    server.giveBuffer(b);
  }

  Completer<void>? _roomWait;

  // a file answer
  int _fileFd = -1;
  int _filePos = 0;
  int _fileLeft = 0;
  String _filePath = '';
  Completer<void>? _fileSent;

  void _open(DoxHttpRequest request, bool end) {
    req = request;
    session._streams[id] = this;
    _bodyActive = server.now;
    _rateAt = server.now;
    if (end) {
      _remoteDone = true;
      request.fullBody = _emptyBody;
      return _dispatch();
    }
    if (_length > _limit) {
      _remoteDone = true;
      return _refuseBody(HttpStatus.requestEntityTooLarge);
    }
    String? type = request.headers.value(HttpHeaders.contentTypeHeader);
    bool grpc = type != null && type.startsWith('application/grpc');
    _grpc = grpc;
    if (_length > _wholeBody) {
      // a big body streams to the handler
      _dispatch();
    } else {
      _whole = BytesBuilder();
      // A gRPC call waits only for the end of this read: a unary call
      // that came whole (HEADERS and its DATA in one read) gets its body
      // at once. Else it streams: a client stream may wait for an answer
      // before it sends more.
      if (grpc) session._waiting.add(this);
    }
  }

  /// a gRPC call whose body did not end in its first read: it streams
  void _streamNow() {
    BytesBuilder whole = _whole!;
    _whole = null;
    _dispatch();
    if (whole.isNotEmpty) _deliver(whole.takeBytes());
  }

  void _dispatch() {
    _dispatched = true;
    server.dispatch(req!);
  }

  /// DATA of the request: b[p, e), the last one when [end]
  void _body(Uint8List b, int p, int e, bool end) {
    _bodyActive = server.now;
    int n = e - p;
    _received += n;
    if (_received > _limit) {
      _remoteDone = true;
      return _refuseBody(HttpStatus.requestEntityTooLarge);
    }
    if (_length >= 0 && (_received > _length || end && _received != _length)) {
      return session._streamError(id, _protocolError);
    }
    if (end) _remoteDone = true;
    DoxHttpRequest r = req!;
    if (!_dispatched) {
      BytesBuilder whole = _whole!;
      if (n > 0) whole.add(Uint8List.fromList(Uint8List.sublistView(b, p, e)));
      if (end) {
        _whole = null;
        r.fullBody = whole.takeBytes();
        // the handler gets the whole body at once: nothing is held
        session._unread -= _held;
        _held = 0;
        _dispatch();
      } else if (whole.length > _wholeBody) {
        // no length and bigger than a small body: it streams
        _whole = null;
        _dispatch();
        _deliver(whole.takeBytes());
      }
      // a small body needs no window back: it is under the stream window
      return;
    }
    if (n > 0) _deliver(Uint8List.fromList(Uint8List.sublistView(b, p, e)));
    if (end) r.bodyEnd();
    if (_remoteDone && _endQueued && !_hasData) session._done(this);
  }

  void _deliver(Uint8List part) {
    _delivered += part.length;
    req!.bodyPart(part);
  }

  /// the body is over the limit: 413 before the handler runs, else the
  /// body stream fails
  void _refuseBody(int status) => _failBody(status, 'body over the limit');

  void _timeout() => _failBody(HttpStatus.requestTimeout, 'body timeout');

  /// The body came slower than `minBodyRate` on average, once the grace
  /// time is over. Only the time while the client could send counts: no
  /// stream window (the handler does not take the body) or a full out
  /// buffer is not the client's fault. gRPC streams are not checked.
  bool _tooSlow(int now) {
    int rate = server.minBodyRate;
    if (rate <= 0 || _grpc) return false;
    if (_recvWindow > 0 && _conn._wantRead()) _rateMs += now - _rateAt;
    _rateAt = now;
    return _rateMs > server.minBodyGraceMs && _received * 1000 < rate * _rateMs;
  }

  /// The body failed. Like HTTP/1.1 and dox_http_native: while the head
  /// of the answer is not out, the server answers [status] itself and a
  /// later answer of the handler is dropped. Else the stream is reset.
  void _failBody(int status, String why) {
    DoxHttpRequest r = req!;
    DoxHttpResponse res = r.response;
    bool answer = !_dispatched || !res.headSent && !res.isClosed;
    session._close(this, HttpException(why, uri: uriOf(r)));
    if (!answer) return session._rstOut(id, _cancel);
    session._answerNow(id, status);
    session._rstOut(id, _noError);
  }

  /// no window for the answer for [DoxHttpServer.idleTimeout]
  void _sendStalled() {
    session._close(this, HttpException('send stalled', uri: uriOf(req)));
    session._rstOut(id, _cancel);
  }

  /// the stream is gone: the body fails and the answer goes nowhere
  void _ended(HttpException error) {
    DoxHttpRequest? r = req;
    if (r != null) {
      r.bodyEnd(error);
      r.response.markGone();
    }
    _part = null;
    _givePooled();
    _more?.clear();
    _countQueued(-_queued);
    _queued = 0;
    if (_fileFd >= 0) {
      c.close(_fileFd);
      _fileFd = -1;
    }
    Completer<void>? sent = _fileSent;
    _fileSent = null;
    sent?.completeError(
      const HttpException('The client is gone before the file was sent'),
    );
    _wakeRoom();
  }

  @override
  void sendContinue() {}

  @override
  void bodyTaken() {
    DoxHttpRequest? r = req;
    if (r == null || _closed) return;
    // the handler took these bytes: the server holds them no more, even
    // when the window waits for more (below)
    int took = _delivered - r.waitingBytes - _untaken;
    if (took > 0) {
      _untaken += took;
      _untake(took);
    }
    int credit = _delivered - r.waitingBytes - _credited;
    if (credit <= 0) return;
    if (_remoteDone) {
      // the body is whole: no window to give, but the bytes are not held
      _credited += credit;
      _held -= credit;
      session._unread -= credit;
      return;
    }
    if (credit < 16 * 1024) return;
    _credited += credit;
    // `now` can be a second old on a quiet server: read the clock
    _readAgainAt = server.clockMs;
    _held -= credit;
    _recvWindow += credit;
    session._unread -= credit;
    session._windowUpdate(id, credit);
    server.markDirty(_conn);
    session._giveConnWindow();
  }

  bool _owns(DoxHttpResponse res) => !_closed && identical(req, res.request);

  // ---- the answer ----

  static bool _noBody(int status) =>
      (status >= 100 && status < 200) || status == 204 || status == 304;

  void _head(DoxHttpResponse res, int length, bool end) {
    int n = session._encodeHead(res, length);
    session._headerFrames(id, n, end);
    res.headers.sent = true;
    if (_remoteDone) _bodyActive = server.now;
  }

  @override
  void finish(DoxHttpResponse res) {
    if (!_owns(res)) return;
    Uint8List body = res.takeBody();
    int status = res.statusCode;
    bool noBody = _noBody(status);
    bool head = res.request.method == 'HEAD';
    if (server.autoCompress &&
        !res.noGzip &&
        body.length > 256 &&
        !noBody &&
        Connection._gzip(res.request, res)) {
      // the gzip buffer is reused: the frames go out later
      body = Uint8List.fromList(Gzip.compress(body, server.compressLevel));
    }
    int length = body.length;
    if (head && length == 0 && res.headers.contentLength > 0) {
      length = res.headers.contentLength;
    }
    bool empty = noBody || head || body.isEmpty;
    DoxHttpHeaders? trailers = noBody || head ? null : res.trailersOrNull;
    _trailers = trailers;
    _head(res, noBody ? -1 : length, empty && trailers == null);
    if (empty) {
      if (trailers != null) session._trailerFrames(id, trailers);
      return _sentEnd();
    }
    if (body.isNotEmpty) session._bucket.give(0.5);
    _queue(body);
    _endQueued = true;
    session._wake(this);
    session._pump();
    // What did not go out now goes later: [body] may be a buffer the
    // handler reuses for its next answer (dox writes JSON so), so keep a
    // copy of the rest. Most answers went out whole: no copy.
    if (identical(_part, body)) {
      int rest = body.length - _partAt;
      // a big rest goes in a pooled buffer: a new one each answer costs
      // page faults (1 MB answers: 15% of the CPU)
      Uint8List copy = rest > DoxHttpServer.outSize
          ? (_pooled = server.grownBuffer(0, rest))
          : Uint8List(rest);
      // [_queued] counts these bytes already (see [_givePooled])
      if (identical(copy, _pooled)) server.hold(-copy.length);
      copy.setRange(0, rest, body, _partAt);
      _part = Uint8List.sublistView(copy, 0, rest);
      _partAt = 0;
    }
  }

  @override
  void startStream(DoxHttpResponse res, Uint8List first) {
    if (!_owns(res)) return;
    bool noBody = _noBody(res.statusCode) || res.request.method == 'HEAD';
    int length = res.headers.contentLength;
    _head(res, noBody ? -1 : length, false);
    if (noBody) _endQueued = true;
    streamPart(res, first);
  }

  @override
  void streamPart(DoxHttpResponse res, List<int> data) {
    if (!_owns(res) || data.isEmpty || _endQueued) return;
    _queue(Uint8List.fromList(data));
    session._wake(this);
    session._pump(later: true);
  }

  @override
  void endStream(DoxHttpResponse res, {required bool ok}) {
    if (!_owns(res)) return;
    if (!ok) {
      // the client must see that the body is not whole
      session._close(this, HttpException('answer cut', uri: uriOf(req)));
      session._rstOut(id, _internalError);
      return;
    }
    _trailers = res.trailersOrNull;
    _endQueued = true;
    session._wake(this);
    session._pump();
  }

  void _queue(Uint8List part) {
    if (_part == null) {
      _part = part;
    } else {
      (_more ??= ListQueue<Uint8List>()).add(part);
    }
    _queued += part.length;
    // the answer bytes that wait (eg. for window) count in the budget
    _countQueued(part.length);
  }

  bool get _hasData => _unsentBody > 0 || (_endQueued && !_closed);

  int get _unsentBody => _fileFd >= 0 ? _fileLeft : _queued;

  /// Writes [n] body bytes after a DATA head.
  void _writeBody(int n) {
    Connection conn = _conn;
    if (_fileFd >= 0) {
      Uint8List view = Uint8List.sublistView(
        conn._out,
        conn._outEnd,
        conn._outEnd + n,
      );
      int got = c.pread(_fileFd, view, n, _filePos);
      if (got != n) {
        // the file got shorter: cut the answer
        got = got < 0 ? 0 : got;
        view.fillRange(got, n, 0);
        conn._outEnd += n;
        _fileDone(FileSystemException('The file could not be sent', _filePath));
        session._close(this, HttpException('file cut', uri: uriOf(req)));
        session._rstOut(id, _internalError);
        return;
      }
      conn._outEnd += n;
      _filePos += n;
      _fileLeft -= n;
      return;
    }
    while (n > 0) {
      Uint8List part = _part!;
      int take = part.length - _partAt;
      if (take > n) take = n;
      conn._out.setRange(conn._outEnd, conn._outEnd + take, part, _partAt);
      conn._outEnd += take;
      _partAt += take;
      _queued -= take;
      _countQueued(-take, sent: true);
      n -= take;
      if (_partAt == part.length) {
        _givePooled();
        ListQueue<Uint8List>? more = _more;
        _part = more != null && more.isNotEmpty ? more.removeFirst() : null;
        _partAt = 0;
      }
    }
    _wakeRoom();
  }

  /// our END_STREAM is out
  void _sentEnd() {
    if (_fileFd >= 0 || _fileSent != null) _fileDone(null);
    req?.response.headers.sent = true;
    if (!_remoteDone) {
      // the answer is whole before the body: stop the client (RFC 9113
      // 8.1), the handler sees the body cut
      session._close(
        this,
        HttpException('answer sent before the body was read', uri: uriOf(req)),
      );
      session._rstOut(id, _noError);
      return;
    }
    session._done(this);
    _wakeRoom();
  }

  @override
  int get unsent => _queued;

  @override
  Future<void> room() {
    if (_closed || _queued <= DoxHttpResponse.window) {
      return Future<void>.value();
    }
    return (_roomWait ??= Completer<void>()).future;
  }

  void _wakeRoom() {
    Completer<void>? wait = _roomWait;
    if (wait != null && (_closed || _queued <= DoxHttpResponse.window)) {
      _roomWait = null;
      wait.complete();
    }
  }

  // ---- a file answer ----

  @override
  bool gzipFile(DoxHttpResponse res) =>
      Connection._gzipWanted(res.request, res);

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
    bool noBody = _noBody(res.statusCode);
    bool empty = noBody || res.request.method == 'HEAD' || length == 0;
    _fileSent = sent;
    _head(res, noBody ? -1 : length, empty);
    if (empty) {
      c.close(fd);
      return _sentEnd();
    }
    session._bucket.give(0.5);
    _fileFd = fd;
    _filePath = path;
    _filePos = start;
    _fileLeft = length;
    _endQueued = true;
    session._wake(this);
    session._pump();
  }

  void _fileDone(Object? error) {
    if (_fileFd >= 0) c.close(_fileFd);
    _fileFd = -1;
    _fileLeft = 0;
    Completer<void>? sent = _fileSent;
    _fileSent = null;
    if (sent == null) return;
    if (error == null) {
      sent.complete();
    } else {
      sent.completeError(error);
    }
  }
}
