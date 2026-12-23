part of 'client.dart';

/// Where a [_Conn] is in its answer.
const int _mHead = 0;

/// a body with a length
const int _mLength = 1;
const int _mChunked = 2;

/// a body that ends with the connection
const int _mEnd = 3;

/// The errors of a request. The parsers of
/// answer.dart give 4 (bad) and 5 (too big).
const int _eConnect = 1;
const int _eTimeout = 2;
const int _eClosed = 3;
const int _eBad = 4;
const int _eTooBig = 5;
const int _eTls = 6;

/// A coded body, and no library to decode it.
const int _eCoded = 7;

/// The answer that comes for a request.
class _Answer {
  int status = 0;
  Uint8List lines = _noLines;

  /// the length of the body
  int length = 0;

  /// The body so far: body[0, bodyLen). A streamed answer has only the
  /// count.
  Uint8List? body;
  int bodyLen = 0;

  // a body to decode

  /// [Decoder.gzip], [Decoder.brotli], or 0: the body stays as it is.
  int coding = 0;

  /// For a streamed body, with the count of decoded bytes.
  Decoder? decoder;
  int decoded = 0;

  /// The listener has enough: these coded bytes wait. [restWhole]: they are
  /// the last ones, and [restClean]: no byte came after them.
  Uint8List? rest;
  bool restWhole = false;
  bool restClean = false;
}

/// One connection of [_Engine]. With HTTP/1.1 it has one request at a
/// time, and the fields of [_Answer] are for that one.
class _Conn extends _Answer implements Finalizable {
  _Conn(this.pool);

  final _Pool pool;

  /// The socket, -1 while a race runs. A finalizer closes it when nobody
  /// uses the client any more, and when the isolate ends.
  int fd = -1;

  /// has the finalizer: this, or the winner of a race
  late Finalizable owner = this;

  /// the poll events it has interest in
  int events = 0;

  /// The number that the poller has for [fd] (see `Poller.newUse`). An event
  /// with another one is of a closed socket that had the same fd.
  int use = 0;
  _Pending? req;

  /// The connect goes on, as a race when it has more than one address.
  bool connecting = true;

  /// TLS of an `https://` connection, from the end of its connect on.
  TlsSocket? tls;

  /// The state of an HTTP/2 connection: it has the requests, and [req] is
  /// null.
  _H2? h2;

  /// The TLS handshake goes on: the certificate is not checked yet.
  bool shaking = false;

  /// TLS has records that the socket did not take yet.
  bool waits = false;

  /// It is in [_Engine._looks].
  bool looks = false;
  _Race? race;

  /// how many addresses the connect tried, 0 when it had only one
  int tried = 0;
  bool closed = false;

  /// It had an answer before: the server may have closed it.
  bool used = false;

  /// when its last answer was whole
  int idleSince = 0;

  // the request

  /// The bytes to send: out[0, outLen). [sent] of them went out.
  Uint8List out = _noLines;
  int outLen = 0;
  int sent = 0;

  /// Not all of the request is out.
  bool get unsent => sent < outLen || waits;

  /// a send failed: the read shows why
  bool broken = false;

  // a request with a body stream

  /// All bytes that went out, how many of them the request knows, and how
  /// many bytes of chunk framing are in the request so far.
  int wrote = 0;
  int told = 0;
  int framing = 0;

  /// The body did not end yet, or the caller stopped it.
  bool more = false;
  bool aborted = false;

  // the answer
  int mode = _mHead;

  /// bytes that wait for more: a head or a chunk line that is not whole
  Uint8List? held;
  int heldLen = 0;

  bool keep = false;
  ChunkReader? chunks;
}

/// The connect race of a connection with more than one address (RFC 8305):
/// when an address has not connected after [_Engine._raceDelay], the
/// next one starts too. One that fails starts the next one at once. The
/// first one that connects wins.
class _Race {
  _Race(this.total);

  /// how many addresses there are, and the place of the next one
  final int total;
  int next = 0;

  /// when the next one starts
  int nextAt = 0;
  final List<_Dial> dials = <_Dial>[];
}

/// One connect of a race.
class _Dial implements Finalizable {
  _Dial(this.place);

  int fd = -1;

  /// see [_Conn.use]
  int use = 0;
  final int place;
}

/// The connections to one address and port. For `https://` also to one server
/// name: the certificate of a connection was checked for that name only.
class _Pool {
  _Pool(this.key, this.address, this.port, this.host, this.waits);

  /// its key in [_Engine._pools]
  final int key;
  final Uint8List address;
  final int port;

  /// the host of the URL for `https://`, null for `http://`
  final String? host;
  final List<_Conn> idle = <_Conn>[];

  /// The HTTP/2 connections. They are never in [idle].
  List<_Conn>? h2;

  /// open connections, busy and idle
  int count = 0;

  /// The server may have HTTP/2: while a connection starts, the next requests
  /// wait. They may share it.
  bool waits;

  /// connections to `https://` with no end of the handshake yet
  int starting = 0;

  /// With [waits]: the requests do not wait longer than this for the one that
  /// starts. 0: they do not wait for it any more.
  int waitsUntil = 0;

  /// requests that wait for a connection
  Queue<_Pending>? queue;

  /// [_Engine._pump] works on it
  bool pumping = false;
}

/// The engine of a client, on the sockets of the OS. TLS is in
/// tls_socket.dart, the decoding of bodies in native.dart, and HTTP/2 in
/// engine_h2.dart.
///
/// All work is in [submit] (the request goes out at once) and in [_tick],
/// which reads the sockets that are ready. After a tick with events the next
/// one comes after a turn of the event loop. Else the [Waker] wakes the
/// engine.
///
/// Code of the user (a listener, the source of a body) can run inside of the
/// calls to a [_StreamPending]. It can start or stop requests and close the
/// client: after such a call, the state of the connection is checked again.
class _Engine {
  _Engine(
    this.client,
    int maxPerHost,
    int maxBody,
    Duration idleTimeout,
    this._context,
  ) : _maxPerHost = maxPerHost < 0 ? 0 : maxPerHost,
      _maxWhole = maxBody <= 0 || maxBody > _bodyLimit ? _bodyLimit : maxBody,
      _maxStream = maxBody <= 0 ? noLimit : maxBody,
      _idleTime = idleTimeout.inMicroseconds {
    _waker = _wakerOf(WeakReference<_Engine>(this), _poller);
    _collected.attach(this, (_waker, _poller), detach: this);
  }

  final DoxHttpClient client;

  /// Null before the first `https://` connection of a client with no
  /// certificates of its own.
  TlsContext? _context;
  final Poller _poller = Poller();
  late final Waker _waker;

  /// The waker does not hold the engine: a client that nobody uses can be
  /// collected.
  static Waker _wakerOf(WeakReference<_Engine> engine, Poller poller) => Waker(
    poller,
    () => engine.target?._onWake(),
    onDue: () => engine.target?._onDue(),
  );

