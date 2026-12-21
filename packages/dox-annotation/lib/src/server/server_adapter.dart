import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// The certificate and key files of a port with TLS.
final class ServerTls {
  const ServerTls({required this.certificatePath, required this.keyPath});

  /// A PEM file with the certificate first, then the intermediate
  /// certificates (eg. `fullchain.pem` of certbot).
  final String certificatePath;

  /// A PEM file with the private key of the certificate.
  final String keyPath;
}

/// The settings of one port. Dox makes them from `AppConfig` (and the
/// `http2` and `tls` of the port), and gives them to
/// [ServerAdapter.bind].
final class ServerSettings {
  const ServerSettings({
    required this.maxBodySize,
    required this.maxMultipartSize,
    required this.bodyTimeout,
    required this.idleTimeout,
    required this.maxConnections,
    required this.compress,
    required this.compressLevel,
    required this.maxConcurrentStreams,
    required this.tlsHandshakesPerTick,
    required this.fileThreads,
    this.minBodyRate = 240,
    this.minBodyRateGrace = const Duration(seconds: 5),
    this.http2 = false,
    this.tls,
  });

  /// the largest body in bytes, other than a multipart form
  final int maxBodySize;

  /// the largest multipart form in bytes
  final int maxMultipartSize;

  /// the time a client has to send the whole body
  final Duration bodyTimeout;

  /// the time an open connection can wait with no request
  final Duration idleTimeout;

  /// the most open connections of the port, null for no limit
  final int? maxConnections;

  /// gzip a response when the client accepts it
  final bool compress;

  /// the gzip level, 1 to 12
  final int compressLevel;

  /// the most open HTTP/2 streams of one connection
  final int maxConcurrentStreams;

  /// the most TLS handshakes one event loop turn does
  final int tlsHandshakesPerTick;

  /// the threads that read files for responses
  final int fileThreads;

  /// the least body bytes a second, on average once [minBodyRateGrace] is
  /// over; a slower client gets 408. 0 turns the check off
  final int minBodyRate;

  /// the start of a body that [minBodyRate] does not check
  final Duration minBodyRateGrace;

  /// the port also speaks HTTP/2
  final bool http2;

  /// the TLS files of the port, null for plain HTTP
  final ServerTls? tls;
}

/// Fast native functions that change the encoding of text. A server that
/// has a native library can give them to Dox (see
/// [ServerAdapter.textCodec]).
///
/// Each convert function takes the address of the input, its length in units, and the
/// address of the output, which must have room for the longest result (3
/// bytes for a UTF-16 unit, one unit for a byte). It gives the length of the
/// result, or 0 when the input is not valid, or does not fit the encoding.
final class TextCodec {
  const TextCodec({
    required this.utf16ToUtf8,
    required this.utf8ToUtf16,
    required this.utf8ToLatin1,
    required this.isAscii,
  });

  final int Function(int from, int length, int to) utf16ToUtf8;
  final int Function(int from, int length, int to) utf8ToUtf16;
  final int Function(int from, int length, int to) utf8ToLatin1;

  /// True when each byte is under 0x80.
  final bool Function(Uint8List bytes) isAscii;
}

/// A file the server opened, to send with no byte through Dart (eg.
/// sendfile). Each [ServerAdapter] has its own kind.
abstract base class ServerFile {
  const ServerFile();

  String get path;
  int get length;
  DateTime get modified;

  /// Closes the file when it is not sent.
  void close();

  /// Sends [length] bytes from [start] as the body of [res], and closes it.
  Future<void> send(HttpResponse res, int start, int length);
}

/// One gRPC call on an HTTP/2 stream of the server. dox_grpc reads the
/// request and writes the answer through it. Each [ServerAdapter] that
/// speaks HTTP/2 has its own kind (see [ServerAdapter.grpcStream]).
///
/// Extend it, do not implement it: a new member then comes with a default
/// body, and an adapter that extends it keeps compiling.
abstract class GrpcStream {
  const GrpcStream();

  /// true when the client used HTTP/2. gRPC needs it for the trailers.
  bool get isHttp2;

  /// the request headers. Names are lower case.
  HttpHeaders get requestHeaders;

  /// the address of the client, when known
  InternetAddress? get remoteAddress;

  /// The request body in parts. Pause the subscription to hold the client
  /// back. A client reset ends it with an [HttpException].
  Stream<Uint8List> get body;

  /// The whole body, when it came with the request (eg. a body of one
  /// DATA frame, the usual unary call). Else null: listen to [body].
  Uint8List? get wholeBody;

  /// Completes once, when the client is gone (it reset the stream or the
  /// connection died) before the answer was sent. Never completes for an
  /// answer that ends normally.
  Future<void> get gone;

  /// Calls [callback] once, when [gone] completes. It runs in the zone of
  /// the server, so it must not throw. A server can do it with no Future.
  /// Call it once per stream: a server may keep only the last callback.
  void onGone(void Function() callback) => gone.then((_) => callback());

  /// true once the status and the headers went out
  bool get headSent;

  void setHeader(String name, String value);

  void setTrailer(String name, String value);

  /// Starts the answer with [status], the gRPC content type and
  /// `grpc-accept-encoding` (and `grpc-encoding: gzip` when [gzip]), and
  /// the headers set so far.
  void start(int status, {bool gzip = false});

  /// Ends with `grpc-status: 0`, after the trailers set so far.
  void setOkTrailer();

  /// Adds body bytes. They go out on [flush] or at the end.
  void add(List<int> bytes);

  /// True when the server has room for more answer bytes, so a [flush]
  /// would complete at once. Before the first part it is false: the
  /// first flush starts the stream.
  bool get hasRoom;

