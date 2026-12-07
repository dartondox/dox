import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/exchange.dart';
import 'package:dox_http_server/src/headers.dart';
import 'package:dox_http_server/src/response.dart';
import 'package:dox_http_server/src/server.dart';
import 'package:dox_http_server/src/target.dart';

/// The uri of [req] for an error the server makes, or null: never a throw
/// (the server runs it outside the handler's zone).
Uri? uriOf(DoxHttpRequest? req) {
  if (req == null) return null;
  try {
    return req.uri;
  } on Object {
    return null;
  }
}

/// [HttpRequest] of the epoll server.
///
/// A body of up to 1 MiB (HTTP/2: 64 KiB) is read before the handler
/// runs, so the stream gives it at once. A bigger body (or one with
/// `Expect: 100-continue`) comes in parts while the handler runs
/// ([isStreamed]). While the listener is paused (or there is none
/// yet), at most 1 MiB waits: then the server stops reading the socket.
/// When the body fails (over the size limit, the body timeout, the
/// client goes away, or the answer ended before the body), the stream
/// ends with an [HttpException].
class DoxHttpRequest extends Stream<Uint8List> implements HttpRequest {
  DoxHttpRequest(
    this.connection,
    this.method,
    this._target,
    this.headers,
    this.protocolVersion, {
    this.expectsContinue = false,
    int plain = _unknown,
    // a private field: a named parameter can not be an initializing formal
    // ignore: prefer_initializing_formals
  }) : _plain = plain;

  static const int _unknown = -2;

  /// a [plainScan] of the target by the parser, or [_unknown]
  int _plain;

  int get _plainOf {
    if (_plain == _unknown) {
      int end = plainPathEnd(_target);
      _plain = end < 0 || plainQueryOf(_target) == null
          ? end
          : end | plainQueryBit;
    }
    return _plain;
  }

  final Exchange connection;

  @override
  final String method;

  final String _target;

  @override
  final DoxHttpHeaders headers;

  @override
  final String protocolVersion;

  /// the client sent `Expect: 100-continue` and waits for it
  final bool expectsContinue;

  /// For the server: the whole body, or null when it streams. Set before
  /// the handler runs.
  Uint8List? fullBody;

  /// what Dox keeps for this request (ServerAdapter.stateOf)
  Object? doxState;

  /// true when the body comes in parts while the handler runs
  bool get isStreamed => fullBody == null;

  @override
  late final Uri uri = targetUri(_target);

  /// The path, with no query. The same as `uri.path`, but a plain target
  /// makes no [Uri].
  late final String path = _plainPath();

  String _plainPath() {
    int plain = _plainOf;
    if (plain < 0) return uri.path;
    int end = plain & ~plainQueryBit;
    return end == _target.length ? _target : _target.substring(0, end);
  }

  /// The query text as it came, when it is the same as `uri.query`. Else
  /// null: read [uri].
  String? plainQuery() {
    int plain = _plainOf;
    if (plain < 0 || plain & plainQueryBit == 0) return null;
    int end = plain & ~plainQueryBit;
    return end == _target.length ? '' : _target.substring(end + 1);
  }

  @override
  Uri get requestedUri {
    // the parser let through only targets that read here with no throw
    // (Connection.targetOk), and a checked host
    DoxHttpServer server = connection.server;
    // the scheme of the connection, not of the client's words: an
    // `https://` target on a plain port (or `:scheme https` on h2c)
    String scheme = server.tls == null ? 'http' : 'https';
    if (_target.isNotEmpty && _target.codeUnitAt(0) != 0x2f && _target != '*') {
      // the absolute form
      return uri.scheme == scheme ? uri : uri.replace(scheme: scheme);
    }
    // x-forwarded-* are not read (a client could set them), unlike dart:io
    String? host = headers.value(HttpHeaders.hostHeader);
    // no Host: the server address; an empty Host stays an empty authority
    if (host == null) {
      String ip = server.address.host;
      host = ip.contains(':') ? '[$ip]:${server.port}' : '$ip:${server.port}';
    }
    // `OPTIONS *` asks about the server: no path
    return Uri.parse(
      _target == '*' ? '$scheme://$host' : '$scheme://$host$_target',
    );
  }

  DoxHttpResponse? _response;

