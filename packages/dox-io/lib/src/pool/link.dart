part of 'engine.dart';

/// The way from this isolate to the keeper of the process and back. See
/// [Keeper] for what it does, and [Say] for the messages.
final class _Link {
  _Link(this._engine);

  final Engine _engine;

  /// Does not keep the isolate alive: a request that waits does.
  late final RawReceivePort _port = RawReceivePort(
    _onMessage,
    _engine.driver.name,
  )..keepIsolateAlive = false;

  /// names this isolate at the keeper
  late final int _id = _port.sendPort.nativePort;

  /// the native port of the keeper, 0 before [start]
  int _keeper = 0;

  /// null before the answer of the keeper
  SendPort? _to;

  /// the keeper refused this isolate
  Object? _failure;

  /// how many messages it sent
  int sent = 0;

  /// the pools that wait for their first answer, by handle
  final Map<int, Pool> asked = <int, Pool>{};

  /// the pools by the number that the keeper gave them
  final Map<int, Pool> pools = <int, Pool>{};

  /// the connections by their slot
  final Map<int, PoolConnection> _slots = <int, PoolConnection>{};

  /// by number
  final Map<int, WatchListener> _listeners = <int, WatchListener>{};

  /// What [sendSoon] has before the answer of the keeper.
  List<List<Object>> _unsent = <List<Object>>[];

  SendPort get port => _port.sendPort;

  /// Finds the keeper. Throws when that is not possible.
  void start() {
    Object? failure = _failure;
    if (failure != null) throw failure;
    if (_keeper != 0) return;
    // Windows: before the first use of a socket of another isolate
    c.startup();
    _keeper = KeeperPort.find(_engine.driver);
    post(Say.hello, <Object>[_engine.tag, _port.sendPort]);
  }

  /// A message that can not wait for the answer of the keeper to the first
  /// one. It comes in the same order as those of [send].
  void post(int kind, List<Object> rest) {
    start();
    sent++;
    KeeperPort.post(_keeper, <Object>[kind, _id, ...rest]);
  }

  void send(int kind, List<Object> rest) {
    sent++;
    _to!.send(<Object>[kind, _id, ...rest]);
  }

  /// As [send], and it waits for the answer of the keeper to the first message:
  /// [post] can not send bytes.
  void sendSoon(int kind, List<Object> rest) =>
      _to == null ? _unsent.add(<Object>[kind, ...rest]) : send(kind, rest);

  /// [key]: for an open, see [Engine.openWatch].
  void listen(WatchListener listener, bool opens, int handle, [String? key]) {
    start();
    int number = _engine.newId();
    listener._enter(this, number, opens);
    _listeners[number] = listener;
    post(opens ? Say.watch : Say.joinWatch, <Object>[number, handle, ?key]);
  }

  /// Asks for the settings of the pool of another isolate.
  void join(Pool pool) {
    post(Say.join, <Object>[pool.handle]);
    asked[pool.handle] = pool;
  }

  /// [conn] is gone, see [PoolConnection.close]. [stale]: the host can have
  /// another address. [young]: it was never ready. [running]: a request has no
  /// answer.
  void lost(
    PoolConnection conn, {
    required bool stale,
    required bool young,
    required bool running,
    required bool schema,
  }) {
    _slots.remove(conn.slot);
    // the keeper does the same, see [Say.full]
    if (young) conn.pool.full = false;
    _tellLost(
      conn.slot,
      stale: stale,
      young: young,
      running: running,
      schema: schema,
    );
  }

  /// See [Say.lost].
  void _tellLost(
    int slot, {
    bool stale = false,
    bool young = false,
    bool running = false,
    bool schema = false,
  }) => send(Say.lost, <Object>[slot, stale, young, running, schema]);

  /// The connection of [slot] is for others now. See [PoolConnection.give].
  void give(
    int slot,
    int last,
    bool secure,
    List<Object?> state,
    Uint8List fresh,
  ) {
    _slots.remove(slot);
    send(Say.give, <Object>[slot, last, secure, state, fresh]);
  }

  // ---- from the keeper ----

