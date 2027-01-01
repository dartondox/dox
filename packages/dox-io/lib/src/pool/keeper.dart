/// The keeper: one isolate of the process that has the ledger of all pools.
///
/// It gives the slots (the right to have one connection), looks up the hosts,
/// and makes and closes each socket. The engine of an isolate (a link) only
/// borrows a socket, so an isolate that is killed leaks none and closes none
/// two times. Queries never go through the keeper.
///
/// All messages are lists of ints, bools, strings, `Uint8List` and `SendPort`:
/// only these can go between isolate groups.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io'
    show
        InternetAddress,
        InternetAddressType,
        OSError,
        SocketException,
        TlsException,
        pid,
        sleep;
import 'dart:isolate';
import 'dart:developer' show Timeline;
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/pool/driver.dart';
import 'package:dox_io/src/pool/hosts.dart';
import 'package:dox_io/src/pool/share.dart';
import 'package:dox_io/src/pool/ssl.dart';
import 'package:dox_io/src/pool/statements.dart';
import 'package:dox_io/src/secure_socket.dart';
import 'package:dox_io/src/socket.dart';
import 'package:dox_io/tls.dart';
import 'package:ffi/ffi.dart';

part 'watch.dart';

/// The first item of each message.
abstract final class Say {
  /// Two versions of the package can be in one process, and only those with the
  /// same number share a keeper. So a change of all that goes between isolates
  /// needs a new one: the messages here, the bytes of the [StatementLog], and the
  /// native object behind the ticket of a [Tls.lend]. (dox_io 0.1.0 has 3, and 4
  /// is not released yet.)
  static const int version = 4;

  // ---- from a link. The second item is always its id. ----

  /// tag, port of the link
  static const int hello = 1;

  /// The exit listener of the link is in place.
  static const int ready = 2;

  /// from the VM: the isolate ended
  static const int exit = 3;

  /// handle, settings
  static const int open = 4;

  /// handle: gives back one [open] of it. Only from its owner while that lives.
  static const int close = 5;

  /// handle: wants to use the pool of another isolate
  static const int join = 6;

  /// pool, how many connections it has, how many more it wants, is it stuck:
  /// see `Seat.want`
  static const int want = 7;

  /// slot, why: the connect failed
  static const int redial = 8;

  /// slot: the connection ended. true: look up the host again. true: it was
  /// never ready. true: a query had no answer yet, so the server must stop it.
  /// true: one of them can change the schema.
  static const int lost = 9;

  /// slot, time of its last use, does it use TLS, state, new records for the
  /// [StatementLog]: a free connection goes to the pool. The state is only for
  /// the next link. Before it, the link closed its loan of the [Tls] object, and
  /// it does not use the log any more.
  static const int give = 10;

  /// pool: it was idle for some time, so it takes no slot that gets free
  static const int calm = 11;

  /// tag: wants the port of the link that has it, for one of its transactions
  static const int find = 12;

  /// slot, bytes: the login is done, and [PoolDriver.stop] needs these bytes
  static const int key = 13;

  /// slot: stop the query that runs there, see [PoolDriver.stop]
  static const int stop = 14;

  /// slot: the query of the last [stop] ended
  static const int unstop = 15;

  /// handle: a [close] of it comes when the queue is empty, or at the end of the
  /// link
  static const int leaving = 16;

  /// the answer to [isThere]
  static const int here = 17;

  /// pool, generation: see [Pool.clear]
  static const int clear = 18;

  /// slot: the login is done. Only with a [PoolSettings.maxConnecting].
  static const int up = 19;

  // ---- to a link ----

  /// port of the keeper
  static const int welcome = 20;

  /// another link has its tag
  static const int refused = 21;

  /// handle, pool, settings, address of the schema word: the answer to [open]
  /// and [join]
  static const int pool = 22;

  /// handle: the answer to [join] for a pool that is closed
  static const int gone = 23;

  /// pool, slot, socket, address, ticket, how many addresses come after this
  /// one: a new connection. The ticket is for its [Tls] object, 0 for plain
  /// text.
  static const int grant = 24;

  /// slot, socket, address, ticket, addresses after it: the answer to [redial]
  static const int dial = 25;

  /// pool, slot, text of the error: no address of the host works. The slot is
  /// gone. 0 in place of the slot: the link never had it.
  static const int failed = 26;

  /// pool: No slot is free. From now on the link gets the ones that get free,
  /// until its [calm] or a [failed].
  static const int full = 27;

  /// pool: closed for all
  static const int shut = 28;

  /// pool, slot, socket, address, ticket, bytes of [key], time of its start,
  /// time of its last use, state, address and length of the [StatementLog]: a
  /// connection that another link gave
  static const int take = 29;

  /// pool, keep, spare: see `Seat`
  static const int share = 30;

  /// tag, port: the answer to [find]
  static const int found = 31;

  /// tag: The link that has it is not there, or ended after a [found]. Also for
  /// the link that was found: the one that asked ended.
  static const int left = 32;

  /// slot, the index of the [Stopped]: the answer to [stop]
  static const int stopped = 33;

  /// The link answers with [here], so its isolate lives.
  static const int isThere = 34;

  /// pool, generation: the connections that it gives after this have that one,
  /// and all before are stale. Also after a [pool] that was cleared before.
  static const int cleared = 35;

  // ---- from link to link, with no id ----

  /// port and tag of the one that asks, its number for the request, transaction,
  /// kind, sql, binary, tail, extra: see `PoolRequest`
  static const int run = 40;

  /// the number, the answer: see `Asker.answer`
  static const int done = 41;

