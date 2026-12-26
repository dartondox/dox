import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show NativePort;
import 'dart:io' show File;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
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
  void trust(TlsContext context, PoolSettings settings) =>
      context.trust(File('test/tls/ca.pem').readAsBytesSync());

  /// Tells the port that the connection gave as its key.
  @override
  Future<void> stop(StopJob job) async =>
      KeeperPort.post(int.parse(utf8.decode(job.key)), job.address);

  @override
  Object error(String text) => FakeException(text);

  @override
  Object cancelled() => FakeException('cancelled');

  @override
  void check(PoolSettings settings) {}

  @override
  PoolConnection connection(Pool pool, int slot, int? born, int last) =>
      FakeConnection(pool, slot, born, last);

  @override
  PoolRequest relay(
    Asker asker,
    int kind,
    Uint8List statement,
    Uint8List? binary,
    Uint8List? tail,
  ) => FakeRequest(kind, utf8.decode(tail ?? statement), asker)..tail = tail;

  @override
  PoolRequest rollback() => FakeRequest(PoolRequest.isRollback, 'ROLLBACK');
}

final Engine engine = Engine(const FakeDriver());

/// Sends a line. The answer is the next line of the server.
base class FakeRequest extends PoolRequest {
  FakeRequest(super.kind, this.line, [this._asker]) {
    _done.future.ignore();
  }

  final String line;

  /// null: it is of this isolate
  final Asker? _asker;
  final Completer<Object?> _done = Completer<Object?>();
  String? answer;

  Future<Object?> get done => _done.future;

  @override
  Uint8List get statement => utf8.encode(line);

  @override
  void encode(List<Object?> values) => tail = utf8.encode(line);

  @override
  void refuse(Object error) {
    _asker?.answer(<Object?>[null, '$error']);
    _done.completeError(error);
  }

  @override
  void fail(Object error, [StackTrace? stack]) {
    refuse(error);
    engine.less();
  }

  @override
  void complete() {
    _asker?.answer(<Object?>[answer, null]);
    _done.complete(kind == PoolRequest.isBegin ? tx : answer);
    engine.less();
  }

  @override
  void answered(List<Object?> answer) {
    if (answer[1] case String error) return fail(FakeException(error));
    this.answer = answer[0] as String?;
    complete();
  }
}

/// [alone] false: it shares its connection, and can still be cancelled.
final class FakeStop extends FakeRequest with StopRequest {
  FakeStop(this.pool, String line, {this.alone = true})
    : super(PoolRequest.isQuery, line);

  @override
  Pool pool;

  @override
  final bool alone;

  @override
  void enter() {}
}

/// The server says a line first. Then it answers each line with one line.
final class FakeConnection extends PoolConnection {
  FakeConnection(super.pool, super.slot, super.born, super.last);

  int _uses = 0;

  @override
  void connected() => hasTls ? startTls() : secured();

  @override
  void asked() {}

  @override
  void secured() => state = PoolConnection.greeting;

  @override
  void greet(Uint8List b, ByteData d, int end) {
    int next = b.indexOf(10, at) + 1;
    if (next == 0 || next > end) return;
    tellKey(b.sublist(at, next - 1));
    at = next;
    opened();
  }

  @override
  void replies(Uint8List b, ByteData d, int end) {
    while (at < end) {
      int start = at;
      int next = b.indexOf(10, start) + 1;
      if (next == 0 || next > end) return;
      at = next;
      FakeRequest? request = head as FakeRequest?;
      if (request == null) engine.driver.badMessage();
      if (b[start] == 0) throw FormatException('a zero', null, start);
      pop(request);
      request.answer = '${utf8.decode(b.sublist(start, next - 1))} ${++_uses}';
      Object? error = request.error;
      if (error != null) {
        request.fail(error);
      } else if (request is FakeStop && request.cancelled) {
        request.fail(engine.driver.cancelled());
      } else {
        request.complete();
      }
      if (holds && head == null) proceed();
    }
  }

  @override
  int needOf(ByteData d, int rest) => rest + 1;

  @override
  void put(PoolRequest request, List<Object?> values) {
    if ((request as FakeRequest).line == 'bad') throw FakeException('bad');
    bytes(utf8.encode(request.line));
    bytes(const <int>[10]);
  }

  @override
  void stopping(StopRequest request) => sendCancel();

  int stops = 0;

  /// null: a stop works
  static String? badStop;

  @override
  Future<void> stop() async {
    stops++;
    String? bad = badStop;
    if (bad != null) throw FakeException(bad);
  }

  @override
  List<Object?> save(BytesBuilder fresh) => <Object?>[_uses];

  @override
  void restore(List<Object?> state) => _uses = state[0]! as int;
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
    this.min = 0,
    this.inactive = 0,
    this.maxAgeJitter = 0,
    this.keepAlive = 0,
    this.usesTls = false,
  }) : super(port: port);

  @override
  final int min;
  @override
  final int inactive;
  @override
  final int maxAgeJitter;

  /// 0: as [PoolSettings.tune] does it
  final int keepAlive;

  @override
  void tune(int fd) {
    if (keepAlive == 0) return super.tune(fd);
    Uint8List value = Uint8List(4);
    c.setOption(fd, c.solSocket, c.soKeepAlive, value..[0] = 1);
    c.setOption(fd, c.ipprotoTcp, c.tcpKeepIdle, value..[0] = keepAlive);
  }

  @override
  late final String key =
      '$host $port $max $timeout $maxAge $idle '
      '$min $inactive $maxAgeJitter $keepAlive ${usesTls ? 1 : 0}';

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
      min: n[5],
      inactive: n[6],
      maxAgeJitter: n[7],
      keepAlive: n[8],
      usesTls: n[9] == 1,
    );
  }

  @override
  final bool usesTls;

  @override
  bool get checksTls => usesTls;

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
