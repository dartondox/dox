/// coverage:ignore-file
library;

import 'package:dox_core/dox_core.dart';

class AppConfig {
  final String appKey;

  /// True when the env `APP_ENV` is `development`. Not set means
  /// production, so false. `local` is false too.
  /// It reads the env on each call, so it works before the server starts
  /// and in every isolate. Use it for config like `prettyPrint` or a
  /// database `debug` flag.
  bool get isDevelopment => Env.appEnv == 'development';

  /// Old `APP_KEY`s, to change the key without logging out every user.
  /// Encrypted cookies and cookie sessions made with one of them can
  /// still be read. New ones are made with [appKey] only. Remove an old
  /// key once its cookies have expired.
  /// ```
  /// previousKeys: ['the-old-32-character-app-key....'],
  /// ```
  final List<String> previousKeys;

  /// The port to listen on. Default 3000. When the env has no `APP_PORT`
  /// but has `PORT` (Cloud Run, Fly, Render, Heroku set it), Dox listens
  /// on `PORT` instead.
  final int serverPort;

  /// More ports for the same app, eg. `[8082]`. Each isolate listens on
  /// [serverPort] and on each of these, with the same routes and the same
  /// settings ([http2], [tls], [maxConnections] and the other limits). One
  /// process serves all of them, so an app that needs two ports does not
  /// need a second process. With [http2] on, each port takes HTTP/1.1
  /// and HTTP/2. `PORT` in the env changes [serverPort] only. The test
  /// client (`DoxTestClient`) does not listen on these. Native server
  /// only. Default: none.
  final List<int> additionalPorts;

  /// More ports for the same app, each with its own `http2` and `tls`.
  /// Use it when one process must serve plain HTTP and HTTPS together,
  /// eg. HTTPS for the public and a plain port for a health check. Each
  /// isolate listens on [serverPort], on the [additionalPorts] and on
  /// each of these, with the same routes. [http2] and [tls] are not used
  /// for these ports: each `PortConfig` has its own. The limits
  /// ([maxConnections], [idleTimeout] and the others) are the ones of the
  /// app. `req.scheme()` is `https` only for a request that came on a
  /// port with `tls`. A port that is listed two times throws an
  /// `ArgumentError` when the server starts. The test client
  /// (`DoxTestClient`) does not listen on these. Native server only.
  /// Default: none.
  /// ```
  /// serverPort: 8080,
  /// ports: <PortConfig>[
  ///   PortConfig(8443, http2: true, tls: TlsOptions(
  ///     certificatePath: 'cert.pem',
  ///     keyPath: 'key.pem',
  ///   )),
  /// ],
  /// ```
  final List<PortConfig> ports;

  /// The host (network interface) to listen on, like `127.0.0.1`.
  /// Default: the env var `APP_HOST`, else all interfaces (IPv6 and IPv4).
  final String? host;

  /// Isolates that serve HTTP. Default: `Processors.available`.
  final int totalIsolate;
  final ResponseHandlerInterface? responseHandler;

  /// Reports every error and turns it into a response.
  /// Extend `ExceptionHandler` to log to a tracker or change the answer.
  final ExceptionHandler exceptionHandler;

  /// Every DTO of the app: `dtos` from `lib/generated/dtos.g.dart`.
  /// Dox finds the DTO of a controller parameter and of
  /// `req.validate<T>()` with it.
  final List<DtoSchema<Object>> dtos;

  /// Messages for validation errors, for example in other languages.
  /// Default: the English messages.
  final MessageResolver? validationMessages;
  final List<dynamic> globalMiddleware;

  /// Routers to register. You can leave it empty: every class that
  /// extends `Router` is in `lib/generated/container.g.dart`. A router listed here
  /// comes first, in this order.
  final List<Router> routers;

  /// Fills the container: `registerContainer` from
  /// `lib/generated/container.g.dart`. Every isolate runs it, so each one has its
  /// own instances. It also gives the routers, providers and model
  /// binders that `dox_builder` found.
  final void Function(IocContainer c)? container;
  final CORSConfig cors;