  /// the number, a part of a stream: see `Asker.part`
  static const int part = 42;

  /// tag, number: the listener of the stream is ready for the next [part]
  static const int more = 43;

  /// tag, number, did only the listener of the stream leave: a cancel
  static const int cancel = 44;

  // ---- of a [Watch]. After the id of the link comes the number that the link
  // gave its [WatchListener]. ----

  /// number, handle, key: see [Engine.openWatch]
  static const int watch = 50;

  /// number, handle: see [Engine.joinWatch]
  static const int joinWatch = 51;

  /// number, was it a [watch]: the listener closed
  static const int leaveWatch = 52;

  /// number, bytes: see [Watch.told]
  static const int tell = 53;

  /// to a link, with no id: number, bytes, see [Watch.publish]
  static const int news = 54;

  /// to a link, with no id: number, text of the error or null, see
  /// [WatchListener.ended]
  static const int over = 55;
}

/// Finds the keeper of the process, with no wait for the event loop:
/// the open of a pool is synchronous.
///
/// The native port of the keeper is in an environment variable (Windows: in
/// shared memory), as isolate groups share no Dart memory.
abstract final class KeeperPort {
  /// Its name for the keeper of [driver].
  static String variableOf(PoolDriver driver) =>
      '${driver.variable}_V${Say.version}';

  static const Duration _startTime = Duration(seconds: 10);

  /// The native port of the keeper of [driver]. Starts one when there is none.
  /// [name]: another one only in tests.
  static int find(PoolDriver driver, [String? name]) {
    name ??= variableOf(driver);
    for (int n = 0; ; n++) {
      int port = _read(name, n);
      if (port == 0) return _start(driver, name);
      if (post(port, 0)) return port;
      // that keeper is dead: the next one has the next number
    }
  }

  static int _start(PoolDriver driver, String name) {
    // Not freed when this isolate dies in here: the keeper writes to it later.
    Pointer<Int64> word = calloc<Int64>();
    Isolate.spawn(
      Keeper.run,
      (word.address, name, driver),
      errorsAreFatal: false,
      debugName: '${driver.name} pool',
    ).ignore();
    Stopwatch time = Stopwatch()..start();
    while (word.value == 0) {
      if (time.elapsed > _startTime) {
        throw StateError('${driver.name}: the pool isolate did not start');
      }
      sleep(const Duration(microseconds: 100));
    }
    int port = word.value;
    calloc.free(word);
    return port;
  }

  // the pid: a child process gets a copy of the environment
  static String _nameOf(String name, int n) =>
      c.isWindows ? 'Local\\${name}_${pid}_$n' : '${name}_${pid}_$n';

  /// 0: there is none. -1: not a port.
  static int _read(String name, int n) {
    String key = _nameOf(name, n);
    if (c.isWindows) {
      Pointer<IntPtr> word = c.sharedWord(key);
      return word == nullptr ? 0 : word.value;
    }
    return using((Arena arena) {
      Pointer<Uint8> value = c.getenv(
        key.toNativeUtf8(allocator: arena).cast(),
      );
      if (value == nullptr) return 0;
      return int.tryParse(value.cast<Utf8>().toDartString()) ?? -1;
    });
  }

  /// Makes [port] number [n] when there is none. Gives the one that is there.
  static int publish(String name, int n, int port) {
    String key = _nameOf(name, n);
    if (c.isWindows) {
      // The keeper does this, which nobody kills: a killed isolate could leave
      // the mutex to the next one on its thread.
      int mutex = c.lock('Local\\${name}_${pid}_lock');
      try {
        Pointer<IntPtr> word = c.sharedWord(key);
        if (word == nullptr) throw StateError('dox_io: no memory');
        if (word.value == 0) word.value = port;
        return word.value;
      } finally {
        c.unlock(mutex);
      }
    }
    using((Arena arena) {
      // no overwrite: the first one wins
      c.setenv(
        key.toNativeUtf8(allocator: arena).cast(),
        '$port'.toNativeUtf8(allocator: arena).cast(),
        0,
      );
    });
    return _read(name, n);
  }

  static final int Function(int, Pointer<Void>) _post = NativeApi.postCObject
      .cast<NativeFunction<Int8 Function(Int64, Pointer<Void>)>>()
      .asFunction();

  /// Sends [message] (an int, a string, a [SendPort], or a list of them) to a
  /// native port. False: the port is closed.
  static bool post(int port, Object message) => using((Arena arena) {
    Pointer<_CObject> object = arena<_CObject>();
    _fill(object, message, arena);
    return _post(port, object.cast()) != 0;
  });

  static void _fill(Pointer<_CObject> to, Object? value, Arena arena) {
    _CObject object = to.ref;
    switch (value) {
      case int():
        object
          ..type = 3
          ..a = value;
      case String():
        object
          ..type = 5
          ..a = value.toNativeUtf8(allocator: arena).address;
      case List<Object?>():
        Pointer<Pointer<_CObject>> items = arena<Pointer<_CObject>>(
          value.length,
        );
        for (int i = 0; i < value.length; i++) {
          items[i] = arena<_CObject>();
          _fill(items[i], value[i], arena);
        }
        object
          ..type = 6
          ..a = value.length
          ..b = items.address;
      case SendPort():
        object
          ..type = 9
          ..a = value.nativePort
          ..b = 0;
      default:
        throw ArgumentError.value(value);
    }
  }
}

/// `Dart_CObject` of a 64-bit system: a type, and a union of up to 40 bytes.
final class _CObject extends Struct {
  @Int32()
  external int type;
  @Int64()
  external int a;
  @Int64()
  external int b;
  @Array(3)
  external Array<Int64> rest;
}