  /// Sends what was added. Completes when the server has room for more,
  /// so a fast writer waits for a slow client.
  Future<void> flush();

  /// Ends the answer. Trailers set with [setTrailer] go out after the body.
  void end();

  /// A plain HTTP answer, for requests that are not gRPC at all.
  void reject(int status, String text);
}

/// A server that tells its [ServerAdapter]. Dox uses that adapter for a
/// server that the app binds itself (a `CustomServer` of dox_core).
abstract interface class AdaptedServer {
  ServerAdapter get serverAdapter;
}

/// The work that differs between HTTP servers under Dox. A server
/// package extends it, and the app gives it to
/// `Dox().startServer(server:)`. Dox opens each port with [bind], with
/// the settings of `AppConfig`.
///
/// Extend this class, do not implement it: a later version can add a
/// method with a default body, and an adapter that extends it keeps
/// working.
///
/// Dox sends the adapter to each server isolate: keep it a `const`
/// object with no fields that can not go between isolates.
///
/// It takes the raw request and response of the server: no wrapper
/// object per request. A request or response of another kind (eg. a
/// `dart:io` one in a test) must get the plain `dart:io` way.
abstract class ServerAdapter {
  const ServerAdapter();

  /// Throws when the server can not run here, with the reason.
  void ensureAvailable();

  /// True when each isolate binds its own listener on the port, with
  /// SO_REUSEPORT. Windows has none: there one isolate serves. False: the
  /// isolates of the process share one listener.
  bool get needsReusePort;

  /// Throws a `TlsException` when the files of [tls] are bad.
  void checkTls(ServerTls tls);

  /// A server on [port] with [settings].
  Future<HttpServer> bind(int port, Object? address, ServerSettings settings);

  /// the TLS files of [server], else null
  ServerTls? tlsFiles(HttpServer server);

  /// true when [server] speaks HTTPS
  bool isTls(HttpServer server);

  /// reads the certificate files of [server] again
  Future<void> reloadCertificate(HttpServer server);

  /// Stops [server] taking new connections. Completes when its open
  /// requests are done.
  Future<void> closeGracefully(HttpServer server) => server.close();

  /// The path of [req], with no query. The same as `req.uri.path`, with
  /// no [Uri] made.
  String path(HttpRequest req);

  /// the query text of a plain target, else null: read `uri.query`
  String? plainQuery(HttpRequest req);

  /// `https` when the port of [req] has TLS, `http` when not, null for a
  /// request of another server
  String? scheme(HttpRequest req);

  /// The address of the client of [req], or of the proxy in front. A
  /// server can also give it after the connection closed: an access log
  /// runs after the answer.
  InternetAddress? remoteAddress(HttpRequest req) =>
      req.connectionInfo?.remoteAddress;

  /// the whole body when the server holds it already, else null: it
  /// streams
  Uint8List? heldBody(HttpRequest req);

  /// The whole body of [req] when the server reads it with no Dart
  /// stream, else null: Dox reads the stream. For a body over [max]
  /// bytes, give null: Dox reads the stream and answers 413.
  Future<Uint8List>? readBody(HttpRequest req, int max);

  /// true when [headers] are request headers of the server: they can not
  /// change
  bool fixedHeaders(HttpHeaders headers);

  /// true when [req] asks for a WebSocket upgrade
  bool isWebSocketUpgrade(HttpRequest req);

  /// accepts the WebSocket upgrade of [req]
  Future<WebSocket> upgradeWebSocket(
    HttpRequest req,
    String? protocol,
    int maxMessageSize,
  );

  /// True when [res] is a response of the server: it copies the body
  /// when it ends (see [takeBody]) and sends files itself (see
  /// [openFile]).
  bool owns(HttpResponse res);

  /// lets go of the body of [res], after it ended. Needs [owns].
  void takeBody(HttpResponse res);

  /// true when the head of [res] already went out
  bool headSent(HttpResponse res);

  /// true when the head of [res] is sent or [res] is closed
  bool answerStarted(HttpResponse res);

  /// sends [res] with no Future; another response is closed
  void end(HttpResponse res);

  /// Opens the first of `paths[1..]` that is there, else `paths[0]`.
  /// null when `paths[0]` is not there (or no regular file), a
  /// [FileSystemException] when it can not be opened. Needs [owns].
  FutureOr<ServerFile?> openFile(
    HttpRequest req,
    List<String> paths,
    String folder,
  );

  /// Sends [length] bytes of the file at [path] from [start] as the body
  /// of [res]. null when the server can not do it: Dart streams the file.
  Future<void>? addFile(HttpResponse res, String path, int start, int length);

  /// The gRPC call of [req], a request of the server. null when the
  /// server has no gRPC (eg. no HTTP/2): dox_grpc answers 505.
  GrpcStream? grpcStream(HttpRequest req) => null;

  /// Native text functions, for long text that is not ASCII. null when the
  /// server has none: Dox uses its Dart code.
  TextCodec? get textCodec => null;

  /// The trailers of [res]: they go out after the body on HTTP/2, and are
  /// dropped on HTTP/1.1. null when the server sends no trailers.
  HttpHeaders? trailers(HttpResponse res) => null;

  /// The state that Dox keeps for [req] (set with [setStateOf]), or null.
  /// The default keeps it in an [Expando]. A server can keep it in a field
  /// of its request: an [Expando] costs a lookup, and GC work for each
  /// request.
  Object? stateOf(HttpRequest req) => _states[req];

  /// Keeps [state] for [req], until the request is gone.
  void setStateOf(HttpRequest req, Object state) => _states[req] = state;

  static final Expando<Object> _states = Expando<Object>('dox state');
}
