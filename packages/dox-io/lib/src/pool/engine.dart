/// The pools of one isolate, and the loop over their sockets.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert' show utf8;
import 'dart:developer' show Timeline;
import 'dart:ffi' show Int64, Int64Pointer, NativePort, Pointer, nullptr;
import 'dart:io' show TlsException;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/poller.dart';
import 'package:dox_io/src/pool/driver.dart';
import 'package:dox_io/src/pool/keeper.dart';
import 'package:dox_io/src/pool/out_buffer.dart';
import 'package:dox_io/src/pool/secure.dart';
import 'package:dox_io/src/pool/share.dart';
import 'package:dox_io/src/pool/statements.dart';
import 'package:dox_io/tls.dart';
import 'package:dox_io/waker.dart';

part 'connection.dart';
part 'link.dart';
part 'peers.dart';
part 'request.dart';
part 'watch_listener.dart';

/// What this isolate has of a pool: its connections and the requests that wait.
/// The keeper has the pool itself, and gives the slots.
final class Pool {
  /// The pool [handle] of another isolate, until the keeper says its settings.
  Pool(this.engine, this.handle);

  final Engine engine;

  /// Of the last open in this isolate, when [users] is not 0.
  int handle;

  /// the number that the keeper gave it, 0 before its answer
  int id = 0;

  // the settings, see [use]
  PoolSettings? settings;

  /// the most connections of all isolates
  int max = 1;

  /// the longest wait of a request, in microseconds
  int timeout = const Duration(seconds: 300).inMicroseconds;

  /// The most time of a connection, and the most time that it can be free, in
  /// microseconds. 0: no limit.
  int maxAge = 0;
  int idle = 0;

  /// see [PoolSettings.inactive]
  int inactive = 0;
  bool retires = false;

  /// how many opens of this isolate use it
  int users = 0;
  bool closed = false;

  /// why it is closed
  late Object refusal = engine.driver.error('the pool is closed');

  final List<PoolConnection> conns = <PoolConnection>[];

  /// the requests that no connection can take now
  final Queue<PoolRequest> queue = Queue<PoolRequest>();

  /// The slots that the keeper still owes, and see [Seat.stuck].
  int asked = 0;
  bool _stuck = false;

  /// The keeper had no slot for the last request. Now it gives each one that
  /// gets free, so nobody asks for more, see [_calm].
  bool full = false;

  /// The limits of the keeper, see [Seat]: only the first [keep] connections
  /// take new requests.
  int keep = Seat.noLimit;
  bool spare = false;

  /// [release] has something to do when a connection is free.
  bool tight = false;

  /// A connection that was not used for this long is spare, in microseconds. A
  /// pool that was idle for this long is [_calm].
  static const int _spareTime = 50000;

  /// in the list of pools that ask at the end of the batch
  bool asking = false;

  /// The closed handles that the keeper does not know of yet, see [leave].
  List<int> _leaving = <int>[];

  /// the transactions that were open at one of these closes
  final Set<int> _before = <int>{};

  /// when a connection left this isolate
  int _left = -1;

  /// Another value after each schema change, for all isolates: see
  /// [StatementLog]. Set when the keeper knows the pool, so before the first
  /// connection.
  Pointer<Int64> schema = nullptr;

  /// Two isolates can do this at the same time. The word only needs a value that
  /// it never had.
  void schemaChanged() => schema.value = engine.newId();

  /// Of the connections that the keeper gives now.
  int _generation = 0;

  /// The connections of this generation and before are stale.
  int _stale = -1;

  /// All connections of now are stale, in all isolates: eg. the server went
  /// away. The free ones close, and one with a request or a transaction closes
  /// after it. The requests that no connection sent yet wait for new ones.
  ///
  /// [generation]: the [PoolConnection.generation] of the connection that showed
  /// it. False: that one is from before the last clear, so nothing happens. Two
  /// errors of one reason clear the pool only once.
  ///
  /// For an error that ends its connection, use [PoolConnection.clears].
  bool clear(int generation) {
    // with no id it had no connection yet
    if (closed || id == 0 || generation <= _stale) return false;
    // first: the slots that this isolate wants after it are for new ones
    engine._link.send(Say.clear, <Object>[id, generation]);
    _outdate(generation);
    return true;
  }

