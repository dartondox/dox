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
  /// Another [variable] has a keeper of its own.
  const FakeDriver([this.variable = 'DOX_IOTEST']);

  @override
  String get name => 'fake';

  @override
  final String variable;

  @override
  PoolSettings parse(String key) => FakeSettings.parse(key);

  @override
  void trust(TlsContext context, PoolSettings settings) =>
      context.trust(File('test/tls/ca.pem').readAsBytesSync());

  /// With a number as the key: tells that port. Else the server gets a line on
  /// a connection of its own, and says if it can.
  @override
  Future<Stopped> stop(StopJob job) async {
    String key = utf8.decode(job.key);
    int? port = int.tryParse(key);
    if (port != null && port > 0) {
      KeeperPort.post(port, job.address);
      return Stopped.maybe;
    }
    SideConnection side = await job.connect();
    try {
      if (job.settings.usesTls) {
        // as when the server must say first that it has TLS
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await side.secure();
      }
      await side.send(utf8.encode('stop $key ${job.gone}\n'));
      // the greeting and the answer
      int lines = 0;
      bool isYes = false;
      while (lines < 2) {
        String part = utf8.decode(await side.receive());
        // a driver with a bug: it does not keep to the limit
        if (part.contains('hang')) await Completer<void>().future;
        lines += '\n'.allMatches(part).length;
        isYes = isYes || part.contains('yes');
      }
      return isYes ? Stopped.surely : Stopped.never;
    } finally {
      side.close();
    }
  }

  @override
  Uint8List get goodbye => utf8.encode('bye\n');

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
    List<Object?> extra,
  ) {
    String line = utf8.decode(tail ?? statement);
    FakeRequest request = extra.isEmpty
        ? FakeRequest(kind, line, asker)
        : FakeStop(null, line, asker: asker);
    return request..tail = tail;
  }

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
  bool get changesSchema => line == 'never';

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
  FakeStop(
    Pool? pool,
    String line, {
    this.alone = true,
    this.isEager = false,
    this.byKeeper = false,
    Asker? asker,
  }) : super(PoolRequest.isQuery, line, asker) {
    if (pool != null) this.pool = pool;
  }

  @override
  late Pool pool;

  /// the lines `part N` before the answer. The next one comes after [more].
  final List<String> parts = <String>[];

  @override
  List<Object?> get extra => const <Object?>[true];

  @override
  void part(List<Object?> part) {
    parts.add(part[0]! as String);
    if (isEager) more();
    _asker?.part(part);
  }

  @override
  final bool alone;

  /// It wants the next part at once.
  final bool isEager;

  /// The keeper stops it, one time.
  final bool byKeeper;

  @override
  bool get wantsCancel {
    if (FakeConnection.isBroken) throw FakeException('broken');
    return super.wantsCancel && FakeConnection.stopWorked == null;
  }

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
      String line = utf8.decode(b.sublist(start, next - 1));
      if (request is FakeStop && line.startsWith('part ')) {
        if (request.cancelled) continue;
        pause();
        request.part(<Object?>[line]);
        return;
      }
      pop(request);
      request.answer = '$line ${++_uses}';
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
  int needOf(ByteData d, int rest) => need == null ? 2 * rest + 1 : need!(rest);

  static int Function(int rest)? need;

  @override
  void put(PoolRequest request, List<Object?> values) {
    if ((request as FakeRequest).line == 'bad') throw FakeException('bad');
    bytes(utf8.encode(request.line));
    bytes(const <int>[10]);
  }

  @override
  void stopping(StopRequest request) {
    resume();
    if (request.wantsCancel) sendCancel();
  }

  @override
  void more(StopRequest request) => resume();

  /// what the keeper answered
  static bool? stopWorked;

  int stops = 0;

  /// null: a stop works
  static String? badStop;

  /// The driver throws after a stop that worked.
  static bool breaks = false;
  static bool isBroken = false;

  @override
  Future<void> stop() async {
    stops++;
    isBroken = breaks;
    String? bad = badStop;
    // from work that is not in the zone of the app, like a real one
    if (bad != null) await Zone.root.run(() async => throw FakeException(bad));
    if (head is FakeStop && (head! as FakeStop).byKeeper) {
      stopWorked = await stopByKeeper();
    }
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