  /// For a client that was collected. The finalizers of its connections
  /// close them.
  static final Finalizer<(Waker, Poller)> _collected =
      Finalizer<(Waker, Poller)>(((Waker, Poller) of) {
        of.$1.stop();
        of.$2.close();
      });

  final int _maxPerHost;

  /// The biggest body of a whole answer, and of a streamed one.
  final int _maxWhole;
  final int _maxStream;

  /// The biggest whole body when the caller gives no limit: 4 GiB.
  static const int _bodyLimit = 0xffffffff;

  /// 0 or less: idle connections stay open.
  final int _idleTime;

  final Map<int, _Pool> _pools = <int, _Pool>{};

  /// The connections by socket. One that connects can have more sockets.
  final Map<int, _Conn> _conns = <int, _Conn>{};

  /// The requests with no whole answer. The timeouts and [close] go by it,
  /// not by the connections: a request that none of them knows of still ends.
  final Set<_Pending> _live = Set<_Pending>.identity();

  /// how many connections connect
  int _connecting = 0;

  /// A tick runs, or a timer for one does.
  bool _ticking = false;

  /// The waker will call [_onWake].
  bool _armed = false;

  /// The first time that something is due, in microseconds of the clock of
  /// the client. What was due can be over by then.
  int _due = _never;
  static const int _never = 0x7fffffffffffffff;

  /// The clock of the waker at time 0 of the clock of the client.
  late final int _clockStart = Timeline.now - client._clock.elapsedMicroseconds;

  /// How long an address has to connect before the next one starts too.
  static const int _raceDelay = 250000;

  /// How long the requests to a server wait for the first handshake. The
  /// server may never answer it, but answer the next one.
  static const int _shakeWait = 500000;

  /// Idle connections are checked at most this often.
  static const int _sweepStep = 1000000;

  static const int _bufSize = 1 << 18;
  final Uint8List _buf = Uint8List(_bufSize);

  /// macOS and Windows take no length over 31 bits
  static const int _readMax = 1 << 30;

  /// for the look at an idle connection
  final Uint8List _one = Uint8List(1);
  final AnswerHead _head = AnswerHead();

  /// A streamed answer holds at most this many bytes that its listener did
  /// not get.
  static const int _high = 256 * 1024;

  /// The first piece of memory for a big body. The server can say any
  /// length, so the rest comes only when this much is there.
  static const int _firstBody = 64 << 20;

  /// the streams that got parts in this tick
  final List<_StreamPending> _touched = <_StreamPending>[];

  /// The connections that have more bytes, but no event will say it: TLS or
  /// a decoder holds them. The next tick goes on with them.
  List<_Conn> _looks = <_Conn>[];

  /// The HTTP/2 connections with bytes to send. [_batching]: something sends
  /// them soon.
  final List<_Conn> _marked = <_Conn>[];
  bool _batching = false;

  /// The HTTP/2 answers with coded bytes that wait for their listener, and
  /// now can go on.
  List<_Stream> _rests = <_Stream>[];

  /// Those that need no connection any more: the server sent all of it.
  final Set<_Stream> _ending = <_Stream>{};

  /// The servers with no HTTP/2, as `host:port`.
  final Set<String> _old = <String>{};
  static const int _oldMax = 256;

  /// for the TLS records of one read
  late final Uint8List _raw = Uint8List(_rawSize);
  static const int _rawSize = 1 << 17;

  /// for one part of a decoded body
  late final Uint8List _part = Uint8List(_partSize);
  static const int _partSize = 1 << 16;

  // ---- the requests ----

  void submit(_Pending req) {
    if (_live.isEmpty) {
      _waker.busy(true);
      DoxHttpClient._busy.add(client);
    }
    _live.add(req);
    if (req is _StreamPending) req.handed = req.request.length;
    // the timeout of an upload starts again each time bytes go out
    if (req.uploadWait != 0) {
      req.deadline = client._clock.elapsedMicroseconds + req.uploadWait;
    }
    if (req.deadline != 0) _dueAt(req.deadline);
    _begin(
      _pool(
        req.addresses[req.index].rawAddress,
        req.url.port,
        req.flags & DoxHttpClient._tls != 0 ? req.url.host : null,
      ),
      req,
    );
    if (!_ticking && !_armed && !client._closed) _arm();
  }

