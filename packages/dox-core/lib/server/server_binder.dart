import 'dart:io';

import 'package:dox_annotation/server.dart';
import 'package:dox_core/server/adapter/io_server_adapter.dart';
import 'package:dox_core/server/adapter/native_server_adapter.dart';
import 'package:dox_http_server/dox_http_server.dart' show DoxServerAdapter;

/// Opens the HTTP server of one port, for [CustomServer].
/// [address] is `AppConfig.host` (or `APP_HOST`), null for all interfaces.
///
/// Dox calls it in every server isolate, for the main port and for each
/// port of `AppConfig.additionalPorts` and `AppConfig.ports`. So each
/// isolate must be able to bind the same port: use `shared: true` with
/// `dart:io`.
typedef ServerBinder = Future<HttpServer> Function(int port, Object? address);

/// The servers that come with Dox. They use the settings of `AppConfig`.
/// ```
/// await Dox().startServer(server: BuiltInServer.ioHttpServer);
/// ```
abstract final class BuiltInServer {
  /// dox_http_server: written in Dart, on the thread of the isolate.
  /// HTTP/1.1, HTTP/2, TLS, WebSocket, file sending by the system. The
  /// default of `startServer()`.
  static const ServerAdapter doxHttpServer = DoxServerAdapter();

  /// dox_http_native: Rust owns the sockets. HTTP/1.1, HTTP/2, TLS,
  /// WebSocket, native file sending. The env var `DOX_SERVER=native`
  /// makes it the default.
  static const ServerAdapter nativeHttpServer = NativeServerAdapter();

  /// The `dart:io` `HttpServer` of the Dart SDK: HTTP/1.1, TLS,
  /// WebSocket. No package to add. It has no HTTP/2: `http2` in
  /// `AppConfig` stops the start. Of the other settings it uses
  /// `compress` and `idleTimeout`. `reloadCertificate()` throws: restart
  /// the app.
  static const ServerAdapter ioHttpServer = IoServerAdapter();
}

/// A server that [binder] opens, with the `dart:io` `HttpServer` API:
/// `dart:io` itself, or another package.
/// ```
/// await Dox().startServer(
///   server: CustomServer(
///     (int port, Object? address) => HttpServer.bind(
///       address ?? InternetAddress.anyIPv4,
///       port,
///       shared: true,
///     ),
///   ),
/// );
/// ```
/// The binder sets up its own server: Dox gives it none of the settings
/// of `AppConfig`, and `tls` and `http2` in the config stop the start.
/// Dox serves a native server the native way, an `AdaptedServer` (eg. a
/// `DoxHttpServer`) with its own adapter, and any other server the plain
/// `dart:io` way. The server of the main port decides it for all the
/// ports: give every port the same kind of server.
class CustomServer extends IoServerAdapter {
  const CustomServer(this.binder);

  /// opens the server of one port
  final ServerBinder binder;

  @override
  Future<HttpServer> bind(int port, Object? address, ServerSettings settings) =>
      binder(port, address);
}