/// An isolate that uses pools.
final class _Link {
  _Link(this.id, this.tag, this.port);

  /// the native port of [port]
  final int id;

  /// the high bits of its handles
  final int tag;
  final SendPort port;

  /// The VM will say when it ends. It gets no socket before that.
  bool ready = false;

  final Map<int, _Slot> slots = <int, _Slot>{};

  /// the handles of its closes that wait, see [Say.leaving]
  final List<int> closing = <int>[];

  /// The closes of its handles that came from other links, by the id of the
  /// link: nobody knows yet if this one lives. One [Say.isThere] went out for
  /// each. See [Keeper._close].
  final Queue<(int, int)> held = Queue<(int, int)>();

  /// The links that have its port, by id. They hear of its end.
  final Map<int, _Link> askers = <int, _Link>{};

  /// by the number of its listener
  final Map<int, _Watched> watches = <int, _Watched>{};
}

/// The right to have one connection, its socket and its [Tls] object.
final class _Slot {
  _Slot(this.id, _LinkSeat this.seat)
    : pool = seat.pool,
      born = Timeline.now + seat.pool.settings.agePart();

  final _Pool pool;

  /// Another one for each link that has it, and never used again, unlike the
  /// number of a socket.
  int id;

  /// null: no link has it
  _LinkSeat? seat;

  List<InternetAddress> addresses = const <InternetAddress>[];

  /// the next address
  int at = 0;
  int fd = -1;

  /// Null for plain text. It is lent to the link that has the slot, so this
  /// isolate only lends it again or closes it. Both only when that link said
  /// that it closed its loan, or ended.
  Tls? tls;

  /// see [Say.key]
  Uint8List? key;
  bool gone = false;

  /// Its stop waits, see [_Pool.turns]. False: it is not needed any more.
  Completer<bool>? turn;

  /// It has one of the places of [PoolSettings.maxConnecting] until this timer.
  Timer? connecting;

  /// the [_Pool.generation] at the start of its connect
  int generation = 0;

  /// When it started, and when a parked one was used last. On the clock of
  /// [Timeline.now], which is the same in all isolates. The start is later by
  /// [PoolSettings.agePart], so [PoolSettings.maxAge] is the same for all.
  final int born;
  int last = 0;

  /// of a parked one, see [Say.give]
  List<Object?>? state;

  /// Lent like [tls].
  final StatementLog statements = StatementLog();

  /// see [Say.grant]
  String get address => addresses[at - 1].address;
}

/// A link at a pool.
final class _LinkSeat extends Seat {
  _LinkSeat(this.link, this.pool) : super(ready: link.ready);

  final _Link link;
  final _Pool pool;
}

final class _Pool {
  _Pool(this.id, this.settings, this.generation)
    : shares = Shares(settings.max);

  final int id;
  final PoolSettings settings;
  final Shares shares;

  /// the opens with no close
  int refs = 0;

  /// how many slots there are, also the parked ones
  int open = 0;

  /// how many of [open] wait for their end, see [Keeper._leave]
  int leaving = 0;

  /// how many of [open] are on the way, only with a [PoolSettings.maxConnecting]
  int connecting = 0;

  /// Another number after each clear, see [PoolConnection.generation].
  int generation;
  bool closed = false;

  /// The stops that run, at most [Keeper._maxStops], and the ones that wait. For
  /// each pool: a server with no answer must not block the stops of another one.
  int stops = 0;
  final Queue<_Slot> turns = Queue<_Slot>();

  /// by the id of the link
  final Map<int, _LinkSeat> seats = <int, _LinkSeat>{};

  /// the free connections that no link has, the last used one last
  final List<_Slot> parked = <_Slot>[];

  /// for the age and the idle time of the parked ones
  Timer? timer;

  /// One word that changes with each schema change, so no link uses a statement
  /// that another one prepared before. All links read it.
  // ponytail: never freed, as a link can read it after the close. 16 bytes for
  // each pool that was ever opened.
  final Pointer<Int64> schema = calloc<Int64>();

  /// Handles whose opens are all closed. They still work while the pool is
  /// open.
  final Queue<int> oldHandles = Queue<int>();

  late final Hosts hosts = Hosts(() => Keeper._lookup(settings));

  /// Null before the first connection with TLS.
  // ponytail: it reads the certificates in the keeper, once for each pool. The
  // other links wait for that long.
  Ssl? ssl;

  /// No new connect for now, see [PoolSettings.maxConnecting].
  bool get isAtLimit =>
      settings.maxConnecting > 0 && connecting >= settings.maxConnecting;
}

/// What one isolate opened under one handle.
final class _Handle {
  _Handle(this.pool, this.owner);

  final _Pool pool;

  /// the id of its link
  final int owner;
  int refs = 0;
}

/// See the top of this file. No app code has a reference to its isolate, so
/// nobody kills it, and it does not keep the process alive.
final class Keeper {
  Keeper._(this._driver);

  final PoolDriver _driver;

  /// The longest wait for a lookup.
  static const Duration _lookupTime = Duration(seconds: 15);

  final RawReceivePort _port = RawReceivePort();
  final Map<int, _Link> _links = <int, _Link>{};

  /// the open pools
  final Map<int, _Pool> _pools = <int, _Pool>{};
  final Map<String, _Pool> _byKey = <String, _Pool>{};
  final Map<int, _Handle> _handles = <int, _Handle>{};

  /// by handle
  final Map<int, _Watched> _watches = <int, _Watched>{};
  int _lastPool = 0;
  int _lastSlot = 0;

  /// Of all pools: one that opens again after a clear does not start with the
  /// number of an old connection.
  int _lastGeneration = 0;

