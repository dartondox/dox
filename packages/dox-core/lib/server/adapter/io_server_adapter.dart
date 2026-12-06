import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';

/// [ServerAdapter] of the `dart:io` `HttpServer` of the Dart SDK
/// (`BuiltInServer.ioHttpServer`), and of a `CustomServer` of any other
/// server with the `dart:io` API (not native, no `AdaptedServer`): only
/// the plain `dart:io` calls.
///
/// [bind] opens a `dart:io` server with the settings of `AppConfig` that
/// `dart:io` has: `tls`, `compress` and `idleTimeout`. `dart:io` has no
/// HTTP/2, so `http2` stops the start. Dox still checks `maxBodySize` and
/// `maxMultipartSize` when it reads a body. `maxConnections`,
/// `bodyTimeout`, `minBodyRate`, `minBodyRateGrace`, `compressLevel`,
/// `maxConcurrentStreams`, `tlsHandshakesPerTick` and `fileThreads` do
/// nothing.
///
/// What `dart:io` can not do, so Dox does not do it on such a server:
/// - `maxMessageSize` of a WebSocket: `dart:io` has no limit.
/// - `reloadCertificate()`: a running `dart:io` server keeps its
///   certificate. Restart the app.
/// - Files: Dart reads them and sends the bytes.
/// - Such a server of a `CustomServer` does not tell if it speaks HTTPS,
///   so Dox treats it as plain HTTP (`req.scheme()` is `http`, except through a trusted
///   proxy).
class IoServerAdapter extends ServerAdapter {
  const IoServerAdapter();

  /// the TLS files of each server that [bind] opened with TLS
  static final Expando<ServerTls> _tls = Expando<ServerTls>('tls');

  /// true for each port that [bind] opened with TLS in this isolate,
  /// false for one without. A new bind of the port sets it again.
  static final Map<int, bool> _ports = <int, bool>{};

  /// a context with the files of [tls]: a `TlsException` when a file is
  /// bad
  static SecurityContext _context(ServerTls tls) => SecurityContext()
    ..useCertificateChain(tls.certificatePath)
    ..usePrivateKey(tls.keyPath);

  @override
  void ensureAvailable() {}

  @override
  bool get needsReusePort => false;

  @override
  void checkTls(ServerTls tls) => _context(tls);

  @override
  Future<HttpServer> bind(
    int port,
    Object? address,
    ServerSettings settings,
  ) async {
    if (settings.http2) {
      /// before the port opens
      throw ArgumentError.value(
        true,
        'http2',
        'the dart:io server has no HTTP/2',
      );
    }
    Object host = address ?? InternetAddress.anyIPv4;
    ServerTls? tls = settings.tls;
    HttpServer server = tls == null
        ? await HttpServer.bind(host, port, shared: true)
        : await HttpServer.bindSecure(host, port, _context(tls), shared: true);
    server
      ..autoCompress = settings.compress
      ..idleTimeout = settings.idleTimeout;

    /// `X-XSS-Protection: 1; mode=block` (the default of dart:io) turns
    /// on an old browser filter that can make holes. OWASP says send 0.
    server.defaultResponseHeaders.set('X-XSS-Protection', '0');
    if (tls != null) _tls[server] = tls;
    _ports[server.port] = tls != null;
    return server;
  }

  @override
  ServerTls? tlsFiles(HttpServer server) => _tls[server];

  @override
  bool isTls(HttpServer server) => _tls[server] != null;

  @override
  Future<void> reloadCertificate(HttpServer server) async {
    if (_tls[server] == null) return;
    throw UnsupportedError(
      'reloadCertificate: a running dart:io server keeps its certificate. '
      'Restart the app.',
    );
  }

  /// the open WebSockets of this isolate: `dart:io` detaches them from
  /// the server, so a stop does not reach them
  static final Set<WebSocket> _sockets = <WebSocket>{};

  /// The `close()` of `dart:io` does not wait for the open requests: it
  /// waits here, until no connection has a request. WebSockets get 1001.
  // ponytail: polls every 20 ms, only on a stop. A server that never
  // reports 0 keeps it polling until the isolate exits after the stop.
  @override
  Future<void> closeGracefully(HttpServer server) async {
    await server.close();
    for (WebSocket ws in _sockets.toList()) {
      unawaited(ws.close(WebSocketStatus.goingAway));
    }
    while (_active(server) > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// the connections of [server] with an open request, 0 when the
  /// server does not tell
  static int _active(HttpServer server) {
    try {
      return server.connectionsInfo().active;
    } catch (_) {
      return 0;
    }
  }

  @override
  String path(HttpRequest req) => req.uri.path;

  @override
  String? plainQuery(HttpRequest req) => null;

  /// `https` or `http` for a port that [bind] opened in this isolate,
  /// from the local port of the connection. null for a request of
  /// another server (eg. a `CustomServer`).
  @override
  String? scheme(HttpRequest req) {
    // a subclass (eg. a CustomServer) binds its own servers
    if (_ports.isEmpty || runtimeType != IoServerAdapter) return null;
    int? port = req.connectionInfo?.localPort;
    bool? tls = port == null ? null : _ports[port];
    if (tls == null) return null;
    return tls ? 'https' : 'http';
  }

  @override
  Uint8List? heldBody(HttpRequest req) => null;

  @override
  Future<Uint8List>? readBody(HttpRequest req, int max) => null;

  @override
  bool fixedHeaders(HttpHeaders headers) => false;

  @override
  bool isWebSocketUpgrade(HttpRequest req) =>
      WebSocketTransformer.isUpgradeRequest(req);

  @override
  Future<WebSocket> upgradeWebSocket(
    HttpRequest req,
    String? protocol,
    int maxMessageSize,
  ) async {
    WebSocket ws = await WebSocketTransformer.upgrade(
      req,
      protocolSelector: protocol == null ? null : _Protocol(protocol).pick,
      compression: CompressionOptions.compressionOff,
    );
    _sockets.add(ws);
    unawaited(ws.done.whenComplete(() => _sockets.remove(ws)));
    return ws;
  }

  @override
  bool owns(HttpResponse res) => false;

  @override
  void takeBody(HttpResponse res) {}

  /// `dart:io` does not tell, but its `statusCode` setter throws a
  /// `StateError` once the head is out. Only the error path asks.
  @override
  bool headSent(HttpResponse res) {
    try {
      res.statusCode = res.statusCode;
      return false;
    } on StateError {
      return true;
    }
  }

  /// a closed `dart:io` response has sent its head too
  @override
  bool answerStarted(HttpResponse res) => headSent(res);

  @override
  void end(HttpResponse res) => res.close();

  @override
  FutureOr<ServerFile?> openFile(
    HttpRequest req,
    List<String> paths,
    String folder,
  ) => null;

  @override
  Future<void>? addFile(HttpResponse res, String path, int start, int length) =>
      null;
}

/// answers with the one subprotocol Dox picked
class _Protocol {
  const _Protocol(this.protocol);

  final String protocol;

  String pick(List<String> offered) => protocol;
}
