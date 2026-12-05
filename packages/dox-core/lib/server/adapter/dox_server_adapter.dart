import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/open_file.dart';
import 'package:dox_core/server/adapter/server_adapter.dart';
import 'package:dox_http_server/dox_http_server.dart';

/// [ServerAdapter] of dox_http_server: pure Dart, HTTP/1.1 and HTTP/2,
/// TLS through BoringSSL
class DoxServerAdapter extends ServerAdapter {
  const DoxServerAdapter();

  /// [tls] for the pure Dart server
  static DoxTlsOptions _tls(TlsOptions tls) =>
      DoxTlsOptions(certificatePath: tls.certificatePath, keyPath: tls.keyPath);

  /// pure Dart: it runs where Dart runs
  @override
  void ensureAvailable() {}

  @override
  bool get needsReusePort => false;

  @override
  void checkTls(TlsOptions tls) => _tls(tls).check();

  @override
  Future<HttpServer> bind(
    int port,
    Object? address,
    bool http2,
    TlsOptions? tls,
    AppConfig config,
  ) async {
    int streams = config.maxConcurrentStreams;
    if (http2 && (streams < 1 || streams > 0x7fffffff)) {
      /// before the port opens, like the native server
      throw ArgumentError.value(
        streams,
        'maxConcurrentStreams',
        'must be 1 to 2^31 - 1',
      );
    }
    if (config.tlsHandshakesPerTick < 1) {
      throw ArgumentError.value(
        config.tlsHandshakesPerTick,
        'tlsHandshakesPerTick',
        'must be 1 or more',
      );
    }
    DoxHttpServer server = await DoxHttpServer.bind(
      port,
      address: address,
      maxBodySize: config.maxBodySize,
      maxMultipartSize: config.maxMultipartSize,
      bodyTimeout: config.bodyTimeout,
      idleTimeout: config.idleTimeout,
      maxConnections: config.maxConnections,
      tls: tls == null ? null : _tls(tls),
    );
    server.autoCompress = config.compress;
    server.compressLevel = config.compressLevel;
    server.http2 = http2;
    server.maxConcurrentStreams = config.maxConcurrentStreams;
    server.tlsHandshakesPerTick = config.tlsHandshakesPerTick;
    server.defaultResponseHeaders.set('X-XSS-Protection', '0');
    return server;
  }

  @override
  (String, String)? tlsFiles(HttpServer server) {
    if (server is! DoxHttpServer) return null;
    DoxTlsOptions? tls = server.tls;
    return tls == null ? null : (tls.certificatePath, tls.keyPath);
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

  @override
  Uint8List? heldBody(HttpRequest req) =>
      req is DoxHttpRequest ? req.fullBody : null;

  @override
  Future<Uint8List>? readBody(HttpRequest req, int max) {
    Uint8List? held = heldBody(req);
    if (held == null) return null;
    if (held.length > max) throw PayloadTooLargeException();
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
  FutureOr<OpenFile?> openFile(
    HttpRequest req,
    List<String> paths,
    String folder,
  ) {
    DoxFile? file = DoxFile.open(paths);
    return file == null ? null : _DoxOpenFile(file);
  }

  /// sendfile needs a file that [openFile] opened
  @override
  Future<void>? addFile(HttpResponse res, String path, int start, int length) =>
      null;
}

/// a file for sendfile
final class _DoxOpenFile extends OpenFile {
  _DoxOpenFile(this.file);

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