  /// The start of its isolate. [start]: where the port goes, the name for
  /// [KeeperPort.find], and the driver.
  static void run((int, String, PoolDriver) start) {
    Keeper keeper = Keeper._(start.$3);
    int port = keeper._port.sendPort.nativePort;
    int found = 0;
    for (int n = 0; found == 0; n++) {
      int first = KeeperPort.publish(start.$2, n, port);
      if (first == port || KeeperPort.post(first, 0)) found = first;
    }
    keeper._port.handler = keeper._onMessage;
    // another one was faster
    if (found != port) keeper._port.close();
    Pointer<Int64>.fromAddress(start.$1).value = found;
  }

  void _onMessage(Object? message) {
    try {
      _handle(message);
    } on Object {
      // The pools of the others go on. What has a slot frees it itself: see
      // [_give], [_park], [_leave] and [_dial].
    }
  }

  /// A message of another form does nothing.
  void _handle(Object? message) {
    switch (message) {
      case [Say.hello, int id, int tag, SendPort port]:
        _hello(_Link(id, tag, port));
      case [Say.open, int id, int handle, String key]:
        _Link? link = _links[id];
        if (link != null) _open(link, handle, key);
      case [Say.close, int id, int handle]:
        _Link? link = _links[id];
        if (link == null) return;
        link.closing.remove(handle);
        _close(id, handle);
      case [Say.leaving, int id, int handle]:
        _links[id]?.closing.add(handle);
      case [Say.here, int id]:
        // it lived after this close, so the close does nothing
        _links[id]?.held.removeFirst();
      case [Say.ready, int id]:
        _Link? link = _links[id];
        if (link != null) _ready(link);
      case [Say.exit, int id]:
        _Link? link = _links[id];
        if (link != null) _end(link);
      case [Say.join, int id, int handle]:
        _Link? link = _links[id];
        if (link != null) _join(link, handle);
      case [Say.find, int id, int tag]:
        _Link? link = _links[id];
        if (link != null) _find(link, tag);
      case [Say.want, int id, int pool, int have, int more, bool stuck]
          when have >= 0 && more >= 0:
        _LinkSeat? seat = _pools[pool]?.seats[id];
        if (seat == null) return;
        seat.want(have, more, stuck: stuck);
        _balance(seat.pool);
      case [Say.calm, int id, int pool]:
        _LinkSeat? seat = _pools[pool]?.seats[id];
        if (seat == null) return;
        seat.greedy = false;
        _balance(seat.pool);
      case [Say.redial, int id, int slot, String why]:
        _Slot? known = _links[id]?.slots[slot];
        if (known != null) _redial(known, why);
      case [
        Say.lost,
        int id,
        int slot,
        bool stale,
        bool young,
        bool running,
        bool schema,
      ]:
        _Slot? known = _links[id]?.slots[slot];
        if (known == null) return;
        _LinkSeat seat = known.seat!;
        if (stale) seat.pool.hosts.stale();
        // it would fail again, and again: the next one is for a request
        if (young) seat.greedy = false;
        young ? _free(known) : _leave(known, running: running, schema: schema);
        _balance(seat.pool);
      case [
        Say.give,
        int id,
        int slot,
        int last,
        bool secure,
        List<Object?> state,
        Uint8List fresh,
      ]:
        _Slot? known = _links[id]?.slots[slot];
        if (known != null) _park(known, last, secure, state, fresh);
      case [Say.key, int id, int slot, Uint8List key]:
        _links[id]?.slots[slot]?.key = key;
      case [Say.stop, int id, int slot]:
        _Slot? known = _links[id]?.slots[slot];
        // one that waits for its turn is enough
        if (known != null && known.turn == null) _stop(known);
      case [Say.unstop, int id, int slot]:
        _Slot? known = _links[id]?.slots[slot];
        if (known != null) _dropStop(known);
      case [Say.clear, int id, int pool, int generation]:
        _Pool? known = _pools[pool]?.seats[id]?.pool;
        // another number: a clear of another one was faster
        if (known != null && known.generation == generation) _clear(known);
      case [Say.up, int id, int slot]:
        _Slot? known = _links[id]?.slots[slot];
        if (known == null) return;
        _connected(known);
        _balance(known.pool);
      case [Say.watch, int id, int number, int handle, String key]:
        _Link? link = _links[id];
        if (link != null) _openWatch(link, number, handle, key);
      case [Say.joinWatch, int id, int number, int handle]:
        _Link? link = _links[id];
        if (link == null) return;
        _Watched? watched = _watches[handle];
        watched == null
            ? link.port.send(<Object?>[Say.over, number, null])
            : watched.add(link, number);
      case [Say.leaveWatch, int id, int number, bool opened]:
        _links[id]?.watches[number]?.leave(_links[id]!, number, opened);
      case [Say.tell, int id, int number, Uint8List bytes]:
        _links[id]?.watches[number]?.tell(bytes);
    }
  }

  // ---- links ----

  void _hello(_Link link) {
    // Two links with one tag would make the same handles.
    for (_Link other in _links.values) {
      if (other.tag == link.tag) return link.port.send(_refused);
    }
    _links[link.id] = link;
    link.port.send(<Object>[Say.welcome, _port.sendPort]);
    _watch(link);
  }

  /// The VM says the end of a link only when it is ready. One that ended before
  /// that has no port any more.
  void _watch(_Link link) => Timer(const Duration(seconds: 1), () {
    if (link.ready || !identical(_links[link.id], link)) return;
    KeeperPort.post(link.id, 0) ? _watch(link) : _end(link);
  });