  /// cache stores for `Cache()`, see `dox_cache`
  final CacheConfig cache;

  /// `/docs`, `/openapi.json` and `/openapi.yaml`, see `dox_openapi`
  final OpenApiConfig openApi;
  final LoggerConfig logger;

  /// session settings for `SessionMiddleware`. Cookie driver by default.
  final SessionConfig session;

  /// Providers to run at start, in every isolate. You can leave it empty:
  /// every class that extends `DoxProvider` is in
  /// `lib/generated/container.g.dart`. A provider listed here runs first.
  final List<DoxProvider> providers;

  /// Max size in bytes of a JSON or urlencoded body, and the most a
  /// multipart body keeps in memory (a bigger file goes to a temp file).
  /// Bigger bodies get 413 Payload Too Large. Default 10 MB.
  final int maxBodySize;

  /// Max size in bytes of a multipart/form-data body (file uploads).
  /// Bigger bodies get 413 Payload Too Large. Default 100 MB.
  final int maxMultipartSize;

  /// The most fields of a urlencoded body, and the most parts of a
  /// multipart body. More get 413 Payload Too Large. A body of many tiny
  /// fields costs far more memory and time to read than its size says.
  /// Default 1000.
  final int maxFormFields;

  /// The deepest nesting of arrays and objects in a JSON body. A deeper
  /// body reads as invalid JSON (an empty body for the app). A small body
  /// of deep nesting costs far more memory to read than its size says.
  /// Default 512.
  final int maxJsonDepth;

  /// The most bytes one isolate holds for its clients at once: request
  /// bodies of requests in flight, parts of request heads, HTTP/2 header
  /// blocks, WebSocket messages, and responses that wait for a slow
  /// client. Past it the server takes no new work until bytes go: a
  /// request with a body gets 503, a new HTTP/2 stream is refused, a
  /// WebSocket message closes its socket with 1013. A request with no
  /// body is still served. Each limit of one client is far smaller, but
  /// many clients at once could fill the memory with them. Dart server
  /// (dox_http_server) only. Default null: an eighth of the memory the
  /// process may use (the container limit on Linux), shared by the
  /// [totalIsolate] isolates.
  final int? maxBufferedBytes;

  /// The least response bytes a second a client must read while its
  /// socket stays full. Once [minBodyRateGrace] is over, a client that
  /// reads slower is dropped. It stops clients that hold a response (and
  /// its memory) open by reading a byte now and then. 0 turns the check
  /// off. Dart server (dox_http_server) only. Default 240.
  final int minSendRate;

  /// Idle time with no body bytes. A client that sends no request body
  /// bytes for this long gets 408 Request Timeout. A slow but steady
  /// upload is fine. It stops clients that hold a connection open.
  /// Native server only. Default 120 seconds.
  final Duration bodyTimeout;

  /// The least request body bytes a second. Once [minBodyRateGrace] is
  /// over, a body that came slower on average gets 408 Request Timeout.
  /// It stops clients that send a byte now and then to hold a connection
  /// open ([bodyTimeout] restarts on each byte). Time while the app does
  /// not read the body does not count. gRPC streams are not checked. 0
  /// turns the check off. Dart server (dox_http_server) only. Default 240.
  final int minBodyRate;

  /// The start of a body that [minBodyRate] does not check. Default 10
  /// seconds.
  final Duration minBodyRateGrace;

  /// A keep-alive connection with no new request for this long is closed.
  /// A request head must also come whole in this time. Behind a load
  /// balancer, set it longer than the idle timeout of the balancer (eg.
  /// 65 seconds for AWS ALB, which keeps connections for 60 seconds).
  /// Else Dox may close a connection the balancer still uses, and clients
  /// get 502. Default 30 seconds.
  final Duration idleTimeout;

