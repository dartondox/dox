import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/adapter/dox_server_adapter.dart';
import 'package:dox_core/server/adapter/native_server_adapter.dart';

/// Opens the HTTP server of one port, for `Dox().startServer(server:)`.
/// [address] is `AppConfig.host` (or `APP_HOST`), null for all interfaces.
///
/// Dox calls it in every server isolate, for the main port and for each
/// port of `AppConfig.additionalPorts` and `AppConfig.ports`. So each
/// isolate must be able to bind the same port: use `shared: true` with
/// `dart:io`.
/// ```
/// await Dox().startServer(
///   server: (int port, Object? address) => HttpServer.bind(
///     address ?? InternetAddress.anyIPv4,
///     port,
///     shared: true,
///   ),
/// );
/// ```
typedef ServerBinder = Future<HttpServer> Function(int port, Object? address);

/// The two servers that ship with Dox, as a [ServerBinder] that uses the
/// settings of `AppConfig` (body limits, timeouts, `maxConnections`,
/// `compress`, `http2`, `tls`, the `http2` and `tls` of each port of
/// `AppConfig.ports`, ...).
/// ```
/// await Dox().startServer(server: BuiltInServer.doxHttpServer);
/// ```
/// Pass them as they are. Dox does not see a built-in server in a
/// closure that calls one, so it treats the closure as the binder of the
/// app: `tls` and `http2` in the config stop the start.
abstract final class BuiltInServer {
  /// dox_http_native: Rust owns the sockets. HTTP/1.1, HTTP/2, TLS,
  /// WebSocket, native file sending. The default of `startServer()`.
  static Future<HttpServer> nativeHttpServer(int port, Object? address) {
    AppConfig config = Dox().config;
    return const NativeServerAdapter().bind(
      port,
      address,
      config.http2,
      config.tls,
      config,
    );
  }

  /// dox_http_server: pure Dart on epoll (Linux), kqueue (macOS) or
  /// WSAPoll (Windows). HTTP/1.1, HTTP/2, gRPC, WebSocket, sendfile for
  /// files, and TLS through BoringSSL. Windows on arm64 has no ready-built
  /// TLS library.
  static Future<HttpServer> doxHttpServer(int port, Object? address) {
    AppConfig config = Dox().config;
    return const DoxServerAdapter().bind(
      port,
      address,
      config.http2,
      config.tls,
      config,
    );
  }
}
