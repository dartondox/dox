import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/open_file.dart';
import 'package:dox_core/server/adapter/dox_server_adapter.dart';
import 'package:dox_core/server/adapter/native_server_adapter.dart';

/// The work that differs between the two servers under Dox:
/// dox_http_native ([NativeServerAdapter]) and dox_http_server
/// ([DoxServerAdapter]). `DoxServer.adapter` holds the one of the app.
///
/// It takes the raw request and response of the server: no wrapper
/// object per request. A request or response of another kind (eg. a
/// `dart:io` one in a test) gets the plain `dart:io` way.
abstract class ServerAdapter {
  const ServerAdapter();

  /// the adapter of [backend]
  static ServerAdapter of(ServerBackend backend) => switch (backend) {
    ServerBackend.native => const NativeServerAdapter(),
    ServerBackend.dox => const DoxServerAdapter(),
  };

  /// Throws when the server can not run here, with the reason.
  void ensureAvailable();

  /// True when each isolate binds its own listener on the port, with
  /// SO_REUSEPORT. Windows has none: there one isolate serves. False: the
  /// isolates of the process share one listener.
  bool get needsReusePort;

  /// Throws a `TlsException` when the files of [tls] are bad.
  void checkTls(TlsOptions tls);

  /// A server on [port] with the settings of [config], and the [http2]
  /// and [tls] of that port.
  Future<HttpServer> bind(
    int port,
    Object? address,
    bool http2,
    TlsOptions? tls,
    AppConfig config,
  );

  /// the certificate and key paths of a TLS [server], else null
  (String, String)? tlsFiles(HttpServer server);

  /// true when [server] speaks HTTPS
  bool isTls(HttpServer server);

  /// reads the certificate files of [server] again
  Future<void> reloadCertificate(HttpServer server);

  /// The path of [req], with no query. The same as `req.uri.path`, with
  /// no [Uri] made.
  String path(HttpRequest req);

  /// the query text of a plain target, else null: read `uri.query`
  String? plainQuery(HttpRequest req);

  /// `https` when the port of [req] has TLS, `http` when not, null for a
  /// request of another server
  String? scheme(HttpRequest req);

  /// the whole body when the server holds it already, else null: it
  /// streams
  Uint8List? heldBody(HttpRequest req);

  /// The whole body of [req] when the server reads it with no Dart
  /// stream, else null: read the stream. Throws `PayloadTooLargeException`
  /// past [max] bytes, `BadRequestException` when the body stops part way.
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
  /// Needs [owns]. See `OpenFile.open`.
  FutureOr<OpenFile?> openFile(
    HttpRequest req,
    List<String> paths,
    String folder,
  );

  /// Sends [length] bytes of the file at [path] from [start] as the body
  /// of [res]. null when the server can not do it: Dart streams the file.
  Future<void>? addFile(HttpResponse res, String path, int start, int length);
}
