part of 'engine.dart';

/// One request, from the call of the app to its answer.
///
/// Each one ends one time: with [refuse], [fail] or [complete]. The engine
/// counts the ones that it took, so [fail] and [complete] must call
/// [Engine.less]. [refuse] must not: it was not counted.
abstract base class PoolRequest {
  PoolRequest(this.kind);

  static const int isQuery = 0;
  static const int isBegin = 1;
  static const int isCommit = 2;
  static const int isRollback = 3;

  final int kind;

  /// when it came
  int at = 0;

  /// the next request on the same connection
  PoolRequest? next;

  /// Its values as the server wants them: for a request that waits, or that
  /// goes to another isolate. See [encode].
  Uint8List? tail;

  /// What the driver must know of the types of its values, in bytes. It goes to
  /// another isolate with [tail].
  Uint8List? binary;

  /// a begin: the id of its transaction
  int tx = 0;

  /// It fails with this one when its answer is complete.
  Object? error;
  StackTrace? stack;

  /// It can change a table: the prepared statements of before are old then. Only
  /// asked when its connection ends before its answer.
  bool get changesSchema;

  /// of a transaction
  bool get isEnd => kind == isCommit || kind == isRollback;

  /// its SQL, for another isolate
  Uint8List get statement;

  /// What else [PoolDriver.relay] must know, eg. that it is a stream. For what
  /// can go there, see [Asker.answer].
  List<Object?> get extra => const <Object?>[];

  /// Sets [tail]: the request waits, and the app can change its [values] until
  /// it is sent. A bad value throws.
  void encode(List<Object?> values);

  /// Fails it before it was counted.
  void refuse(Object error);

  void fail(Object error, [StackTrace? stack]);

  void complete();

  /// Another isolate ran it: [answer] is what its [PoolDriver.relay] gave to
  /// [Asker.answer]. It must end the request.
  void answered(List<Object?> answer);
}

/// A request that the app can cancel.
///
/// A mixin, so the other requests of a driver can stay one class: their fields
/// are read for each row.
base mixin StopRequest on PoolRequest {
  /// Where it was asked for. The engine can set another object of the same pool.
  abstract Pool pool;

  /// It has its connection for itself: it waits for the end of the requests
  /// before it, and the ones after it wait for its end.
  bool get alone;

  /// Where it runs or waits. Null while it waits in the queue of the pool, and
  /// when another isolate runs it.
  PoolConnection? conn;

  /// its number in [_Peers], 0 when it runs in this isolate
  int _asked = 0;
  bool cancelled = false;

  /// Cancelled with no [PoolConnection.stop]: the listener of a stream in a
  /// transaction left. The stream ends at its next chunk, so a late cancel can
  /// not stop the next query of the transaction.
  bool quiet = false;

  /// The server must stop it now.
  bool get wantsCancel => cancelled && !quiet;

  /// The engine took it: it can be cancelled from now on.
  void enter();

  /// The listener of a stream is ready for the next part, see
  /// [PoolConnection.more].
  void more() {
    // the time counts again from here
    at = Timeline.now;
    PoolConnection? conn = this.conn;
    if (conn != null) {
      conn.more(this);
    } else if (_asked != 0) {
      pool.engine._peers.more(this);
    }
  }

  /// Another isolate runs this stream: what its [PoolDriver.relay] gave to
  /// [Asker.part].
  void part(List<Object?> part) {}

  /// [soft]: the listener of the stream left, or the isolate that asked ended,
  /// see [quiet].
  void cancel({bool soft = false}) {
    PoolConnection? conn = this.conn;
    if (conn != null) {
      conn.cancel(this, soft);
    } else if (_asked != 0) {
      pool.engine._peers.cancel(this, soft);
    } else if (pool.queue.remove(this)) {
      fail(pool.engine.driver.cancelled());
      pool.settle();
      // it can be the last one: the next free slot is for others
      if (pool.tight) pool.release();
    }
  }
}

/// It can not share a connection.
bool _isAlone(PoolRequest request) => request is StopRequest && request.alone;