  /// The most connections one isolate holds open at once. Must be 1 or
  /// more. 0 or less throws an `ArgumentError` when the server starts.
  /// When an isolate is full, it stops accepting until one closes.
  /// WebSocket connections and connections that are still closing count
  /// too. New clients wait in the OS listen queue. It holds up to 1024
  /// clients, and the OS can make it smaller (`somaxconn`; 128 by default
  /// on macOS). When the queue is full, new clients wait and then time
  /// out. On Linux each new client goes to one isolate (`SO_REUSEPORT`),
  /// so it can wait for a full isolate even when others have room. The
  /// limit is per isolate and per port, so the whole app holds up to
  /// `maxConnections * totalIsolate * (1 + additionalPorts.length +
  /// ports.length)`. Keep
  /// that below the file limit of the process (`ulimit -n`). Native
  /// server only. Default null: no limit.
  final int? maxConnections;

  /// Let the same port also speak HTTP/2. HTTP/1.1 clients keep working
  /// on that port. Without [tls] it is HTTP/2 over plain TCP (h2c): use
  /// it behind a proxy that speaks h2c to the app (Caddy, nginx), eg. for
  /// gRPC. With [tls], browsers and gRPC clients use HTTP/2 with no
  /// proxy. Built-in servers only: with your own server in
  /// `startServer(server:)` it stops the start. Default false.
  final bool http2;

  /// The most open requests one HTTP/2 connection can have. Must be 1 or
  /// more. 0 or less throws an `ArgumentError` when the server starts.
  /// Only used when [http2] is true. Native server only. Default 250.
  final int maxConcurrentStreams;

  /// Serve HTTPS on the port, with no proxy: the certificate chain and its
  /// private key, as PEM files. The port then speaks only TLS (1.2 and
  /// 1.3). A plain HTTP client gets no answer. With [http2] on, the client
  /// picks HTTP/2 or HTTP/1.1 in the handshake (ALPN). `req.scheme()` is
  /// `https`, so cookies get `Secure`. A bad file throws a `TlsException`
  /// when the server starts. `Dox().server.reloadCertificate()` reads the
  /// files again, with no restart. For HTTPS on one port and plain HTTP
  /// on another, see [ports]. Built-in servers only: with your own server
  /// in `startServer(server:)` it stops the start. Default null: plain
  /// HTTP.
  /// ```
  /// tls: TlsOptions(
  ///   certificatePath: '/etc/letsencrypt/live/example.com/fullchain.pem',
  ///   keyPath: '/etc/letsencrypt/live/example.com/privkey.pem',
  /// ),
  /// ```
  final TlsOptions? tls;

  /// IPs or CIDR ranges of reverse proxies (nginx, Caddy, load balancer)
  /// that Dox trusts. Only when the direct client is in this list does Dox
  /// read `X-Forwarded-For` for `req.ip()` and `X-Forwarded-Proto` for
  /// `req.scheme()`. Use `['*']` to trust any direct client, but only the
  /// last `X-Forwarded-For` hop (only safe when the app port is not
  /// reachable from outside). Empty by default.
  final List<String> trustedProxies;

  /// gzip responses on a Rust thread of the native server. Off by default.
  /// Streamed responses are not compressed. It costs CPU on every response.
  /// Let the proxy do it when you have one.
  final bool compress;

  /// The gzip level of [compress]: 1 (the default) to 12. The server does
  /// not start with any other level.
  ///
  /// A low level is fast, and the body is a little bigger. A high level
  /// takes more CPU for a smaller body. For a 6.7 kB JSON body, level 1
  /// took 13.5 us for 1,421 bytes, and level 6 took 32.6 us for 1,270
  /// bytes. The client reads every level the same way. Levels 10 to 12
  /// are slow and use 9 MB of memory each.
  final int compressLevel;

  /// Most threads that read the files of one folder of
  /// `Route.staticFiles`, from 1 to 64. All files that controllers return
  /// are one folder more. The threads start with the first file that the
  /// OS does not have in memory, and all isolates share them. More threads
  /// help a disk that is fast with many reads at once. Native server only.
  final int fileThreads;

