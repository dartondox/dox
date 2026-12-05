import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_request_handler.dart';
import 'package:dox_core/http/request/trusted_proxy.dart';
import 'package:dox_core/utils/log_buffer.dart';
import 'package:dox_core/utils/strict_mode.dart';
import 'package:dox_http_server/dox_http_server.dart';
import 'package:dox_http_native/dox_http_native.dart';

class DoxServer {
  /// register singleton
  static final DoxServer _singleton = DoxServer._internal();
  factory DoxServer() => _singleton;
  DoxServer._internal();

  /// the http server: a `NativeHttpServer` (dox_http_native, Rust owns
  /// the sockets), or an `DoxHttpServer` (dox_http_server, pure Dart)
  /// with `ServerBackend.dart`. Both have the `dart:io` `HttpServer` API.
  late HttpServer httpServer;

  /// the server of [listen], null before it and after a close
  HttpServer? _main;

  /// every server that [listen] opened and no close closed yet: the main
  /// port and the `additionalPorts`, of each call
  List<HttpServer> _open = <HttpServer>[];

  /// The backend of [config]: the env `DOX_SERVER` (`dart` or `native`)
  /// wins over `AppConfig.serverBackend`.
  static ServerBackend backendFor(AppConfig config) {
    String env = Env.get<String>('DOX_SERVER').trim().toLowerCase();
    return switch (env) {
      '' => config.serverBackend,
      'native' => ServerBackend.native,
      'dart' => ServerBackend.dart,
      _ => throw ArgumentError.value(
        env,
        'DOX_SERVER',
        'must be native or dart',
      ),
    };
  }

  /// true when [server] speaks HTTPS
  static bool isTls(HttpServer server) =>
      server is NativeHttpServer && server.tls != null ||
      server is DoxHttpServer && server.tls != null;

  /// [tls] for the pure Dart server
  static DoxTlsOptions _dartTls(TlsOptions tls) =>
      DoxTlsOptions(certificatePath: tls.certificatePath, keyPath: tls.keyPath);

  /// checks the files of [tls] with the library of the backend
  static void _checkTls(TlsOptions tls) {
    if (backendFor(Dox().config) == ServerBackend.dart) {
      _dartTls(tls).check();
    } else {
      tls.check();
    }
  }

  /// set responseHandler
  ResponseHandlerInterface? responseHandler;

  /// The port to listen on. `APP_PORT` in the env means [configured] (the
  /// app reads it into `serverPort`). With no `APP_PORT`, `PORT` wins:
  /// Cloud Run, Fly, Render and Heroku tell the app its port with it.
  static int portFor(int configured) {
    if (Env.get<String?>('APP_PORT') != null) return configured;
    return int.tryParse(Env.get<String>('PORT')) ?? configured;
  }

  /// The host to listen on: [configured], else `APP_HOST`, else null
  /// (all interfaces).
  static String? hostFor(String? configured) {
    return configured ?? Env.get<String?>('APP_HOST');
  }

  /// listen the request. With no [address] it listens on all interfaces.
  /// ```
  /// DoxServer().listen(3000);
  /// DoxServer().listen(3000, address: '127.0.0.1');
  /// ```
  ///
  /// The isolate also listens on each of [additionalPorts], with the same
  /// handler and settings, and on each of [ports], with the `http2` and
  /// `tls` of that port. The returned server is the one of [port].
  Future<HttpServer> listen(
    int port, {
    Object? address,
    Function? onError,
    List<int> additionalPorts = const <int>[],
    List<PortConfig> ports = const <PortConfig>[],
  }) async {
    AppConfig config = Dox().config;
    checkPorts(port, additionalPorts, ports);
    HttpServer server = await _bind(port, address, config.http2, config.tls);
    List<HttpServer> more = <HttpServer>[];
    try {
      for (int extra in additionalPorts) {
        more.add(await _bind(extra, address, config.http2, config.tls));
      }
      for (PortConfig extra in ports) {
        more.add(await _bind(extra.port, address, extra.http2, extra.tls));
      }
    } catch (_) {
      /// a port that is in use: close the ones that are bound
      for (HttpServer s in <HttpServer>[server, ...more]) {
        await s.close(force: true);
      }
      rethrow;
    }
    for (HttpServer s in <HttpServer>[server, ...more]) {
      _serve(s, onError);
    }
    httpServer = server;
    _main = server;

    /// for a request object that did not come from a server (unit tests)
    TrustedProxy.directScheme = isTls(server) ? 'https' : 'http';
    // a second listen keeps the servers of the first one, so close()
    // and shutdown() still close them
    _open = <HttpServer>[..._open, server, ...more];
    StrictMode.startWatchdog();
    return server;
  }