  static const List<Object> _refused = <Object>[Say.refused];

  void _ready(_Link link) {
    link.ready = true;
    for (_Pool pool in _pools.values.toList()) {
      _LinkSeat? seat = pool.seats[link.id];
      if (seat == null) continue;
      seat.ready = true;
      _balance(pool);
    }
  }

  /// The isolate of [link] ended: nobody uses its sockets any more.
  void _end(_Link link) {
    _links.remove(link.id);
    // the seats first: a slot that gets free here must not go to this link
    List<_Pool> pools = <_Pool>[];
    for (_Pool pool in _pools.values) {
      _LinkSeat? seat = pool.seats.remove(link.id);
      if (seat == null) continue;
      pool.shares.seats.remove(seat);
      pools.add(pool);
    }
    for (_Slot slot in link.slots.values.toList()) {
      _leave(slot);
    }
    for (int handle in link.closing) {
      _close(link.id, handle);
    }
    for (var (int _, int handle) in link.held) {
      _close(link.id, handle);
    }
    pools.forEach(_balance);
    for (MapEntry<int, _Watched> e in link.watches.entries.toList()) {
      e.value.leave(link, e.key, false);
    }
    // its transactions are over, or roll back when their statement ends
    for (_Link asker in link.askers.values) {
      asker.port.send(<Object>[Say.left, link.tag]);
    }
    for (_Link other in _links.values) {
      if (other.askers.remove(link.id) == null) continue;
      // nobody reads its streams any more
      other.port.send(<Object>[Say.left, link.tag]);
    }
  }

  void _find(_Link link, int tag) {
    for (_Link other in _links.values) {
      if (other.tag != tag) continue;
      other.askers[link.id] = link;
      return link.port.send(<Object>[Say.found, tag, other.port]);
    }
    link.port.send(<Object>[Say.left, tag]);
  }

  // ---- pools ----

  void _open(_Link link, int handle, String key) {
    _Handle? known = _handles[handle];
    if (known != null && known.owner != link.id) {
      // A dead isolate had the same tag, and its pool is still open. The link
      // gives its sockets back itself.
      return link.port.send(_refused);
    }
    if (known == null) {
      _Pool? pool = _byKey[key];
      if (pool == null) {
        pool = _byKey[key] = _Pool(
          ++_lastPool,
          _driver.parse(key),
          _lastGeneration,
        );
        _pools[pool.id] = pool;
      }
      known = _handles[handle] = _Handle(pool, link.id);
      _sit(link, handle, pool);
    }
    known.refs++;
    known.pool.refs++;
  }

  static const List<Object> _isThere = <Object>[Say.isThere];

  /// How long a [_join] waits, about 1 s: an owner that is busy does not answer.
  static const Duration _joinTime = Duration(seconds: 1);

  // by the clock: many short timers are late under load
  void _join(_Link link, int handle, [Stopwatch? waited]) {
    Stopwatch time = waited ?? (Stopwatch()..start());
    _Handle? known = _handles[handle];
    // its own close comes first
    if (time.elapsed < _joinTime &&
        (_links[known?.owner]?.held.contains((link.id, handle)) ?? false)) {
      Timer(_leaveStep, () {
        if (identical(_links[link.id], link)) _join(link, handle, time);
      });
      return;
    }
    _Pool? pool = known?.pool;
    if (pool == null) return link.port.send(<Object>[Say.gone, handle]);
    _sit(link, handle, pool);
  }

  void _sit(_Link link, int handle, _Pool pool) {
    if (!pool.seats.containsKey(link.id)) {
      pool.shares.seats.add(pool.seats[link.id] = _LinkSeat(link, pool));
    }
    link.port.send(<Object>[
      Say.pool,
      handle,
      pool.id,
      pool.settings.key,
      pool.schema.address,
    ]);
    if (pool.generation > 0) _tellCleared(link, pool);
  }

  /// How many handles with no open a pool still knows.
  static const int _maxOldHandles = 1024;

  /// See [Engine.close]. [id]: of the link that asks.
  void _close(int id, int handle) {
    _Handle? known = _handles[handle];
    if (known == null || known.refs == 0) return;
    _Link? owner = _links[known.owner];
    if (owner != null && owner.id != id && KeeperPort.post(owner.id, 0)) {
      // It lives, or it ended just now: its port can be open for a moment. So
      // it must answer, or [_end] does the close.
      owner.held.add((id, handle));
      return owner.port.send(_isThere);
    }
    _Pool pool = known.pool;
    if (--known.refs == 0) {
      // Another isolate can have it, and use it later. A limit: a program can
      // open and close the same settings for ever in short isolates.
      pool.oldHandles.add(handle);
      if (pool.oldHandles.length > _maxOldHandles) {
        _handles.remove(pool.oldHandles.removeFirst());
      }
    }
    if (--pool.refs > 0) return;
    pool.closed = true;
    pool.timer?.cancel();
    pool.ssl?.close();
    pool.ssl = null;
    _pools.remove(pool.id);
    _byKey.remove(pool.settings.key);
    pool.oldHandles.forEach(_handles.remove);
    for (_Slot slot in pool.parked.toList()) {
      _unpark(pool, slot);
    }
    for (_LinkSeat seat in pool.seats.values) {
      seat.link.port.send(<Object>[Say.shut, pool.id]);
    }
    pool.seats.clear();
    pool.shares.seats.clear();
  }

  // ---- slots ----

