part of 'client.dart';

/// One request on an HTTP/2 connection.
class _Stream extends _Answer with H2Stream {
  _Stream(this.conn, this.req, this.reads);

  final _Conn conn;
  final _Pending req;

  /// [_H2.reads] when the request started
  final int reads;

  /// the length of the head as the client wrote it: [_Pending] counts it
  int headLength = 0;

  /// The coded bytes of a streamed body that came, and the bytes that the
  /// server got back as room.
  int raw = 0;
  int released = 0;
}

/// An HTTP/2 connection: its protocol state. It gives what comes to the
/// engine.
class _H2 implements H2Listener {
  _H2(this.engine, this.conn);

  final _Engine engine;
  final _Conn conn;
  late final H2 proto = H2(this);

  /// how many reads gave bytes
  int reads = 0;

  /// [H2.recv] runs
  bool reading = false;

  /// It has no request, and [_Conn.idleSince] says since when.
  bool idle = false;

  /// It is in [_Engine._marked].
  bool marked = false;

  @override
  void onHead(H2Stream s, int status, Uint8List lines, int coding, int length) {
    engine._h2Head(s as _Stream, status, lines, coding, length);
  }

  @override
  void onData(H2Stream s, Uint8List b, int from, int to, bool last) {
    engine._h2Data(s as _Stream, b, from, to, last);
  }

  @override
  void onEnd(H2Stream s) => engine._h2End(s as _Stream);

  @override
  void onReset(H2Stream s, {required bool bad, required bool unused}) {
    engine._h2Fail(s as _Stream, bad ? _eBad : _eClosed, unused, false);
  }

  @override
  void onWrote(H2Stream s, int total) => engine._h2Wrote(s as _Stream, total);
}

/// The HTTP/2 part of the engine. The requests to one server share a
/// connection: each one is a stream. The caller sees no difference.
///
/// The frames for the server wait in [H2.out] until the end of the tick, or
/// of the code that runs now (see [_mark]): what many requests write goes out
/// together.
extension _EngineH2 on _Engine {
  // ---- the connections ----

  /// The server of [conn] chose HTTP/2: the request of the connection is its
  /// first stream.
  void _adopt(_Conn conn) {
    _Pending req = conn.req!;
    _Pool pool = conn.pool;
    // From now on only its stream has it. A cancel must not close the
    // connection of the others.
    req.conn = null;
    conn
      ..req = null
      ..more = false
      ..out = _noLines
      ..outLen = 0
      ..h2 = _H2(this, conn);
    (pool.h2 ??= <_Conn>[]).add(conn);
    if (!pool.waits) {
      pool
        ..waits = true
        // an old time: nobody looks at it any more
        ..waitsUntil = 0;
      _old.remove('${pool.host}:${pool.port}');
    }
    _openStream(conn, req);
    if (pool.starting > 0) _gather(conn);
    if (!conn.closed) _pump(pool);
  }

  /// The other connections to the server of [conn] that still start are not
  /// necessary: their requests go to [conn], as far as it has room. Nothing of
  /// them went out yet.
  void _gather(_Conn conn) {
    for (_Conn other in _conns.values.toList()) {
      if (conn.closed || !conn.h2!.proto.hasRoom) return;
      if (other.closed || !identical(other.pool, conn.pool)) continue;
      if (!other.connecting && !other.shaking) continue;
      _Pending req = other.req!;
      _drop(other);
      _openStream(conn, req);
    }
  }

  /// A connection of [pool] that can take one more request.
  _Conn? _sharedOf(_Pool pool) {
    List<_Conn> list = pool.h2!;
    for (int i = 0; i < list.length; i++) {
      if (list[i].h2!.proto.hasRoom) return list[i];
    }
    return null;
  }

  /// Sends [req] on an HTTP/2 connection of [pool]. False: none has room.
  bool _share(_Pool pool, _Pending req) {
    while (true) {
      _Conn? conn = _sharedOf(pool);
      if (conn == null) return false;
      // Read first, as for an idle HTTP/1.1 connection: the server may have
      // closed it or said GOAWAY.
      if (conn.h2!.proto.streams.isEmpty && !_isFresh(conn)) continue;
      _openStream(conn, req);
      return true;
    }
  }

