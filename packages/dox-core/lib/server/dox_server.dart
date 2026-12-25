import 'dart:async';
import 'dart:io';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_request_handler.dart';
import 'package:dox_core/http/request/trusted_proxy.dart';
import 'package:dox_core/isolate/live_hold.dart';
import 'package:dox_core/utils/log_buffer.dart';
import 'package:dox_core/server/adapter/io_server_adapter.dart';
import 'package:dox_core/server/adapter/server_adapter.dart';
import 'package:dox_core/utils/strict_mode.dart';
import 'package:dox_http_native/dox_http_native.dart' show NativeHttpServer;

class DoxServer {
  /// register singleton
  static final DoxServer _singleton = DoxServer._internal();
  factory DoxServer() => _singleton;
  DoxServer._internal();

  /// the http server: a `DoxHttpServer` (dox_http_server, the default), or
  /// the server of the `ServerAdapter` of `startServer(server:)`. All have
  /// the `dart:io` `HttpServer` API.
  late HttpServer httpServer;

  /// the server of [listen], null before it and after a close
  HttpServer? _main;

  /// every server that [listen] opened and no close closed yet: the main
  /// port and the `additionalPorts`, of each call
  List<HttpServer> _open = <HttpServer>[];

  /// The server work of this isolate: the adapter of the type of the
  /// server. [listen] sets it, before the first request. Before that (eg.
  /// a request object in a unit test) it is the one of dox_http_server.
  static ServerAdapter adapter = BuiltInServer.doxHttpServer;

  /// true when a response may set its content length: the server does not
  /// gzip (a server gzips only when no length is set). [listen] sets it
  /// from the server, so the `autoCompress` of a binder counts too.
  /// Before that (a unit test): from `compress` of the config.
  static bool get setsLength => _setsLength ?? !Dox().config.compress;
  static bool? _setsLength;

  /// true when [server] speaks HTTPS
  static bool isTls(HttpServer server) => adapter.isTls(server);

