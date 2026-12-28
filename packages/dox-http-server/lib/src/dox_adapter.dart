import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';

import 'file.dart';
import 'grpc_stream.dart';
import 'headers.dart';
import 'request.dart';
import 'response.dart';
import 'server.dart';
import 'tls.dart';
import 'websocket.dart';

/// The [ServerAdapter] of dox_http_server, for Dox:
/// `Dox().startServer(server: DoxHttpServer.binder)`. Dox opens each port
/// with [bind] and the settings of `AppConfig`.
final class DoxServerAdapter extends ServerAdapter {
  const DoxServerAdapter();

  /// [tls] for the server
  static DoxTlsOptions _tls(ServerTls tls) =>
      DoxTlsOptions(certificatePath: tls.certificatePath, keyPath: tls.keyPath);

  /// pure Dart: it runs where Dart runs
  @override
  void ensureAvailable() {}

  @override
  bool get needsReusePort => false;

  @override
  void checkTls(ServerTls tls) => _tls(tls).check();

  @override
  Future<HttpServer> bind(
    int port,
    Object? address,
    ServerSettings settings,
  ) async {
    int streams = settings.maxConcurrentStreams;
    if (settings.http2 && (streams < 1 || streams > 0x7fffffff)) {
      /// before the port opens, like the native server
      throw ArgumentError.value(
        streams,
        'maxConcurrentStreams',
        'must be 1 to 2^31 - 1',
      );
    }
    if (settings.tlsHandshakesPerTick < 1) {
      throw ArgumentError.value(
        settings.tlsHandshakesPerTick,
        'tlsHandshakesPerTick',
        'must be 1 or more',
      );
    }
    ServerTls? tls = settings.tls;
    DoxHttpServer server = await DoxHttpServer.bind(
      port,
      address: address,
      maxBodySize: settings.maxBodySize,
      maxMultipartSize: settings.maxMultipartSize,
      bodyTimeout: settings.bodyTimeout,
      idleTimeout: settings.idleTimeout,
      maxConnections: settings.maxConnections,
      minBodyRate: settings.minBodyRate,
      minBodyRateGrace: settings.minBodyRateGrace,
      tls: tls == null ? null : _tls(tls),
    );
    server.autoCompress = settings.compress;
    server.compressLevel = settings.compressLevel;
    server.http2 = settings.http2;
    server.maxConcurrentStreams = settings.maxConcurrentStreams;
    server.tlsHandshakesPerTick = settings.tlsHandshakesPerTick;

    /// `X-XSS-Protection: 1; mode=block` (the default of dart:io) turns
    /// on an old browser filter that can make holes. OWASP says send 0.
    server.defaultResponseHeaders.set('X-XSS-Protection', '0');
    return server;
  }

  @override
  ServerTls? tlsFiles(HttpServer server) {
    if (server is! DoxHttpServer) return null;
    DoxTlsOptions? tls = server.tls;
    return tls == null
        ? null
        : ServerTls(certificatePath: tls.certificatePath, keyPath: tls.keyPath);
  }

  @override
  bool isTls(HttpServer server) =>
      server is DoxHttpServer && server.tls != null;

  @override
  Future<void> reloadCertificate(HttpServer server) async {
    if (server is DoxHttpServer) await server.reloadCertificate();
  }

  @override
  String path(HttpRequest req) =>
      req is DoxHttpRequest ? req.path : req.uri.path;

  @override
  String? plainQuery(HttpRequest req) =>
      req is DoxHttpRequest ? req.plainQuery() : null;

  @override
  String? scheme(HttpRequest req) => req is DoxHttpRequest
      ? (req.connection.server.tls == null ? 'http' : 'https')
      : null;

  /// also after the connection closed, when `connectionInfo` is null
  @override
  InternetAddress? remoteAddress(HttpRequest req) => req is DoxHttpRequest
      ? req.connection.remoteAddress
      : super.remoteAddress(req);

  @override
  Uint8List? heldBody(HttpRequest req) =>
      req is DoxHttpRequest ? req.fullBody : null;

  /// a held body over [max] gives null: Dox reads the stream and
  /// answers 413
  @override
  Future<Uint8List>? readBody(HttpRequest req, int max) {
    Uint8List? held = heldBody(req);
    if (held == null || held.length > max) return null;
    return Future<Uint8List>.value(held);
  }

  @override
  bool fixedHeaders(HttpHeaders headers) => headers is DoxHttpHeaders;

  @override
  bool isWebSocketUpgrade(HttpRequest req) => req is DoxHttpRequest
      ? DoxWebSocket.isUpgradeRequest(req)
      : WebSocketTransformer.isUpgradeRequest(req);

  @override
  Future<WebSocket> upgradeWebSocket(
    HttpRequest req,
    String? protocol,
    int maxMessageSize,
  ) {
    if (req is DoxHttpRequest) {
      return DoxWebSocket.upgrade(
        req,
        protocol: protocol,
        maxMessageSize: maxMessageSize,
      );
    }

    /// a request of a plain `dart:io` server
    return WebSocketTransformer.upgrade(
      req,
      protocolSelector: protocol == null ? null : (List<String> _) => protocol,
      compression: CompressionOptions.compressionOff,
    );
  }

  @override
  bool owns(HttpResponse res) => res is DoxHttpResponse;

  @override
  void takeBody(HttpResponse res) => (res as DoxHttpResponse).takeBody();

  @override
  bool headSent(HttpResponse res) => res is DoxHttpResponse && res.headSent;

  @override
  bool answerStarted(HttpResponse res) =>
      res is! DoxHttpResponse || res.headSent || res.isClosed;

  @override
  void end(HttpResponse res) {
    if (res is DoxHttpResponse) {
      res.end();
    } else {
      res.close();
    }
  }

  @override
  FutureOr<ServerFile?> openFile(
    HttpRequest req,
    List<String> paths,
    String folder,
  ) {
    DoxFile? file = DoxFile.openCached(paths);
    return file == null ? null : _DoxServerFile(file);
  }

  @override
  GrpcStream? grpcStream(HttpRequest req) =>
      req is DoxHttpRequest ? DoxGrpcStream(req) : null;

  @override
  Future<void> clientLeft(HttpRequest req) =>
      req is DoxHttpRequest ? req.response.clientLeft : super.clientLeft(req);

  @override
  Object? stateOf(HttpRequest req) =>
      req is DoxHttpRequest ? req.doxState : super.stateOf(req);

  @override
  void setStateOf(HttpRequest req, Object state) {
    if (req is DoxHttpRequest) {
      req.doxState = state;
    } else {
      super.setStateOf(req, state);
    }
  }

  @override
  HttpHeaders? trailers(HttpResponse res) =>
      res is DoxHttpResponse ? res.trailers : null;

  /// sendfile needs a file that [openFile] opened
  @override
  Future<void>? addFile(HttpResponse res, String path, int start, int length) =>
      null;
}

/// a file for sendfile
final class _DoxServerFile extends ServerFile {
  _DoxServerFile(this.file);

  final DoxFile file;

  @override
  String get path => file.path;
  @override
  int get length => file.length;
  @override
  DateTime get modified => file.modified;
  @override
  void close() => file.close();
  @override
  Future<void> send(HttpResponse res, int start, int length) =>
      (res as DoxHttpResponse).addOpened(file, start: start, length: length);
}
