part of 'engine.dart';

/// One connection of a pool: its socket, its TLS, its buffers, its times, and
/// the requests that wait for answers. A driver adds the messages.
///
/// The engine calls the driver only in [connected], [asked], [secured],
/// [greet], [replies], [needOf], [put], [stopping], [stop], [save] and
/// [restore]. An error of the driver ends the connection. In [put] it fails only
/// that request, and in [greet] and [replies] only a [Broken] ends it.
///
/// What a driver must keep:
/// - It never closes the socket, and never uses it after [close] or [lost].
/// - It sends only through the out buffer, and then calls [Engine.touch].
/// - Each request in the queue that starts at [head] ends one time: [pop] takes
///   it off, and then the driver calls [PoolRequest.complete] or
///   [PoolRequest.fail]. Also when the server sends nonsense.
/// - All answers come in the order of the requests.
abstract base class PoolConnection extends OutBuffer {
  /// [born]: null for a new one. Else another isolate had it, see [restore].
  PoolConnection(this.pool, this.slot, int? born, this.last)
    : engine = pool.engine,
      _born = born ?? Timeline.now + pool.settings!.agePart() {
    if (born != null) return;
    _until = Timeline.now + _connectTime;
    engine.dueAt(_until);
  }

  // The steps of [state], in their order. [asking]: the server says if it has
  // TLS. A driver that needs no such step goes on with [greeting] at once.
  static const int dialing = 0;
  static const int asking = 1;
  static const int shaking = 2;
  static const int greeting = 3;
  static const int ready = 4;
  static const int closed = 5;

  /// connect and login, in microseconds
  static const int _connectTime = 15000000;

  /// A query can be in the socket of the server, not read yet, when its cancel
  /// comes. Then the server ignores the cancel. So while the
  /// query still runs, the cancel is sent again after this long.
  static const int _cancelAgain = 50000;

  final Pool pool;
  final Engine engine;
  int state = dialing;

  /// Its number at the keeper, 0 when the keeper took it back. The keeper owns
  /// the socket: this isolate only uses it, and never closes it.
  int slot;

  /// connect and login must be done by then
  int _until = 0;

  /// The connect to this address must be done by then: the next one gets its
  /// part of the time too.
  int _dialUntil = Engine._never;

  /// -1: none now
  int fd = -1;

  /// see [Poller.newUse]
  int use = 0;

  /// Where the socket goes: an IP address, or the path of a Unix socket.
  String address = '';

  /// the host can have another address by now
  bool _stale = false;

  /// null: plain text
  Secure? _tls;

  /// for the [Tls] object of this socket, see [Tls.borrow]. 0: none.
  int _ticket = 0;

  /// What stops a query of this connection, see [StopJob.key]. Set it with
  /// [tellKey].
  Uint8List? key;

  /// the id of the transaction that owns this connection, or 0
  int tx = 0;

  /// the time of the last answer
  int last;

  /// When it came from another isolate, 0 for a new one. [PoolSettings.inactive]
  /// counts from here too: else one that the keeper sends again, as it is one of
  /// the last ones, would go back at once, and so on.
  int _taken = 0;

  /// The start, later by [PoolSettings.agePart].
  final int _born;

  /// Of the pool at the start of the connect. It is higher after each clear, see
  /// [Pool.clear].
  int generation = 0;

  /// The pool was cleared after its start: an error of it says nothing about the
  /// connections of now.
  bool get isStale => generation <= pool._stale;

  /// See [retire].
  bool _old = false;

  /// see [reserve]
  bool _reserved = false;

  /// see [pause]
  bool paused = false;

  /// a [resume] is on the way
  bool _resuming = false;

  /// in the list of connections to flush
  bool dirty = false;

  /// how many bytes of the out buffer the socket has
  int _sent = 0;

  /// the socket is full: the poller tells when it is not
  bool _blocked = false;

  /// the requests that wait for their answers, the first one next
  PoolRequest? head;
  PoolRequest? _newest;

  /// The requests that wait: for the login, for one before them that is
  /// [StopRequest.alone], or for a cancel. Such a one always comes here first.
  Queue<PoolRequest> _early = Queue<PoolRequest>();

  /// the request that has the connection for itself now
  StopRequest? _solo;

  /// A [stop] is on the way. Until its end, no other query runs here: it
  /// would stop that one.
  bool _cancelling = false;

  /// when the last one was sent
  int _cancelAt = 0;

  /// New requests go to [_early].
  bool holds = true;

  /// The pool gives it no new request, see [Pool.pick].
  bool alone = false;

  /// requests with no answer
  int load = 0;

  /// The prepared statements of the isolates before. In memory of the keeper, so null after
  /// [close].
  MovedStatements? moved;

  // ---- what a driver does ----

  /// The socket is connected. The driver sends its first message, or waits for
  /// the one of the server, and sets [state]. With [hasTls] it calls [startTls]
  /// before anything secret goes out.
  void connected();

  /// The socket can be read while [state] is [asking]. The driver reads it with
  /// its own `recv`, so no byte of the TLS handshake gets into the buffer.
  void asked();

  /// The TLS handshake is done, and all goes through it now. The driver sets
  /// [state] to [greeting].
  void secured();

  /// Reads the whole messages of the login in `b[at..end]`, and sets [at] to
  /// the first byte that it did not use. At the end of the login it calls
  /// [opened], and returns.
  void greet(Uint8List b, ByteData d, int end);

  /// Like [greet], for the answers of the requests. It moves [at] before the
  /// work on a message: when that throws, the engine gives the error to the
  /// request at [head] and calls it again.
  void replies(Uint8List b, ByteData d, int end);

  /// How many bytes the message that starts at 0 needs. [rest]: how many are
  /// there. More than that, but only a guess when the length is not there yet.
  int needOf(ByteData d, int rest);

  /// Writes the messages of [request] to the out buffer. [values]: used when it
  /// has no [PoolRequest.tail]. When it throws, nothing of it may stay there.
  void put(PoolRequest request, List<Object?> values);

  /// The app cancelled [request], which runs here. The driver ends it, eg. with
  /// [sendCancel].
  void stopping(StopRequest request);

  /// The listener of the stream [request], which runs here, is ready for more.
  /// After a [pause] the driver calls [resume].
  void more(StopRequest request) {}

  /// Tells the server to stop the query that runs now. Done when no late stop
  /// can hit another query. An error ends the connection.
  Future<void> stop();

  /// The state for [restore] in the next isolate: only what can go between
  /// isolate groups. The new prepared statements go to [fresh], see
  /// [MovedStatements.record].
  List<Object?> save(BytesBuilder fresh);

  /// The state of the isolate before. [moved] is there too.
  void restore(List<Object?> state);

  // ---- connect ----

  /// The connect of the socket [fd] to [address] is on the way. [more]: how many
  /// addresses come after it.
  void dial(int fd, String address, int ticket, int more) {
    if (more > 0) {
      // the first request has not more time than [Pool.timeout]
      int now = Timeline.now;
      int whole = min(_connectTime, pool.timeout);
      int left = max(0, _until - _connectTime + whole - now);
      _dialUntil = now + left ~/ (more + 1);
      engine.dueAt(_dialUntil);
    }
    _ticket = ticket;
    this.fd = fd;
    this.address = address;
    use = engine.poller.newUse();
    engine.conns[fd] = this;
    engine.poller.set(fd, c.epollOut, add: true, use: use);
    engine.watch();
  }

  /// It is ready: another isolate used the socket [fd] and gave it to the pool.
  /// [ticket]: 0 for plain text. [state]: of its [save]. [log], [length]: see
  /// [MovedStatements].
  void take(
    int fd,
    String address,
    int ticket,
    Uint8List? key,
    List<Object?> state,
    int log,
    int length,
  ) {
    this.fd = fd;
    this.address = address;
    use = engine.poller.newUse();
    engine.conns[fd] = this;
    this.key = key;
    if (ticket != 0) _tls = Secure(engine.driver, Tls.borrow(ticket), fd);
    if (length > 0) moved = MovedStatements(log, length);
    restore(state);
    this.state = ready;
    _update();
    if (pool.maxAge != 0) engine.dueAt(_born + pool.maxAge);
    if (pool.idle != 0) engine.dueAt(last + pool.idle);
    _taken = engine.now;
    if (pool.inactive != 0) engine.dueAt(_taken + pool.inactive);
    engine.poller.set(fd, c.epollIn, add: true, use: use);
    engine.watch();
  }

  /// The connection ends with [error]. True: the others of the pool are as bad,
  /// so [Pool.clear] comes before its requests fail.
  bool clears(Object error) => false;

  /// Nothing uses it, and nothing is on the way: another isolate can have it.
  bool get isFree =>
      state == ready &&
      load == 0 &&
      tx == 0 &&
      !_cancelling &&
      len == 0 &&
      _heldLen == 0;

  /// The pool gets this free connection for another isolate.
  void give() {
    Secure? tls = _tls;
    // With a part of a record on the way only this isolate can go on. That is
    // rare, so a new connection takes this place.
    if (_old || tls != null && !tls.isIdle) return close();
    BytesBuilder fresh = BytesBuilder(copy: false);
    List<Object?> state = save(fresh);
    int slot = this.slot;
    // no [Say.lost] for it
    this.slot = 0;
    // Nothing here uses the [Tls] object and [moved] after this, and only then
    // the message says so.
    close();
    engine._link.give(slot, last, tls != null, state, fresh.takeBytes());
  }

  /// Gives the socket back for one to the next address. [why]: what this one
  /// said.
  void _redial(String why) {
    _dialUntil = Engine._never;
    _leaveSocket();
    engine._link.send(Say.redial, <Object>[slot, why]);
  }

  void _dialed(int events) {
    int error = c.socketError(fd);
    int up = error != 0 ? -1 : c.dialState(fd, events);
    if (up == 0) return;
    if (up < 0) {
      return _redial(error != 0 ? c.errorText(error) : 'the connect failed');
    }
    _dialUntil = Engine._never;
    engine.poller.set(fd, c.epollIn, use: use);
    connected();
  }

  /// The settings want TLS on this socket, see [startTls].
  bool get hasTls => _ticket != 0;

  // ---- TLS ----

  /// The server is ready for the handshake. All bytes before it are gone from
  /// the buffers.
  void startTls() {
    try {
      _tls = Secure(engine.driver, Tls.borrow(_ticket), fd);
    } on TlsException catch (e) {
      return lost(_error(pool.settings!.tlsError(e.message)));
    }
    state = shaking;
    _shake();
  }

  Object _error(String text) => engine.driver.error(text);

  void _shake() {
    Secure secure = _tls!;
    Tls tls = secure.tls;
    while (true) {
      switch (secure.shake()) {
        case Tls.wait:
          // some records can wait for the socket
          return engine.touch(this);
        case Tls.ask when !pool.settings!.checksTls:
          tls.accept(true);
          secure.judged();
        case Tls.ask:
          return _refused(tls.verifyError);
        case Tls.evaluate:
          tls.evaluated().then(_judged, onError: _notJudged);
          return;
        case Tls.closed:
          return lost(_error(pool.settings!.tlsError('connection closed')));
        case Tls.failed:
          return lost(
            _error(
              pool.settings!.tlsError(
                Secure.why(tls.verifyError, tls.failure.message),
              ),
            ),
          );
        default:
          secured();
          // no event says it
          if (secure.pending) _read();
          return;
      }
    }
  }

  /// The system checked the certificate.
  void _judged(int error) {
    if (state != shaking) return;
    if (error != 0) return _refused(error);
    Secure secure = _tls!;
    secure.tls.judge(0);
    secure.judged();
    try {
      _shake();
    } on Broken catch (e) {
      lost(e.error);
    }
  }

  void _notJudged(Object error) => lost(_error(pool.settings!.tlsError(error)));

  /// The certificate is bad.
  void _refused(int error) {
    String why = Secure.why(error, 'bad certificate ($error)');
    lost(_error(pool.settings!.tlsError(why)));
  }

  // ---- requests ----

  /// Takes a request that has its [PoolRequest.tail], or needs none.
  void add(PoolRequest request) {
    if (request is StopRequest) request.conn = this;
    if (!holds && !_isAlone(request)) return _writeNow(request);
    _early.add(request);
    load++;
    _update();
    // a cancel in this turn still finds it in [_early]
    if (state == ready) engine.touch(this);
  }

  void _update() {
    bool busy = _cancelling || _solo != null;
    holds = state != ready || busy || _early.isNotEmpty;
    alone =
        _old ||
        _reserved ||
        busy ||
        _early.isNotEmpty && _isAlone(_early.first);
  }

  /// It takes no new request, and closes when it is free. For the driver: after
  /// something that the next request must not see.
  void retire() {
    _old = true;
    _update();
  }

  /// It is stale: it takes no new request. The ones that it did not send go to
  /// [others], but not those of its transaction.
  void _outdate(List<PoolRequest> others) {
    if (state != ready || tx == 0) {
      Queue<PoolRequest> own = Queue<PoolRequest>();
      List<PoolRequest> free = <PoolRequest>[];
      for (PoolRequest request in _early) {
        free.add(request);
        if (!request.isEnd) continue;
        // [tx] is 0 already, but all until here is of the transaction
        own.addAll(free);
        free.clear();
      }
      for (PoolRequest request in free) {
        // another connection starts the transaction
        if (request.kind == PoolRequest.isBegin) engine.forget(this);
        if (request is StopRequest) request.conn = null;
      }
      others.addAll(free);
      load -= free.length;
      _early = own;
    }
    retire();
  }

  /// Ends a stale one, if it has no request.
  void _endStale() {
    if (load != 0 || tx != 0) return;
    state < ready ? close() : _rest();
  }

  /// With [on] it takes no new request of the pool, eg. until the server said
  /// that a transaction is over.
  void reserve(bool on) {
    _reserved = on;
    _update();
  }

  /// Writes the requests that wait, as far as they can go now.
  void proceed() {
    if (state != ready) return;
    if (_stopped != null && head == null) {
      // it ended by itself: no need to wait for the turn of its stop
      engine._link.send(Say.unstop, <Object>[slot]);
    }
    while (_early.isNotEmpty && _solo == null && !_cancelling) {
      PoolRequest request = _early.first;
      if (_isAlone(request) && head != null) break;
      // before its write: when that throws, no request may stay here that the
      // server has already
      _early.removeFirst();
      load--;
      _writeNow(request);
      if (state != ready) return;
      engine.dueAt(request.at + pool.timeout);
    }
    _update();
  }

  /// Writes a request that has its tail. An error fails only this one: the server
  /// never had it.
  void _writeNow(PoolRequest request) {
    try {
      write(request, const <Object?>[]);
    } on Object catch (e, stack) {
      if (request.kind == PoolRequest.isBegin) engine.forget(this);
      if (request is StopRequest) request.conn = null;
      request.fail(e is Broken ? e.error : e, stack);
      // the server still has the transaction
      if (request.isEnd) return lost(_error('the transaction did not end'));
      // It can be free now: [Engine._flush] looks at one that [holds].
      holds = true;
      engine.touch(this);
    }
  }

  /// After a request left it with no message of the server.
  void _freed() {
    if ((pool.retires || _old) && load == 0 && tx == 0) _rest();
    pool.settle();
    if (pool.tight) pool.release();
  }

  /// It is free, and [_old], or the pool has a limit for its time.
  void _rest() {
    if (state != ready || _cancelling) return;
    if (_old) return close();
    if (pool.idle != 0) engine.dueAt(last + pool.idle);
    if (pool.inactive != 0) engine.dueAt(last + pool.inactive);
  }

  // ---- cancels ----

  /// See [StopRequest.cancel].
  void cancel(StopRequest request, bool soft) {
    if (_early.remove(request)) {
      load--;
      proceed();
      request.fail(engine.driver.cancelled());
      return _freed();
    }
    request.cancelled = true;
    if (soft && tx != 0) request.quiet = true;
    // the caller is the app
    try {
      stopping(request);
    } on Object catch (e) {
      lost(e is Broken ? e.error : engine.driver.unreadable(e));
    }
  }

  /// Stops the query that runs, see [stop]. Again when [StopRequest.wantsCancel]
  /// is still true some time after it.
  void sendCancel() {
    if (_cancelling) return; // [_cancelSent] looks again
    _cancelling = true;
    _cancelAt = Timeline.now;
    _update();
    // Not in the zone of the app, which can be the caller: an error does not
    // go from one error zone to another, so nobody would hear of a failed stop.
    Zone.root.run(
      () => Future<void>.sync(stop)
          .then(_cancelSent)
          .catchError(_cancelFailed)
          // an error that nobody hears here would end the process
          .ignore(),
    );
  }

  /// The server must stop the request that runs now.
  bool get _wantsCancel {
    PoolRequest? first = head;
    return first is StopRequest && first.wantsCancel;
  }

  /// null: no answer is on the way
  Completer<Stopped>? _stopped;

  /// For a [stop] that needs more than one message: the keeper does it, with
  /// [PoolDriver.stop]. False: it could not, and no stop comes later. Throws
  /// when nobody knows.
  Future<bool> stopByKeeper() async {
    engine._link.send(Say.stop, <Object>[slot]);
    Stopped how = await (_stopped = Completer<Stopped>()).future;
    if (how == Stopped.unknown) {
      throw Broken(
        _error('${engine.driver.name}: can not tell if the cancel worked'),
      );
    }
    return how != Stopped.never;
  }

  /// Nobody knows if a stop still comes. It must not hit the next query.
  void _cancelFailed(Object e) {
    PoolRequest? first = head;
    // what the app asked for, and only its connection ends
    if (first is StopRequest && first.cancelled) {
      first.error ??= engine.driver.cancelled();
    }
    lost(
      e is Broken
          ? e.error
          : _error('${engine.driver.name}: cancel failed: $e'),
    );
  }

  void _cancelSent(void _) {
    _cancelling = false;
    if (state == closed) return;
    if (_wantsCancel) {
      return engine.dueAt(_cancelAt + _cancelAgain);
    }
    proceed();
    _freed();
  }

  /// Writes [request] to the buffer. [values]: used when it has no tail. The
  /// app does not change this list later.
  void write(PoolRequest request, List<Object?> values) {
    put(request, values);
    request.next = null;
    PoolRequest? last = _newest;
    if (last == null) {
      head = request;
    } else {
      last.next = request;
    }
    _newest = request;
    if (request is StopRequest && request.alone) _solo = request;
    load++;
    engine.touch(this);
  }

  /// The first request has its whole answer: the next one is the first now.
  void pop(PoolRequest request) {
    head = request.next;
    if (head == null) _newest = null;
    request.next = null;
    load--;
    last = engine.now;
    _solo = null;
  }

  /// Sends the buffer. What the socket does not take goes when it is
  /// writable.
  void flush() {
    if (state == closed || state == dialing) return;
    Secure? tls = _tls;
    if (tls != null) return _flushTls(tls);
    while (_sent < len) {
      int count = c.sendPartAt(fd, out, _sent, len - _sent);
      if (count < 0) {
        int error = c.errno();
        if (c.isWait(error)) break;
        return lost(engine.driver.talkError(error));
      }
      _sent += count;
    }
    bool blocked = _sent < len;
    if (!blocked) {
      _sent = 0;
      reset();
    } else if (_sent * 2 > len) {
      // the bytes that are gone do not stay in the buffer for ever
      out.setRange(0, len - _sent, out, _sent);
      len -= _sent;
      _sent = 0;
    }
    if (blocked != _blocked) _setBlocked(blocked);
  }

  void _flushTls(Secure tls) {
    bool sent;
    try {
      sent = tls.send();
      if (sent && len > 0) {
        tls.write(Uint8List.sublistView(out, 0, len));
        reset();
        sent = tls.send();
      }
    } on Broken catch (e) {
      return lost(e.error);
    }
    if (sent == _blocked) _setBlocked(!sent);
  }

  void _setBlocked(bool blocked) {
    _blocked = blocked;
    // the poller has no such file now, see [_goOn]
    if (paused) return;
    int events = blocked ? c.epollIn | c.epollOut : c.epollIn;
    engine.poller.set(fd, events, use: use);
  }

  // ---- receive ----

  /// The start of a message whose rest is not there yet. A big message has a
  /// buffer of its own ([_own]), and the reads go into it. The bytes of a
  /// small one go to the start of the shared buffer for the next read.
  Uint8List? _held;
  ByteData? _own;
  int _heldLen = 0;

  /// A message that is longer than this gets its own buffer.
  static const int _smallMax = 1 << 14;

  /// The first size of that buffer. The server says the length, so the rest
  /// of the memory comes only when the bytes are there.
  static const int _ownSize = 1 << 17;

  /// Reads of one connection in one tick, so the others get their turn.
  static const int _maxReads = 16;

  /// where the next message starts, see [greet]
  int at = 0;

  /// No more bytes: the listener of a stream is behind, so the server must wait.
  /// Call it in [replies], which then returns, with [at] at the first byte that
  /// it did not use.
  void pause() {
    if (paused || state != ready) return;
    paused = true;
    // an end of the connection is not read either, and its event would come
    // again and again
    engine.poller.ignore(fd);
  }

  /// Goes on after a [pause]. Not here: the caller can be in the [replies] of
  /// another connection, and they share the buffer.
  void resume() {
    if (!paused || _resuming) return;
    // [paused] until then: it can be the [replies] that called [pause]
    _resuming = true;
    scheduleMicrotask(_goOn);
  }

  void _goOn() {
    _resuming = paused = false;
    if (state != ready) return;
    engine.now = Timeline.now;
    try {
      _readOn();
    } on Object catch (e) {
      engine.broke(this, e);
    }
  }

  void _readOn() {
    int filled = _heldLen;
    if (filled > 0) {
      Uint8List b = engine.buffer..setRange(0, filled, _held!);
      at = 0;
      if (!_messages(b, engine.data, filled)) return;
      _keep(b, at, filled);
      if (paused) return;
    }
    int events = _blocked ? c.epollIn | c.epollOut : c.epollIn;
    engine.poller.set(fd, events, add: true, use: use);
    engine.watch();
    // no event says it
    if (_tls?.pending ?? false) _read();
  }

  /// Keeps `b[from..to]`, the start of a message, for the next read.
  void _keep(Uint8List b, int from, int to) {
    int size = _heldLen = to - from;
    if (size == 0) return;
    Uint8List? held = _held;
    if (held == null || held.length < size) {
      held = _held = Uint8List(max(1024, 2 * size));
    }
    held.setRange(0, size, b, from);
  }

  void onEvents(int events) {
    if (state < greeting) {
      return switch (state) {
        dialing => _dialed(events),
        asking => asked(),
        _ => _shake(),
      };
    }
    if (events & ~c.epollOut != 0) _read();
    if (events & c.epollOut != 0) flush();
  }

  void _read() {
    Uint8List b = engine.buffer;
    ByteData d = engine.data;
    Secure? tls = _tls;
    int filled = _heldLen;
    ByteData? own = _own;
    if (own != null) {
      b = _held!;
      d = own;
    } else if (filled > 0) {
      b.setRange(0, filled, _held!);
    }
    // no event says that TLS has more, so it goes on until it has none
    for (int i = 0; i < _maxReads || tls != null && tls.pending; i++) {
      int room = b.length - filled;
      int count = tls == null
          ? c.recvAt(fd, b, filled, room)
          : tls.recv(filled == 0 ? b : Uint8List.sublistView(b, filled), room);
      if (count < 0) {
        if (count == Secure.wait) break;
        int error = c.errno();
        if (c.isWait(error)) break;
        return lost(engine.driver.talkError(error));
      }
      if (count == 0) return lost(engine.driver.hungUp());
      filled += count;
      at = 0;
      if (!_messages(b, d, filled)) return;
      if (paused) {
        // whole messages can be left, see [_goOn]
        _held = _own = null;
        return _keep(b, at, filled);
      }
      int rest = filled - at;
      if (rest > 0 && at > 0) b.setRange(0, rest, b, at);
      filled = rest;
      int need = needOf(d, rest);
      if (need > _smallMax) {
        // room for all of it, but at most two times what is there
        if (_own == null || filled == b.length) {
          int size = min(need, max(2 * filled, _ownSize));
          b = Uint8List(size)..setRange(0, filled, b);
          d = ByteData.sublistView(b);
          _held = b;
          _own = d;
        }
      } else if (_own != null) {
        // the big message is done
        engine.buffer.setRange(0, filled, b);
        b = engine.buffer;
        d = engine.data;
        _held = _own = null;
      }
      // a short read took all there was
      if (count < room && (tls == null || !tls.pending)) break;
    }
    _own == null ? _keep(b, 0, filled) : _heldLen = filled;
  }

  /// Reads the whole messages in `b[at..end]`. False: the connection is
  /// closed.
  bool _messages(Uint8List b, ByteData d, int end) {
    while (true) {
      try {
        if (state == greeting) greet(b, d, end);
        if (state == ready) replies(b, d, end);
        break;
      } on Broken catch (e) {
        lost(e.error);
        return false;
      } on Object catch (e, stack) {
        // one bad value fails its own request, and the next message goes on
        PoolRequest? request = head;
        Object error = engine.driver.unreadable(e);
        if (request == null) {
          lost(error);
          return false;
        }
        if (request.error == null) {
          request.error = error;
          request.stack = stack;
        }
      }
    }
    // [isFree] needs it now: a part of a message must stay with this isolate
    _heldLen = end - at;
    if (load == 0 && tx == 0 && (pool.retires || _old)) _rest();
    if (pool.queue.isNotEmpty || pool.closed) pool.settle();
    if (pool.tight && load == 0 && tx == 0) pool.release();
    return state != closed;
  }

  /// The server said what a [StopJob] needs. The keeper gets it too: it stops
  /// the query when this isolate is gone.
  void tellKey(Uint8List key) {
    this.key = key;
    engine._link.send(Say.key, <Object>[slot, key]);
  }

  /// The login is done.
  void opened() {
    state = ready;
    last = engine.now;
    if (pool.maxAge != 0) engine.dueAt(_born + pool.maxAge);
    if (pool.settings!.maxConnecting > 0) {
      engine._link.send(Say.up, <Object>[slot]);
    }
    proceed();
  }

  // ---- the end ----

  /// Does what is due. Gives the next time.
  int expire() {
    int now = engine.now;
    int next = _early.isEmpty ? Engine._never : _expireEarly(now);
    if (state != ready) {
      if (state == closed) return Engine._never;
      if (now >= _until) {
        _stale = true;
        lost(_error(pool.settings!.connectError('connection timed out')));
        return Engine._never;
      }
      if (now >= _dialUntil) _redial('connection timed out');
      return min(next, min(_until, _dialUntil));
    }
    if (pool.maxAge != 0 && !_old) {
      int at = _born + pool.maxAge;
      if (now >= at) {
        // the host can have another address after such a time
        _old = _stale = true;
        _update();
      } else {
        next = min(next, at);
      }
    }
    PoolRequest? first = head;
    if (first != null) {
      int at = first.at + pool.timeout;
      if (now >= at) {
        // the keeper stops the query, see [Say.lost]
        lost(pool.timedOut());
        return Engine._never;
      }
      if (!_cancelling && _wantsCancel) {
        if (now >= _cancelAt + _cancelAgain) {
          sendCancel();
        } else {
          next = min(next, _cancelAt + _cancelAgain);
        }
      }
      return min(next, at);
    }
    if (load != 0 || _cancelling) return next;
    if (tx != 0) {
      int at = last + pool.timeout;
      if (now < at) return min(next, at);
      // The app did not end its transaction in time.
      engine.forget(this);
      PoolRequest request = engine.driver.rollback();
      write(request, const <Object?>[]);
      engine._count(request, pool);
      return next;
    }
    int rested = pool.idle == 0 ? Engine._never : last + pool.idle;
    if (_old || now >= rested) {
      close();
      return Engine._never;
    }
    next = min(next, rested);
    if (pool.inactive == 0) return next;
    int unused = max(last, _taken) + pool.inactive;
    if (now < unused) return min(next, unused);
    // with a part of a message it is not free yet
    if (!isFree) return min(next, now + pool.inactive);
    // the keeper knows if it is one of the last ones
    give();
    return Engine._never;
  }

  /// Fails the requests that wait here over their time. Gives the next time.
  int _expireEarly(int now) {
    int next = Engine._never;
    List<PoolRequest> late = <PoolRequest>[];
    Queue<PoolRequest> others = Queue<PoolRequest>();
    for (PoolRequest request in _early) {
      int at = request.at + pool.timeout;
      now < at ? others.add(request) : late.add(request);
      if (now < at) next = min(next, at);
    }
    if (late.isEmpty) return next;
    // Nobody waits for the login any more, or a transaction would stay open: its
    // end is not sent.
    if (state != ready && others.isEmpty ||
        late.any((PoolRequest request) => request.isEnd)) {
      _stale = true;
      lost(pool.timedOut());
      return Engine._never;
    }
    _early = others;
    load -= late.length;
    for (PoolRequest request in late) {
      if (request.kind == PoolRequest.isBegin) engine.forget(this);
      // a late cancel must not stop another one
      if (request is StopRequest) request.conn = null;
      request.fail(pool.timedOut());
    }
    proceed();
    _update();
    _freed();
    return next;
  }

  /// The connection broke: its requests fail. One that has an error of the
  /// server already (eg. an admin ended the connection) fails with that one.
  void lost(Object error) {
    if (state == closed) return;
    PoolRequest? request = head;
    Queue<PoolRequest> early = _early;
    close();
    if (clears(error)) pool.clear(generation);
    while (request != null) {
      PoolRequest? next = request.next;
      request.fail(request.error ?? error);
      request = next;
    }
    for (PoolRequest request in early) {
      request.fail(error);
    }
    pool.settle();
  }

  void close() {
    bool young = state < ready;
    bool running = head != null;
    bool schema = false;
    for (PoolRequest? r = head; r != null; r = r.next) {
      schema = schema || r.changesSchema;
    }
    // the server can have done it already
    if (schema) pool.schemaChanged();
    // nothing is on the way, and it does not go to another isolate
    if (state == ready && load == 0 && slot != 0) _sayGoodbye();
    state = closed;
    _leaveSocket();
    pool
      ..conns.remove(this)
      .._left = engine.now;
    engine.forget(this);
    head = _newest = null;
    _early = Queue<PoolRequest>();
    _solo = null;
    _held = _own = null;
    moved = null;
    load = 0;
    if (slot != 0) {
      engine._link.lost(
        this,
        stale: _stale,
        young: young,
        running: running,
        schema: schema,
      );
    }
  }

  void _sayGoodbye() {
    Uint8List? goodbye = engine.driver.goodbye;
    if (goodbye == null) return;
    bytes(goodbye);
    // so an error ends nothing two times
    state = closed;
    Secure? tls = _tls;
    try {
      if (tls == null) {
        c.sendPartAt(fd, out, _sent, len - _sent);
      } else {
        tls.write(Uint8List.sublistView(out, 0, len));
      }
    } on Broken {
      // it is broken already
    }
  }

  /// Nothing here uses the socket and the [Tls] object after this. Only then the
  /// keeper gets them back: it closes them, or lends them to the next one.
  void _leaveSocket() {
    if (fd < 0) return;
    engine.poller.ignore(fd);
    engine.conns.remove(fd);
    fd = -1;
    _tls?.tls.close();
    _tls = null;
  }
}