  /// Throws an `ArgumentError` when [server] is a [CustomServer] and
  /// [config] asks for `tls` or `http2`, on the main port or on a port of
  /// `AppConfig.ports`. Its binder sets them on its own server.
  /// It also throws for `BuiltInServer.ioHttpServer` with `http2`:
  /// `dart:io` has no HTTP/2.
  static void checkBinder(ServerAdapter? server, AppConfig config) {
    bool tls = config.tls != null;
    bool http2 = config.http2;
    for (PortConfig port in config.ports) {
      tls = tls || port.tls != null;
      http2 = http2 || port.http2;
    }
    // the built-in one only: a subclass (eg. a CustomServer) binds its own
    if (server.runtimeType == IoServerAdapter && http2) {
      throw ArgumentError(
        'The dart:io server (BuiltInServer.ioHttpServer) has no HTTP/2. '
            'Remove AppConfig.http2 and PortConfig.http2, or use the default '
            'server',
        'http2',
      );
    }
    if (ServerAdapters.builtIn(server) != null) return;
    if (tls) {
      throw ArgumentError(
        'AppConfig.tls and PortConfig.tls are for the built-in servers. '
            'With a CustomServer, set TLS on the server in the binder',
        'tls',
      );
    }
    if (http2) {
      throw ArgumentError(
        'AppConfig.http2 and PortConfig.http2 are for the built-in servers. '
            'With a CustomServer, set HTTP/2 on the server in the binder',
        'http2',
      );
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
  ///
  /// [server] opens each port, see `Dox().startServer(server:)`. Default:
  /// dox_http_server.
  Future<HttpServer> listen(
    int port, {
    Object? address,
    Function? onError,
    List<int> additionalPorts = const <int>[],
    List<PortConfig> ports = const <PortConfig>[],
    ServerAdapter? server,
  }) async {
    Completer<void> done = Completer<void>();
    _binds.add(done.future);
    try {
      return await _listen(
        port,
        address,
        onError,
        additionalPorts,
        ports,
        server,
      );
    } finally {
      _binds.remove(done.future);
      done.complete();
    }
  }

  /// the calls of [listen] that still open their ports
  final Set<Future<void>> _binds = <Future<void>>{};

  /// True when this isolate has an open port, or opens one now.
  bool get hasPorts => _open.isNotEmpty || _binds.isNotEmpty;

  Future<HttpServer> _listen(
    int port,
    Object? address,
    Function? onError,
    List<int> additionalPorts,
    List<PortConfig> ports,
    ServerAdapter? server,
  ) async {
    AppConfig config = Dox().config;
    checkPorts(port, additionalPorts, ports);
    checkBinder(server, config);

    /// Load the library with AES-GCM now, in each isolate, also when
    /// another server serves. `dart run` uses a temp copy of it, which can
    /// be gone before the first cookie is sealed. A library that does not
    /// load gives its error at the first use.
    NativeHttpServer.isAvailable;

    /// the same for the library of dox_convert: it takes up to 350 ms on
    /// macOS, and the first text answer would wait for it
    DoxUtf8.load();
    HttpServer main = await _bind(
      server,
      port,
      address,
      config.http2,
      config.tls,
    );
    List<HttpServer> more = <HttpServer>[];
    try {
      for (int extra in additionalPorts) {
        more.add(await _bind(server, extra, address, config.http2, config.tls));
      }
      for (PortConfig extra in ports) {
        more.add(
          await _bind(server, extra.port, address, extra.http2, extra.tls),
        );
      }
    } catch (_) {
      /// a port that is in use: close the ones that are bound
      for (HttpServer s in <HttpServer>[main, ...more]) {
        await s.close(force: true);
      }
      rethrow;
    }

    /// before the first request
    adapter = ServerAdapters.serving(server, main);
    _setsLength = !main.autoCompress;
    for (HttpServer s in <HttpServer>[main, ...more]) {
      _serve(s, onError);
    }
    httpServer = main;
    _main = main;

    /// for a request object that did not come from a server (unit tests)
    TrustedProxy.directScheme = isTls(main) ? 'https' : 'http';
    // a second listen keeps the servers of the first one, so close()
    // and shutdown() still close them
    _open = <HttpServer>[..._open, main, ...more];
    StrictMode.startWatchdog();
    return main;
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

  /// a server on [port] from [server], with the settings of the app
  /// config, and the [http2] and [tls] of that port
  Future<HttpServer> _bind(
    ServerAdapter? server,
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
    ServerAdapter adapter = server ?? ServerAdapters.standard;
    return adapter.bind(
      port,
      address,
      ServerAdapters.settings(config, http2, tls),
    );
  }

  /// handle the requests of [server]
  void _serve(HttpServer server, Function? onError) {
    /// a stray async error from app code (eg. an un-awaited future that
    /// fails) is logged here, instead of killing the whole isolate.
    runZonedGuarded(
      () {
        if (LiveHold.enabled) LiveHold.listen();
        server.listen(
          LiveHold.enabled
              ? LiveHold.wrap(
                  server,
                  httpRequestHandler,
                  adapter.isWebSocketUpgrade,
                )
              : httpRequestHandler,
          onError:
              onError ?? (dynamic error) => stderr.writeln('[server] $error'),
        );
      },
      (Object error, StackTrace stackTrace) {
        try {
          ExceptionHandler.reportVia(
            Dox().config.exceptionHandler,
            error,
            stackTrace,
          );
        } finally {
          LogBuffer.flush();
        }
      },
    );
  }

  /// Graceful stop: no new connections, open requests get [timeout] to
  /// finish. Then every connection is closed. A [listen] that still opens
  /// its ports ends first, else they would stay open.
  Future<void> shutdown(Duration timeout) async {
    if (_binds.isNotEmpty) {
      await Future.wait(_binds).timeout(timeout, onTimeout: _nothingList);
    }
    StrictMode.stopWatchdog();
    // from now on `reloadCertificate` throws a StateError
    _main = null;
    List<HttpServer> all = _open;
    _open = <HttpServer>[];
    try {
      // completes when the open requests are done. WebSockets get 1001.
      List<Future<void>> closing = <Future<void>>[
        for (HttpServer s in all) adapter.closeGracefully(s),
      ];
      LiveHold.portsClosed();
      await Future.wait(closing).timeout(timeout, onTimeout: _nothingList);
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
  /// does nothing when no port has `tls`, and for a [CustomServer].
  Future<void> checkCertificate({ServerAdapter? server}) async {
    AppConfig config = Dox().config;
    ServerAdapter? builtIn = ServerAdapters.builtIn(server);
    if (builtIn == null) return;
    ServerTls? main = ServerAdapters.tls(config.tls);
    if (main != null) builtIn.checkTls(main);
    for (PortConfig port in config.ports) {
      ServerTls? tls = ServerAdapters.tls(port.tls);
      if (tls != null) builtIn.checkTls(tls);
    }
  }

  static List<void> _nothingList() => const <void>[];

  static void _ignore(Object? _) {}

  /// close http server
  /// ```
  /// server.close();
  /// ```
  Future<void> close({bool force = false}) async {
    // see [shutdown]
    if (_binds.isNotEmpty) {
      Duration limit = Dox().config.shutdownTimeout;
      await Future.wait(_binds).timeout(limit, onTimeout: _nothingList);
    }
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
      ServerTls? files = adapter.tlsFiles(s);
      if (files == null) continue;
      secure.putIfAbsent('${files.certificatePath}\n${files.keyPath}', () => s);
    }
    if (secure.isEmpty) {
      throw StateError('reloadCertificate: the server has no tls');
    }

    /// all the files first: a bad file must not leave one port with the
    /// new certificate and one with the old
    if (secure.length > 1) {
      for (HttpServer s in secure.values) {
        adapter.checkTls(adapter.tlsFiles(s)!);
      }
    }
    for (HttpServer s in secure.values) {
      await adapter.reloadCertificate(s);
    }
  }

  /// set response handler
  /// ```
  /// server.setResponseHandler(Handler());
  /// ```
  void setResponseHandler(ResponseHandlerInterface? handler) {
    responseHandler = handler;
  }
}