  /// Throws an `ArgumentError` when an app with [ports] lists a port two
  /// times, in [port], [additional] and [ports] together. Such a port
  /// would be bound two times (the OS allows it), with two kinds of
  /// settings. Port 0 is a free port each time, so it can repeat. With no
  /// [ports] it checks nothing, as before `AppConfig.ports`.
  /// `Dox().startServer()` runs it once, before any isolate starts. Else
  /// each isolate fails on its own and is started again, in a loop.
  static void checkPorts(
    int port,
    List<int> additional,
    List<PortConfig> ports,
  ) {
    if (ports.isEmpty) return;
    Set<int> seen = <int>{};
    List<int> all = <int>[
      port,
      ...additional,
      for (PortConfig extra in ports) extra.port,
    ];
    for (int one in all) {
      if (one != 0 && !seen.add(one)) {
        throw ArgumentError.value(one, 'ports', 'the port is listed two times');
      }
    }
  }

  /// a server on [port] with the settings of the app config, and the
  /// [http2] and [tls] of that port
  Future<HttpServer> _bind(
    int port,
    Object? address,
    bool http2,
    TlsOptions? tls,
  ) async {
    AppConfig config = Dox().config;

    /// a bad gzip level throws here, before the port is open
    RangeError.checkValueInInterval(
      config.compressLevel,
      1,
      12,
      'compressLevel',
    );
    if (backendFor(config) == ServerBackend.dart) {
      return _bindDart(port, address, http2, tls);
    }

    /// Rust stops a multipart form over maxMultipartSize and any other
    /// body over maxBodySize. Dart checks the limits again.
    NativeHttpServer server = await NativeHttpServer.bind(
      port,
      address: address,
      maxBodySize: config.maxBodySize,
      maxMultipartSize: config.maxMultipartSize,
      bodyTimeout: config.bodyTimeout,
      idleTimeout: config.idleTimeout,
      maxConnections: config.maxConnections,
      http2: http2,
      maxConcurrentStreams: config.maxConcurrentStreams,
      tls: tls,
      streamBodies: true,
    );
    server.autoCompress = config.compress;
    server.compressLevel = config.compressLevel;
    NativeFile.threads = config.fileThreads;

    /// `X-XSS-Protection: 1; mode=block` (the default of dart:io) turns
    /// on an old browser filter that can make holes. OWASP says send 0.
    server.defaultResponseHeaders.set('X-XSS-Protection', '0');
    return server;
  }