  @override
  DoxHttpResponse get response => _response ??= DoxHttpResponse(this);

  @override
  int get contentLength =>
      headers.chunkedTransferEncoding ? -1 : headers.contentLength;

  @override
  late final List<Cookie> cookies = _cookies();

  List<Cookie> _cookies() {
    List<Cookie> out = <Cookie>[];
    for (String header in headers[HttpHeaders.cookieHeader] ?? <String>[]) {
      for (String part in header.split(';')) {
        int eq = part.indexOf('=');
        if (eq <= 0) continue;
        try {
          out.add(
            Cookie(part.substring(0, eq).trim(), part.substring(eq + 1).trim()),
          );
        } on FormatException {
          // skip a cookie with bad characters
        }
      }
    }
    return out;
  }

  @override
  bool get persistentConnection => headers.persistentConnection;

  @override
  X509Certificate? get certificate => null;

  @override
  HttpSession get session =>
      throw UnsupportedError('dox_http_server has no HttpSession');

  @override
  /// null once the connection is closed, like dart:io
  HttpConnectionInfo? get connectionInfo =>
      connection.socketClosed ? null : connection;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    Uint8List? body = fullBody;
    Stream<Uint8List> stream = body == null
        ? _parts.stream
        : body.isEmpty
        ? Stream<Uint8List>.empty()
        : Stream<Uint8List>.value(body);
    return stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  // ---- a body in parts ----

  /// bytes the listener did not take yet
  /// (each part goes on as it came: joining them made big buffers, each
  /// a large object with fresh pages)
  ListQueue<Uint8List>? _waitingParts;
  ListQueue<Uint8List> get _waiting => _waitingParts ??= ListQueue<Uint8List>();
  int _waitingBytes = 0;

  /// at most this many bytes wait for a paused listener
  static const int window = 1024 * 1024;

  late final StreamController<Uint8List> _parts = StreamController<Uint8List>(
    sync: true,
    onListen: _listened,
    onResume: _drainSoon,
    onCancel: _cancelled,
  );

  bool _ended = false;
  bool _dropping = false;
  bool _drainQueued = false;

  /// true once the whole body came (or it failed)
  bool get bodyEnded => _ended;

  /// body bytes the listener did not take yet
  int get waitingBytes => _waitingBytes;

  /// true when the server should read more body bytes now
  bool get wantsBody => _dropping || _waitingBytes < window;

  void _listened() {
    if (expectsContinue) connection.sendContinue();
    _drainSoon();
  }

  /// For the server: a part of the body came.
  void bodyPart(Uint8List part) {
    // dropped: the server still gives the window back (HTTP/2)
    if (_dropping) return connection.bodyTaken();
    _waiting.add(part);
    _waitingBytes += part.length;
    _drainSoon();
  }

  /// For the server: the body ended. With an [error], the parts that wait
  /// are dropped and the stream ends with it.
  void bodyEnd([HttpException? error]) {
    if (_ended) return;
    _ended = true;
    if (error == null) return _drainSoon();
    _waitingParts?.clear();
    _waitingBytes = 0;
    if (_dropping) return;
    _dropping = true;
    _parts.addError(error);
    unawaited(_parts.close());
  }

  void _drainSoon() {
    if (_drainQueued) return;
    _drainQueued = true;
    scheduleMicrotask(_drain);
  }

  void _drain() {
    _drainQueued = false;
    StreamController<Uint8List> parts = _parts;
    if (parts.isClosed) return;
    // a sync controller: the listener may pause (or cancel) in add
    ListQueue<Uint8List>? waiting = _waitingParts;
    while (waiting != null &&
        waiting.isNotEmpty &&
        parts.hasListener &&
        !parts.isPaused &&
        !parts.isClosed) {
      Uint8List part = waiting.removeFirst();
      _waitingBytes -= part.length;
      parts.add(part);
    }
    if (_ended && (waiting == null || waiting.isEmpty)) {
      // the last parts were taken: the server stops counting them
      connection.bodyTaken();
      unawaited(parts.close());
    } else {
      connection.bodyTaken();
    }
  }

  /// the listener cancelled: drop what waits and all later parts
  void _cancelled() {
    _dropping = true;
    _waitingParts?.clear();
    _waitingBytes = 0;
    connection.bodyTaken();
  }
}