  /// The keeper cleared it, and gives connections of [generation] now.
  void _cleared(int generation) {
    _generation = generation;
    _outdate(generation - 1);
  }

  /// The connections of [generation] and before are stale.
  void _outdate(int generation) {
    if (generation <= _stale) return;
    _stale = generation;
    List<PoolRequest> waiting = <PoolRequest>[];
    for (PoolConnection conn in conns) {
      if (conn.isStale) conn._outdate(waiting);
    }
    _putBack(waiting);
    // not now: the caller can be in the [PoolConnection.replies] of one of them
    scheduleMicrotask(_endStale);
  }

  /// Puts [requests] of some connections before the others in the queue, the
  /// oldest one first: [Engine._onDue] looks only at the first one.
  void _putBack(List<PoolRequest> requests) {
    if (requests.isEmpty) return;
    List<PoolRequest> sorted = <PoolRequest>[];
    for (PoolRequest request in requests) {
      int at = sorted.length;
      while (at > 0 && sorted[at - 1].at > request.at) {
        at--;
      }
      sorted.insert(at, request);
    }
    sorted.reversed.forEach(queue.addFirst);
  }

  void _endStale() {
    for (PoolConnection conn in conns.toList()) {
      if (conn.isStale) conn._endStale();
    }
    settle();
    if (tight) release();
  }

  void use(PoolSettings settings) {
    this.settings = settings;
    max = settings.max;
    timeout = settings.timeout;
    maxAge = settings.maxAge;
    idle = settings.idle;
    inactive = settings.inactive;
    retires = maxAge != 0 || idle != 0 || inactive != 0;
  }

  /// The connection for a new request, or null when it must wait. This is
  /// the only place that picks one. [alone]: a transaction starts, or the
  /// request is [StopRequest.alone]: it can not share a connection.
  ///
  /// An idle one of the first [keep], else a new one while the keeper has slots
  /// (the request waits for it), else the one with the fewest requests.
  PoolConnection? pick(bool alone) {
    PoolConnection? best;
    int least = 0;
    int end = min(keep, conns.length);
    for (int i = 0; i < end; i++) {
      PoolConnection conn = conns[i];
      if (conn.tx != 0 || conn.alone) continue;
      int load = conn.load;
      if (load == 0 && conn.state == PoolConnection.ready) return conn;
      if (best == null || load < least) {
        best = conn;
        least = load;
      }
    }
    return alone || !full && conns.length < min(keep, max) ? null : best;
  }

  /// After a change of the connections, the slots or the queue: the requests
  /// that wait go on.
  void settle() {
    if (closed) {
      while (queue.isNotEmpty) {
        queue.removeFirst().fail(refusal);
      }
      for (PoolConnection conn in conns.toList()) {
        if (conn.load == 0 && conn.tx == 0) conn.close();
      }
      return;
    }
    while (queue.isNotEmpty) {
      PoolRequest first = queue.first;
      PoolConnection? conn = pick(
        first.kind == PoolRequest.isBegin || _isAlone(first),
      );
      if (conn == null) break;
      give(conn);
    }
    engine.ask(this);
    if (_leaving.isNotEmpty) leave();
  }

  /// The next request goes to [conn].
  void give(PoolConnection conn) {
    PoolRequest request = queue.removeFirst();
    if (request.kind == PoolRequest.isBegin) {
      engine.start(conn, request);
    }
    conn.add(request);
  }

  // [max] is the limit here
  static int _max(int a, int b) => a > b ? a : b;

  /// Tells the keeper what the queue wants, when that is not what it asked for.
  void askNow() {
    if (closed) return;
    int wanted = queue.isEmpty ? 0 : min(queue.length, max - conns.length);
    bool stuck = wanted > 0;
    int end = min(keep, conns.length);
    for (int i = 0; i < end && stuck; i++) {
      stuck = conns[i].tx != 0 || conns[i].alone;
    }
    if (wanted == 0) {
      // the others would give a connection for nothing
      if (asked == 0) return;
    } else {
      // Fewer than before are no news: the next slots find something to do.
      if (wanted <= asked && stuck == _stuck) return;
      wanted = _max(wanted, asked);
    }
    asked = wanted;
    _stuck = stuck;
    engine._link.send(Say.want, <Object>[id, conns.length, wanted, stuck]);
  }