  /// Reads what came for the idle [conn]. False: look for a connection again.
  bool _isFresh(_Conn conn) {
    _H2 h2 = conn.h2!;
    if (h2.reading) return true;
    int n = conn.tls!.read(_raw, _one, 0, 1);
    if (n == TlsResult.wait) return true;
    _Pool pool = conn.pool;
    // the caller works on the pool
    bool pumping = pool.pumping;
    pool.pumping = true;
    if (n <= 0) {
      _h2Lost(conn, _eClosed);
    } else {
      Uint8List held = Uint8List(conn.heldLen + 1);
      if (conn.heldLen > 0) held.setRange(0, conn.heldLen, conn.held!);
      held[conn.heldLen] = _one[0];
      conn
        ..held = held
        ..heldLen = held.length;
      // not [_buf]: it may be in use
      Uint8List buf = Uint8List(1 << 15);
      for (int i = 0; i < 8 && !conn.closed && _h2Read(conn, buf); i++) {}
    }
    pool.pumping = pumping;
    return !conn.closed && h2.proto.hasRoom;
  }

  /// How many connections of [pool] take no new request (GOAWAY) and only end
  /// the ones they have. They do not count for the limit of connections: else
  /// one long answer makes all other requests wait. But not without end: a
  /// server that says GOAWAY on each one gets at most the limit one more
  /// time.
  int _leaving(_Pool pool) {
    int n = 0;
    for (_Conn conn in pool.h2!) {
      if (conn.h2!.proto.goaway) n++;
    }
    return n < _maxPerHost ? n : _maxPerHost;
  }

  /// Makes [req] a stream of [conn].
  void _openStream(_Conn conn, _Pending req) {
    _H2 h2 = conn.h2!;
    h2.idle = false;
    _Stream s = _Stream(conn, req, h2.reads);
    req.stream = s;
    bool upload = req.flags & DoxHttpClient._upload != 0;
    s.headLength = h2.proto.open(
      s,
      req.request,
      more: upload,
      bodiless: req.flags & DoxHttpClient._headOnly != 0,
    );
    _mark(conn);
    // the connection works: the caller may give the body now
    if (upload) _h2Wrote(s, 0);
  }

  /// [conn] has bytes to send. They go out at the end of the tick, or after
  /// the code that runs now.
  void _mark(_Conn conn) {
    _H2 h2 = conn.h2!;
    if (h2.marked) return;
    h2.marked = true;
    _marked.add(conn);
    if (_batching) return;
    _batching = true;
    Zone.root.scheduleMicrotask(_sendMarked);
  }

  void _sendMarked() {
    // sending can run code of the user, and that can mark more
    while (_marked.isNotEmpty) {
      _Conn conn = _marked.removeLast();
      conn.h2!.marked = false;
      if (!conn.closed) _flushH2(conn);
    }
    _batching = false;
  }

  void _flushH2(_Conn conn) {
    H2 proto = conn.h2!.proto;
    TlsSocket tls = conn.tls!;
    while (!conn.broken) {
      proto.flush();
      if (conn.closed) return;
      if (proto.waiting == 0 && !conn.waits) break;
      int n = tls.write(proto.out, proto.outAt, proto.outEnd);
      if (n < 0) {
        // the read shows why
        conn.broken = true;
        _look(conn);
        break;
      }
      proto.wrote(n);
      conn.waits = tls.waits;
      if (conn.waits) break;
    }
    _want(
      conn,
      conn.waits && !conn.broken ? c.epollIn | c.epollOut : c.epollIn,
    );
  }

  /// Reads [conn] once, with [buf]. False: nothing was there.
  bool _h2Read(_Conn conn, Uint8List buf) {
    _H2 h2 = conn.h2!;
    int have = conn.heldLen;
    if (have > 0) buf.setRange(0, have, conn.held!);
    int n = _recv(conn, buf, have, buf.length - have);
    if (n == TlsResult.wait) return false;
    if (n <= 0) {
      _h2Lost(conn, n == TlsResult.failed ? _eTls : _eClosed);
      return false;
    }
    h2.reads++;
    h2.reading = true;
    int used = h2.proto.recv(buf, have + n);
    h2.reading = false;
    if (conn.closed) return false;
    if (used < 0) {
      // tell the server why (GOAWAY), if the socket takes it
      H2 proto = h2.proto;
      conn.tls!.write(proto.out, proto.outAt, proto.outEnd);
      _h2Lost(conn, _eBad);
      return false;
    }
    int left = have + n - used;
    conn
      ..held = left == 0 ? null : buf.sublist(used, used + left)
      ..heldLen = left;
    _mark(conn);
    _settle(conn);
    return true;
  }

