import 'dart:collection';
import 'dart:typed_data';

import 'package:dox_io/hpack.dart';

import '../answer.dart';

// HTTP/2 (RFC 9113) for the client. One [H2] has the state of one connection.
// It has no socket: [H2.recv] takes the bytes of the server, [H2.out] gets the
// bytes for the server, and an [H2Listener] hears what came.
//
// - A stream is one request. [H2.open] starts it, [H2.send] gives more of its
//   body.
// - Answers: the server may send [h2Window] bytes of a stream.
//   [H2.release] gives it room for more. The room of the whole connection is
//   given back when the bytes come, so one slow stream does not stop the
//   others.
// - Requests: [H2.flush] frames only the bytes that the windows of the server
//   permit.
// - The server can not push (SETTINGS_ENABLE_PUSH is 0).

/// Bytes of one answer body that the server may send before [H2.release].
const int h2Window = 256 * 1024;

/// The error codes of the protocol that are in use here.
const int h2Cancel = 8;
const int _protocolError = 1;
const int _flowControlError = 3;
const int _frameSizeError = 6;
const int _refusedStream = 7;
const int _compressionError = 9;
const int _enhanceYourCalm = 11;

/// The frame types.
const int _data = 0;
const int _headers = 1;
const int _priority = 2;
const int _rstStream = 3;
const int _settings = 4;
const int _pushPromise = 5;
const int _ping = 6;
const int _goaway = 7;
const int _windowUpdate = 8;
const int _continuation = 9;

/// The flags.
const int _endStream = 0x1;
const int _ack = 0x1;
const int _endHeaders = 0x4;
const int _padded = 0x8;
const int _hasPriority = 0x20;

/// The window of all streams of the connection together.
const int _connWindow = 16 << 20;

/// SETTINGS_HEADER_TABLE_SIZE when the peer says none
const int _defaultTable = 4096;

/// The window of a connection and of a stream before a SETTINGS frame.
const int _defaultWindow = 65535;
const int _maxWindow = 0x7fffffff;

/// The biggest frame that it takes and sends (the default of HTTP/2).
const int _frameMax = 16384;

/// No more of the request bodies is framed while this many bytes wait.
const int _outHigh = 256 * 1024;

/// A server that makes the client answer (PING, SETTINGS) and does not read:
/// the connection closes when more than this waits.
const int _repliesMax = 4 << 20;

/// No stream gets this number or a higher one (the highest is 2^31 - 1).
const int _lastStream = 0x7ffffff0;

/// Most open streams before the SETTINGS frame of the server came.
const int _earlyStreams = 100;

/// Most bytes of one header block, and most CONTINUATION frames of it.
const int _blockMax = 2 * maxHead;
const int _continuationsMax = 1000;

/// Most DATA frames one after the other with no byte and no end.
const int _emptyMax = 1000;

/// A stream gets this many frames, then the next one has its turn.
const int _turnFrames = 4;

final Uint8List _none = Uint8List(0);

/// The part of a request that [H2] works with.
mixin H2Stream {
  /// its number, 0 before [H2.open]
  int id = 0;
  bool isOpen = false;

  /// bytes that the server still takes, and that it may still send
  int _sendWindow = 0;
  int _recvWindow = h2Window;

  /// bytes that are used, and not given back to the server as room yet
  int _unacked = 0;

  /// The request body that is not in frames yet: body[_at, _to).
  Uint8List _body = _none;
  int _at = 0;
  int _to = 0;

  /// the caller gave the whole body, or stopped it
  bool _whole = false;
  bool _aborted = false;

  /// END_STREAM went out
  bool _sentEnd = false;

  /// it is in [H2._sendq] or in [H2._stalled]
  bool _queued = false;

  /// bytes of the body in frames
  int _wrote = 0;

  bool _gotHead = false;

  /// An answer to HEAD, or with a status that has no body: its length says
  /// nothing about the stream.
  bool _bodiless = false;

  /// `content-length` of the answer, or -1, and the bytes that came
  int _length = -1;
  int _got = 0;
}