  /// New limits of the keeper.
  void limit(int keep, bool spare) {
    this.keep = keep;
    this.spare = spare;
    settle();
    release();
  }

  /// The keeper has no slot, see [full].
  void filled() {
    full = true;
    settle();
    release();
  }

  /// A slot came, or did not work.
  void got({required bool works}) {
    if (asked > 0) asked--;
    // the keeper does the same
    if (!works) full = false;
  }

  /// Gives the free connections that others need more: the last ones first, as
  /// the first ones take the new requests.
  void release() {
    tight = full || spare || keep < Seat.noLimit;
    if (closed || !tight) return;
    int now = engine.now;
    int last = 0;
    bool busy = queue.isNotEmpty;
    for (int i = conns.length - 1; i >= 0; i--) {
      PoolConnection conn = conns[i];
      if (conn.load > 0) busy = true;
      last = _max(last, conn.last);
      if (!conn.isFree) continue;
      int unused = conn.last + _spareTime;
      if (conns.length > keep || spare && now >= unused) {
        conn.give();
      } else if (spare) {
        engine.dueAt(unused);
      }
    }
    if (!full || busy) return;
    if (now < last + _spareTime) {
      engine.dueAt(last + _spareTime);
    } else {
      calm();
    }
  }

  /// It has little to do: the slots that get free are for others.
  void calm() {
    if (!full) return;
    // first that it wants no slot, else the keeper still gives it the next one
    if (queue.isEmpty) askNow();
    full = false;
    engine._link.send(Say.calm, <Object>[id]);
  }

  /// One more connection would have nothing to do.
  bool get isCalm {
    if (queue.isNotEmpty) return false;
    for (PoolConnection conn in conns) {
      if (conn.load > 1) return false;
    }
    return true;
  }

  /// Tells the keeper of the closes. A request that came before a close still
  /// runs, so the close waits until the queue is empty. The time of the requests
  /// is the limit. When this isolate ends first, the keeper does the close.
  void leave([int? handle]) {
    if (handle != null) {
      _leaving.add(handle);
      for (PoolConnection conn in conns) {
        if (conn.tx != 0) _before.add(conn.tx);
      }
    }
    if (queue.isNotEmpty && !closed && !_isBlocked) {
      if (handle != null) engine._link.post(Say.leaving, <Object>[handle]);
      return;
    }
    List<int> handles = _leaving;
    _leaving = <int>[];
    _before.clear();
    for (int handle in handles) {
      engine._link.post(Say.close, <Object>[handle]);
    }
  }

  /// The queue could wait for transactions that nobody ends. No slot is free,
  /// and the ones that were open before the close have all connections of this
  /// isolate. (One that waited too ends soon.) Or this isolate has none, and got
  /// none in the time of its first request: then the other isolates keep them.
  // ponytail: only the others know if they are in transactions. Ask the keeper
  // when requests that could run fail here.
  bool get _isBlocked => conns.isEmpty
      ? full && queue.first.at > _left
      : (full || conns.length >= max) &&
            conns.every((PoolConnection conn) => _before.contains(conn.tx));

  /// No request any more, only the running ones finish.
  void shut([Object? why]) {
    closed = true;
    asked = 0;
    if (why != null) refusal = why;
    settle();
  }

  /// This isolate has [known] for the same pool. No slot was asked for this
  /// one yet, so it has only requests.
  void merge(Pool known) {
    known.users += users;
    for (PoolRequest request in queue) {
      if (request is StopRequest) request.pool = known;
      engine.dueAt(request.at + known.timeout);
    }
    known.queue.addAll(queue);
    queue.clear();
    known._leaving.addAll(_leaving);
    known._before.addAll(_before);
  }

  /// The error of a request with no answer within [timeout].
  Object timedOut() {
    int ms = timeout ~/ 1000;
    String wait = ms % 1000 == 0 ? '${ms ~/ 1000} s' : '$ms ms';
    return engine.driver.error(
      '${engine.driver.name}: timeout, no answer in $wait',
    );
  }
}

/// All work of one driver in this isolate: its pools, and the loop over their
/// sockets. A driver makes one for the isolate.
///
/// A query goes into the buffer of its connection at once. One microtask then
/// sends the buffers, so the queries of one batch go out with one send for
/// each connection. [_tick] reads the sockets that are ready. After a tick with
/// events, and while requests wait, the next one comes after a turn of the
/// event loop. Else the [Waker] wakes the engine.
final class Engine {
  Engine(this.driver);