  /// Call it after a stream of [conn] ended. Not in [H2.recv]: it comes after
  /// it.
  void _settle(_Conn conn) {
    _H2 h2 = conn.h2!;
    if (conn.closed || h2.reading) return;
    _Pool pool = conn.pool;
    if (h2.proto.streams.isEmpty) {
      if (h2.proto.goaway) {
        _drop(conn);
      } else if (!h2.idle) {
        h2.idle = true;
        h2.proto.trim();
        int now = client._clock.elapsedMicroseconds;
        conn.idleSince = now;
        if (_idleTime > 0) _dueAt(now + _idleTime);
      }
    }
    if (conn.closed || pool.queue != null) _pump(pool);
  }

  /// [conn] ended with [error]: so do its requests with no whole answer.
  void _h2Lost(_Conn conn, int error) {
    _Pool pool = conn.pool;
    bool pumping = pool.pumping;
    pool.pumping = true;
    _drop(conn, error);
    pool.pumping = pumping;
    _pump(pool);
  }

  // ---- the requests ----

  /// The request of [s] got no whole answer, and the stream is closed. It goes
  /// out one more time when that is safe:
  /// - [unused]: the server did not work on it. Safe for each method
  ///   (RFC 9113, 8.7).
  /// - [closed]: the connection closed before a head came. The server may have
  ///   done the work, so only for a request that can go out again.
  void _h2Fail(_Stream s, int error, bool unused, bool closed) {
    _Pending req = s.req;
    // code of the user stopped it
    if (!identical(req.stream, s)) return;
    req.stream = null;
    s.isOpen = false;
    _endDecoder(s);
    bool safe = unused || (closed && req.flags & DoxHttpClient._again != 0);
    if (safe &&
        s.status == 0 &&
        !req.retried &&
        req.flags & DoxHttpClient._upload == 0) {
      req.retried = true;
      (s.conn.pool.queue ??= Queue<_Pending>()).addFirst(req);
      return;
    }
    _less(req);
    client._failed(req, error);
  }

  /// Stops the request of [s] with RST_STREAM. The caller tells it.
  void _h2Stop(_Stream s) {
    _Conn conn = s.conn;
    s.req.stream = null;
    _ending.remove(s);
    _endDecoder(s);
    _less(s.req);
    if (conn.closed) return;
    conn.h2!.proto.reset(s, h2Cancel);
    _mark(conn);
  }

  void _h2Wrote(_Stream s, int total) {
    _Pending req = s.req;
    if (req is! _StreamPending || req.flags & DoxHttpClient._upload == 0) {
      return;
    }
    if (req.deadline != 0) {
      req.deadline = client._clock.elapsedMicroseconds + req.uploadWait;
      _dueAt(req.deadline);
    }
    req.onProgress(s.headLength + total);
  }

  /// More of the request body, or its end.
  void _h2Send(_Stream s, Uint8List bytes, bool end) {
    if (s.conn.closed) return;
    s.conn.h2!.proto.send(s, bytes, end);
    if (!s.conn.closed) _mark(s.conn);
  }

  // ---- the answers ----

  void _h2Head(_Stream s, int status, Uint8List lines, int coding, int length) {
    _Pending req = s.req;
    int flags = req.flags;
    bool none =
        flags & DoxHttpClient._headOnly != 0 || status == 204 || status == 304;
    s
      ..status = status
      ..length = length
      ..coding = !none && flags & DoxHttpClient._decode != 0 ? coding : 0;
    if (s.coding != 0 && !hasNative) {
      // An answer with no body needs no decoder. A redirect is read for its
      // `location`.
      if (length != 0 && (status < 300 || status >= 400)) {
        return _h2Refuse(s, _eCoded);
      }
      s.coding = 0;
    }
    if (req is! _StreamPending) {
      s.lines = lines;
      return;
    }
    // the timeout is for the head
    req.deadline = 0;
    req.onHead(status, s.coding == 0 ? lines : decodedLines(lines));
  }

