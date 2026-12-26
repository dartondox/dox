/// What a database driver tells the pools of this package.
library;

import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/pool/engine.dart';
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
  /// [PoolRequest.kind], [PoolRequest.statement], [PoolRequest.binary] and
  /// [PoolRequest.tail]. At its end it calls [Asker.answer] one time, also when
  /// it is refused.
  PoolRequest relay(
    Asker asker,
    int kind,
    Uint8List statement,
    Uint8List? binary,
    Uint8List? tail,
  );

  /// A [PoolRequest.isRollback] that nobody waits for.
  PoolRequest rollback();

  /// In the keeper: what the connections of a pool trust. Runs once for a pool,
  /// before its first connection with TLS. A `TlsException` fails the request.
  void trust(TlsContext context, PoolSettings settings);

  /// In the keeper: the link of a connection is gone, but the server still
  /// works on its last command. Stops that. Done when the server got it, or
  /// when that is not possible: the keeper asks again while the connection is
  /// open. It must have an end, and not throw.
  Future<void> stop(StopJob job);

  /// The error of the driver with [text].
  Object error(String text);

  /// The error of a request that the app cancelled.
  Object cancelled();

  /// An answer has a value that can not be read. The connection goes on.
  Object unreadable(Object why) =>
      error('$name: can not read the result: $why');

  /// A `send` or a `recv` failed with the number [error] of the OS.
  Object talkError(int error) =>
      this.error('error communicating with the server: ${c.errorText(error)}');

  /// The server sent something that is no message, or not one for now.
  Never badMessage() =>
      throw Broken(error('$name: bad message from the server'));
}

/// What [PoolDriver.stop] knows of the connection.
final class StopJob {
  StopJob(this.settings, this.address, this.key);

  final PoolSettings settings;

  /// An IP address, or the path of a Unix socket: the server of a host with
  /// many addresses.
  final String address;

  /// what the connection gave to the keeper after its login
  final Uint8List key;
}

/// The connection can not go on. The engine ends it, and its requests fail with
/// [error].
final class Broken implements Exception {
  Broken(this.error);

  final Object error;
}