  final PoolDriver driver;

  late final Poller poller = Poller();
  late final Waker _waker = Waker(poller, _onWake, onDue: _onDue);

  /// the open sockets
  final Map<int, PoolConnection> conns = <int, PoolConnection>{};

  late final _Link _link = _Link(this);
  late final _Peers _peers = _Peers(this);

  /// For tests: how many messages it sent to the keeper.
  int get sent => _link.sent;

  /// by handle
  final Map<int, Pool> _pools = <int, Pool>{};

  /// the ones that this isolate opened, by their settings
  final Map<String, Pool> _byKey = <String, Pool>{};

  /// the connections of the open transactions, by id
  final Map<int, PoolConnection> _txs = <int, PoolConnection>{};

  /// The high bits of the pool and transaction ids of this isolate: an id
  /// of another isolate must not hit one of this one.
  final int tag = 1 + Random.secure().nextInt(0x3fffffff);
  int _lastId = 0;

  /// A number that no isolate used before.
  int newId() => tag << 32 | (_lastId = (_lastId + 1) & 0xffffffff);

  bool owns(int id) => id >> 32 == tag;

  /// All connections read into this buffer. The rows are made from it before
  /// the next read, and nothing keeps a view of it.
  final Uint8List buffer = Uint8List(1 << 18);
  late final ByteData data = ByteData.sublistView(buffer);

  /// The time of the current batch or tick, on the clock of the waker.
  int now = 0;

  // ---- pools ----

  /// The pool of another isolate asks the keeper at its first request. Ask each
  /// time: the keeper can say that a handle is of a pool that is here already.
  Pool find(int handle) => _pools[handle] ??= Pool(this, handle);

  int open(PoolSettings settings) {
    String key = settings.key;
    Pool? pool = _byKey[key];
    if (pool == null) {
      driver.check(settings);
      pool = Pool(this, newId())..use(settings);
      _link.start();
      _byKey[key] = _pools[pool.handle] = pool;
      _link.asked[pool.handle] = pool;
    }
    _link.post(Say.open, <Object>[pool.handle, key]);
    pool.users++;
    return pool.handle;
  }

  /// Gives back one [open] of [handle]. The pool closes with the last one.
  ///
  /// While the isolate that opened [handle] lives, only that one can close it: a
  /// copy of the pool object in another isolate must not take the pool from its
  /// owner. The keeper drops such a close. But when the owner ends without a return to
  /// its event loop after such a close was sent (it was busy in synchronous
  /// code and never answered), the keeper does the close then. When the owner ended with no close,
  /// the pool stays open and [handle] still works in all isolates, and then each
  /// of them can close it.
  void close(int handle, Pool pool) {
    if (pool.closed) return;
    if (pool.users > 0 && handle == pool.handle && --pool.users == 0) {
      // the next open with these settings is another pool, or gets this one
      // with a new handle when other isolates have it
      _pools.remove(handle);
      _byKey.remove(pool.settings!.key);
    }
    pool.leave(handle);
  }

  /// The keeper knows [pool] by the number [id] now.
  void known(int handle, Pool pool, int id, int schema) {
    Pool? old = _link.pools[id];
    if (old == null) {
      pool
        ..id = id
        ..schema = Pointer<Int64>.fromAddress(schema);
      _link.pools[id] = old = pool;
    } else if (!identical(old, pool)) {
      pool.merge(old);
      if (identical(_pools[handle], pool)) _pools[handle] = old;
      String key = old.settings!.key;
      if (identical(_byKey[key], pool)) {
        _byKey[key] = old;
        old.handle = handle;
      }
    }
    old.settle();
  }

  /// Opens the [Watch] of [key], which runs in the keeper, one for the process.
  /// [listener] gets its news. Gives its handle: with it, other isolates can use
  /// [joinWatch]. [key] must have no zero byte.
  ///
  /// The watch ends with the last [WatchListener.close] of its opens, or when no
  /// isolate that has it lives any more. So an isolate that is killed leaves
  /// none.
  int openWatch(String key, WatchListener listener) {
    // the same in all isolates, so all find the same watch
    List<int> hash = sha256.convert(utf8.encode(key)).bytes;
    int handle =
        ByteData.sublistView(Uint8List.fromList(hash)).getInt64(0) &
        0x7fffffffffffffff;
    _link.listen(listener, true, handle, key);
    return handle;
  }