/// Hears what the server sent. A call can run code of the user, so it can
/// change the streams or call [H2.kill].
abstract interface class H2Listener {
  /// The head of the answer. [lines]: `name:value\n`. [coding] is that of
  /// [AnswerHead], [length] the `content-length` or -1, and 0 when the answer
  /// ends with its head.
  void onHead(H2Stream s, int status, Uint8List lines, int coding, int length);

  /// The bytes b[from, to) of the answer body. They are gone after the call.
  /// [last]: [onEnd] comes next.
  void onData(H2Stream s, Uint8List b, int from, int to, bool last);

  /// The answer is whole. The stream is closed.
  void onEnd(H2Stream s);

  /// The stream failed and is closed: a bad answer ([bad]), or the server
  /// stopped it. [unused]: the server did not work on the request, so it is
  /// safe to send it again.
  void onReset(H2Stream s, {required bool bad, required bool unused});

  /// [total] bytes of the request body are in frames.
  void onWrote(H2Stream s, int total);
}

final class H2 {
  H2(this._listener) {
    _room(24 + 9 + 18 + 13);
    out.setAll(0, 'PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'.codeUnits);
    outEnd = 24;
    _head(18, _settings, 0, 0);
    // ENABLE_PUSH, INITIAL_WINDOW_SIZE, MAX_HEADER_LIST_SIZE
    for (List<int> setting in const <List<int>>[
      <int>[2, 0],
      <int>[4, h2Window],
      <int>[6, maxHead],
    ]) {
      out[outEnd] = 0;
      out[outEnd + 1] = setting[0];
      outEnd += 2;
      _put32(setting[1]);
    }
    _frame32(_windowUpdate, 0, _connWindow - _defaultWindow);
  }

  final H2Listener _listener;

  /// The bytes for the server: out[outAt, outEnd). See [wrote].
  Uint8List out = Uint8List(1024);
  int outAt = 0;
  int outEnd = 0;

  /// the open streams, the oldest first
  final Map<int, H2Stream> streams = <int, H2Stream>{};

  /// streams with body bytes to frame, and those that wait for a window
  final Queue<H2Stream> _sendq = Queue<H2Stream>();
  List<H2Stream> _stalled = <H2Stream>[];
  int _nextId = 1;
  final HpackDecoder _hpack = HpackDecoder();

  bool _gotSettings = false;

  /// The server keeps a smaller header table than the default. The requests
  /// use none, but the next header block must say so (RFC 7541, 4.2). It says
  /// 0: that is good for each later size too.
  bool _smallTable = false;
  bool _saidTable = false;

  /// SETTINGS_MAX_CONCURRENT_STREAMS and SETTINGS_INITIAL_WINDOW_SIZE of the
  /// server
  int _peerMax = 0xffffffff;
  int _peerWindow = _defaultWindow;
  int _sendWindow = _defaultWindow;
  int _recvWindow = _connWindow;
  int _unacked = 0;

  /// The header block that is not whole, its stream (0: none), if its HEADERS
  /// had END_STREAM and how many frames came after it.
  Uint8List _block = _none;
  int _blockLen = 0;
  int _blockStream = 0;
  bool _blockEnd = false;
  int _continuations = 0;

  /// see [_emptyMax]
  int _empty = 0;

  /// The connection takes no new streams: the server said GOAWAY, or no
  /// numbers are left. The caller can set it too.
  bool goaway = false;
  bool _dead = false;

  /// Bytes that answered frames of the server and that the socket did not take
  /// yet. See [_repliesMax].
  int _replies = 0;

  /// The fields of the block that is being read. No call is inside of another
  /// one, so one is enough.
  static final HpackFields _fields = HpackFields();
  static final AnswerHead _facts = AnswerHead();

  // ---- out ----

