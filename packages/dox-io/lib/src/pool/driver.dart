/// What a database driver tells the pools of this package.
library;

import 'dart:math' show Random, min;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/pool/engine.dart';
import 'package:dox_io/src/pool/keeper.dart';
import 'package:dox_io/src/pool/side.dart';
import 'package:dox_io/src/pool/ssl.dart';
import 'package:dox_io/tls.dart';

/// All that makes a pool. The same settings share one pool.
///
/// A driver adds what it needs, eg. the user and the password.
abstract base class PoolSettings {
  PoolSettings({
    required this.host,
    required this.port,
    required this.max,
    required this.timeout,
    required this.maxAge,
    required this.idle,
  });

  final String host;
  final int port;

  /// the most connections of all isolates, at least 1
  final int max;

  /// The longest wait of a request, in microseconds, more than 0.
  final int timeout;

  /// The most time of a connection, and the most time that it can be free, in
  /// microseconds. 0: no limit.
  final int maxAge;
  final int idle;

  /// Each connection gets a random part of this on top of [maxAge], so those
  /// that started together do not all end together. In microseconds.
  int get maxAgeJitter => 0;

  /// The random part of one connection.
  int agePart() =>
      maxAgeJitter == 0 ? 0 : (Random().nextDouble() * maxAgeJitter).floor();

  /// While all isolates have more than [min] connections, one that is free for
  /// this long closes. In microseconds, 0: never. [idle] closes also the last
  /// ones.
  int get inactive => 0;
  int get min => 0;

  /// The most connections of all isolates that are on the way (connect and
  /// login) at one time, so a server that is there again does not get all of
  /// them at once. 0: no limit. One that fails or takes too long gives its place
  /// to the next one.
  int get maxConnecting => 0;

  /// All of it as text, so it is also the form that goes to other isolates, see
  /// [PoolDriver.parse]. It must have no zero byte.
  String get key;

  /// The path of the Unix socket of the server. Null: [host] is a name or an
  /// IP address.
  String? get unixPath => null;

  /// The keeper makes a TLS object for each connection. Never on a Unix socket.
  bool get usesTls;

  /// A bad certificate ends the connection.
  bool get checksTls;

  /// The certificate can have another name than [host]. Only safe with the own
  /// authorities of the app: anyone can get a certificate of a public one.
  bool get anyName => false;

  static Uint8List _int(int value) => Uint8List(4)..[0] = value;
  static final Uint8List _one = _int(1);
  static final Uint8List _wait = _int(60);
  static final Uint8List _between = _int(10);
  static final Uint8List _probes = _int(6);

  /// In the keeper: sets the options of the new TCP socket [fd], before its
  /// connect.
  ///
  /// This one: after 60 s with no traffic the OS asks if the server is still
  /// there. 6 probes with no answer, 10 s apart, end the connection. Else only
  /// the timeout of a request finds a server that is gone without a word. An
  /// error only means no keep-alive.
  void tune(int fd) {
    c.setOption(fd, c.solSocket, c.soKeepAlive, _one);
    c.setOption(fd, c.ipprotoTcp, c.tcpKeepIdle, _wait);
    c.setOption(fd, c.ipprotoTcp, c.tcpKeepInterval, _between);
    c.setOption(fd, c.ipprotoTcp, c.tcpKeepCount, _probes);
  }

  /// The text of a connection that did not work. Never with the password.
  String connectError(Object why);

  /// Of a failed TLS handshake.
  String tlsError(Object why);
}