  /// The maximum number of costly TLS handshake steps in one turn of the
  /// event loop of each server isolate. A wave of new TLS clients must not
  /// stop the clients that are already connected. A costly step signs or
  /// decrypts with the certificate key. This takes approximately 1 ms for
  /// an RSA 2048 key. A usual TLS 1.3 handshake has one costly step. A
  /// TLS 1.3 handshake with a HelloRetryRequest, and a TLS 1.2 handshake,
  /// have two. The other handshakes wait in a queue for the next turns.
  ///
  /// A lower value gives a shorter wait to the connected clients, but the
  /// new clients connect more slowly. A higher value connects the new
  /// clients more quickly, but the connected clients wait longer. This
  /// setting has an effect only while many new TLS clients connect at the
  /// same time. The server does not start with a value less than 1.
  /// `DoxHttpServer.binder` (dox_http_server) only: the native server
  /// ignores it.
  /// Default 8.
  final int tlsHandshakesPerTick;

  /// On SIGTERM or SIGINT the server stops taking new connections, and
  /// waits this long for open requests to finish. Then it closes the rest,
  /// runs `shutdown()` of every provider and exits. Default 8 seconds. Keep it
  /// below the kill timeout of your platform (docker stop: 10 seconds).
  final Duration shutdownTimeout;

  /// Turns on the `Origin` check for every `Route.websocket` route.
  /// Off (null) by default: any site can open a socket from a browser,
  /// with the cookies of the user. Set it to only allow pages of the same
  /// host and the sites in the list, like `['https://app.example.com']`.
  /// `[]` means the same host only. Other origins get 403. The
  /// `allowedOrigins` of a route wins over this.
  final List<String>? webSocketAllowedOrigins;

  /// Send an HTML error page to a browser. Off by default: every error
  /// is JSON. When on, a request that does not want JSON (see
  /// `DoxRequest.expectsJson`) gets a small HTML page with the status,
  /// like `404 Not Found`. When `APP_ENV` is `development` or `local`,
  /// the page also shows the error text and the stack trace. API clients
  /// still get JSON. A validation error and an answer from a custom
  /// `ExceptionHandler.render` stay as they are.
  final bool htmlErrors;

  /// Makes the HTML page of [htmlErrors]. Default: [defaultErrorPage].
  /// ```
  /// errorPage: (int status, Object error, StackTrace stack, bool debug) =>
  ///     '<h1>Sorry, error $status</h1>',
  /// ```
  final ErrorPageRenderer errorPage;

  /// Opt-in behaviors that change the defaults. All off by default.
  /// See [CoreFlags].
  final CoreFlags flags;

  /// The number of worker isolates of `Dox().compute` (and
  /// `Hash.makeAsync` / `Hash.verifyAsync`). One pool for the whole
  /// process, shared by every server isolate. The workers start on the
  /// first task. More tasks than workers wait in line. Default
  /// [defaultComputeWorkers]. Must be 1 or more.
  /// ```
  /// computeWorkers: 8,
  /// ```
  final int computeWorkers;

  /// The default of [computeWorkers]: 4. Enough for a few password
  /// hashes at the same time, small enough for a small server. More
  /// workers than CPU cores do not make CPU work faster.
  static const int defaultComputeWorkers = 4;

  /// Warnings for code that blocks the server, for development. Off by
  /// default. See [StrictConfig].
  /// ```
  /// strict: StrictConfig(enabled: Env.appEnv == 'development'),
  /// ```
  final StrictConfig strict;