  int get waiting => outEnd - outAt;

  /// The socket took [n] bytes of [out].
  void wrote(int n) {
    outAt += n;
    _replies = _replies > n ? _replies - n : 0;
    if (outAt == outEnd) outAt = outEnd = 0;
  }

  /// Frees a big buffer. For a connection with no streams.
  void trim() {
    if (outEnd == 0 && out.length > 4096) out = Uint8List(1024);
    if (_blockStream == 0) _block = _none;
  }

  /// Makes room for [n] bytes at the end of [out].
  void _room(int n) {
    if (outEnd + n <= out.length) return;
    int left = outEnd - outAt;
    Uint8List to = out;
    if ((left + n) * 2 > out.length) to = Uint8List((left + n) * 2);
    to.setRange(0, left, out, outAt);
    out = to;
    outAt = 0;
    outEnd = left;
  }

  /// The head of a frame. [_room] made room before.
  void _head(int length, int type, int flags, int stream) {
    Uint8List b = out;
    int at = outEnd;
    b[at] = length >> 16;
    b[at + 1] = length >> 8;
    b[at + 2] = length;
    b[at + 3] = type;
    b[at + 4] = flags;
    outEnd = at + 5;
    _put32(stream);
  }

  void _put32(int value) {
    out[outEnd] = value >> 24;
    out[outEnd + 1] = value >> 16;
    out[outEnd + 2] = value >> 8;
    out[outEnd + 3] = value;
    outEnd += 4;
  }

  /// A frame with one number: RST_STREAM or WINDOW_UPDATE.
  void _frame32(int type, int stream, int value) {
    _room(13);
    _head(4, type, 0, stream);
    _put32(value);
  }

  // ---- requests ----

  /// The next stream gets the last number. For the tests.
  void skipToLastStream() => _nextId = _lastStream - 1;

  /// True when [open] may be called.
  bool get hasRoom {
    // before its SETTINGS the limit of the server is not known: not too many
    // streams that it may then refuse
    int max = _gotSettings || _peerMax < _earlyStreams
        ? _peerMax
        : _earlyStreams;
    return !goaway && !_dead && streams.length < max && _nextId < _lastStream;
  }

  /// Opens the stream [s] for the HTTP/1.1 [request], as the client writes it:
  /// names in lower case and `name: value`. The bytes after its head are the
  /// body. [more]: the rest of the body comes with [send]. [bodiless]: the
  /// answer has no body. Gives the length of the head. The headers that are
  /// only for an HTTP/1.1 connection do not go out (RFC 9113, 8.2.2).
  int open(
    H2Stream s,
    Uint8List request, {
    bool more = false,
    bool bodiless = false,
  }) {
    int id = _nextId;
    _nextId += 2;
    // no numbers are left after this one: the next requests get a new
    // connection
    if (_nextId >= _lastStream) goaway = true;

    // the lines, and the place of `host`
    int lineEnd = _lineEnd(request, 0);
    int host = 0;
    int hostEnd = 0;
    int p = lineEnd + 2;
    while (request[p] != 0x0d) {
      int end = _lineEnd(request, p);
      if (end - p >= 6 && _is(request, p, p + 5, 'host:')) {
        host = _skip(request, p + 5, end);
        hostEnd = end;
      }
      p = end + 2;
    }
    int length = p + 2;

    // A field needs at most 13 bytes more than its text, and a line has 5
    // that do not go out: with 3 times the size there is always room.
    _room(9 + 64 + length * 3);
    int frame = outEnd;
    int o = frame + 9;
    Uint8List b = out;
    if (_smallTable && !_saidTable) {
      _saidTable = true;
      b[o++] = 0x20; // a dynamic table size update of 0
    }
    int method = request.indexOf(0x20);
    if (_is(request, 0, method, 'GET')) {
      o = HpackBytes.writeStatic(b, o, 2);
    } else if (_is(request, 0, method, 'POST')) {
      o = HpackBytes.writeStatic(b, o, 3);
    } else {
      o = HpackBytes.writeNamed(b, o, HpackBytes.method, request, 0, method);
    }
    // :scheme https
    o = HpackBytes.writeStatic(b, o, 7);
    o = HpackBytes.writeNamed(
      b,
      o,
      HpackBytes.authority,
      request,
      host,
      hostEnd,
    );
    // the line ends with ` HTTP/1.1`
    o = HpackBytes.writeNamed(
      b,
      o,
      HpackBytes.path,
      request,
      method + 1,
      lineEnd - 9,
    );
    p = lineEnd + 2;
    while (p < length - 2) {
      int end = _lineEnd(request, p);
      int colon = request.indexOf(0x3a, p);
      if (!_isLocal(request, p, colon) && !_is(request, p, colon, 'host')) {
        int from = _skip(request, colon + 1, end);
        int to = end;
        while (to > from && _isSpace(request[to - 1])) {
          to--;
        }
        o = HpackBytes.writeField(b, o, request, p, colon, from, to);
      }
      p = end + 2;
    }

    bool end = !more && request.length == length;
    _emitBlock(id, frame, o, end);
    s
      ..id = id
      ..isOpen = true
      .._sendWindow = _peerWindow
      .._bodiless = bodiless
      .._whole = !more
      .._sentEnd = end;
    streams[id] = s;
    if (!end && request.length > length) {
      s
        .._body = request
        .._at = length
        .._to = request.length;
      _queue(s);
    }
    return length;
  }