  /// After each change of [pool]: gives the free slots, and tells the links
  /// what changed for them.
  void _balance(_Pool pool) {
    if (pool.closed) return;
    Shares shares = pool.shares;
    while (true) {
      Seat? seat = shares.next();
      if (seat == null) break;
      _Slot? slot = _takeParked(pool);
      if (slot == null && (pool.open >= shares.max || pool.isAtLimit)) break;
      shares.gave(seat);
      _give(pool, seat as _LinkSeat, slot);
    }
    for (_LinkSeat seat in pool.seats.values) {
      // not full, only at its limit: the seats that want one get it soon
      if (pool.open < shares.max) break;
      if (!seat.ready || seat.wanted == 0 || seat.greedy) continue;
      seat.greedy = true;
      seat.link.port.send(<Object>[Say.full, pool.id]);
    }
    for (Seat seat in shares.limit()) {
      (seat as _LinkSeat).link.port.send(<Object>[
        Say.share,
        pool.id,
        seat.keep,
        seat.spare,
      ]);
    }
  }

  /// The parked connection that was used last. Ends the ones that are bad.
  _Slot? _takeParked(_Pool pool) {
    while (pool.parked.isNotEmpty) {
      _Slot slot = pool.parked.last;
      if (!_isOver(pool, slot, Timeline.now) && _isQuiet(slot.fd)) {
        return pool.parked.removeLast();
      }
      _unpark(pool, slot);
    }
    return null;
  }

  /// A connection for [seat]: the parked one in [slot], or null for a new one.
  void _give(_Pool pool, _LinkSeat seat, _Slot? slot) {
    _Link link = seat.link;
    int id = ++_lastSlot;
    if (slot == null) {
      pool.open++;
      _Slot added = link.slots[id] = _Slot(id, seat);
      if (pool.settings.maxConnecting > 0) {
        pool.connecting++;
        added.connecting = Timer(_connectTime, () {
          _connected(added);
          _balance(pool);
        });
      }
      _start(added);
      return;
    }
    slot
      ..id = id
      ..seat = seat;
    link.slots[id] = slot;
    try {
      link.port.send(<Object?>[
        Say.take,
        pool.id,
        id,
        slot.fd,
        slot.address,
        // the link before closed its loan, see [Say.give]
        slot.tls?.lend() ?? 0,
        slot.key,
        slot.born,
        slot.last,
        slot.state,
        slot.statements.address,
        slot.statements.length,
      ]);
      slot.state = null;
    } on Object {
      // the link waits for one: a new connection takes the place
      _free(slot);
      seat.held++;
      _give(pool, seat, null);
    }
  }

  /// For a link that is too busy to end its connect after its time: the place of
  /// it is for others then.
  static const Duration _connectTime = Duration(seconds: 20);

  /// [slot] is not on the way any more: it is connected, or it ended.
  void _connected(_Slot slot) {
    if (slot.connecting == null) return;
    slot.connecting!.cancel();
    slot.connecting = null;
    slot.pool.connecting--;
  }

  /// All connections that [pool] has now are stale: the parked ones end, and the
  /// links end theirs.
  void _clear(_Pool pool) {
    pool.generation = ++_lastGeneration;
    pool.hosts.stale();
    for (_Slot slot in pool.parked.toList()) {
      _unpark(pool, slot);
    }
    for (_LinkSeat seat in pool.seats.values) {
      _tellCleared(seat.link, pool);
    }
    _balance(pool);
  }

  static void _tellCleared(_Link link, _Pool pool) =>
      link.port.send(<Object>[Say.cleared, pool.id, pool.generation]);

  /// Nothing came on the socket since its link gave it: it is open, and the
  /// next link gets no bytes that are not for it.
  static bool _isQuiet(int fd) => c.peek(fd) < 0 && c.isWait(c.errno());

  static bool _isOver(_Pool pool, _Slot slot, int now) =>
      now >= _dueOf(pool, slot);

  static const int _never = 0x7fffffffffffffff;

  /// When a parked connection is too old, or free for too long. The links give
  /// theirs back after [PoolSettings.inactive]: only here it is known how many
  /// connections all of them have. That number grows only while none is parked,
  /// so a time that is due needs no new look at the others.
  static int _dueOf(_Pool pool, _Slot slot) {
    int maxAge = pool.settings.maxAge;
    int idle = pool.settings.idle;
    int inactive = pool.settings.inactive;
    if (inactive != 0 &&
        (idle == 0 || inactive < idle) &&
        pool.open - pool.leaving > pool.settings.min) {
      idle = inactive;
    }
    return min(
      maxAge == 0 ? _never : slot.born + maxAge,
      idle == 0 ? _never : slot.last + idle,
    );
  }

  void _park(
    _Slot slot,
    int last,
    bool secure,
    List<Object?> state,
    Uint8List fresh,
  ) {
    _Pool pool = slot.pool;
    if (pool.closed) return _leave(slot);
    if (slot.generation != pool.generation) {
      // its link did not hear of the clear yet
      _leave(slot);
      return _balance(pool);
    }
    try {
      slot.statements.add(fresh);
    } on Object {
      // no memory: a new connection takes the place
      _leave(slot);
      return _balance(pool);
    }
    _detach(slot);
    slot
      ..last = last
      ..state = state;
    if (!secure) {
      // `prefer`, and the server has no TLS
      slot.tls?.close();
      slot.tls = null;
    }
    pool.parked.add(slot);
    _balance(pool);
    _retire(pool);
  }

  /// A parked connection ends: over its time, or the server closed it. The host
  /// can have another address by now.
  void _unpark(_Pool pool, _Slot slot) {
    pool.hosts.stale();
    pool.parked.remove(slot);
    Uint8List? goodbye = _driver.goodbye;
    if (goodbye != null && slot.tls == null) {
      c.sendPartAt(slot.fd, goodbye, 0, goodbye.length);
    }
    _leave(slot);
  }

