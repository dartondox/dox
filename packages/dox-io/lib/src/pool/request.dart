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

  /// of a transaction
  bool get isEnd => kind == isCommit || kind == isRollback;

  /// its SQL, for another isolate
  Uint8List get statement;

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

  /// where it runs or waits. Null while it waits in the queue of the pool.
  PoolConnection? conn;
  bool cancelled = false;

  /// Cancelled with no [PoolConnection.stop]: the listener of a stream in a
  /// transaction left. The stream ends at its next chunk, so a late cancel can
  /// not stop the next query of the transaction.
  bool quiet = false;

  /// The server must stop it now.
  bool get wantsCancel => cancelled && !quiet;

  /// The engine took it: it can be cancelled from now on.
  void enter();

  /// [soft]: the listener of the stream left, see [quiet].
  void cancel({bool soft = false}) {
    PoolConnection? conn = this.conn;
    if (conn != null) {
      conn.cancel(this, soft);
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