  void _h2Data(_Stream s, Uint8List b, int from, int to, bool last) {
    _Pending req = s.req;
    H2 proto = s.conn.h2!.proto;
    int size = to - from;
    if (req.flags & DoxHttpClient._headOnly != 0) {
      // An answer to HEAD has no body. HTTP/1.1 does not read it either.
      return proto.release(s, size);
    }
    if (req is _StreamPending) {
      s.raw += size;
      if (s.coding != 0) return _unpack(s, req, b, from, to, false);
      if (s.raw > _maxStream) return _h2Refuse(s, _eTooBig);
      req.received += size;
      req.onPart(b.sublist(from, to));
      _touched.add(req);
      return;
    }
    int total = s.bodyLen + size;
    if (total > _maxWhole) return _h2Refuse(s, _eTooBig);
    Uint8List? body = s.body;
    if (body == null || total > body.length) {
      // the server can say any length: do not trust a big one
      int room = body != null
          ? total * 2
          : s.length > total && s.length <= 1 << 20
          ? s.length
          : total;
      Uint8List grown = Uint8List(room);
      if (body != null) grown.setRange(0, s.bodyLen, body);
      s.body = body = grown;
    }
    body.setRange(s.bodyLen, total, b, from);
    s.bodyLen = total;
    if (!last) proto.release(s, size);
  }

  void _h2End(_Stream s) {
    _Pending req = s.req;
    if (!identical(req.stream, s)) return;
    if (req is _StreamPending) {
      if (s.coding != 0) return _unpack(s, req, _noLines, 0, 0, true);
      return _h2Finish(s, req);
    }
    req.stream = null;
    _less(req);
    Uint8List body = _Engine._bodyOf(s);
    _answer(req as _WholePending, s.status, s.lines, s.coding, body);
  }

  /// The streamed answer of [s] is whole.
  void _h2Finish(_Stream s, _StreamPending req) {
    req.stream = null;
    _ending.remove(s);
    _endDecoder(s);
    req.onEnd();
    _touched.add(req);
    _less(req);
  }

  /// The client does not take the answer of [s].
  void _h2Refuse(_Stream s, int error) {
    _h2Stop(s);
    client._failed(s.req, error);
  }

  /// The coded bytes b[p, end) of [s] came, or its listener has room again.
  /// [whole]: they are the last.
  void _unpack(
    _Stream s,
    _StreamPending req,
    Uint8List b,
    int p,
    int end,
    bool whole,
  ) {
    Uint8List? rest = s.rest;
    if (rest != null) {
      // The older ones go first. They are not more than the window.
      if (p < end) {
        rest = Uint8List(rest.length + end - p)
          ..setRange(0, rest.length, rest)
          ..setRange(rest.length, rest.length + end - p, b, p);
        s.rest = rest;
      }
      b = rest;
      p = 0;
      end = rest.length;
    }
    int result = _step(s, req, b, p, end, whole);
    switch (result) {
      case _Engine._stepFull:
        s.restWhole = whole;
        if (whole) _ending.add(s);
      case _Engine._stepMore:
        s.rest = null;
      case _Engine._stepDone:
        return _h2Finish(s, req);
      case _Engine._stepSkip:
        // it does not wait for the end of a body that it does not read
        if (!s.conn.closed) s.conn.h2!.proto.reset(s, h2Cancel);
        return _h2Finish(s, req);
      case _:
        return _h2Refuse(s, -result);
    }
    // the server gets room for the bytes that the decoder took
    if (!s.isOpen) return;
    int used = s.raw - (s.rest?.length ?? 0);
    if (used > s.released) {
      s.conn.h2!.proto.release(s, used - s.released);
      s.released = used;
    }
  }

  /// The listener of [s] took bytes.
  void _h2Resume(_Stream s, _StreamPending req) {
    if (s.rest != null) {
      _rests.add(s);
      return _soon();
    }
    if (s.coding != 0 || !s.isOpen || req.consumed <= s.released) return;
    s.conn.h2!.proto.release(s, req.consumed - s.released);
    s.released = req.consumed;
    _mark(s.conn);
  }

  /// Goes on with the bytes that waited for a listener.
  void _unpackRests() {
    List<_Stream> list = _rests;
    _rests = <_Stream>[];
    for (_Stream s in list) {
      _Pending req = s.req;
      if (s.rest == null || !identical(req.stream, s)) continue;
      _unpack(s, req as _StreamPending, _noLines, 0, 0, s.restWhole);
      if (s.conn.closed) continue;
      _mark(s.conn);
      _settle(s.conn);
    }
  }

  // ---- the times ----

  /// The request of [s] is over its timeout. The connection stays. Call
  /// [_settle] after it.
  void _h2Late(_Stream s) {
    _H2 h2 = s.conn.h2!;
    // Not one byte came since the request started: the connection may be
    // dead (HTTP/2 does not close it for a timeout). As after a GOAWAY, it
    // ends its requests, and the next ones get a new connection.
    if (s.status == 0 && s.reads == h2.reads) h2.proto.goaway = true;
    _h2Refuse(s, _eTimeout);
  }
}