  /// Uses the watch that another isolate opened. Its end comes for this
  /// [listener] too. When it ended already, only [WatchListener.ended] comes.
  void joinWatch(int handle, WatchListener listener) =>
      _link.listen(listener, false, handle);

  /// [pool] is closed for all isolates.
  void drop(Pool pool, [Object? why]) {
    _pools.removeWhere((int _, Pool other) => identical(other, pool));
    _byKey.removeWhere((String _, Pool other) => identical(other, pool));
    pool.shut(why);
  }

  /// the pools that ask for slots at the end of this batch
  final List<Pool> _asking = <Pool>[];

  /// What [pool] wants of the keeper can be another thing now.
  void ask(Pool pool) {
    if (pool.queue.isEmpty && pool.asked == 0) return;
    if (pool.asking || pool.id == 0) return;
    pool.asking = true;
    _asking.add(pool);
    _flushLater();
  }

  /// Puts [request] in the queue of [pool]. False: it is refused.
  bool _wait(Pool pool, PoolRequest request) {
    if (pool.id == 0 && !_link.asked.containsKey(pool.handle)) {
      try {
        _link.join(pool);
      } on Object catch (e) {
        request.refuse(e);
        return false;
      }
    }
    pool.queue.add(request);
    ask(pool);
    return true;
  }

  // ---- requests ----

  /// how many requests have no answer
  int _waiting = 0;

  void _count(PoolRequest request, Pool pool) {
    // one look at the clock for a batch, see [touch]
    if (!_flushQueued && !_running) now = Timeline.now;
    request.at = now;
    dueAt(now + pool.timeout);
    if (request is StopRequest) request.enter();
    if (_waiting++ == 0) _waker.busy(true);
  }

  /// A request got its answer.
  void less() {
    if (--_waiting == 0) _waker.busy(false);
  }

  /// A value that can not be sent throws, and then nothing is queued.
  void query(
    Pool pool,
    PoolRequest request,
    List<Object?> values,
    int transaction,
  ) {
    PoolConnection? conn;
    if (transaction != 0) {
      conn = _txs[transaction];
      if (conn == null) return _elsewhere(pool, request, values, transaction);
    } else if (pool.closed) {
      return request.refuse(pool.refusal);
    } else if (pool.queue.isEmpty) {
      conn = pool.pick(_isAlone(request));
    }
    if (conn != null && !conn.holds && request is! StopRequest) {
      conn.write(request, values);
    } else {
      request.encode(values);
      if (conn == null) {
        if (_wait(pool, request)) _count(request, pool);
        return;
      }
      // first: the add can fail it
      _count(request, conn.pool);
      return conn.add(request);
    }
    _count(request, conn.pool);
  }

  void begin(Pool pool, PoolRequest request) {
    if (pool.closed) return request.refuse(pool.refusal);
    PoolConnection? conn = pool.queue.isEmpty ? pool.pick(true) : null;
    if (conn == null) {
      if (_wait(pool, request)) _count(request, pool);
      return;
    }
    _count(request, pool);
    start(conn, request);
    conn.add(request);
  }

  /// [conn] is for the transaction of [begin] now.
  void start(PoolConnection conn, PoolRequest begin) {
    int id = newId();
    begin.tx = conn.tx = id;
    _txs[id] = conn;
  }

  /// Ends a transaction of this isolate or of another one. [pool]: of the call.
  void finish(Pool pool, PoolRequest request, int transaction) {
    if (_txs.containsKey(transaction)) return end(request, transaction);
    _elsewhere(pool, request, const <Object?>[], transaction);
  }

  void end(PoolRequest request, int transaction) {
    PoolConnection conn = _txs[transaction]!;
    // new requests of this transaction fail from now on
    forget(conn);
    _count(request, conn.pool);
    conn.add(request);
  }

  /// The transaction of [conn] is over.
  void forget(PoolConnection conn) {
    if (conn.tx == 0) return;
    _txs.remove(conn.tx);
    conn.tx = 0;
  }

  Object closedTx() => driver.error('the transaction is closed');

