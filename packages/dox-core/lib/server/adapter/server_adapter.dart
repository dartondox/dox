import 'dart:io';

import 'package:dox_annotation/server.dart';
import 'package:dox_core/env/env.dart';
import 'package:dox_core/interfaces/app_config.dart';
import 'package:dox_core/server/adapter/io_server_adapter.dart';
import 'package:dox_core/server/adapter/native_server_adapter.dart';
import 'package:dox_core/server/server_binder.dart';
import 'package:dox_http_native/dox_http_native.dart'
    show NativeHttpServer, TlsOptions;

export 'package:dox_annotation/server.dart';

/// Picks the [ServerAdapter] of the app, and makes the [ServerSettings]
/// of a port from `AppConfig`.
abstract final class ServerAdapters {
  /// The server of `startServer()` with no `server`: dox_http_server, or
  /// the one of the env var `DOX_SERVER` (`dox` or `native`). So an app can
  /// go back to the native server with no change of its code.
  static ServerAdapter get standard {
    String name = (Env.get<String?>('DOX_SERVER') ?? '').trim().toLowerCase();
    return switch (name) {
      '' || 'dox' => BuiltInServer.doxHttpServer,
      'native' => BuiltInServer.nativeHttpServer,
      _ => throw ArgumentError.value(
        name,
        'DOX_SERVER',
        'must be dox or native',
      ),
    };
  }

  /// The adapter that binds with the settings of `AppConfig`: [server],
  /// or [standard] when it is null. Null for a [CustomServer]: its
  /// binder sets up its own server.
  static ServerAdapter? builtIn(ServerAdapter? server) =>
      server is CustomServer ? null : server ?? standard;

  /// The adapter that serves [bound], a server that [server] opened. For
  /// a [CustomServer]: the native one for a native server, the adapter
  /// of an [AdaptedServer] (eg. a `DoxHttpServer`), else the plain
  /// `dart:io` one.
  static ServerAdapter serving(ServerAdapter? server, HttpServer bound) {
    if (server is! CustomServer) return server ?? standard;
    return switch (bound) {
      NativeHttpServer() => const NativeServerAdapter(),
      AdaptedServer(:ServerAdapter serverAdapter) => serverAdapter,
      _ => const IoServerAdapter(),
    };
  }

  /// [tls] of the config, for an adapter
  static ServerTls? tls(TlsOptions? tls) => tls == null
      ? null
      : ServerTls(certificatePath: tls.certificatePath, keyPath: tls.keyPath);

  /// the settings of a port of [config], with its [http2] and [tls]
  static ServerSettings settings(
    AppConfig config,
    bool http2,
    TlsOptions? tls,
  ) => ServerSettings(
    maxBodySize: config.maxBodySize,
    maxMultipartSize: config.maxMultipartSize,
    bodyTimeout: config.bodyTimeout,
    idleTimeout: config.idleTimeout,
    maxConnections: config.maxConnections,
    compress: config.compress,
    compressLevel: config.compressLevel,
    maxConcurrentStreams: config.maxConcurrentStreams,
    tlsHandshakesPerTick: config.tlsHandshakesPerTick,
    fileThreads: config.fileThreads,
    minBodyRate: config.minBodyRate,
    minBodyRateGrace: config.minBodyRateGrace,
    http2: http2,
    tls: ServerAdapters.tls(tls),
  );
}