  void _onMessage(Object? message) {
    _engine.now = Timeline.now;
    switch (message) {
      case [Say.welcome, SendPort keeper]:
        _welcome(keeper);
      case [Say.refused]:
        _refused();
      case [Say.pool, int handle, int id, String key, int schema]
          when schema != 0:
        Pool? pool = asked.remove(handle);
        if (pool != null) _answer(handle, pool, id, key, schema);
      case [Say.gone, int handle]:
        Pool? pool = asked.remove(handle);
        if (pool != null) _engine.drop(pool);
      case [
        Say.grant,
        int id,
        int slot,
        int fd,
        String address,
        int ticket,
        int more,
      ]:
        PoolConnection? conn = _granted(pools[id], slot);
        conn?.dial(fd, address, ticket, more);
        _use(conn);
      case [
        Say.take,
        int id,
        int slot,
        int fd,
        String address,
        int ticket,
        Uint8List? cancelKey,
        int born,
        int last,
        List<Object?> state,
        int log,
        int length,
      ]:
        PoolConnection? conn = _granted(pools[id], slot, born, last);
        try {
          conn?.take(fd, address, ticket, cancelKey, state, log, length);
        } on Object {
          // never from this package, and then a new one is better
          conn?.close();
          conn?.pool.settle();
          return;
        }
        _use(conn);
      case [Say.dial, int slot, int fd, String address, int ticket, int more]:
        // null: it is lost already, and the keeper gets that message next
        _slots[slot]?.dial(fd, address, ticket, more);
      case [Say.stopped, int slot, int how]:
        PoolConnection? conn = _slots[slot];
        Completer<Stopped>? stopped = conn?._stopped;
        conn?._stopped = null;
        stopped?.complete(Stopped.values[how]);
      case [Say.failed, int id, int slot, String why]:
        PoolConnection? conn = _slots.remove(slot);
        // else it is lost already, and its request is not here any more
        if (conn != null || slot == 0) _failed(pools[id], conn, why);
      case [Say.full, int id]:
        pools[id]?.filled();
      case [Say.share, int id, int keep, bool spare] when keep >= 0:
        pools[id]?.limit(keep, spare);
      case [Say.found, int tag, SendPort port]:
        _engine._peers.found(tag, port);
      case [Say.left, int tag]:
        _engine._peers.left(tag);
      case [
            Say.run,
            SendPort from,
            int tag,
            int key,
            int transaction,
            int kind,
            Uint8List sql,
            Uint8List? binary,
            Uint8List? tail,
            List<Object?> extra,
          ]
          when kind == PoolRequest.isQuery && tail != null ||
              kind == PoolRequest.isCommit ||
              kind == PoolRequest.isRollback:
        Asker asker = Asker._(_engine._peers, from, tag, key);
        _engine._peers.run(
          asker,
          _engine.driver.relay(asker, kind, sql, binary, tail, extra),
          transaction,
        );
      case [Say.done, int key, List<Object?> answer]:
        _engine._peers.done(key, answer);
      case [Say.part, int key, List<Object?> part]:
        _engine._peers.part(key, part);
      case [Say.more, int tag, int key]:
        _engine._peers.relayed(tag, key)?.more();
      case [Say.cancel, int tag, int key, bool soft]:
        _engine._peers.relayed(tag, key)?.cancel(soft: soft);
      case [Say.cleared, int id, int generation]:
        pools[id]?._cleared(generation);
      case [Say.news, int number, Uint8List bytes]:
        _listeners[number]?.news(bytes);
      case [Say.over, int number, String? why]:
        _listeners
            .remove(number)
            ?._end(why == null ? null : _engine.driver.error(why));
      case [Say.isThere]:
        send(Say.here, const <Object>[]);
      case [Say.shut, int id]:
        Pool? pool = pools.remove(id);
        if (pool != null) _engine.drop(pool);
    }
  }

  void _welcome(SendPort keeper) {
    _to = keeper;
    Isolate.current.addOnExitListener(
      keeper,
      response: <Object>[Say.exit, _id],
    );
    // The VM handles both in this order. A direct message could come from an
    // isolate that is killed before its listener is there: then nobody would
    // take its sockets back.
    sent++;
    Isolate.current.ping(keeper, response: <Object>[Say.ready, _id]);
    List<List<Object>> unsent = _unsent;
    _unsent = <List<Object>>[];
    for (List<Object> message in unsent) {
      send(message[0] as int, message.sublist(1));
    }
  }

  void _refused() {
    Object failure = _failure = StateError(
      '${_engine.driver.name}: two isolates have the same id, start this one '
      'again',
    );
    List<Pool> all = <Pool>[...asked.values, ...pools.values];
    asked.clear();
    pools.clear();
    for (Pool pool in all) {
      _engine.drop(pool, failure);
    }
    List<WatchListener> listeners = _listeners.values.toList();
    _listeners.clear();
    for (WatchListener listener in listeners) {
      listener._end(failure);
    }
  }

  void _answer(int handle, Pool pool, int id, String key, int schema) {
    // the pool of another isolate, with no settings yet
    if (pool.settings == null && !pools.containsKey(id)) {
      pool.use(_engine.driver.parse(key));
      for (PoolRequest request in pool.queue) {
        _engine.dueAt(request.at + pool.timeout);
      }
    }
    _engine.known(handle, pool, id, schema);
  }

  /// The connection for a slot of the keeper. A taken one has [born].
  PoolConnection? _granted(Pool? pool, int slot, [int? born, int last = 0]) {
    if (pool == null) {
      // not after a [Say.shut], but a socket must never be lost
      _tellLost(slot);
      return null;
    }
    pool.got(works: true);
    PoolConnection conn = _slots[slot] = _engine.driver.connection(
      pool,
      slot,
      born,
      last,
    );
    // the keeper tells of a clear before it gives a newer one
    conn.generation = pool._generation;
    if (conn.isStale) conn.retire();
    pool.conns.add(conn);
    return conn;
  }

  /// At most this many requests share one turn on a connection, see [_use].
  static const int _turn = 16;

  void _use(PoolConnection? conn) {
    if (conn == null) return;
    Pool pool = conn.pool;
    if (conn.isStale) {
      // the clear of this isolate came after it
      conn._endStale();
      return pool.settle();
    }
    if (pool.isCalm) pool.calm();
    // Also over the limits: the slot is for this request.
    if (pool.queue.isNotEmpty) pool.give(conn);
    if (pool.keep == 0) {
      // More isolates than connections: it must give this one back soon. Each
      // turn costs messages, so some plain queries go together.
      for (int i = 1; i < _turn && pool.queue.isNotEmpty; i++) {
        PoolRequest next = pool.queue.first;
        if (conn.tx != 0 || conn.alone) break;
        if (next.kind == PoolRequest.isBegin || _isAlone(next)) break;
        pool.give(conn);
      }
    }
    pool.settle();
    if (pool.tight) pool.release();
  }

  /// No address of the host works. [conn]: null when it had none.
  void _failed(Pool? pool, PoolConnection? conn, String why) {
    if (conn != null) {
      // the keeper took its slot
      conn.slot = 0;
      conn.pool.full = false;
      return conn.lost(_engine.driver.error(why));
    }
    if (pool == null) return;
    pool.got(works: false);
    if (pool.queue.isNotEmpty) {
      pool.queue.removeFirst().fail(_engine.driver.error(why));
    }
    pool.settle();
  }
}