/// One driver of a database.
///
/// It must be const and have no closures: the start of the keeper sends it to
/// the isolate of the keeper. It is also used in each isolate that has a pool.
abstract base class PoolDriver {
  const PoolDriver();

  /// The package, for the errors.
  String get name;

  /// Names the keeper of this driver in the process. Each driver has its own
  /// one. A change of [PoolSettings.key], or of the state that moves with a
  /// connection, needs a new name: two versions of a driver can be in one
  /// process.
  String get variable;

  /// Reads a [PoolSettings.key]. Throws when it is not one.
  PoolSettings parse(String key);

  /// Throws the error of the driver when [settings] can not work, eg. a missing
  /// file. Runs in the first open of an isolate with these settings.
  void check(PoolSettings settings);

  /// A connection of [pool]. The arguments are for the constructor of
  /// [PoolConnection].
  PoolConnection connection(Pool pool, int slot, int? born, int last);

  /// A request of another isolate for a transaction of this one: its
  /// [PoolRequest.kind], [PoolRequest.statement], [PoolRequest.binary],
  /// [PoolRequest.tail] and [PoolRequest.extra]. At its end it calls
  /// [Asker.answer] one time, also when it is refused.
  ///
  /// One that the app can cancel, or a stream, must be a [StopRequest]. It gets
  /// its pool from the engine. A stream gives each part to [Asker.part], and its
  /// next one after [StopRequest.more].
  PoolRequest relay(
    Asker asker,
    int kind,
    Uint8List statement,
    Uint8List? binary,
    Uint8List? tail,
    List<Object?> extra,
  );

  /// A [PoolRequest.isRollback] that nobody waits for.
  PoolRequest rollback();

  /// In the keeper: what the connections of a pool trust. Runs once for a pool,
  /// before its first connection with TLS. A `TlsException` fails the request.
  void trust(TlsContext context, PoolSettings settings);

  /// In the keeper: stops the command that the server runs for a connection. For
  /// a [PoolConnection.stopByKeeper], or when its link is gone or gave it up
  /// ([StopJob.gone]). An error counts as [Stopped.unknown], and so does one
  /// that takes longer than [StopJob.limit].
  Future<Stopped> stop(StopJob job);

  /// In the keeper: the work for the key of an [Engine.openWatch]. An error ends
  /// it, as in [Watch.start].
  Watch watch(String key) => throw UnsupportedError('$name has no watch');

  /// What a client sends before it closes a free connection, or null. Else some
  /// servers count each close as an error of the client.
  // ponytail: not on a connection with TLS that no isolate has now, as the
  // keeper only lends its [Tls]
  Uint8List? get goodbye => null;

  /// The error of the driver with [text].
  Object error(String text);

  /// The error of a request that the app cancelled.
  Object cancelled();

  /// An answer has a value that can not be read. The connection goes on.
  Object unreadable(Object why) {
    // Its offset is a place in the read buffer: it says nothing to the app, and
    // changes with the parts in which the answer came.
    String text = why is FormatException
        ? 'FormatException: ${why.message}'
        : '$why';
    return error('$name: can not read the result: $text');
  }

  /// The server closed the connection, and nobody asked for it.
  Object hungUp() => error('connection closed');

  /// A `send` or a `recv` failed with the number [error] of the OS.
  Object talkError(int error) =>
      this.error('error communicating with the server: ${c.errorText(error)}');

  /// The server sent something that is no message, or not one for now.
  Never badMessage() =>
      throw Broken(error('$name: bad message from the server'));
}

/// The result of a [PoolDriver.stop].
enum Stopped {
  /// The server did not get it, or refused it. No stop comes later. The command
  /// runs to its end.
  never,

  /// The server can have it: the command ends now, later, or not at all. A late
  /// stop would hit the next command, so the connection ends.
  unknown,

  /// The server ignores it when the command did not start yet. So the keeper
  /// asks again while the command runs.
  maybe,

  /// It ends soon.
  surely,
}

/// What [PoolDriver.stop] knows of the connection.
final class StopJob {
  StopJob(
    this.driver,
    this.settings,
    this.address,
    this.key, {
    required this.gone,
    this.ssl,
  });

  final PoolDriver driver;

  final PoolSettings settings;

  /// An IP address, or the path of a Unix socket: the server of a host with
  /// many addresses.
  final String address;

  /// what the connection gave to the keeper after its login
  final Uint8List key;

  /// Nobody waits for the connection any more, so it can end too.
  final bool gone;

  /// The TLS of the pool, null when it has none any more.
  final Ssl? ssl;

  /// The most time for it, from the first connect on.
  late final Duration limit = Duration(
    microseconds: min(settings.timeout, _most),
  );
  static const int _most = 15000000;

  /// A connection of its own to the same server. All work on it must be done in
  /// [limit].
  Future<SideConnection> connect() => SideConnection.open(this);
}

/// The connection can not go on. The engine ends it, and its requests fail with
/// [error].
final class Broken implements Exception {
  Broken(this.error);

  final Object error;
}