  /// [_bind] with `ServerBackend.dart`: pure Dart, HTTP/1.1 and HTTP/2,
  /// TLS through BoringSSL
  Future<HttpServer> _bindDart(
    int port,
    Object? address,
    bool http2,
    TlsOptions? tls,
  ) async {
    AppConfig config = Dox().config;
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
      tls: tls == null ? null : _dartTls(tls),
    );
    server.autoCompress = config.compress;
    server.compressLevel = config.compressLevel;
    server.http2 = http2;
    server.maxConcurrentStreams = config.maxConcurrentStreams;
    server.tlsHandshakesPerTick = config.tlsHandshakesPerTick;
    server.defaultResponseHeaders.set('X-XSS-Protection', '0');
    return server;
  }

  /// handle the requests of [server]
  void _serve(HttpServer server, Function? onError) {
    /// a stray async error from app code (eg. an un-awaited future that
    /// fails) is logged here, instead of killing the whole isolate.
    runZonedGuarded(
      () {
        server.listen(
          httpRequestHandler,
          onError:
              onError ?? (dynamic error) => stderr.writeln('[server] $error'),
        );
      },
      (Object error, StackTrace stackTrace) {
        try {
          Dox().config.exceptionHandler.report(error, stackTrace);
        } finally {
          LogBuffer.flush();
        }
      },
    );
  }

  /// Graceful stop: no new connections, open requests get [timeout] to
  /// finish. Then every connection is closed.
  Future<void> shutdown(Duration timeout) async {
    StrictMode.stopWatchdog();
    // from now on `reloadCertificate` throws a StateError
    _main = null;
    List<HttpServer> all = _open;
    _open = <HttpServer>[];
    try {
      // completes when the open requests are done. WebSockets get 1001.
      await Future.wait(<Future<void>>[
        for (HttpServer s in all) s.close().then(_ignore),
      ]).timeout(timeout, onTimeout: _nothingList);
      for (HttpServer s in all) {
        await s.close(force: true);
      }
    } finally {
      _closed();
    }
  }

  /// No server any more: the next request object of this isolate (eg. in
  /// a unit test) is plain http again. Call it after the server closed:
  /// a request that is still open reads its scheme on first use.
  void _closed() {
    TrustedProxy.directScheme = 'http';
  }

  /// Stops the start when the files of `AppConfig.tls`, or of a port of
  /// `AppConfig.ports`, are bad: it throws a `TlsException`.
  /// `Dox().startServer()` runs it once, before any isolate starts. Else
  /// each isolate fails on its own and is started again, in a loop. It
  /// does nothing when no port has `tls`.
  Future<void> checkCertificate() async {
    AppConfig config = Dox().config;
    TlsOptions? main = config.tls;
    if (main != null) _checkTls(main);
    for (PortConfig port in config.ports) {
      TlsOptions? tls = port.tls;
      if (tls != null) _checkTls(tls);
    }
  }

  static List<void> _nothingList() => const <void>[];

  static void _ignore(Object? _) {}

  /// close http server
  /// ```
  /// server.close();
  /// ```
  Future<void> close({bool force = false}) async {
    StrictMode.stopWatchdog();
    _main = null;
    List<HttpServer> all = _open;
    _open = <HttpServer>[];
    try {
      // all ports stop taking connections at the same time, also when
      // one of them waits for its open connections
      await Future.wait(<Future<void>>[
        for (HttpServer s in all) s.close(force: force).then(_ignore),
      ]);
    } finally {
      _closed();
    }
  }

  /// Reads the certificate and key files of `AppConfig.tls`, and of each
  /// port of `AppConfig.ports` with `tls`, again, for example after
  /// `certbot` renewed them. New connections get the new
  /// certificate. Open connections keep the old one until they close.
  /// One call is enough: every isolate of the process gets it. When a
  /// file is bad, it throws a `TlsException` and the server keeps the old
  /// certificate. With more than one certificate, it checks all the
  /// files first, so a bad file changes no port. A file that changes
  /// between the check and the reload can still stop it half way: then
  /// call it again. It throws a `StateError` when no port has `tls`, before
  /// the server starts and after it is closed. Dox does not watch the files:
  /// the app decides when to call it (eg. on `SIGHUP`).
  /// ```
  /// await Dox().server.reloadCertificate();
  /// ```
  Future<void> reloadCertificate() async {
    HttpServer? main = _main;
    if (main == null) {
      throw StateError('reloadCertificate: the server does not run');
    }

    /// one server for each pair of files: the ports (and isolates) with
    /// the same files share the certificate
    Map<String, HttpServer> secure = <String, HttpServer>{};
    for (HttpServer s in _open) {
      (String, String)? files = _files(s);
      if (files == null) continue;
      secure.putIfAbsent('${files.$1}\n${files.$2}', () => s);
    }
    if (secure.isEmpty) {
      throw StateError('reloadCertificate: the server has no tls');
    }

    /// all the files first: a bad file must not leave one port with the
    /// new certificate and one with the old
    if (secure.length > 1) {
      for (HttpServer s in secure.values) {
        (String, String) files = _files(s)!;
        _checkTls(TlsOptions(certificatePath: files.$1, keyPath: files.$2));
      }
    }
    for (HttpServer s in secure.values) {
      if (s is NativeHttpServer) await s.reloadCertificate();
      if (s is DoxHttpServer) await s.reloadCertificate();
    }
  }

  /// the certificate and key paths of a TLS [server], else null
  static (String, String)? _files(HttpServer server) {
    if (server is NativeHttpServer) {
      TlsOptions? tls = server.tls;
      if (tls != null) return (tls.certificatePath, tls.keyPath);
    } else if (server is DoxHttpServer) {
      DoxTlsOptions? tls = server.tls;
      if (tls != null) return (tls.certificatePath, tls.keyPath);
    }
    return null;
  }

  /// set response handler
  /// ```
  /// server.setResponseHandler(Handler());
  /// ```
  void setResponseHandler(ResponseHandlerInterface? handler) {
    responseHandler = handler;
  }
}