  /// This isolate has no [transaction]: maybe another one has it.
  void _elsewhere(
    Pool pool,
    PoolRequest request,
    List<Object?> values,
    int transaction,
  ) {
    if (transaction == 0) {
      return request.refuse(driver.error('no transaction to end'));
    }
    if (owns(transaction)) return request.refuse(closedTx());
    if (request.kind == PoolRequest.isQuery) request.encode(values);
    try {
      _peers.send(request, transaction, pool);
    } on Object catch (e) {
      return request.refuse(e);
    }
    _count(request, pool);
  }

  // ---- send ----

  /// the connections with bytes to send
  final List<PoolConnection> _dirty = <PoolConnection>[];
  bool _flushQueued = false;

  /// Sends the buffer of [conn] at the end of this tick, or in a microtask.
  void touch(PoolConnection conn) {
    if (conn.dirty) return;
    conn.dirty = true;
    _dirty.add(conn);
    _flushLater();
  }

  void _flushLater() {
    if (_flushQueued || _running) return;
    _flushQueued = true;
    now = Timeline.now;
    scheduleMicrotask(_flushSoon);
  }

  void _flushSoon() {
    _flushQueued = false;
    _flush();
  }

  void _flush() {
    // by index: a connection that breaks can give its requests to others
    for (int i = 0; i < _dirty.length; i++) {
      PoolConnection conn = _dirty[i];
      // first: the next lines can put more into it
      conn.dirty = false;
      if (conn.holds) {
        conn.proceed();
        // no request of it was sent
        if (conn.load == 0 && conn.state == PoolConnection.ready) conn._freed();
      }
      conn.flush();
    }
    _dirty.clear();
    for (Pool pool in _asking) {
      pool
        ..asking = false
        ..askNow();
    }
    _asking.clear();
  }

  // ---- the loop ----

  /// inside of a tick
  bool _running = false;

  /// a tick waits in the event loop
  bool _ticking = false;

  /// the waker will call [_onWake]
  bool _armed = false;

  /// A socket is in the poller: something must look at it.
  void watch() {
    if (_running || _ticking || _armed) return;
    _armed = true;
    _waker.arm();
  }

  void _onWake() {
    _armed = false;
    if (!_ticking) _tick();
  }

  void _nextTick() {
    _ticking = false;
    _tick();
  }

  /// [e] came out of the work of [conn].
  void broke(PoolConnection conn, Object e) =>
      conn.lost(e is Broken ? e.error : driver.error('${driver.name}: $e'));

  void _tick() {
    _running = true;
    now = Timeline.now;
    Poller poller = this.poller;
    int count = poller.waitNow();
    for (int i = 0; i < count; i++) {
      PoolConnection? conn = conns[poller.fdAt(i)];
      // another use: the event of a closed socket with the same number
      if (conn == null || conn.use != poller.useAt(i)) continue;
      // the loop must go on for the other connections
      try {
        conn.onEvents(poller.eventsAt(i));
      } on Object catch (e) {
        broke(conn, e);
      }
    }
    _flush();
    _running = false;
    if (count > 0 && _waiting > 0) {
      // more answers come soon: look again after a turn of the event loop,
      // with no hop over the waker. Not in the zone of the app.
      _ticking = true;
      Zone.root.createTimer(Duration.zero, _nextTick);
    } else {
      watch();
    }
  }

  // ---- the times ----

  static const int _never = 0x7fffffffffffffff;

  /// The next time that something is due. It can be over by then.
  int _due = _never;

  void dueAt(int at) {
    if (at >= _due) return;
    _due = at;
    _waker.due(at);
  }

  void _onDue() {
    _due = _never;
    now = Timeline.now;
    Set<Pool> pools = <Pool>{
      ..._pools.values,
      ..._link.pools.values,
      ..._link.asked.values,
      // a closed pool finishes its requests
      for (PoolConnection conn in conns.values) conn.pool,
    };
    int next = _peers.expire(now);
    for (Pool pool in pools) {
      for (PoolConnection conn in pool.conns.toList()) {
        next = min(next, conn.expire());
      }
      while (pool.queue.isNotEmpty) {
        int at = pool.queue.first.at + pool.timeout;
        if (at > now) {
          next = min(next, at);
          break;
        }
        pool.queue.removeFirst().fail(pool.timedOut());
        if (pool.queue.isEmpty) pool.settle();
      }
      if (pool.tight) pool.release();
    }
    if (next != _never) dueAt(next);
  }
}