  AppConfig({
    required this.appKey,
    this.previousKeys = const <String>[],
    this.serverPort = 3000,
    this.additionalPorts = const <int>[],
    this.ports = const <PortConfig>[],
    this.host,

    /// isolates (threads) that serve http. Default: one per CPU the process may use.
    int? totalIsolate,
    this.providers = const <DoxProvider>[],
    this.dtos = const <DtoSchema<Object>>[],
    this.validationMessages,
    this.globalMiddleware = const <dynamic>[],
    this.routers = const <Router>[],
    this.container,
    this.cors = const CORSConfig(),
    this.logger = const LoggerConfig(),
    this.cache = const CacheConfig(
      defaultStore: 'file',
      stores: <String, Map<String, dynamic>>{
        'file': <String, dynamic>{'driver': 'file', 'path': 'storage/cache'},
        'memory': <String, dynamic>{'driver': 'memory'},
      },
    ),
    this.session = const SessionConfig(),
    this.openApi = const OpenApiConfig(),
    this.exceptionHandler = const ExceptionHandler(),
    this.responseHandler,
    this.maxBodySize = 10 * 1024 * 1024,
    this.maxMultipartSize = 100 * 1024 * 1024,
    this.maxFormFields = 1000,
    this.maxJsonDepth = 512,
    this.maxBufferedBytes,
    this.minSendRate = 240,
    this.bodyTimeout = const Duration(seconds: 120),
    this.minBodyRate = 240,
    this.minBodyRateGrace = const Duration(seconds: 10),
    this.idleTimeout = const Duration(seconds: 30),
    this.maxConnections,
    this.http2 = false,
    this.maxConcurrentStreams = 250,
    this.tls,
    this.trustedProxies = const <String>[],
    this.compress = false,
    this.compressLevel = 1,
    this.fileThreads = 4,
    this.tlsHandshakesPerTick = 8,
    this.shutdownTimeout = const Duration(seconds: 8),
    this.webSocketAllowedOrigins,
    this.flags = const CoreFlags(),
    this.computeWorkers = defaultComputeWorkers,
    this.strict = const StrictConfig(),
    this.htmlErrors = false,
    this.errorPage = defaultErrorPage,
  }) : totalIsolate = totalIsolate ?? Processors.available;
}

class CORSConfig {
  final bool enabled;
  final dynamic origin;
  final dynamic methods;
  final dynamic headers;
  final dynamic exposeHeaders;

  /// `true` sends `Access-Control-Allow-Credentials: true`. Browsers do
  /// not accept it with origin `*`, so list your sites in [origin] then.
  /// Dox prints a warning at start for that mix.
  final bool? credentials;
  final num? maxAge;

  const CORSConfig({
    this.enabled = true,
    this.origin,
    this.methods,
    this.headers,
    this.exposeHeaders,
    this.credentials,
    this.maxAge,
  });
}

/// Strict mode: warnings for code that blocks the server. Use it in
/// development. Dart runs one thing at a time in an isolate, so a slow
/// sync call (bcrypt, a PDF, an image) makes every other request on that
/// isolate wait. When on, Dox writes a `[strict]` warning to stderr when:
///
/// - the sync part of the middleware and controller of a route takes
///   longer than [blockLimit] (once per route),
/// - the event loop was blocked longer than that, also after an `await`
///   (at most once in 10 seconds),
/// - `Hash.make`, `Hash.verify` or `Hash.check` runs in the web server
///   (once per place in the code). Use `Hash.makeAsync` or
///   `Hash.verifyAsync` there.
///
/// Off, it costs one bool check per request.
/// ```
/// AppConfig(appKey: key, strict: const StrictConfig(enabled: true));
/// ```
class StrictConfig {
  const StrictConfig({
    this.enabled = false,
    this.blockLimit = defaultBlockLimit,
  });

  /// Turn the warnings on. Off by default.
  final bool enabled;

  /// Warn when code blocks the isolate longer than this. Default
  /// [defaultBlockLimit] (50 ms). The event loop check does not run more
  /// often than every 10 ms, so a smaller limit does not make it faster.
  final Duration blockLimit;

  /// The default of [blockLimit]: 50 ms.
  static const Duration defaultBlockLimit = Duration(milliseconds: 50);
}

class LoggerConfig {
  final String name;
  final bool enabled;
  final bool prettyPrint;

  /// lowest level to print: `debug`, `info`, `warn` or `error`.
  /// `success` counts as `info`, `danger` as `error`.
  final String level;

  const LoggerConfig({
    this.name = '',
    this.enabled = false,
    this.prettyPrint = false,
    this.level = 'info',
  });
}
