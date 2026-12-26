part of 'engine.dart';

/// The requests of this isolate for transactions of other isolates.
///
/// The id of a transaction has the tag of its isolate. The keeper gives the
/// port for a tag once, and then the requests go straight to that isolate. It
/// sends the messages of the server back as they are, see [PoolDriver.relay],
/// and this isolate reads them. So a value that can not go to another isolate
/// group (eg. a `DateTime`) never has to.
final class _Peers {
  _Peers(this._engine);

  final Engine _engine;

  /// by tag
  final Map<int, _Peer> _peers = <int, _Peer>{};

  /// the requests with no answer
  final Map<int, _Asked> _open = <int, _Asked>{};
  int _lastKey = 0;

  /// The streams, and the queries that can be cancelled, that this isolate runs
  /// for others: by the tag of the other one and its number for the request.
  final Map<(int, int), StopRequest> _relayed = <(int, int), StopRequest>{};

  /// [request] has its [PoolRequest.tail], or needs none. Throws when there is no
  /// keeper.
  void send(PoolRequest request, int transaction, Pool pool) {
    int tag = transaction >> 32;
    _Peer? peer = _peers[tag];
    if (peer == null) {
      _engine._link.post(Say.find, <Object>[tag]);
      peer = _peers[tag] = _Peer();
    }
    int key = ++_lastKey;
    _open[key] = _Asked(request, tag, pool);
    if (request is StopRequest) request._asked = key;
    _post(peer, <Object?>[
      Say.run,
      _engine._link.port,
      _engine.tag,
      key,
      transaction,
      request.kind,
      request.statement,
      request.binary,
      request.tail,
      request.extra,
    ]);
  }

  static void _post(_Peer peer, List<Object?> message) {
    SendPort? port = peer.port;
    port == null ? peer.waiting.add(message) : port.send(message);
  }

  /// A message to the isolate that runs [request], while it does.
  void _tell(StopRequest request, int kind, [bool? soft]) {
    int key = request._asked;
    _Peer? peer = _peers[_open[key]?.tag];
    if (peer == null) return;
    _post(peer, <Object?>[kind, _engine.tag, key, ?soft]);
  }

  void more(StopRequest request) => _tell(request, Say.more);

  /// The other isolate then ends it.
  void cancel(StopRequest request, bool soft) {
    if (request.cancelled) return;
    request.cancelled = true;
    _tell(request, Say.cancel, soft);
  }

  void part(int key, List<Object?> part) {
    PoolRequest? request = _open[key]?.request;
    if (request is! StopRequest) return;
    // as for the answer of a query, the time counts again from here
    request
      ..at = _engine.now
      ..part(part);
  }

  /// What this isolate runs for the isolate [tag] under its number [key].
  StopRequest? relayed(int tag, int key) => _relayed[(tag, key)];

  /// The isolate of [tag] has [port].
  void found(int tag, SendPort port) {
    _Peer? peer = _peers[tag];
    if (peer == null) return;
    peer.port = port;
    peer.waiting.forEach(port.send);
    peer.waiting.clear();
  }

  /// There is no isolate with [tag], or it ended. The keeper ended its
  /// connections: the server rolls its transactions back, after the statement
  /// that runs there. Or an isolate that asked this one ended: nobody reads its
  /// streams any more. A soft cancel: a stop in a transaction can end all of it,
  /// and it is of this isolate.
  void left(int tag) {
    for (MapEntry<(int, int), StopRequest> e in _relayed.entries.toList()) {
      if (e.key.$1 == tag) e.value.cancel(soft: true);
    }
    _peers.remove(tag);
    for (int key in _open.keys.toList()) {
      if (_open[key]?.tag != tag) continue;
      _open.remove(key)?.request.fail(_engine.closedTx());
    }
  }

  /// The answer to request [key].
  void done(int key, List<Object?> answer) =>
      // null: it was over its time
      _open.remove(key)?.request.answered(answer);

  /// Fails what is over its time: the other isolate can be busy with Dart code.
  /// Gives the next time.
  int expire(int now) {
    int next = Engine._never;
    for (int key in _open.keys.toList()) {
      _Asked? asked = _open[key];
      if (asked == null) continue;
      int at = asked.request.at + asked.pool.timeout;
      if (now < at) {
        next = min(next, at);
      } else {
        PoolRequest request = asked.request;
        if (request is StopRequest) cancel(request, false);
        _open.remove(key);
        request.fail(asked.pool.timedOut());
      }
    }
    return next;
  }

  /// Another isolate has a request for a transaction of this one.
  void run(Asker asker, PoolRequest request, int transaction) {
    PoolConnection? conn = _engine._txs[transaction];
    if (conn == null) return request.refuse(_engine.closedTx());
    if (request is StopRequest) {
      request.pool = conn.pool;
      _relayed[(asker._tag, asker._key)] = request;
    }
    if (request.kind != PoolRequest.isQuery) {
      return _engine.end(request, transaction);
    }
    _engine._count(request, conn.pool);
    conn.add(request);
  }
}

/// Another isolate with transactions that this one uses.
final class _Peer {
  /// null: the keeper did not answer yet
  SendPort? port;

  /// the messages for it until then, in their order
  final List<List<Object?>> waiting = <List<Object?>>[];
}

final class _Asked {
  _Asked(this.request, this.tag, this.pool);

  final PoolRequest request;
  final int tag;

  /// for the timeout
  final Pool pool;
}

/// Where the answer to a request of another isolate goes, see
/// [PoolDriver.relay].
final class Asker {
  Asker._(this._peers, this._to, this._tag, this._key);

  final _Peers _peers;
  final SendPort _to;
  final int _tag;
  final int _key;

  /// Sends [answer] to [PoolRequest.answered] of the request there. Only ints,
  /// bools, strings, `Uint8List` and lists of them can go to each isolate.
  void answer(List<Object?> answer) {
    _peers._relayed.remove((_tag, _key));
    _to.send(<Object?>[Say.done, _key, answer]);
  }

  /// Sends [part] of a stream to [StopRequest.part] of the request there.
  void part(List<Object?> part) => _to.send(<Object?>[Say.part, _key, part]);
}
