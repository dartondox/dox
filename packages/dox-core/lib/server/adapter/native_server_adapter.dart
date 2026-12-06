import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/adapter/native_grpc_stream.dart';
import 'package:dox_core/server/adapter/server_adapter.dart';
import 'package:dox_http_native/dox_http_native.dart';

/// [ServerAdapter] of dox_http_native: Rust owns the sockets
class NativeServerAdapter extends ServerAdapter {
  const NativeServerAdapter();

  @override
  void ensureAvailable() => NativeHttpServer.ensureAvailable();

  @override
  bool get needsReusePort => true;

  @override
  void checkTls(ServerTls tls) => _tls(tls).check();

  /// [tls] for the native server
  static TlsOptions _tls(ServerTls tls) =>
      TlsOptions(certificatePath: tls.certificatePath, keyPath: tls.keyPath);

  @override
  Future<HttpServer> bind(
    int port,
    Object? address,
    ServerSettings settings,
  ) async {
    ServerTls? tls = settings.tls;

    /// Rust stops a multipart form over maxMultipartSize and any other
    /// body over maxBodySize. Dart checks the limits again.
    NativeHttpServer server = await NativeHttpServer.bind(
      port,
      address: address,
      maxBodySize: settings.maxBodySize,
      maxMultipartSize: settings.maxMultipartSize,
      bodyTimeout: settings.bodyTimeout,
      idleTimeout: settings.idleTimeout,
      maxConnections: settings.maxConnections,
      http2: settings.http2,
      maxConcurrentStreams: settings.maxConcurrentStreams,
      tls: tls == null ? null : _tls(tls),
      streamBodies: true,
    );
    server.autoCompress = settings.compress;
    server.compressLevel = settings.compressLevel;
    NativeFile.threads = settings.fileThreads;

    /// `X-XSS-Protection: 1; mode=block` (the default of dart:io) turns
    /// on an old browser filter that can make holes. OWASP says send 0.
    server.defaultResponseHeaders.set('X-XSS-Protection', '0');
    return server;
  }

  @override
  ServerTls? tlsFiles(HttpServer server) =>
      server is NativeHttpServer ? ServerAdapters.tls(server.tls) : null;

  @override
  bool isTls(HttpServer server) =>
      server is NativeHttpServer && server.tls != null;

  @override
  Future<void> reloadCertificate(HttpServer server) async {
    if (server is NativeHttpServer) await server.reloadCertificate();
  }

  @override
  String path(HttpRequest req) =>
      req is NativeRequest ? req.path : req.uri.path;

  @override
  String? plainQuery(HttpRequest req) =>
      req is NativeRequest ? req.plainQuery() : null;

  @override
  String? scheme(HttpRequest req) =>
      req is NativeRequest ? (req.server.tls == null ? 'http' : 'https') : null;

  @override
  Uint8List? heldBody(HttpRequest req) {
    if (req is! NativeRequest) return null;
    return req.isStreamed ? null : req.body;
  }

  /// [NativeRequest.readBody] puts the parts of a big body in one buffer
  /// of native memory, so a big body is no big list on the Dart heap.
  @override
  Future<Uint8List>? readBody(HttpRequest req, int max) =>
      req is NativeRequest ? _readNative(req, max) : null;

  static Future<Uint8List> _readNative(NativeRequest req, int max) async {
    try {
      return await req.readBody(max: max);
    } on BodyTooLargeException {
      throw PayloadTooLargeException();
    } on HttpException {
      throw BadRequestException(message: 'The request body did not come whole');
    }
  }

  @override
  bool fixedHeaders(HttpHeaders headers) => headers is NativeHeaders;

  @override
  bool isWebSocketUpgrade(HttpRequest req) =>
      NativeWebSocket.isUpgradeRequest(req);

  @override
  Future<WebSocket> upgradeWebSocket(
    HttpRequest req,
    String? protocol,
    int maxMessageSize,
  ) => NativeWebSocket.upgrade(
    req,
    protocol: protocol,
    maxMessageSize: maxMessageSize,
  );

  @override
  bool owns(HttpResponse res) => res is NativeResponse;

  @override
  void takeBody(HttpResponse res) => (res as NativeResponse).takeBody();

  @override
  bool headSent(HttpResponse res) => res is NativeResponse && res.headSent;

  @override
  bool answerStarted(HttpResponse res) =>
      res is! NativeResponse || res.headSent || res.isClosed;

  @override
  void end(HttpResponse res) {
    if (res is NativeResponse) {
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
    FutureOr<NativeFile?> opening = NativeFile.open(
      paths,
      folder: folder,
      request: req is NativeRequest ? req : null,
    );
    if (opening is NativeFile?) {
      return opening == null ? null : _NativeOpenFile(opening);
    }
    return opening.then(_wrap);
  }

  static ServerFile? _wrap(NativeFile? file) =>
      file == null ? null : _NativeOpenFile(file);

  @override
  GrpcStream? grpcStream(HttpRequest req) =>
      req is NativeRequest ? NativeGrpcStream(req) : null;

  @override
  HttpHeaders? trailers(HttpResponse res) =>
      res is NativeResponse ? res.trailers : null;

  @override
  Future<void>? addFile(HttpResponse res, String path, int start, int length) =>
      res is NativeResponse
      ? res.addFile(path, start: start, length: length)
      : null;
}

/// a file of the Rust file pool
final class _NativeOpenFile extends ServerFile {
  _NativeOpenFile(this.file);

  final NativeFile file;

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
      (res as NativeResponse).addOpened(file, start: start, length: length);
}