  /// Closes the parked connections that are over their time.
  void _retire(_Pool pool) {
    pool.timer?.cancel();
    pool.timer = null;
    int now = Timeline.now;
    int next = _never;
    for (_Slot slot in pool.parked.toList()) {
      if (_isOver(pool, slot, now)) {
        _unpark(pool, slot);
      } else {
        next = min(next, _dueOf(pool, slot));
      }
    }
    if (next == _never) return;
    pool.timer = Timer(
      Duration(microseconds: next - now + 1000),
      () => _retire(pool),
    );
  }

  /// The link of [slot] does not have it any more.
  void _detach(_Slot slot) {
    _connected(slot);
    _LinkSeat? seat = slot.seat;
    if (seat == null) return;
    slot.seat = null;
    seat.link.slots.remove(slot.id);
    seat.held--;
  }

  /// The end of a slot. Then its place is for others, see [_balance].
  void _free(_Slot slot) {
    if (slot.gone) return;
    slot.gone = true;
    _detach(slot);
    slot.pool.open--;
    _closeSocket(slot);
  }

  /// Nobody else uses the [Tls] object, the statements and the socket now.
  void _closeSocket(_Slot slot) {
    slot.tls?.close();
    slot.tls = null;
    slot.statements.free();
    if (slot.fd < 0) return;
    c.closeSocket(slot.fd);
    slot.fd = -1;
  }

  /// How long the place of an ended connection waits for the server.
  static const Duration _leaveTime = Duration(seconds: 5);
  static const Duration _turnTime = Duration(seconds: 15);
  static const Duration _leaveStep = Duration(milliseconds: 2);

  /// A statement of a dead link can go on for this long.
  static const Duration _graceTime = Duration(milliseconds: 100);

  /// A cancel stops only what runs now, and more can wait behind it.
  static const Duration _cancelAgain = Duration(milliseconds: 50);

  /// As [_free], but the place stays taken until the server ended the
  /// connection too. It sees the end only after the statement that runs, and
  /// would have more than `max` connections until then. [running]: stop it now.
  /// [schema]: it can change the schema. Null: the link is dead, so nobody
  /// knows what ran.
  void _leave(_Slot slot, {bool running = false, bool? schema}) {
    _dropStop(slot);
    _detach(slot);
    // an error: the connect did not end, or the connection is broken
    bool ended = true;
    try {
      ended = slot.fd < 0 || c.shutdownWrite(slot.fd) != 0 || _isEnded(slot.fd);
    } on Object {
      // broken too
    }
    if (ended) return _free(slot);
    slot.pool.leaving++;
    _waitForEnd(slot, running ? Duration.zero : _graceTime, schema);
  }

  // ponytail: looks each 2 ms. The place is free after 5 s with no answer of the
  // server. A stop can wait for its turn until 15 s, and the server gets 5 s
  // after each turn, so the place is free after 20 s at the latest: a server that
  // is not there must not block the pool. A stop that still waits comes later.
  Future<void> _waitForEnd(_Slot slot, Duration cancelAt, bool? schema) async {
    bool cancelling = slot.key == null;
    bool over = false;
    Duration end = _leaveTime;
    Stopwatch time = Stopwatch()..start();
    try {
      while (!over &&
          (time.elapsed < end ||
              slot.turn != null && time.elapsed < _turnTime)) {
        await Future<void>.delayed(_leaveStep);
        if (_isEnded(slot.fd)) {
          _dropStop(slot);
          break;
        }
        if (cancelling || time.elapsed < cancelAt) continue;
        cancelling = true;
        // something ran for all of the grace time
        schema ??= true;
        void onTurn() {
          if (time.elapsed < _turnTime) end = time.elapsed + _leaveTime;
        }

        _stopNow(slot, gone: true, onTurn: onTurn).then((Stopped how) {
          // its place is not worth a wait
          over = how == Stopped.never;
          cancelling = how != Stopped.maybe;
          cancelAt = time.elapsed + _cancelAgain;
        }).ignore();
      }
      // It can have ended a schema change after its link told of it.
      if (schema ?? false) slot.pool.schema.value = --_lastSchema;
    } on Object {
      // the place must not stay taken
    }
    slot.pool.leaving--;
    _free(slot);
    _balance(slot.pool);
  }

  /// For the schema words: below 0, so no id of a link.
  int _lastSchema = 0;

  StopJob _jobOf(_Slot slot, {required bool gone}) => StopJob(
    _driver,
    slot.pool.settings,
    slot.address,
    slot.key!,
    gone: gone,
    ssl: slot.pool.ssl,
  );

  /// The link of [slot] waits for the answer.
  Future<void> _stop(_Slot slot) async {
    SendPort port = slot.seat!.link.port;
    int id = slot.id;
    Stopped how = slot.key == null
        ? Stopped.never
        : await _stopNow(slot, gone: false);
    port.send(<Object>[Say.stopped, id, how.index]);
  }

  /// The most stops of a pool at one time. Each can be a connection and a login,
  /// and many queries can go over their time together, when the server is busy
  /// already.
  static const int _maxStops = 4;

