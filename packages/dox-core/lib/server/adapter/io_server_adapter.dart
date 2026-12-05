import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/open_file.dart';
import 'package:dox_core/server/adapter/server_adapter.dart';

/// [ServerAdapter] of any other server with the `dart:io` `HttpServer`
/// API (`dart:io` itself, or the server of a `ServerBinder`): only the
/// plain `dart:io` calls.
///
/// What `dart:io` can not do, so Dox does not do it on such a server:
/// - `maxMessageSize` of a WebSocket: `dart:io` has no limit.
/// - TLS: the server does not tell if it speaks HTTPS, so Dox treats it
///   as plain HTTP (`req.scheme()` is `http`, except through a trusted
///   proxy). `reloadCertificate()` finds no TLS port.
/// - Files: Dart reads them and sends the bytes.
class IoServerAdapter extends ServerAdapter {
  const IoServerAdapter();

  static Never _bound() => throw UnsupportedError(
    'the binder of Dox().startServer(server:) opens this server',
  );

  @override
  void ensureAvailable() {}

  @override
  bool get needsReusePort => false;

  @override
  void checkTls(TlsOptions tls) => _bound();

  @override
  Future<HttpServer> bind(
    int port,
    Object? address,
    bool http2,
    TlsOptions? tls,
    AppConfig config,
  ) => _bound();

  @override
  (String, String)? tlsFiles(HttpServer server) => null;

  @override
  bool isTls(HttpServer server) => false;

  @override
  Future<void> reloadCertificate(HttpServer server) async {}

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

  @override
  String? scheme(HttpRequest req) => null;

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
  FutureOr<OpenFile?> openFile(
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