  /// The pool of an address. The key of an IPv4 address is the address and
  /// the port. That of an IPv6 address or of `https://` is a hash: the next
  /// key when another one has it.
  _Pool _pool(Uint8List address, int port, String? host) {
    int key = port;
    if (address.length == 4) {
      for (int i = 0; i < 4; i++) {
        key = key << 8 | address[i];
      }
    } else {
      for (int i = 0; i < address.length; i++) {
        key = (key * 31 + address[i]) & 0xffffffffffff;
      }
      key |= 1 << 60;
    }
    if (host != null) key = (key ^ host.hashCode << 20) | 1 << 61;
    while (true) {
      _Pool? pool = _pools[key];
      if (pool == null) {
        bool waits =
            host != null &&
            client.http2 &&
            (_old.isEmpty || !_old.contains('$host:$port'));
        return _pools[key] = _Pool(key, address, port, host, waits);
      }
      if (pool.port == port &&
          pool.host == host &&
          _same(pool.address, address)) {
        return pool;
      }
      key++;
    }
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Sends [req] on an idle connection or on a new one, or lets it wait.
  void _begin(_Pool pool, _Pending req) {
    if (pool.h2 != null && _share(pool, req)) return;
    while (pool.idle.isNotEmpty) {
      _Conn conn = pool.idle.removeLast();
      // Read first. The server may have closed the connection, or sent
      // bytes nobody asked for: they must not become the answer to this
      // request.
      TlsSocket? tls = conn.tls;
      bool quiet = tls != null
          ? tls.read(_raw, _one, 0, 1) == TlsResult.wait
          : c.recv(conn.fd, _one, 1) < 0 && c.isWait(c.errno());
      if (!quiet) {
        _drop(conn);
        continue;
      }
      _assign(conn, req);
      _write(conn);
      return;
    }
    if (_canOpen(pool)) {
      _open(pool, req);
    } else {
      (pool.queue ??= Queue<_Pending>()).addLast(req);
    }
  }

  /// [pool] may have one more connection.
  bool _canOpen(_Pool pool) {
    if (pool.waits && pool.starting > 0 && pool.waitsUntil != 0) return false;
    if (_maxPerHost == 0) return true;
    int count = pool.count;
    if (pool.h2 != null) count -= _leaving(pool);
    return count < _maxPerHost;
  }

  void _assign(_Conn conn, _Pending req) {
    req.conn = conn;
    conn
      ..req = req
      ..out = req.request
      ..outLen = req.request.length
      ..sent = 0;
    if (req.flags & DoxHttpClient._upload != 0) {
      conn
        ..wrote = 0
        ..told = 0
        ..framing = 0
        ..aborted = false
        ..more = true;
    }
  }

  /// Starts the requests that wait for a connection to [pool], while there
  /// is a free one. Drops a pool with nothing. Call it after each [_drop].
  void _pump(_Pool pool) {
    // a request that starts can end at once and come here again
    if (pool.pumping || client._closed) return;
    pool.pumping = true;
    Queue<_Pending>? queue;
    while (!client._closed &&
        (queue = pool.queue) != null &&
        queue!.isNotEmpty &&
        (pool.idle.isNotEmpty ||
            _canOpen(pool) ||
            (pool.h2 != null && _sharedOf(pool) != null))) {
      _begin(pool, queue.removeFirst());
    }
    pool.pumping = false;
    if (pool.count == 0 && (queue == null || queue.isEmpty)) {
      _pools.remove(pool.key);
    }
  }

  // ---- connect ----

  void _open(_Pool pool, _Pending req) {
    _Conn conn = _Conn(pool);
    pool.count++;
    if (pool.host != null) pool.starting++;
    if (pool.waits) {
      pool.waitsUntil = client._clock.elapsedMicroseconds + _shakeWait;
      _dueAt(pool.waitsUntil);
    }
    _connecting++;
    _assign(conn, req);
    int total = dialCount(
      req.addresses.length,
      req.index,
      req.best,
      req.bestTried,
    );
    req.sent = total;
    if (total > 1) {
      conn.race = _Race(total);
      return _dialNext(conn);
    }
    int slot = dialSlot(req.index, req.best, req.bestTried, 0);
    conn.use = _poller.newUse();
    int fd = _dial(conn, req.addresses[slot], conn, conn.use);
    if (fd < 0) return _lost(conn, _eConnect);
    _own(conn, fd);
  }

  /// Starts a connect to [address]: the socket, or -1 when it failed at
  /// once. The finalizer of [owner] closes the socket from its first moment:
  /// a kill can stop the isolate between any two calls here.
  int _dial(_Conn conn, InternetAddress address, Finalizable owner, int use) {
    Uint8List raw = address.rawAddress;
    if (raw.length != 4 && raw.length != 16) return -1;
    int fd = c.dialSocket(raw);
    if (fd < 0) return -1;
    c.closer.attach(owner, c.token(fd), detach: owner);
    // Windows does not tell of a connect that ended before
    if (c.isWindows) {
      _poller.set(fd, c.epollIn | c.epollOut, add: true, use: use);
    }
    if (!c.connect(fd, raw, conn.pool.port)) {
      _close(fd, owner);
      return -1;
    }
    if (!c.isWindows) {
      _poller.set(fd, c.epollIn | c.epollOut, add: true, use: use);
    }
    _conns[fd] = conn;
    return fd;
  }

  /// [fd] is the socket of [conn] from now on.
  void _own(_Conn conn, int fd) {
    conn
      ..fd = fd
      ..events = c.epollIn | c.epollOut;
  }

  /// Closes the socket [fd]. The finalizer of [owner] has it until the end.
  void _close(int fd, Finalizable owner) {
    _conns.remove(fd);
    _poller.remove(fd);
    c.closer.detach(owner);
    c.closeSocket(fd);
  }

  /// Starts the next address of the race of [conn]. The request fails when
  /// there is none and no other connect runs.
  void _dialNext(_Conn conn) {
    _Race race = conn.race!;
    _Pending req = conn.req!;
    race.nextAt = _never;
    while (race.next < race.total) {
      int place = race.next++;
      int slot = dialSlot(req.index, req.best, req.bestTried, place);
      _Dial dial = _Dial(place)..use = _poller.newUse();
      int fd = _dial(conn, req.addresses[slot], dial, dial.use);
      if (fd < 0) continue;
      dial.fd = fd;
      race.dials.add(dial);
      if (race.next < race.total) {
        race.nextAt = client._clock.elapsedMicroseconds + _raceDelay;
        _dueAt(race.nextAt);
      }
      return;
    }
    if (race.dials.isEmpty) _lost(conn, _eConnect | race.total << 8);
  }

  void _closeDial(_Dial dial) {
    _close(dial.fd, dial);
  }

  /// An event of the socket [fd] of a connection that connects.
  void _dialed(_Conn conn, int fd, int events, int use) {
    _Race? race = conn.race;
    // another use: the event of a closed socket with the same fd
    if (race == null && conn.use != use) return;
    int at = race == null
        ? -1
        : race.dials.indexWhere(
            (_Dial dial) => dial.fd == fd && dial.use == use,
          );
    if (race != null && at < 0) return;
    int state = c.dialState(fd, events);
    if (state == 0) return;
    if (race == null) {
      if (state < 0) return _lost(conn, _eConnect);
    } else {
      _Dial dial = race.dials.removeAt(at);
      if (state < 0) {
        _closeDial(dial);
        // any failure starts the next address at once
        return _dialNext(conn);
      }
      _own(conn, fd);
      conn.use = dial.use;
      // it keeps its finalizer
      conn.owner = dial;
      for (_Dial other in race.dials) {
        _closeDial(other);
      }
      conn
        ..race = null
        ..tried = race.next;
      if (dial.place > 0) client._won(conn.req, dial.place);
    }
    conn.connecting = false;
    _connecting--;
    if (conn.pool.host != null) return _secure(conn);
    _write(conn);
    // closed before one byte went out
    if (conn.broken && conn.sent == 0 && !conn.closed) {
      _lost(conn, _eConnect | conn.tried << 8);
    }
  }

  // ---- TLS ----

  /// Starts the TLS handshake of [conn].
  void _secure(_Conn conn) {
    String host = conn.pool.host!;
    InternetAddress? ip = InternetAddress.tryParse(host);
    Tls tls;
    try {
      tls = Tls.client(
        _context ??= TlsSocket.context(_noLines, http2: client.http2),
        ip?.rawAddress ?? utf8.encode(host),
        ip: ip != null,
        port: conn.pool.port,
        sessions: true,
      );
    } on TlsException {
      // no certificate can have this name
      return _lost(conn, _eTls);
    }
    conn
      ..tls = TlsSocket(conn.fd, tls)
      ..shaking = true;
    _shake(conn);
  }

  /// Goes on with the handshake. The request goes out only after it: then the
  /// certificate is good.
  void _shake(_Conn conn) {
    TlsSocket tls = conn.tls!;
    int result = tls.handshake(_raw);
    switch (result) {
      case > 0:
        conn.shaking = false;
        _Pool pool = conn.pool;
        pool.starting--;
        if (result & TlsSocket.h2 != 0) {
          _adopt(conn);
        } else {
          _write(conn);
          if (client.http2) _isOld(pool);
        }
        if (result & TlsSocket.held != 0 && !conn.closed) _look(conn);
      case TlsResult.wait:
        _want(conn, tls.waits ? c.epollIn | c.epollOut : c.epollIn);
      case TlsResult.failed:
        _lost(conn, _eTls);
      case TlsResult.unreached:
        _lost(conn, _eConnect | conn.tried << 8);
      case _:
        _lost(conn, _eClosed);
    }
  }

  /// The server of [pool] has no HTTP/2: no request waits for a connection
  /// that it could share.
  void _isOld(_Pool pool) {
    pool.waits = false;
    if (_old.length >= _oldMax) _old.clear();
    _old.add('${pool.host}:${pool.port}');
    _pump(pool);
  }

  /// The next tick goes on with [conn], also with no event.
  void _look(_Conn conn) {
    if (!conn.looks) {
      conn.looks = true;
      _looks.add(conn);
    }
    _soon();
  }

  void _lookAgain() {
    List<_Conn> list = _looks;
    _looks = <_Conn>[];
    for (_Conn conn in list) {
      conn.looks = false;
      Uint8List? rest = conn.rest;
      if (conn.closed) continue;
      if (conn.h2 != null) {
        _h2Read(conn, _buf);
      } else if (rest != null) {
        _inflate(
          conn,
          conn.req! as _StreamPending,
          rest,
          0,
          rest.length,
          conn.restWhole,
          conn.restClean,
        );
      } else if (conn.events != 0) {
        // not for a listener that has enough: see [resume]
        _read(conn);
      }
    }
  }

  // ---- send ----

  /// Sends what is left of the request of [conn].
  void _write(_Conn conn) {
    _flush(conn);
    _Pending? req = conn.req;
    if (req != null && req.flags & DoxHttpClient._upload != 0) {
      _progress(conn, req as _StreamPending);
    }
  }

  void _flush(_Conn conn) {
    TlsSocket? tls = conn.tls;
    if (tls != null) return _flushTls(conn, tls);
    int sent = conn.sent;
    int start = sent;
    int length = conn.outLen;
    Uint8List out = conn.out;
    while (sent < length && !conn.broken) {
      int n = c.sendPart(
        conn.fd,
        sent == 0 && length == out.length
            ? out
            : Uint8List.sublistView(out, sent, length),
      );
      if (n >= 0) {
        sent += n;
      } else {
        int error = c.errno();
        if (error == c.eIntr) continue;
        if (error == c.eAgain) break;
        // The server may have answered before it closed: the read gives the
        // answer or the error.
        conn.broken = true;
        _soon();
      }
    }
    conn.sent = sent;
    conn.wrote += sent - start;
    _want(
      conn,
      sent < length && !conn.broken ? c.epollIn | c.epollOut : c.epollIn,
    );
  }

  /// [_flush] through TLS. [_Conn.sent] is what TLS took.
  void _flushTls(_Conn conn, TlsSocket tls) {
    int start = conn.sent;
    while (!conn.broken) {
      int n = tls.write(conn.out, conn.sent, conn.outLen);
      if (n < 0) {
        conn.broken = true;
        _look(conn);
        break;
      }
      conn
        ..sent += n
        ..waits = tls.waits;
      if (conn.waits || conn.sent == conn.outLen) break;
    }
    conn.wrote += conn.sent - start;
    _want(
      conn,
      conn.unsent && !conn.broken ? c.epollIn | c.epollOut : c.epollIn,
    );
  }

  void _want(_Conn conn, int events) {
    if (conn.events == events) return;
    if (events == 0) {
      _poller.ignore(conn.fd);
    } else {
      _poller.set(conn.fd, events, add: conn.events == 0, use: conn.use);
    }
    conn.events = events;
  }

  /// Tells an upload how many bytes went out. The first call also says that
  /// the connection works.
  void _progress(_Conn conn, _StreamPending req) {
    if (conn.wrote <= conn.told) return;
    conn.told = conn.wrote;
    if (req.deadline != 0) {
      req.deadline = client._clock.elapsedMicroseconds + req.uploadWait;
      _dueAt(req.deadline);
    }
    // the request counts the bytes it gave, not the chunk framing
    int total = conn.wrote - conn.framing;
    req.onProgress(total < 0 ? 0 : total);
  }

  /// The most bytes of one chunk.
  static const int _chunkMax = 256 * 1024;

  /// More bytes of the body of [req].
  void body(_StreamPending req, Uint8List bytes) {
    if (client._closed) return;
    req.handed += bytes.length;
    _Stream? stream = req.stream;
    if (stream != null) return _h2Send(stream, bytes, false);
    _Conn? conn = req.conn;
    if (conn == null || !conn.more || conn.aborted || conn.broken) return;
    if (req.flags & DoxHttpClient._chunked != 0) {
      for (int at = 0; at < bytes.length; at += _chunkMax) {
        int left = bytes.length - at;
        int size = left < _chunkMax ? left : _chunkMax;
        String line = '${size.toRadixString(16)}\r\n';
        int head = line.length;
        Uint8List chunk = Uint8List(head + size + 2)
          ..setAll(0, line.codeUnits)
          ..setRange(head, head + size, bytes, at)
          ..[head + size] = 0x0d
          ..[head + size + 1] = 0x0a;
        conn.framing += head + 2;
        _append(conn, chunk, false);
      }
    } else {
      _append(conn, bytes, true);
    }
    _progress(conn, req);
  }

  /// Sends [bytes] after what waits. [borrowed]: the caller may change them
  /// later, so what does not go out now is copied.
  void _append(_Conn conn, Uint8List bytes, bool borrowed) {
    int waits = conn.outLen - conn.sent;
    if (waits == 0) {
      conn
        ..out = bytes
        ..outLen = bytes.length
        ..sent = 0;
      _flush(conn);
      if (conn.sent == conn.outLen) {
        conn
          ..out = _noLines
          ..outLen = 0
          ..sent = 0;
      } else if (borrowed) {
        conn
          ..out = bytes.sublist(conn.sent)
          ..outLen = bytes.length - conn.sent
          ..sent = 0;
      }
      return;
    }
    int need = waits + bytes.length;
    Uint8List out = conn.out;
    if (conn.outLen + bytes.length > out.length) {
      out = need * 2 <= out.length ? out : Uint8List(need * 2);
      out.setRange(0, waits, conn.out, conn.sent);
      conn
        ..out = out
        ..sent = 0
        ..outLen = waits;
    }
    out.setRange(conn.outLen, conn.outLen + bytes.length, bytes);
    conn.outLen += bytes.length;
    _flush(conn);
  }

  /// The body of [req] is whole, or the caller stops it ([aborted]): then
  /// the connection is not used again.
  void endBody(_StreamPending req, bool aborted) {
    if (client._closed) return;
    _Stream? stream = req.stream;
    if (stream != null) {
      if (!aborted) return _h2Send(stream, _noLines, true);
      return stream.conn.h2!.proto.abort(stream);
    }
    _Conn? conn = req.conn;
    if (conn == null || !conn.more) return;
    conn.more = false;
    if (aborted) {
      conn
        ..aborted = true
        ..out = _noLines
        ..outLen = 0
        ..sent = 0;
      if (!conn.connecting) _want(conn, conn.events & ~c.epollOut);
    } else if (req.flags & DoxHttpClient._chunked != 0 && !conn.broken) {
      conn.framing += 5;
      _append(conn, Uint8List.fromList('0\r\n\r\n'.codeUnits), false);
      _progress(conn, req);
    }
  }

  // ---- the loop ----

  void _arm() {
    _armed = true;
    _waker.arm();
  }

  void _onWake() {
    _armed = false;
    if (!_ticking) _tick();
  }

  /// A tick after a turn of the event loop. Not in the zone of the user.
  void _soon() {
    if (_ticking) return;
    _ticking = true;
    Zone.root.createTimer(Duration.zero, _tick);
  }

  void _tick() {
    if (client._closed) return;
    // no timer and no arm inside of a tick: it does one at its end
    _ticking = true;
    _batching = true;
    int n = 0;
    try {
      n = _poller.waitNow();
      for (int i = 0; i < n; i++) {
        int fd = _poller.fdAt(i);
        _Conn? conn = _conns[fd];
        if (conn == null) continue;
        int events = _poller.eventsAt(i);
        int use = _poller.useAt(i);
        if (conn.connecting) {
          _dialed(conn, fd, events, use);
        } else if (conn.use != use) {
          // the event of a closed socket with the same fd
        } else if (conn.shaking) {
          _shake(conn);
        } else if (conn.h2 != null) {
          if (events & c.epollOut != 0) _mark(conn);
          if (events & ~c.epollOut != 0) _h2Read(conn, _buf);
        } else {
          if (events & c.epollOut != 0 && conn.unsent) _write(conn);
          if (events & ~c.epollOut != 0 && !conn.closed) _read(conn);
        }
      }
      if (_looks.isNotEmpty) _lookAgain();
      if (c.isWindows && _connecting > 0) _lookAtDials();
      if (_rests.isNotEmpty) _unpackRests();
      if (_touched.isNotEmpty) _giveParts();
    } finally {
      _sendMarked();
      _ticking = false;
      if (!client._closed) {
        // more answers may wait: look again after a turn of the event loop
        if ((n > 0 && _live.isNotEmpty) ||
            _looks.isNotEmpty ||
            _rests.isNotEmpty) {
          _soon();
        } else if (!_armed) {
          _arm();
        }
      }
    }
  }

  /// WSAPoll of an old Windows does not tell of a connect that failed.
  void _lookAtDials() {
    for (int fd in _conns.keys.toList()) {
      _Conn? conn = _conns[fd];
      if (conn != null && conn.connecting) _dialed(conn, fd, 0, 0);
    }
  }

  void _giveParts() {
    List<_StreamPending> list = _touched.toList();
    _touched.clear();
    for (_StreamPending req in list) {
      req.pump();
    }
  }

  // ---- receive ----

  /// Reads at most [n] bytes of [conn] into [buf] at [at]: the count, or 0 and
  /// below for [_noBytes].
  int _recv(_Conn conn, Uint8List buf, int at, int n) {
    TlsSocket? tls = conn.tls;
    if (tls == null) {
      return c.recv(conn.fd, at == 0 ? buf : Uint8List.sublistView(buf, at), n);
    }
    int got = tls.read(_raw, buf, at, n);
    if (tls.more) _look(conn);
    return got;
  }

  void _read(_Conn conn) {
    _Pending? req = conn.req;
    Uint8List? body = conn.body;
    if (body != null && conn.mode == _mLength) {
      return _readBody(conn, body);
    }
    int room = _bufSize;
    if (conn.mode != _mHead && req is _StreamPending) {
      room = _high - (req.received - req.consumed);
      if (room > _bufSize) room = _bufSize;
      // The listener has enough: leave the bytes in the socket. [resume]
      // goes on.
      if (room <= 0) return _want(conn, 0);
    }
    Uint8List buf = _buf;
    int n = _recv(conn, buf, 0, room);
    if (n <= 0) return _noBytes(conn, n);
    if (req == null) {
      // bytes with no request: the server is not in step
      _drop(conn);
      return _pump(conn.pool);
    }
    Uint8List? held = conn.held;
    if (held != null) {
      int total = conn.heldLen + n;
      if (total > held.length) {
        held = Uint8List(total * 2)..setRange(0, conn.heldLen, held);
        conn.held = held;
      }
      held.setRange(conn.heldLen, total, buf);
      buf = held;
      n = total;
    }
    if (conn.mode == _mHead) {
      _readHead(conn, req, buf, n);
    } else {
      _take(conn, req, buf, 0, n);
    }
  }

  /// The body of a whole answer goes from the socket to its place.
  void _readBody(_Conn conn, Uint8List body) {
    int have = conn.bodyLen;
    int left = body.length - have;
    int n = _recv(conn, body, have, left < _readMax ? left : _readMax);
    if (n <= 0) return _noBytes(conn, n);
    have += n;
    conn.bodyLen = have;
    if (have == conn.length) return _finish(conn, body, true);
    if (have == body.length) {
      int size = have * 2 < conn.length ? have * 2 : conn.length;
      conn.body = Uint8List(size)..setRange(0, have, body);
    }
  }

  /// A read gave no byte: nothing is there, or the connection ended.
  void _noBytes(_Conn conn, int n) {
    if (conn.tls != null) {
      if (n == TlsResult.wait) return;
      if (n == TlsResult.failed) return _lost(conn, _eTls);
    } else if (n < 0 && c.isWait(c.errno())) {
      return;
    }
    // A body that ends with the connection. For TLS, 0 is the close of TLS:
    // an end with none may be a cut body.
    _Pending? req = conn.req;
    if (req != null && conn.mode == _mEnd && n == 0 && !conn.broken) {
      if (req is! _StreamPending) return _finish(conn, _bodyOf(conn), false);
      if (conn.coding == 0) return _finishStream(conn, req, false);
      return _inflate(conn, req, _noLines, 0, 0, true, false);
    }
    _lost(conn, _eClosed);
  }

  void _readHead(_Conn conn, _Pending req, Uint8List buf, int n) {
    bool streamed = req.flags & DoxHttpClient._stream != 0;
    AnswerHead head = _head;
    int at = head.parse(
      buf,
      n,
      req.flags & DoxHttpClient._headOnly != 0,
      // a streamed body has its limit while it comes
      streamed ? noLimit : _maxWhole,
    );
    if (at < 0) return _lost(conn, -at);
    if (at == 0) return _hold(conn, buf, 0, n);
    int length = head.length;
    // An answer to a request that asks for its own codings, or for a part,
    // stays as it is.
    conn.coding = length != 0 && req.flags & DoxHttpClient._decode != 0
        ? head.coding
        : 0;
    if (conn.coding != 0 && !hasNative) {
      // a redirect is read for its `location`
      if (head.status < 300 || head.status >= 400) return _lost(conn, _eCoded);
      conn.coding = 0;
    }
    conn.status = head.status;
    // what comes after the head has no part in it
    conn.held = null;
    conn.keep = head.keep;
    if (length < 0) {
      if (head.chunked) {
        conn.mode = _mChunked;
        (conn.chunks ??= ChunkReader()).reset();
      } else {
        conn.mode = _mEnd;
      }
    }
    if (req is _StreamPending) {
      if (length > 0) {
        conn
          ..mode = _mLength
          ..length = length;
      }
      // the timeout is for the head
      req.deadline = 0;
      req.onHead(
        head.status,
        conn.coding == 0 ? head.lines : decodedLines(head.lines),
      );
      // it may have stopped an upload: code of the user
      if (conn.closed || !identical(conn.req, req)) return;
      if (length == 0) return _finishStream(conn, req, at == n);
      if (at < n) _take(conn, req, buf, at, n);
      return;
    }
    conn.lines = head.lines;
    if (length < 0) {
      if (at < n) _take(conn, req, buf, at, n);
      return;
    }
    int have = n - at;
    if (have >= length) {
      // Bytes after the answer are not ours: do not use the connection
      // again.
      return _finish(
        conn,
        length == 0 ? _noLines : buf.sublist(at, at + length),
        have == length,
      );
    }
    // the rest may be there: the next event reads it
    int size = length < _firstBody ? length : _firstBody;
    if (size <= have) size = length;
    conn
      ..mode = _mLength
      ..length = length
      ..body = (Uint8List(size)..setRange(0, have, buf, at))
      ..bodyLen = have;
  }

  /// Keeps buf[from, n) until more bytes come.
  void _hold(_Conn conn, Uint8List buf, int from, int n) {
    if (from == n) {
      conn.held = null;
      return;
    }
    if (from > 0 || !identical(buf, conn.held)) {
      conn.held = Uint8List((n - from) * 2)..setRange(0, n - from, buf, from);
    }
    conn.heldLen = n - from;
  }

  /// The bytes buf[p, n) are the next ones of the body.
  void _take(_Conn conn, _Pending req, Uint8List buf, int p, int n) {
    int end = n;
    bool whole = false;
    bool clean = true;
    if (conn.mode == _mLength) {
      int left = conn.length - conn.bodyLen;
      if (n - p >= left) {
        end = p + left;
        whole = true;
        clean = end == n;
      }
    } else if (conn.mode == _mChunked) {
      ChunkReader chunks = conn.chunks!;
      int max = req is _StreamPending ? noLimit : _maxWhole - conn.bodyLen;
      int result = chunks.step(buf, p, n, max);
      if (result < 0) return _lost(conn, -result);
      end = chunks.end;
      whole = result == 1;
      clean = chunks.read == n;
      if (!whole) _hold(conn, buf, chunks.read, n);
    }
    int size = end - p;
    if (req is _StreamPending) {
      conn.bodyLen += size;
      if (conn.coding != 0) {
        return _inflate(conn, req, buf, p, end, whole, clean);
      }
      if (conn.bodyLen > _maxStream) return _lost(conn, _eTooBig);
      if (size > 0) {
        req.received += size;
        req.onPart(buf.sublist(p, end));
        _touched.add(req);
      }
      if (whole) _finishStream(conn, req, clean);
      return;
    }
    if (conn.bodyLen + size > _maxWhole) return _lost(conn, _eTooBig);
    if (whole && conn.body == null) {
      return _finish(conn, buf.sublist(p, end), clean);
    }
    Uint8List? body = conn.body;
    int total = conn.bodyLen + size;
    if (body == null || total > body.length) {
      Uint8List grown = Uint8List(total < 8192 ? 16384 : total * 2);
      if (body != null) grown.setRange(0, conn.bodyLen, body);
      conn.body = body = grown;
    }
    body.setRange(conn.bodyLen, total, buf, p);
    conn.bodyLen = total;
    if (whole) _finish(conn, _bodyOf(conn), clean);
  }

  static Uint8List _bodyOf(_Answer conn) {
    Uint8List? body = conn.body;
    if (body == null) return _noLines;
    return _fit(body, conn.bodyLen);
  }

  /// The first [n] bytes of [b]. A copy when the most of [b] is not used: the
  /// caller can keep the body for a long time.
  static Uint8List _fit(Uint8List b, int n) {
    if (n == b.length) return b;
    return n < b.length ~/ 2 ? b.sublist(0, n) : Uint8List.sublistView(b, 0, n);
  }

  // ---- decode ----

  /// The results of [_step]. Below 0: a negative error.
  static const int _stepMore = 0;
  static const int _stepFull = 1;
  static const int _stepDone = 2;
  static const int _stepSkip = 3;

  /// Gives the listener of [req] what the coded bytes buf[p, end) of [of]
  /// decode to, as far as it has room. [whole]: they are the last of the body.
  /// - [_stepMore]: all of them are used.
  /// - [_stepFull]: the listener has enough. The others are in
  ///   [_Answer.rest].
  /// - [_stepDone]: the body is whole.
  /// - [_stepSkip]: the body is bad, but nobody needs it.
  int _step(
    _Answer of,
    _StreamPending req,
    Uint8List buf,
    int p,
    int end,
    bool whole,
  ) {
    // an empty body is not coded
    if (p == end && of.decoder == null) return whole ? _stepDone : _stepMore;
    Decoder decoder = of.decoder ??= Decoder(of.coding);
    while (true) {
      int room = _high - (req.received - req.consumed);
      if (room <= 0) {
        of.rest = identical(buf, of.rest)
            ? Uint8List.sublistView(buf, p, end)
            : buf.sublist(p, end);
        return _stepFull;
      }
      if (room > _partSize) room = _partSize;
      int result = decoder.step(
        buf,
        p,
        end,
        whole ? Decoder.last : Decoder.part,
        _part,
        0,
        room,
      );
      p += decoder.used;
      int made = decoder.made;
      if (made > 0) {
        of.decoded += made;
        if (of.decoded > _maxStream) return -_eTooBig;
        req.received += made;
        req.onPart(_part.sublist(0, made));
        _touched.add(req);
      }
      switch (result) {
        case Decoder.full:
          continue;
        case Decoder.wait:
          return _stepMore;
        case Decoder.done:
          return _stepDone;
        case _:
          // a redirect is read for its `location`, not for its body
          return of.status >= 300 && of.status < 400 ? _stepSkip : -_eBad;
      }
    }
  }

  /// [_step] for an HTTP/1.1 connection. [clean]: no byte came after the
  /// body.
  void _inflate(
    _Conn conn,
    _StreamPending req,
    Uint8List buf,
    int p,
    int end,
    bool whole,
    bool clean,
  ) {
    int result = _step(conn, req, buf, p, end, whole);
    switch (result) {
      case _stepMore:
        if (conn.rest == null) return;
        // the socket was left alone for these bytes
        conn.rest = null;
        _want(conn, conn.unsent ? c.epollIn | c.epollOut : c.epollIn);
        if (conn.tls != null) _look(conn);
      case _stepFull:
        // [resume] goes on
        conn
          ..restWhole = whole
          ..restClean = clean;
        _want(conn, 0);
      case _stepDone:
        _finishStream(conn, req, clean);
      case _stepSkip:
        _finishStream(conn, req, false);
      case _:
        _lost(conn, -result);
    }
  }

  /// The most bytes that one step of [_decode] makes: the VM can not stop the
  /// isolate during it.
  static const int _stepMax = 1 << 20;

  /// gzip makes at most this many bytes of one.
  static const int _gzipMost = 1032;

  /// The decoded [body]. Null: an error, in [_decodeError].
  Uint8List? _decode(int coding, Uint8List body) {
    int n = body.length;
    // gzip has the size at the end. Any size can be there: it is only the
    // first try, and not more than gzip can pack into the body.
    int size = n * 4;
    if (coding == Decoder.gzip && n >= 18) {
      size = ByteData.sublistView(body).getUint32(n - 4, Endian.little);
      if (size > n * _gzipMost) size = n * _gzipMost;
    }
    if (size > _firstBody) size = _firstBody;
    if (size > _maxWhole) size = _maxWhole;
    if (size < 64) size = 64;
    Uint8List out = Uint8List(size);
    int at = 0;
    int made = 0;
    Decoder decoder = Decoder(coding);
    try {
      while (true) {
        int room = out.length - made;
        // no room: this step can still find the end of the body
        bool last = room == 0;
        if (room > _stepMax) room = _stepMax;
        int result = decoder.step(body, at, n, Decoder.whole, out, made, room);
        at += decoder.used;
        made += decoder.made;
        if (made > _maxWhole) {
          _decodeError = _eTooBig;
          return null;
        }
        if (result == Decoder.done) {
          return _fit(out, made);
        }
        if (result != Decoder.full) {
          _decodeError = _eBad;
          return null;
        }
        if (last) {
          // one over the limit shows that it is too big
          int more = out.length * 2;
          if (more > _maxWhole) more = _maxWhole + 1;
          out = Uint8List(more)..setRange(0, made, out);
        }
      }
    } finally {
      decoder.close();
    }
  }

  int _decodeError = 0;

  // ---- the end of a request ----

  /// The whole answer of [conn] is there. [clean]: no byte came after it.
  void _finish(_Conn conn, Uint8List body, bool clean) {
    _WholePending req = conn.req! as _WholePending;
    int status = conn.status;
    Uint8List lines = conn.lines;
    int coding = conn.coding;
    // The server may answer before it has the whole request (eg. 401 or 413
    // for a big body). It then still waits for the other bytes, and would
    // read the next request as those bytes.
    // [_release] can start the next request, and that runs code of the user: a
    // `close()` there must not fail this one.
    _less(req);
    _release(conn, clean && conn.keep && !conn.unsent);
    _answer(req, status, lines, coding, body);
  }

  /// Gives [req] its answer.
  void _answer(
    _WholePending req,
    int status,
    Uint8List lines,
    int coding,
    Uint8List body,
  ) {
    // the connection is in order, also when the body is not
    if (coding != 0 && body.isNotEmpty) {
      Uint8List? plain = _decode(coding, body);
      if (plain != null) {
        lines = decodedLines(lines);
        body = plain;
      } else if (_decodeError != _eBad || status < 300 || status >= 400) {
        // a redirect is read for its `location`, not for its body
        return client._failed(req, _decodeError);
      }
    }
    req.completer.complete(
      DoxHttpClientResponse._(req.url, status, lines, body)
        .._setSent(req.url, req.method, req.headers, req.body),
    );
  }

  /// The streamed answer of [conn] is whole.
  void _finishStream(_Conn conn, _StreamPending req, bool clean) {
    req.onEnd();
    _touched.add(req);
    bool sent = !conn.unsent && !conn.more && !conn.aborted;
    // before [_release], see [_finish]
    _less(req);
    _release(conn, clean && conn.keep && sent);
  }

  /// The request of [conn] is over. [again]: the next one can use it.
  void _release(_Conn conn, bool again) {
    conn.req!.conn = null;
    _Pool pool = conn.pool;
    conn
      ..req = null
      ..used = true
      ..mode = _mHead
      ..out = _noLines
      ..outLen = 0
      ..sent = 0
      ..lines = _noLines
      ..body = null
      ..bodyLen = 0
      ..held = null
      ..heldLen = 0
      ..coding = 0;
    _endDecoder(conn);
    if (again && !conn.broken) {
      int now = client._clock.elapsedMicroseconds;
      conn.idleSince = now;
      if (_idleTime > 0) _dueAt(now + _idleTime);
      pool.idle.add(conn);
      if (pool.queue == null) return;
    } else {
      _drop(conn);
    }
    _pump(pool);
  }

  void _endDecoder(_Answer conn) {
    Decoder? decoder = conn.decoder;
    if (decoder == null) return;
    decoder.close();
    conn
      ..decoder = null
      ..decoded = 0
      ..rest = null;
  }

  /// [req] is over. A second call for it changes nothing.
  void _less(_Pending req) {
    if (!_live.remove(req) || _live.isNotEmpty) return;
    _waker.busy(false);
    DoxHttpClient._busy.remove(client);
  }

  /// The request of [conn] failed with [error]. It goes again when the
  /// connection was a kept one with no answer byte.
  void _lost(_Conn conn, int error) {
    _Pending? req = conn.req;
    bool again =
        req != null &&
        error == _eClosed &&
        conn.used &&
        conn.mode == _mHead &&
        conn.held == null &&
        !req.retried &&
        req.flags & DoxHttpClient._again != 0 &&
        req.flags & DoxHttpClient._upload == 0;
    _Pool pool = conn.pool;
    // no request waits for a server that takes no connection
    if (pool.waits && (conn.tls == null || conn.shaking)) pool.waits = false;
    _drop(conn);
    if (req != null) {
      if (again) {
        // first in the queue: it is older than each request there
        req.retried = true;
        (pool.queue ??= Queue<_Pending>()).addFirst(req);
      } else {
        _less(req);
        client._failed(req, error);
      }
    }
    _pump(pool);
  }

  /// Closes [conn] and its connects. Its open streams end with [error]. Call
  /// [_pump] after it.
  void _drop(_Conn conn, [int error = _eClosed]) {
    if (conn.closed) return;
    conn.closed = true;
    if (conn.connecting) _connecting--;
    _Pool pool = conn.pool;
    pool.count--;
    if (pool.host != null && (conn.tls == null || conn.shaking)) {
      pool.starting--;
    }
    _H2? h2 = conn.h2;
    List<H2Stream> open = const <H2Stream>[];
    if (h2 != null) {
      open = h2.proto.streams.values.toList();
      h2.proto.kill();
      pool.h2!.remove(conn);
    } else if (conn.req == null) {
      pool.idle.remove(conn);
    }
    conn.req?.conn = null;
    conn.req = null;
    _Race? race = conn.race;
    if (race != null) {
      for (_Dial dial in race.dials) {
        _closeDial(dial);
      }
      conn.race = null;
    }
    _endDecoder(conn);
    conn.tls?.close();
    conn.tls = null;
    if (conn.fd >= 0) _close(conn.fd, conn.owner);
    // the newest first: each goes in front of the requests that wait
    for (H2Stream s in open.reversed) {
      _h2Fail(s as _Stream, error, false, error == _eClosed);
    }
  }

  /// Forgets a streamed request and closes its connection, or its stream.
  void cancel(_StreamPending req) {
    if (client._closed) return;
    _Stream? stream = req.stream;
    if (stream != null) {
      _h2Stop(stream);
      return _settle(stream.conn);
    }
    _Conn? conn = req.conn;
    if (conn != null) {
      _drop(conn);
      _less(req);
      return _pump(conn.pool);
    }
    // it waits for a connection, or it is over
    for (_Pool pool in _pools.values) {
      if (pool.queue?.remove(req) ?? false) {
        _less(req);
        return _pump(pool);
      }
    }
    _less(req);
  }

  /// The listener of [req] took bytes: its connection reads again.
  void resume(_StreamPending req) {
    if (client._closed) return;
    _Stream? stream = req.stream;
    if (stream != null) return _h2Resume(stream, req);
    _Conn? conn = req.conn;
    if (conn == null || conn.events != 0) return;
    // what the decoder holds goes first, see [_inflate]
    if (conn.rest == null) {
      _want(conn, conn.unsent ? c.epollIn | c.epollOut : c.epollIn);
    }
    if (conn.rest == null && conn.tls == null) return _soon();
    _look(conn);
  }

  // ---- the times ----

  void _dueAt(int at) {
    if (at >= _due) return;
    _due = at;
    _waker.due(at + _clockStart);
  }

  /// Fails the requests that are over their timeout, starts the next address
  /// of a race and closes the connections that are idle for too long.
  void _onDue() {
    if (client._closed) return;
    int now = client._clock.elapsedMicroseconds;
    if (_due > now) {
      // the time of another engine
      // Not the same time again: [_clockStart] can be too early.
      if (_due != _never) _waker.due(Timeline.now + _due - now);
      return;
    }
    _due = _never;
    // Each open request is in [_live], also when no connection knows of it.
    // So none can miss its timeout.
    List<_Pending> late = <_Pending>[
      for (_Pending req in _live)
        if (_isLate(req, now)) req,
    ];
    if (late.isNotEmpty) {
      _failLate(late, now);
      if (client._closed) return;
    }
    int next = _never;
    for (_Pool pool in _pools.values.toList()) {
      if (!pool.waits || pool.starting == 0 || pool.waitsUntil == 0) continue;
      if (pool.waitsUntil > now) {
        if (pool.waitsUntil < next) next = pool.waitsUntil;
        continue;
      }
      pool
        ..waits = false
        ..waitsUntil = 0;
      _pump(pool);
      if (client._closed) return;
    }
    for (_Conn conn in _conns.values.toList()) {
      if (conn.closed) continue;
      _Pending? req = conn.req;
      _H2? h2 = conn.h2;
      if (h2 != null && h2.proto.streams.isNotEmpty) continue;
      if (req == null) {
        if (_idleTime <= 0) continue;
        int at = conn.idleSince + _idleTime;
        if (at <= now) {
          // a request may wait for the place of this connection
          _drop(conn);
          _pump(conn.pool);
        } else {
          // not one look for each connection
          if (at < now + _sweepStep) {
            at = now + (_idleTime < _sweepStep ? _idleTime : _sweepStep);
          }
          if (at < next) next = at;
        }
        continue;
      }
      _Race? race = conn.race;
      if (race != null) {
        // this sets the next time of the race
        if (race.nextAt <= now) {
          _dialNext(conn);
        } else if (race.nextAt < next) {
          next = race.nextAt;
        }
      }
    }
    for (_Pending req in _live) {
      if (req.deadline != 0 && req.deadline < next) next = req.deadline;
    }
    if (next != _never) _dueAt(next);
  }

  /// Fails the requests [late].
  void _failLate(List<_Pending> late, int now) {
    // The queues first: a connection that closes below gives its place to a
    // request that waits, and that one must not be over its timeout too.
    for (_Pool pool in _pools.values) {
      pool.queue?.removeWhere((_Pending req) => _isLate(req, now));
    }
    Set<_Conn> shared = <_Conn>{};
    for (_Pending req in late) {
      // code of the user can have stopped it
      if (!_live.contains(req)) continue;
      _Stream? stream = req.stream;
      _Conn? conn = req.conn;
      if (stream != null) {
        shared.add(stream.conn);
        _h2Late(stream);
      } else if (conn != null && identical(conn.req, req)) {
        _lost(conn, _eTimeout);
      } else {
        _less(req);
        client._failed(req, _eTimeout);
      }
      if (client._closed) return;
    }
    shared.forEach(_settle);
  }

  static bool _isLate(_Pending req, int now) =>
      req.deadline != 0 && now >= req.deadline;

  /// Closes all connections. The client is closed already. Its open requests
  /// fail.
  void close() {
    _collected.detach(this);
    List<_Pending> open = _live.toList();
    // whole answers that their listeners did not get yet
    List<_StreamPending> ended = _touched.toList();
    for (_Pending req in open) {
      _Stream? stream = req.stream;
      if (stream != null) _endDecoder(stream);
      req
        ..stream = null
        ..conn = null;
    }
    for (_Conn conn in _conns.values.toList()) {
      _drop(conn);
    }
    _ending.clear();
    _rests.clear();
    _marked.clear();
    _pools.clear();
    _touched.clear();
    _looks.clear();
    _context?.close();
    open.forEach(_less);
    _waker.stop();
    _poller.close();
    for (_Pending req in open) {
      client._fail(req, DoxHttpFailure.clientClosed);
    }
    for (_StreamPending req in ended) {
      req.pump();
    }
  }
}