  /// The header block out[frame + 9, to) goes out as HEADERS, and as
  /// CONTINUATION when it is big. The place of the first head is free.
  void _emitBlock(int id, int frame, int to, bool end) {
    int size = to - frame - 9;
    int flags = end ? _endStream : 0;
    if (size <= _frameMax) {
      _head(size, _headers, flags | _endHeaders, id);
      outEnd = to;
      return;
    }
    Uint8List block = out.sublist(frame + 9, to);
    int type = _headers;
    for (int at = 0; at < size; at += _frameMax) {
      int n = size - at < _frameMax ? size - at : _frameMax;
      if (at + n == size) flags |= _endHeaders;
      _room(9 + n);
      _head(n, type, flags, id);
      out.setRange(outEnd, outEnd + n, block, at);
      outEnd += n;
      type = _continuation;
      flags = 0;
    }
  }

  static int _lineEnd(Uint8List b, int p) => b.indexOf(0x0d, p);

  static bool _isSpace(int c) => c == 0x20 || c == 0x09;

  static int _skip(Uint8List b, int p, int end) {
    while (p < end && _isSpace(b[p])) {
      p++;
    }
    return p;
  }

  static bool _is(Uint8List b, int from, int to, String text) {
    if (to - from != text.length) return false;
    for (int i = 0; i < text.length; i++) {
      if (b[from + i] != text.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// A header that is only for an HTTP/1.1 connection.
  static bool _isLocal(Uint8List b, int from, int to) => switch (to - from) {
    2 => _is(b, from, to, 'te'),
    7 => _is(b, from, to, 'upgrade'),
    10 => _is(b, from, to, 'connection') || _is(b, from, to, 'keep-alive'),
    16 => _is(b, from, to, 'proxy-connection'),
    17 => _is(b, from, to, 'transfer-encoding'),
    _ => false,
  };

  void _queue(H2Stream s) {
    if (s._queued) return;
    s._queued = true;
    _sendq.addLast(s);
  }

  /// More bytes of the request body of [s]. [end]: they are the last. The
  /// caller may change [bytes] after the call.
  void send(H2Stream s, Uint8List bytes, bool end) {
    if (!s.isOpen || s._whole || s._aborted) return;
    int left = s._to - s._at;
    s._whole = end;
    if (left == 0) {
      s
        .._body = bytes
        .._at = 0
        .._to = bytes.length;
    } else {
      Uint8List body = s._body;
      if (s._to + bytes.length > body.length) {
        int need = left + bytes.length;
        if (need * 2 > body.length) body = Uint8List(need * 2);
        body.setRange(0, left, s._body, s._at);
        s
          .._body = body
          .._at = 0
          .._to = left;
      }
      body.setRange(s._to, s._to + bytes.length, bytes);
      s._to += bytes.length;
    }
    _queue(s);
    flush();
    if (identical(s._body, bytes) && bytes.isNotEmpty) {
      s
        .._body = bytes.sublist(s._at, s._to)
        .._to = s._to - s._at
        .._at = 0;
    }
  }

  /// The caller has no more body for [s], and the body is not whole. The
  /// stream stays open for the answer.
  void abort(H2Stream s) {
    s
      .._aborted = true
      .._body = _none
      .._at = 0
      .._to = 0;
  }

  void _close(H2Stream s) {
    streams.remove(s.id);
    s
      ..isOpen = false
      .._body = _none;
  }

  /// Closes [s] with RST_STREAM. The listener hears nothing about it.
  void reset(H2Stream s, int code) {
    if (!s.isOpen) return;
    _close(s);
    _frame32(_rstStream, s.id, code);
  }

  /// The caller used [n] bytes of the answer body of [s]: the server may send
  /// that many more.
  void release(H2Stream s, int n) {
    if (!s.isOpen) return;
    int more = s._unacked + n;
    // not a frame for each small part
    if (more >= h2Window ~/ 2) {
      _frame32(_windowUpdate, s.id, more);
      s._recvWindow += more;
      more = 0;
    }
    s._unacked = more;
  }

  /// Frames the request bodies, as far as the windows of the server and
  /// [_outHigh] permit. Call it again when the socket took bytes.
  void flush() {
    while (waiting < _outHigh && _sendq.isNotEmpty) {
      H2Stream s = _sendq.removeFirst();
      s._queued = false;
      if (!s.isOpen) continue;
      int before = s._wrote;
      for (int turn = 1; ; turn++) {
        int left = s._to - s._at;
        int window = s._sendWindow < _sendWindow ? s._sendWindow : _sendWindow;
        int n = left < _frameMax ? left : _frameMax;
        if (left == 0) {
          if (!s._whole || s._sentEnd) break;
        } else if (window <= 0) {
          // a WINDOW_UPDATE or a SETTINGS frame makes room
          s._queued = true;
          _stalled.add(s);
          break;
        } else if (n > window) {
          n = window;
        }
        bool last = s._whole && n == left;
        _room(9 + n);
        _head(n, _data, last ? _endStream : 0, s.id);
        out.setRange(outEnd, outEnd + n, s._body, s._at);
        outEnd += n;
        s._at += n;
        s._sendWindow -= n;
        _sendWindow -= n;
        s._wrote += n;
        if (last) {
          s._sentEnd = true;
          break;
        }
        if (n == left) break;
        if (turn == _turnFrames || waiting >= _outHigh) {
          _queue(s);
          break;
        }
      }
      if (s._at == s._to) {
        s
          .._body = _none
          .._at = 0
          .._to = 0;
      }
      if (s._wrote > before) _listener.onWrote(s, s._wrote);
      if (_dead) return;
    }
  }

  void _unstall() {
    if (_stalled.isEmpty) return;
    _sendq.addAll(_stalled);
    _stalled = <H2Stream>[];
  }

  // ---- in ----

  /// The connection is closed: nothing more is read or framed.
  void kill() => _dead = true;

  /// Takes the bytes b[0, n) of the server. Gives how many it used: the others
  /// are a frame that is not whole. Below 0: an error of the connection. [out]
  /// has a GOAWAY then, and the caller closes the connection.
  int recv(Uint8List b, int n) {
    if (_dead) return -1;
    int p = 0;
    while (n - p >= 9) {
      int length = b[p] << 16 | b[p + 1] << 8 | b[p + 2];
      if (length > _frameMax) return _die(_frameSizeError);
      int at = p + 9;
      if (n - at < length) break;
      int stream = _u32(b, p + 5) & 0x7fffffff;
      p = at + length;
      int error = _onFrame(b[at - 6], b[at - 5], stream, b, at, p);
      if (_dead) return -1;
      if (error != 0) return _die(error);
      if (_replies > _repliesMax) return _die(_enhanceYourCalm);
    }
    flush();
    return _dead ? -1 : p;
  }

  int _die(int code) {
    _dead = true;
    _room(17);
    _head(8, _goaway, 0, 0);
    _put32(0);
    _put32(code);
    return -1;
  }

  static int _u32(Uint8List b, int p) =>
      b[p] << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3];

  /// 0 for a stream that was open: frames for it may still come. A frame for
  /// one that was never open is an error.
  int _wasOpen(int stream) =>
      stream.isOdd && stream < _nextId ? 0 : _protocolError;

  /// Closes a stream with an error. The connection stays.
  int _streamError(H2Stream s, int code) {
    _close(s);
    _frame32(_rstStream, s.id, code);
    _replies += 13;
    _listener.onReset(s, bad: true, unused: false);
    return 0;
  }

  /// The server ended its side of [s].
  int _remoteEnd(H2Stream s) {
    if (s._length >= 0 && s._got != s._length && !s._bodiless) {
      return _streamError(s, _protocolError);
    }
    _close(s);
    // the answer came before the whole request: the rest is of no use
    if (!s._sentEnd) {
      _frame32(_rstStream, s.id, h2Cancel);
      _replies += 13;
    }
    _listener.onEnd(s);
    return 0;
  }

  /// The frame with the payload b[p, end): 0, or an error of the connection.
  int _onFrame(int type, int flags, int stream, Uint8List b, int p, int end) {
    int size = end - p;
    // the first frame of the server is its SETTINGS
    if (!_gotSettings && (type != _settings || flags & _ack != 0)) {
      return _protocolError;
    }
    // nothing may come between the frames of a header block
    if (_blockStream != 0 &&
        (type != _continuation || stream != _blockStream)) {
      return _protocolError;
    }
    switch (type) {
      case _data:
        return _onData(flags, stream, b, p, end);
      case _headers:
        if (stream == 0) return _protocolError;
        if (flags & _padded != 0) {
          if (size == 0) return _frameSizeError;
          int pad = b[p++];
          if (pad > end - p) return _protocolError;
          end -= pad;
        }
        if (flags & _hasPriority != 0) {
          if (end - p < 5) return _frameSizeError;
          p += 5;
        }
        bool last = flags & _endStream != 0;
        if (flags & _endHeaders != 0) return _onBlock(stream, last, b, p, end);
        _blockLen = 0;
        _addBlock(b, p, end);
        _blockStream = stream;
        _blockEnd = last;
        _continuations = 0;
      case _continuation:
        if (_blockStream == 0) return _protocolError;
        if (_blockLen + size > _blockMax ||
            ++_continuations > _continuationsMax) {
          return _enhanceYourCalm;
        }
        _addBlock(b, p, end);
        if (flags & _endHeaders != 0) {
          _blockStream = 0;
          return _onBlock(stream, _blockEnd, _block, 0, _blockLen);
        }
      case _priority:
        if (stream == 0) return _protocolError;
        if (size != 5) return _frameSizeError;
      case _rstStream:
        if (stream == 0) return _protocolError;
        if (size != 4) return _frameSizeError;
        H2Stream? s = streams[stream];
        if (s == null) return _wasOpen(stream);
        _close(s);
        bool unused = _u32(b, p) == _refusedStream;
        _listener.onReset(s, bad: false, unused: unused);
      case _settings:
        return _onSettings(flags, stream, b, p, end);
      case _pushPromise:
        // it said that it takes none
        return _protocolError;
      case _ping:
        if (stream != 0) return _protocolError;
        if (size != 8) return _frameSizeError;
        if (flags & _ack != 0) return 0;
        _room(17);
        _head(8, _ping, _ack, 0);
        out.setRange(outEnd, outEnd + 8, b, p);
        outEnd += 8;
        _replies += 17;
      case _goaway:
        if (stream != 0) return _protocolError;
        if (size < 8) return _frameSizeError;
        goaway = true;
        // The server did not work on the streams after `last`. The newest
        // first: each goes in front of the requests that wait.
        int last = _u32(b, p) & 0x7fffffff;
        List<H2Stream> late = <H2Stream>[
          for (H2Stream s in streams.values)
            if (s.id > last) s,
        ];
        for (H2Stream s in late.reversed) {
          // the listener can have closed it
          if (!s.isOpen || _dead) continue;
          _close(s);
          _listener.onReset(s, bad: false, unused: true);
        }
      case _windowUpdate:
        if (size != 4) return _frameSizeError;
        int more = _u32(b, p) & 0x7fffffff;
        if (stream == 0) {
          if (more == 0) return _protocolError;
          _sendWindow += more;
          if (_sendWindow > _maxWindow) return _flowControlError;
        } else {
          H2Stream? s = streams[stream];
          if (s == null) return _wasOpen(stream);
          s._sendWindow += more;
          if (more == 0) return _streamError(s, _protocolError);
          if (s._sendWindow > _maxWindow) {
            return _streamError(s, _flowControlError);
          }
        }
        _unstall();
      case _:
        // a frame type that it does not know is dropped
        break;
    }
    return 0;
  }

  int _onData(int flags, int stream, Uint8List b, int p, int end) {
    if (stream == 0) return _protocolError;
    // the padding counts for flow control too
    int size = end - p;
    if (size > _recvWindow) return _flowControlError;
    _recvWindow -= size;
    _unacked += size;
    if (_unacked >= _connWindow ~/ 2) {
      _frame32(_windowUpdate, 0, _unacked);
      _replies += 13;
      _recvWindow += _unacked;
      _unacked = 0;
    }
    if (flags & _padded != 0) {
      if (size == 0) return _frameSizeError;
      int pad = b[p++];
      if (pad > end - p) return _protocolError;
      end -= pad;
    }
    int got = end - p;
    bool last = flags & _endStream != 0;
    if (got > 0 || last) {
      _empty = 0;
    } else if (++_empty > _emptyMax) {
      return _enhanceYourCalm;
    }
    H2Stream? s = streams[stream];
    if (s == null) return _wasOpen(stream);
    if (!s._gotHead) return _streamError(s, _protocolError);
    if (size > s._recvWindow) return _streamError(s, _flowControlError);
    s._recvWindow -= size;
    s._got += got;
    if (s._length >= 0 && s._got > s._length && !s._bodiless) {
      return _streamError(s, _protocolError);
    }
    if (got > 0) _listener.onData(s, b, p, end, last);
    if (!s.isOpen) return 0;
    if (last) return _remoteEnd(s);
    // nobody reads the padding: its room is free at once
    if (size > got) release(s, size - got);
    return 0;
  }

  int _onSettings(int flags, int stream, Uint8List b, int p, int end) {
    if (stream != 0) return _protocolError;
    if (flags & _ack != 0) return p == end ? 0 : _frameSizeError;
    if ((end - p) % 6 != 0) return _frameSizeError;
    for (; p < end; p += 6) {
      int value = _u32(b, p + 2);
      switch (b[p] << 8 | b[p + 1]) {
        case 1:
          if (value < _defaultTable) _smallTable = true;
        case 3:
          _peerMax = value;
        case 4:
          if (value > _maxWindow) return _flowControlError;
          // the open streams get the change too
          int change = value - _peerWindow;
          _peerWindow = value;
          for (H2Stream s in streams.values) {
            s._sendWindow += change;
            if (s._sendWindow > _maxWindow) return _flowControlError;
          }
        case 5 when value < _frameMax || value > 0xffffff:
          return _protocolError;
      }
    }
    _gotSettings = true;
    _room(9);
    _head(0, _settings, _ack, 0);
    _replies += 9;
    _unstall();
    return 0;
  }

  void _addBlock(Uint8List b, int p, int end) {
    int size = end - p;
    if (_blockLen + size > _block.length) {
      _block = Uint8List((_blockLen + size) * 2)
        ..setRange(0, _blockLen, _block);
    }
    _block.setRange(_blockLen, _blockLen + size, b, p);
    _blockLen += size;
  }

  /// The header block b[p, to) is whole. One for a stream that is gone is
  /// decoded too: the table of the connection needs each block.
  int _onBlock(int stream, bool end, Uint8List b, int p, int to) {
    HpackFields fields = _fields..clear();
    bool good = true;
    try {
      _hpack.decode(b, p, to, fields);
    } on HpackTooLarge {
      good = false;
    } on HpackException {
      return _compressionError;
    }
    H2Stream? s = streams[stream];
    if (s == null) return _wasOpen(stream);
    Uint8List text = fields.bytes;
    Uint16List at = fields.offsets;
    Uint8List lines = Uint8List(fields.length + 2 * fields.count);
    int o = 0;
    int status = 0;
    AnswerHead facts = _facts..begin();
    for (int i = 0; good && i < fields.count; i++) {
      int name = at[4 * i];
      int nameEnd = at[4 * i + 1];
      int value = at[4 * i + 2];
      int valueEnd = at[4 * i + 3];
      if (name < nameEnd && text[name] == 0x3a) {
        // `:status` is the only one of an answer, and it is the first field
        good =
            i == 0 &&
            valueEnd - value == 3 &&
            _is(text, name, nameEnd, _status);
        for (int j = value; good && j < valueEnd; j++) {
          int digit = text[j] - 0x30;
          good = digit >= 0 && digit <= 9;
          status = status * 10 + digit;
        }
        continue;
      }
      int start = o;
      for (int j = name; j < nameEnd; j++) {
        int c = text[j];
        if (c <= 0x20 || c >= 0x7f || c == 0x3a || (c >= 0x41 && c <= 0x5a)) {
          good = false;
        }
        lines[o++] = c;
      }
      if (o == start || _isLocal(text, name, nameEnd)) good = false;
      lines[o++] = 0x3a;
      value = _skip(text, value, valueEnd);
      while (valueEnd > value && _isSpace(text[valueEnd - 1])) {
        valueEnd--;
      }
      int from = o;
      for (int j = value; j < valueEnd; j++) {
        int c = text[j];
        if (c == 0x0a || c == 0x0d || c == 0) good = false;
        lines[o++] = c;
      }
      if (good) good = facts.field(lines, start, from, o);
      lines[o++] = 0x0a;
    }
    if (s._gotHead) {
      // fields after the body (trailers): they end the answer. They are not
      // given to the caller.
      return end && status == 0
          ? _remoteEnd(s)
          : _streamError(s, _protocolError);
    }
    // 101 is not a part of HTTP/2
    if (!good || status < 100 || status == 101) {
      return _streamError(s, _protocolError);
    }
    if (status < 200) {
      // eg. 100 Continue: the head of the answer comes after it
      return end ? _streamError(s, _protocolError) : 0;
    }
    s
      .._gotHead = true
      .._length = facts.length;
    if (status == 204 || status == 304) s._bodiless = true;
    _listener.onHead(
      s,
      status,
      Uint8List.sublistView(lines, 0, o),
      facts.coding,
      end ? 0 : s._length,
    );
    return end && s.isOpen ? _remoteEnd(s) : 0;
  }

  static const String _status = ':status';
}
