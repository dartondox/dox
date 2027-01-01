part of 'keeper.dart';

/// Work of a driver in the keeper: one for each key in the process, and not one
/// for each isolate. Eg. it asks a server again and again how it is, on a
/// connection of its own that is in no pool.
///
/// It runs as long as an isolate has it, see [Engine.openWatch].
///
/// The keeper serves all pools, so a watch must wait only with futures and
/// streams: work that takes long without a return to the event loop holds up all
/// isolates. The sockets of `package:dox_io/dox_io.dart` are right for it. They
/// cost nothing while they wait.
///
/// An error that nobody catches ends the watch, in [start], [told] and all that
/// they started: [stop] runs, and each isolate gets [WatchListener.ended]. The
/// keeper and the other watches go on. The next open starts a new one.
abstract base class Watch {
  late final _Watched _mine;

  /// The first call, one time.
  void start();

  /// An isolate said [bytes], see [WatchListener.tell].
  void told(Uint8List bytes);

  /// No isolate has it any more, or it had an error. The last call: it closes its
  /// sockets and timers.
  void stop();

  /// False when it ended, and then [publish] and [clear] do nothing.
  bool get isOpen => !_mine.isOver;

  /// Gives [bytes] to all isolates that have it, see [WatchListener.news]. An
  /// isolate that comes later gets the last ones at once. Do not change them
  /// after this.
  void publish(Uint8List bytes) => _mine.publish(bytes);

  /// As [Pool.clear], for the pool of [settings]. False: no isolate has such a
  /// pool, or [generation] is from before its last clear. With no [generation] it
  /// always clears.
  bool clear(PoolSettings settings, [int? generation]) {
    _Pool? pool = _mine.keeper._byKey[settings.key];
    if (!isOpen || pool == null) return false;
    if (generation != null && generation != pool.generation) return false;
    // Not in the zone of the watch: an error does not go from one error zone to
    // another, and the others would wait for its lookup for ever.
    Zone.root.runUnary(_mine.keeper._clear, pool);
    return true;
  }

  /// A connection of its own to the server of [settings], with the TLS and the
  /// trust of its pool. Fails with a [PoolDriver.error], also after [timeout] and
  /// when the watch ended before. The watch closes it.
  Future<Socket> connect(
    PoolSettings settings, {
    required Duration timeout,
  }) async {
    PoolDriver driver = _mine.keeper._driver;
    Stopwatch time = Stopwatch()..start();
    String? path = settings.unixPath;
    Socket socket;
    try {
      socket = await Socket.connect(
        path == null
            ? settings.host
            : InternetAddress(path, type: InternetAddressType.unix),
        path == null ? settings.port : 0,
        timeout: timeout,
      );
    } on Object catch (e) {
      throw driver.error(settings.connectError(_textOf(e)));
    }
    if (isOpen && settings.usesTls) {
      Socket plain = socket;
      try {
        socket = await TlsClient.secure(
          plain,
          _tlsOf(settings),
          settings.host,
          accepts: !settings.checksTls,
          timeout: timeout - time.elapsed,
        );
      } on Object catch (e) {
        plain.destroy();
        throw driver.error(settings.tlsError(_textOf(e)));
      }
    }
    if (isOpen) return socket;
    socket.destroy();
    throw driver.error('${driver.name}: the watch ended');
  }

  // ponytail: with no open pool of these settings it reads the certificates
  // each time. A server that is not there never comes this far.
  Tls _tlsOf(PoolSettings settings) {
    PoolDriver driver = _mine.keeper._driver;
    _Pool? pool = _mine.keeper._byKey[settings.key];
    if (pool != null) return (pool.ssl ??= Ssl(driver, settings)).connect();
    Ssl ssl = Ssl(driver, settings);
    try {
      return ssl.connect();
    } finally {
      ssl.close();
    }
  }

  static Object _textOf(Object e) => switch (e) {
    TlsException() => Ssl.textOf(e),
    SocketException() => e.osError?.message ?? e.message,
    TimeoutException() => 'connection timed out',
    _ => e,
  };
}

/// A [Watch] at the keeper, and who has it.
final class _Watched {
  _Watched(this.keeper, this.handle);

  final Keeper keeper;
  final int handle;

  /// null: the driver did not make it
  Watch? _watch;

  /// The opens with no close. One of an isolate that ended stays: the ones that
  /// got the handle from it go on.
  int opens = 0;

  /// by the number of the listener
  final Map<int, _Link> _links = <int, _Link>{};
  Uint8List? _last;
  bool isOver = false;

  late final Zone _zone = Zone.root.fork(
    specification: ZoneSpecification(handleUncaughtError: _failed),
  );

  void start(String key) => _zone.runUnaryGuarded(_start, key);

  void _start(String key) {
    Watch watch = keeper._driver.watch(key).._mine = this;
    _watch = watch;
    watch.start();
  }

  void tell(Uint8List bytes) {
    Watch? watch = _watch;
    if (watch != null) _zone.runUnaryGuarded(watch.told, bytes);
  }

  void add(_Link link, int number) {
    _links[number] = link;
    link.watches[number] = this;
    Uint8List? last = _last;
    if (last != null) _send(link, number, last);
  }

  void publish(Uint8List bytes) {
    if (isOver) return;
    _last = bytes;
    for (MapEntry<int, _Link> e in _links.entries) {
      _send(e.value, e.key, bytes);
    }
  }

  static void _send(_Link link, int number, Uint8List bytes) =>
      link.port.send(<Object>[Say.news, number, bytes]);

  /// [closes]: this was an open, and it is closed now.
  void leave(_Link link, int number, bool closes) {
    _links.remove(number);
    link.watches.remove(number);
    if (closes) opens--;
    if (opens == 0 || _links.isEmpty) _end(null);
  }

  void _failed(
    Zone self,
    ZoneDelegate parent,
    Zone zone,
    Object error,
    StackTrace stack,
  ) => _end('$error');

  /// [why]: the error that ended it, null for none.
  void _end(String? why) {
    if (isOver) return;
    isOver = true;
    keeper._watches.remove(handle);
    for (MapEntry<int, _Link> e in _links.entries) {
      e.value.watches.remove(e.key);
      e.value.port.send(<Object?>[Say.over, e.key, why]);
    }
    _links.clear();
    Watch? watch = _watch;
    if (watch != null) _zone.runGuarded(watch.stop);
  }
}
