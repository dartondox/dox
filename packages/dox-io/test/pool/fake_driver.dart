import 'dart:convert';
import 'dart:ffi' show NativePort;
import 'dart:isolate';

import 'package:dox_io/pool.dart';
import 'package:dox_io/tls.dart';

/// A driver of a server that is only in the tests.
final class FakeDriver extends PoolDriver {
  const FakeDriver();

  @override
  String get name => 'fake';

  @override
  String get variable => 'DOX_IOTEST';

  @override
  PoolSettings parse(String key) => FakeSettings.parse(key);

  @override
  void trust(TlsContext context, PoolSettings settings) {}

  /// Tells the port that the connection gave as its key.
  @override
  Future<void> stop(StopJob job) async =>
      KeeperPort.post(int.parse(utf8.decode(job.key)), job.address);

  @override
  Object error(String text) => FakeException(text);
}

final class FakeException implements Exception {
  FakeException(this.message);

  final String message;

  @override
  String toString() => message;
}

final class FakeSettings extends PoolSettings {
  FakeSettings(
    int port, {
    super.host = '127.0.0.1',
    super.max = 1,
    super.timeout = 5000000,
    super.maxAge = 0,
    super.idle = 0,
  }) : super(port: port);

  @override
  late final String key = '$host $port $max $timeout $maxAge $idle';

  static FakeSettings parse(String key) {
    List<String> parts = key.split(' ');
    List<int> n = parts.skip(1).map(int.parse).toList();
    return FakeSettings(
      n[0],
      host: parts[0],
      max: n[1],
      timeout: n[2],
      maxAge: n[3],
      idle: n[4],
    );
  }

  @override
  bool get usesTls => false;

  @override
  bool get checksTls => false;

  @override
  String connectError(Object why) => 'connect: $why';

  @override
  String tlsError(Object why) => 'TLS: $why';
}

/// `[port, name]`: for an isolate that looks for the keeper.
void findKeeper(List<Object> args) => (args[0] as SendPort).send(
  KeeperPort.find(const FakeDriver(), args[1] as String),
);

/// The native port of [port].
int numberOf(SendPort port) => port.nativePort;