  /// Never an error. It waits for its turn as long as it takes: a stop that did
  /// not come would leave a query on the server, and nobody would know. Only
  /// [_dropStop] ends the wait, and then [Stopped.never] is right.
  Future<Stopped> _stopNow(
    _Slot slot, {
    required bool gone,
    void Function()? onTurn,
  }) async {
    _Pool pool = slot.pool;
    if (pool.stops < _maxStops) {
      pool.stops++;
    } else {
      pool.turns.add(slot);
      if (!await (slot.turn = Completer<bool>()).future) return Stopped.never;
      onTurn?.call();
    }
    try {
      StopJob job = _jobOf(slot, gone: gone);
      return await _driver
          .stop(job)
          .timeout(job.limit, onTimeout: () => Stopped.unknown);
    } on Object {
      return Stopped.unknown;
    } finally {
      if (pool.turns.isEmpty) {
        pool.stops--;
      } else {
        _Slot next = pool.turns.removeFirst();
        next.turn!.complete(true);
        next.turn = null;
      }
    }
  }

  /// Nothing runs on [slot] any more: a stop that still waits is not needed.
  void _dropStop(_Slot slot) {
    Completer<bool>? turn = slot.turn;
    if (turn == null) return;
    slot.turn = null;
    slot.pool.turns.remove(slot);
    turn.complete(false);
  }

  /// what nobody reads any more
  final Uint8List _rest = Uint8List(65536);

  /// The other side closed [fd], or it is broken. Drops what came.
  bool _isEnded(int fd) {
    int got = 1;
    // a limit: the links wait
    for (int i = 0; i < 16 && got > 0; i++) {
      got = c.recv(fd, _rest, _rest.length);
    }
    return got == 0 || got < 0 && !c.isWait(c.errno());
  }

  // ---- sockets ----

  Future<void> _start(_Slot slot) async {
    _Pool pool = slot.pool;
    String why = 'no address';
    try {
      slot.addresses = await pool.hosts.get();
    } on TimeoutException {
      why = 'connection timed out';
    } on Object catch (e) {
      why = '$e';
    }
    if (slot.gone) return;
    // The pool closed during the lookup: its requests failed.
    if (pool.closed) return _free(slot);
    _dial(slot, why, true);
  }

  static Future<List<InternetAddress>> _lookup(PoolSettings settings) async {
    String host = settings.host;
    String? path = settings.unixPath;
    if (path != null) {
      if (c.isWindows) {
        throw UnsupportedError('Unix sockets do not work on this platform');
      }
      return <InternetAddress>[
        InternetAddress(path, type: InternetAddressType.unix),
      ];
    }
    InternetAddress? address = InternetAddress.tryParse(host);
    return address != null
        ? <InternetAddress>[address]
        : await Hosts.resolve(host).timeout(_lookupTime);
  }

  void _redial(_Slot slot, String why) {
    // the address of this socket did not work
    if (slot.at > 0) slot.pool.hosts.refused(slot.addresses[slot.at - 1]);
    _closeSocket(slot);
    _dial(slot, why, false);
  }

  /// Starts a connect to the next address, and lends the socket to the link,
  /// which waits for the end of the connect. [why]: what the last one said.
  void _dial(_Slot slot, String why, bool first) {
    if (first) slot.generation = slot.pool.generation;
    try {
      _dialNext(slot, why, first);
    } on Object catch (e) {
      if (!slot.gone) _fail(slot, slot.pool.settings.connectError(e), first);
    }
  }

  void _dialNext(_Slot slot, String why, bool first) {
    _LinkSeat seat = slot.seat!;
    _Pool pool = seat.pool;
    PoolSettings settings = pool.settings;
    while (slot.at < slot.addresses.length) {
      InternetAddress address = slot.addresses[slot.at++];
      int fd = address.type == InternetAddressType.unix
          ? c.streamSocket(c.afUnix)
          : c.dialSocket(address.rawAddress);
      if (fd < 0) {
        why = c.errorText(c.errno());
        continue;
      }
      slot.fd = fd;
      if (address.type != InternetAddressType.unix) settings.tune(fd);
      int error;
      try {
        error = c.connectTo(fd, c.SocketAddress.encode(address, settings.port));
      } on OSError catch (e) {
        // the path of a Unix socket is too long
        error = -1;
        why = e.message;
      }
      if (error != 0) {
        if (error > 0) why = c.errorText(error);
        pool.hosts.refused(address);
        _closeSocket(slot);
        continue;
      }
      int ticket = 0;
      if (settings.usesTls) {
        try {
          Tls tls = slot.tls = (pool.ssl ??= Ssl(_driver, settings)).connect();
          ticket = tls.lend();
        } on Object catch (e) {
          // eg. the file of the certificates changed since the open
          String text = e is TlsException ? Ssl.textOf(e) : '$e';
          return _fail(slot, settings.tlsError(text), first);
        }
      }
      return seat.link.port.send(<Object>[
        first ? Say.grant : Say.dial,
        if (first) pool.id,
        slot.id,
        fd,
        slot.address,
        ticket,
        slot.addresses.length - slot.at,
      ]);
    }
    // the name can have another address by now
    pool.hosts
      ..stale()
      ..allRefused();
    _fail(slot, settings.connectError(why), first);
  }

  /// [slot] gets no connection. [first]: its link never had it.
  void _fail(_Slot slot, String why, bool first) {
    _LinkSeat seat = slot.seat!;
    // else the next one would fail at once, and so on
    seat.greedy = false;
    seat.link.port.send(<Object>[
      Say.failed,
      slot.pool.id,
      first ? 0 : slot.id,
      why,
    ]);
    _free(slot);
    _balance(slot.pool);
  }

  // ---- watches ----

  void _openWatch(_Link link, int number, int handle, String key) {
    _Watched? known = _watches[handle];
    _Watched watched = known ?? (_watches[handle] = _Watched(this, handle));
    watched
      ..opens += 1
      ..add(link, number);
    // the link first: the start can publish
    if (known == null) watched.start(key);
  }
}
