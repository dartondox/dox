import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate' show IsolateSpawnException;

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/middleware/batch_requests.dart' show checkBatches;
import 'package:dox_core/middleware/idempotent.dart' show checkIdempotentStores;
import 'package:dox_core/middleware/priority_lane.dart' show checkLanes;
import 'package:dox_core/middleware/single_flight.dart' show checkSingleFlights;
import 'package:dox_core/middleware/webhook.dart' show checkWebhooks;
import 'package:dox_core/http/http_static_handler.dart';
import 'package:dox_core/http/request/upload_temp_files.dart';
import 'package:dox_core/http/response/resumable_stream.dart'
    show ResumableStreams;
import 'package:dox_core/isolate/compute_pool.dart';
import 'package:dox_core/isolate/dox_isolate.dart';
import 'package:dox_core/isolate/group_identity.dart';
import 'package:dox_core/isolate/group_worker.dart';
import 'package:dox_core/isolate/isolate_spawner.dart';
import 'package:dox_core/isolate/live_server.dart';
import 'package:dox_core/isolate/snapshot_locator.dart';
import 'package:dox_core/openapi/client/client_generator.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/adapter/server_adapter.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_core/utils/json.dart'
    show forgetJsonWriters, useSdkJsonEncoder;
import 'package:dox_core/utils/log_buffer.dart';
import 'package:dox_core/utils/processors.dart';
import 'package:dox_core/utils/strict_mode.dart';

IocContainer _ioc = IocContainer();

class Dox {
  /// setup singleton
  static Dox? _singleton;

  factory Dox() {
    if (_singleton == null) {
      Env().load();
      _singleton = Dox._internal();
    }
    return _singleton!;
  }

  Dox._internal() {
    // a server isolate in its own group knows who it is before `main()`
    // runs, see `CoreFlags.isolateGroups`
    GroupIdentity? group = GroupIdentity.current;
    if (group != null) {
      _group = group;
      isolateId = group.isolateId;
      isolateCount = group.isolateCount;
      isPrimary = false;
    }
  }

  GroupIdentity? _group;

  /// starts and stops the other server isolates
  IsolateSpawner _spawner = DoxIsolate();

  /// get dox http server
  DoxServer get server => DoxServer();

  final List<void Function(Uri url)> _serverStarted =
      <void Function(Uri url)>[];

  /// Run [callback] when the web server listens, after the "Server
  /// started at ..." line. [callback] gets the address of that line (the
  /// main port). It runs once, in the isolate that starts the server; a
  /// provider can add it in `setup()`. An error in [callback] is dropped:
  /// it never stops the server. Not in `DoxTestClient`, the queue worker
  /// or the scheduler: they do not start the server.
  /// ```
  /// Dox().onServerStarted((Uri url) => print('Docs at ${url}docs'));
  /// ```
  void onServerStarted(void Function(Uri url) callback) =>
      _serverStarted.add(callback);

  /// get app config
  late AppConfig config;

  /// global dox ioc containers
  IocContainer ioc = _ioc;

  /// isolate Id
  int isolateId = 1;

  /// True in the first isolate, the one that runs `main()` and starts
  /// the server. False in the isolates it starts. It is the same as
  /// `isolateId == 1`.
  bool isPrimary = true;

  /// True only in the web server process (`startServer()` and its
  /// isolates). It is false in `bin/queue.dart`, the scheduler and tests
  /// that only start providers. A provider can use it to do work only
  /// when the app really serves requests.
  bool isWebServer = false;

  /// The number of isolates that really run the app. It is the same in
  /// every isolate. Dox sets it when the server starts: from
  /// [totalIsolate] or `config.totalIsolate`, and 1 on Windows. It is 1
  /// before that, and in `DoxTestClient`. Do not change it.
  int isolateCount = 1;

  /// checks DTOs and schemas for `req.validate<T>()` and controller
  /// parameters.
  RequestValidator validator = const RequestValidator();

  /// the DTOs of the app, from `config.dtos`. Empty before [initialize].
  DtoRegistry get dtos {
    return _dtos ??= DtoRegistry(
      _initialized ? config.dtos : const <DtoSchema<Object>>[],
    );
  }

  DtoRegistry? _dtos;

  /// validation messages, from `config.validationMessages`.
  MessageResolver get messages {
    MessageResolver? custom = _initialized ? config.validationMessages : null;
    return custom ?? MessageResolver.global;
  }

  bool _initialized = false;

  /// The [CoreFlags] of this isolate, from `config.flags`. All off before
  /// [initialize].
  CoreFlags get flags => _initialized ? config.flags : const CoreFlags();

  /// cache stores from `config.cache`, made on first use in each isolate.
  /// `Cache()` uses it. replace it in tests.
  late CacheManager cache = CacheManager(
    Cache.withAppPrefix(config.cache, Env.get<String>('APP_NAME')),
  );

  /// total isolate to spawn
  int? _totalIsolate;

  /// providers that run in every isolate when it starts
  List<DoxProvider> doxProviders = <DoxProvider>[];

  /// initialize dox application
  /// it load env and set config
  /// ```
  /// Dox().initialize(config);
  /// ```
  void initialize(AppConfig appConfig) async {
    config = appConfig;
    _initialized = true;
    useSdkJsonEncoder = appConfig.flags.sdkJsonEncoder;
    ComputePool.instance.size = appConfig.computeWorkers;
    StrictMode.configure(appConfig.strict);
    if (appConfig.flags.envExpand && !Env().expanded) {
      Logger.warn(
        'CoreFlags.envExpand is on, but .env was read without it. Set '
            'Env.flags = flags at the top of main(), before any env value is '
            'read.',
        null,
        'server',
      );
    }
    _dtos = null;
    forgetJsonWriters();
    ioc.clear();
    appConfig.container?.call(ioc);
  }

  /// Run [task] on a worker isolate and give its result, so the server
  /// can answer other requests while it runs. Use it for heavy CPU work:
  /// a PDF, an image, a big JSON file. Tasks run on a small pool of
  /// workers (`AppConfig.computeWorkers`). More tasks wait in line, first
  /// come first served. An error of the task is thrown here, with its
  /// stack trace.
  ///
  /// [task] runs in another isolate. It can only use values that can be
  /// sent between isolates: numbers, strings, lists, maps, plain objects.
  /// It can not use the state of the app: the IoC container, a database
  /// pool, a cache store or an open socket are not there. Read what it
  /// needs first, and pass it in. A closure also holds the other
  /// variables of the function it is made in. When one of them can not
  /// be sent (like a database connection), the task fails with an
  /// [ArgumentError]. Make the task in a small top-level or static
  /// function to be safe.
  ///
  /// It works without a server too (a command, a test, a queue job).
  /// Inside a worker, a nested `compute` runs the task in that same worker.
  /// ```
  /// List<int> pdf = await Dox().compute(() => buildPdf(order.toJson()));
  /// ```
  Future<R> compute<R>(FutureOr<R> Function() task) {
    return ComputePool.instance.run(task);
  }

  /// override total isolate from config
  /// default is one per CPU the process may use, and 1 under `dox serve`
  void totalIsolate(int value) {
    _totalIsolate = value;
  }

  /// Start the server, in every isolate.
  ///
  /// [server] is the HTTP server. Default: dox_http_server, written in
  /// Dart ([BuiltInServer.doxHttpServer]). The env var `DOX_SERVER=native`
  /// changes the default to the native server (dox_http_native,
  /// [BuiltInServer.nativeHttpServer]).
  /// [BuiltInServer.ioHttpServer] is the `dart:io` server of the Dart
  /// SDK (no HTTP/2). A server
  /// package can give its own [ServerAdapter]. Dox opens each
  /// port with it and the settings of `AppConfig`: body limits,
  /// timeouts, `maxConnections`, `compress`, `http2`, `tls`, and the
  /// `http2` and `tls` of each port of `AppConfig.ports`.
  ///
  /// Dox opens the server in every server isolate, and for every port
  /// (the main port, `AppConfig.additionalPorts` and `AppConfig.ports`).
  /// With `CoreFlags.isolateGroups`, each isolate runs `main()` again, so
  /// it calls `startServer(server:)` with its own [server]. Without it,
  /// [server] is sent to the other isolates: it must hold only values
  /// that can be sent between isolates (no open socket, no database
  /// connection). Else the start fails with an `ArgumentError`.
  ///
  /// A [CustomServer] runs any function that gives a `dart:io`
  /// `HttpServer`: `dart:io` itself, or another package. Then:
  /// - the server does the TLS and HTTP/2: `AppConfig.tls`, `http2` and
  ///   the `tls` and `http2` of `AppConfig.ports` stop the start with an
  ///   `ArgumentError`. Dox treats the server as plain HTTP.
  /// - the other settings of `AppConfig` for the server do nothing:
  ///   `maxConnections`, `idleTimeout`, `bodyTimeout`, `minBodyRate`,
  ///   `minBodyRateGrace`, `compress`, `maxConcurrentStreams`,
  ///   `tlsHandshakesPerTick`, `fileThreads`.
  ///   Dox still checks `maxBodySize` and `maxMultipartSize` when it
  ///   reads a body.
  /// - Windows runs all the isolates, also when the native server would
  ///   run one.
  /// ```
  /// await Dox().startServer();
  /// await Dox().startServer(server: BuiltInServer.ioHttpServer);
  /// await Dox().startServer(server: BuiltInServer.nativeHttpServer);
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
  Future<void> startServer({ServerAdapter? server}) async {
    int stops = _stops;
    Future<void>? before = _start;
    // a start that a stop ended still runs: it uses the same providers and
    // ports
    if (before != null && _startStops != stops) {
      await before;
      if (_stops != stops) return;
    }
    Completer<void> done = Completer<void>();
    _start = done.future;
    _startStops = stops;
    try {
      await _startServer(server, stops);
    } finally {
      if (identical(_start, done.future)) _start = null;
      done.complete();
    }
  }

  /// the [startServer] that runs now, and [_stops] at its begin
  Future<void>? _start;
  int _startStops = 0;

  Future<void> _startServer(ServerAdapter? server, int stops) async {
    checkAppKey();
    // a second start has them already
    for (DoxProvider provider in config.providers) {
      if (!doxProviders.contains(provider)) addProvider(provider);
    }
    GroupIdentity? group = _group;
    if (group != null) {
      // an isolate of its own group: the primary started it, so it only
      // serves. It does not start isolates, watch signals or exit.
      isWebServer = true;
      await GroupWorker.run(group, server);
      return;
    }

    /// Read `DOX_SERVER` here, once: all isolates get this server, also one
    /// that starts again later.
    server ??= ServerAdapters.standard;
    _totalIsolate ??= Dox().config.totalIsolate;
    int isolatesToSpawn = _totalIsolate!;

    /// tls or http2 with a CustomServer stops the start here
    DoxServer.checkBinder(server, config);

    /// stop here, before any isolate starts, when the server can not run.
    /// The error says why and how to fix it.
    ServerAdapter? builtIn = ServerAdapters.builtIn(server);
    builtIn?.ensureAvailable();

    /// a bad certificate file stops the start here, once. Else every
    /// isolate fails on it and is started again, in a loop.
    await DoxServer().checkCertificate(server: server);

    /// the same for a port that `AppConfig.ports` lists two times
    DoxServer.checkPorts(
      DoxServer.portFor(config.serverPort),
      config.additionalPorts,
      config.ports,
    );

    /// a bad gzip level stops the start here, before a port is open
    RangeError.checkValueInInterval(
      config.compressLevel,
      1,
      12,
      'compressLevel',
    );

    /// the same for the threads of the file pool
    RangeError.checkValueInInterval(config.fileThreads, 1, 64, 'fileThreads');

    /// the same for the handshakes per tick of the Dart server
    if (config.tlsHandshakesPerTick < 1) {
      throw ArgumentError.value(
        config.tlsHandshakesPerTick,
        'tlsHandshakesPerTick',
        'must be 1 or more',
      );
    }

    /// the same for the levels of a JSON body
    if (config.maxJsonDepth < 1) {
      throw ArgumentError.value(
        config.maxJsonDepth,
        'maxJsonDepth',
        'must be 1 or more',
      );
    }

    /// Windows has no SO_REUSEPORT: with the native server one isolate
    /// owns the listener. The Dart server shares one listener between the
    /// isolates of the process.
    if (Platform.isWindows &&
        isolatesToSpawn > 1 &&
        (builtIn?.needsReusePort ?? false)) {
      Logger.info('Windows: the server runs on one isolate', null, 'server');
      isolatesToSpawn = 1;
    }

    isolateCount = isolatesToSpawn;
    isWebServer = true;
    if (_stops != stops) return;
    // once, in the primary isolate, before any request waits for it
    sweepOldTempFiles();
    // each isolate group has its own slots, so there the warning is only
    // for the fallback
    bool tryGroups = config.flags.isolateGroups && isolatesToSpawn > 1;
    if (!tryGroups) warnIsolateSlots(isolatesToSpawn, IsolateSlots.available);
    if (isolatesToSpawn > 1) {
      bool groups = await _spawnIsolates(isolatesToSpawn, server);
      if (_stops != stops) return;
      if (tryGroups && !groups) {
        warnIsolateSlots(isolatesToSpawn, IsolateSlots.available);
      }
    }

    await startProviders();
    if (_stops != stops && !IsolateSpawner.ended) {
      // the stop came before the last ones were set up. No port is open.
      return stopIsolate();
    }
    warnWebSocketOrigin();
    warnCorsCredentials();
    DoxServer().setResponseHandler(config.responseHandler);
    await IsolateSpawner.parkIfEnded();
    if (_stops != stops) return;
    HttpServer httpServer = await DoxServer().listen(
      DoxServer.portFor(config.serverPort),
      address: DoxServer.hostFor(config.host),
      additionalPorts: config.additionalPorts,
      ports: config.ports,
      server: server,
    );
    await IsolateSpawner.parkIfEnded();
    if (_stops != stops) {
      // the stop closed it, but not when the bind took too long
      await DoxServer().close(force: true);
      return;
    }
    List<int> others = <int>[
      ...config.additionalPorts,
      for (PortConfig p in config.ports) p.port,
    ];
    String more = others.isEmpty ? '' : ' (and port ${others.join(', ')})';

    Logger.info(
      'Server started at ${serverUrl(httpServer)}$more with $isolatesToSpawn '
          'isolate (${httpServer.runtimeType})',
      null,
      'server',
    );
    if (_serverStarted.isNotEmpty) {
      Uri url = Uri.parse(serverUrl(httpServer));
      for (void Function(Uri url) callback in List<void Function(Uri url)>.of(
        _serverStarted,
      )) {
        try {
          callback(url);
        } catch (_) {
          // a callback never stops the server
        }
      }
    }
    // a callback can stop the app
    if (_stops != stops) return;
    if (!LiveServer.handlesSignals) _watchSignals();
    LiveServer.serving();
  }

  /// Start the isolates 2 to [count]. With `CoreFlags.isolateGroups`
  /// each one gets its own isolate group. True when they did. When there
  /// is no file to start, or the VM refuses, it logs why and starts them
  /// the usual way, with [server] sent to each.
  Future<bool> _spawnIsolates(int count, ServerAdapter? server) async {
    int stops = _stops;
    if (config.flags.isolateGroups) {
      Uri? snapshot = SnapshotLocator().find();
      if (snapshot == null) {
        stderr.writeln(isolateGroupsWarning(_noSnapshot));
      } else {
        IsolateSpawner groups = LiveServer.isolateGroups(snapshot);
        // before the start: a stop during it must reach these isolates
        _spawner = groups;
        try {
          await groups.spawn(count);
          return true;
        } catch (error) {
          // a group that serves already ends its requests and runs the
          // `shutdown()` of its providers
          await groups.stopServing(_drainTime);
          // the bus of this isolate stays: the app may listen on it
          groups.killIsolates(now: true);
          // a stop ended them: no second try
          if (_stops != stops) return true;
          if (error is! IsolateSpawnException) rethrow;
          stderr.writeln(
            isolateGroupsWarning(
              'the VM could not start $snapshot: ${error.message}',
            ),
          );
        }
      }
    }
    DoxIsolate spawner = DoxIsolate();
    spawner.server = server;
    _spawner = spawner;
    await spawner.spawn(count);
    return false;
  }

  static const String _noSnapshot =
      'no file to start was found (no dart build cli bundle, no .aot '
      'file next to the executable, no script)';

  /// the text of the warning when `CoreFlags.isolateGroups` can not run
  static String isolateGroupsWarning(String why) {
    return '[server] CoreFlags.isolateGroups is on, but $why. The '
        'isolates share one group, as without the flag.';
  }

  final List<StreamSubscription<ProcessSignal>> _signals =
      <StreamSubscription<ProcessSignal>>[];

  /// SIGTERM (docker stop, Kubernetes, Cloud Run) and SIGINT (Ctrl+C)
  /// stop the server gracefully. A second signal stops it at once.
  void _watchSignals() {
    if (_signals.isNotEmpty) return;
    List<ProcessSignal> signals = <ProcessSignal>[
      ProcessSignal.sigint,
      // Windows can not watch SIGTERM
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ];
    for (ProcessSignal signal in signals) {
      _signals.add(signal.watch().listen(_onSignal));
    }
  }

  Future<void> _onSignal(ProcessSignal signal) async {
    // stop watching: the next signal does the default, it ends the process
    _cancelSignals();
    Logger.info('$signal: stopping, open requests can finish', null, 'server');
    // `stop` writes the log buffer, also when it throws
    await stop();
    // a line logged after the flush of `stop` must not be lost
    LogBuffer.flush();
    exit(0);
  }

  void _cancelSignals() {
    for (StreamSubscription<ProcessSignal> signal in _signals) {
      signal.cancel();
    }
    _signals.clear();
  }

  /// How many times [stop] was called: a [startServer] that still runs
  /// then opens no port.
  int _stops = 0;

  /// Stop the server gracefully, in every isolate:
  /// 1. stop taking new connections
  /// 2. wait for open requests, up to `config.shutdownTimeout`
  /// 3. run `shutdown()` of every provider (eg. close database connections)
  /// 4. close the cache stores (eg. Redis connections)
  ///
  /// A [startServer] that is not done yet ends and opens no port.
  ///
  /// SIGTERM and SIGINT call this, then exit the process.
  /// ```
  /// await Dox().stop();
  /// ```
  Future<void> stop() async {
    _stops++;
    _cancelSignals();
    try {
      await Future.wait(<Future<void>>[
        _spawner.stopAll(_drainTime),
        stopIsolate(),
      ]);
      // close the bus again: `killAll` closes it while the providers of the
      // main isolate still shut down, and one of them may join it again.
      IsolateBus.instance.close();
      // last: the other isolates may use it until they are done
      ComputePool.instance.close();
    } finally {
      LogBuffer.flush();
    }
  }

  /// How long open requests may take at a stop.
  Duration get _drainTime => LiveServer.drainTime(config.shutdownTimeout);

  /// [stop] for this isolate only. Internal: each isolate runs it.
  Future<void> stopIsolate() async {
    try {
      await _stopIsolate();
    } finally {
      // last: the providers may still read an upload. Here, so a stop that
      // throws deletes them too.
      deleteTempFilesNow();
      // write the log lines that wait in the buffer, also after an error
      LogBuffer.flush();
    }
  }

  Future<void> _stopIsolate() async {
    await DoxServer().shutdown(_drainTime);
    // before the providers: a stream with no client may use them
    ResumableStreams.instance.close();
    for (DoxProvider provider in doxProviders) {
      try {
        await provider.shutdown();
      } catch (error, stackTrace) {
        config.exceptionHandler.report(error, stackTrace);
      }
    }
    // after the providers: they may still use the cache
    try {
      await cache.close();
    } catch (error, stackTrace) {
      config.exceptionHandler.report(error, stackTrace);
    }
    // after the providers too: they may still publish
    if (isolateId != 1) IsolateBus.instance.close();
    // the main isolate owns the pool. it closes it in [stop], once the
    // other isolates are done, or here when there are none. An isolate of
    // its own group owns its pool and closes it here.
    if (isolateId != 1 || _spawner.isolates.isEmpty) {
      ComputePool.instance.close();
    }
  }

  /// the real address of [server], like `http://127.0.0.1:3000` or
  /// `http://[::]:3000` (all interfaces). `https://` for a TLS server.
  static String serverUrl(HttpServer server) {
    InternetAddress address = server.address;
    String host = address.type == InternetAddressType.IPv6
        ? '[${address.address}]'
        : address.address;
    return '${DoxServer.isTls(server) ? 'https' : 'http'}://$host:${server.port}';
  }

  bool _warnedWebSocketOrigin = false;

  /// the text of the warning of [warnWebSocketOrigin]
  static const String webSocketOriginWarning =
      '[server] WebSocket routes do not check the Origin header. Any '
      'website can open a socket with the cookie of a logged in user. To '
      'allow only your own sites, set AppConfig(webSocketAllowedOrigins: '
      "['https://app.example.com']), or allowedOrigins: on Route.websocket. "
      '[] allows the same host only.';

  /// print one warning to stderr when a `Route.websocket` route checks
  /// no `Origin`.
  /// Any site can then open a socket with the cookies of the user.
  void warnWebSocketOrigin() {
    if (_warnedWebSocketOrigin ||
        config.webSocketAllowedOrigins != null ||
        !Route().hasWebSocketWithoutOriginCheck) {
      return;
    }
    _warnedWebSocketOrigin = true;
    // stderr, not Logger: the logger is off by default
    stderr.writeln(webSocketOriginWarning);
  }

  /// the text of the warning of [warnIsolateSlots]
  static String isolateSlotsWarning(int isolates, int slots) {
    return '[server] $isolates isolates, but the Dart VM runs only $slots '
        'of them at the same time, so the server uses about $slots CPU '
        'cores. To use all of them, turn on CoreFlags(isolateGroups: true) '
        'and run the bundle of `dox build` on Linux. See '
        'https://dartondox.dev/latest/digging-deeper/deployment/'
        '#give-each-isolate-its-own-memory';
  }

  /// print one warning when the app has more [isolates] than the Dart
  /// VM runs at the same time ([slots]).
  void warnIsolateSlots(int isolates, int slots) {
    if (isolates <= slots) return;
    // stderr, not Logger: the logger is off by default
    stderr.writeln(isolateSlotsWarning(isolates, slots));
  }

  bool _warnedCorsCredentials = false;

  /// the text of the warning of [warnCorsCredentials]
  static const String corsCredentialsWarning =
      "[server] CORSConfig has origin '*' and credentials: true. "
      'Browsers reject this, so requests with cookies from other sites '
      "fail. List your sites in origin, eg. ['https://app.example.com'].";

  /// print one warning when the CORS config allows every origin with
  /// credentials. Browsers do not accept this. It does not change the
  /// headers Dox sends.
  void warnCorsCredentials() {
    CORSConfig cors = config.cors;
    dynamic origin = cors.origin;
    bool any = origin == '*' || (origin is List && origin.contains('*'));
    if (_warnedCorsCredentials || cors.credentials != true || !any) return;
    _warnedCorsCredentials = true;
    // stderr, not Logger: the logger is off by default
    stderr.writeln(corsCredentialsWarning);
  }

  /// sample keys from `.env.example` files, docs and test fixtures. they
  /// are public on GitHub, so anyone could sign tokens and cookies with
  /// them. keep old ones here: people may have copied them.
  static const List<String> _publicKeys = <String>[
    'ZrNbOZJAjC2MDzqehhsGV2DzFFI4pz5R',
    'KKep5qC6uHlAgrwaQTQewgMRSIqQnoj0',
    '4HyiSrq4N5Nfg6bOadIhbFEI8zbUkpxt',
    '3f9a1c7e5b2d4f6a8c0e1b3d5f7a9c2e',
    'I56ADIaMto31rXQVjS5Sqc9cp8vxgoBb',
    '00000000000000000000000000000000',
    'the-new-32-character-app-key....',
    'the-old-32-character-app-key....',
  ];

  /// stop at startup when `APP_KEY` is missing, not exactly 32
  /// characters, or a public sample key. a short or public key is easy
  /// to guess, so anyone can sign tokens and cookies.
  /// in development, local, test and testing it only logs a warning.
  void checkAppKey() {
    String key = config.appKey.trim();
    String message;
    if (key.isEmpty) {
      message =
          'APP_KEY is not set. Run `dox key:generate` and put the key in .env';
    } else if (_publicKeys.contains(key)) {
      message = 'APP_KEY is a public sample key. Run `dox key:generate` for a new one';
    } else if (utf8.encode(key).length != 32) {
      message = 'APP_KEY must be exactly 32 characters. Run `dox key:generate`';
    } else {
      return;
    }
    String env = Env.appEnv;
    if (!<String>['development', 'local', 'test', 'testing'].contains(env)) {
      throw StateError(message);
    }
    Logger.warn(message, null, 'server');
  }

  /// Add a global middleware from a package. Call it in the `setup()` of a
  /// [DoxProvider]. It runs on every route, before the app's own
  /// `globalMiddleware`. A second add of the same one is skipped. It takes
  /// the same kinds as `globalMiddleware`. Use a top-level function or a
  /// const instance, so a restart does not add it twice. The list is
  /// cleared at each start, before the providers run.
  /// Add it from a provider's `setup()`, which runs on every start.
  /// Anything added before the app starts is cleared.
  void addGlobalMiddleware(Object middleware) {
    GlobalMiddleware.add(middleware);
  }

  List<dynamic>? _allGlobalSource;
  int _allGlobalVersion = -1;
  List<dynamic> _allGlobal = const <dynamic>[];

  /// the middleware that packages added, then `config.globalMiddleware`.
  /// the same list is given until one of them changes.
  List<dynamic> get allGlobalMiddleware {
    List<Object> added = GlobalMiddleware.items;
    if (added.isEmpty) return config.globalMiddleware;
    if (!identical(_allGlobalSource, config.globalMiddleware) ||
        _allGlobalVersion != GlobalMiddleware.version) {
      _allGlobalSource = config.globalMiddleware;
      _allGlobalVersion = GlobalMiddleware.version;
      _allGlobal = <dynamic>[...added, ...config.globalMiddleware];
    }
    return _allGlobal;
  }

  /// ####### functions need to run on isolate #######

  /// add providers that run in every isolate when it starts
  void addProviders(List<DoxProvider> providers) {
    doxProviders.addAll(providers);
  }

  /// add a provider that runs in every isolate when it starts
  void addProvider(DoxProvider provider) {
    doxProviders.add(provider);
  }

  /// run `setup()` of every provider, register the routes, then run
  /// `boot()` of every provider
  /// this is internal core use only
  /// your app do not need to call this function
  Future<void> startProviders() async {
    ResumableStreams.instance.open();
    // a restart builds the package middleware again
    GlobalMiddleware.clear();
    _addContainerProviders();
    for (DoxProvider provider in doxProviders) {
      await provider.setup();
    }
    _registerRoute();
    _resolveControllers();
    checkIdempotentStores(Route().routes.followedBy(Route().fallbacks));
    checkSingleFlights(Route().routes.followedBy(Route().fallbacks));
    checkLanes(Route().routes.followedBy(Route().fallbacks));
    checkBatches(Route().routes.followedBy(Route().fallbacks));
    checkWebhooks(Route().routes);
    if (config.openApi.isEnabled) OpenApiDocument(config.openApi).register();
    for (DoxProvider provider in doxProviders) {
      await provider.boot();
    }
  }

  /// write `openapi.json` and `openapi.yaml` of the app routes into [dir].
  /// `bin/openapi.dart` calls this for `dox openapi:generate`.
  /// ```
  /// Dox().initialize(appConfig);
  /// await Dox().writeOpenApi('storage/openapi');
  /// ```
  /// [registry] is used only when the app config has no registry in
  /// `openApi:`. The `dox` command gives it the generated `openApiRegistry`.
  Future<List<File>> writeOpenApi(
    String dir, {
    OpenApiRegistry? registry,
  }) async {
    await _registerForDocs();
    return OpenApiDocument(_docsConfigFor(registry)).write(dir);
  }

  /// write a typed API client for the app routes into the file [path].
  /// Flutter and web apps call the routes with it, and a renamed field is
  /// a compile error there. It has the routes that the OpenAPI docs have.
  /// ```
  /// Dox().initialize(appConfig);
  /// await Dox().writeClient(ClientLanguage.dart, '../app/lib/api.dart');
  /// await Dox().writeClient(ClientLanguage.typescript, '../web/src/api.ts');
  /// ```
  /// [registry] is used only when the app config has no registry in
  /// `openApi:`. The `dox` command gives it the generated `openApiRegistry`.
  Future<File> writeClient(
    ClientLanguage language,
    String path, {
    OpenApiRegistry? registry,
  }) async {
    await _registerForDocs();
    // a WebSocket is not a request that a client function can send
    OpenApi docs = OpenApiDocument(_docsConfigFor(registry))
        .build(Route().routes.where((RouteData r) => !r.isWebSocket));
    // through text, so every map in it is a `Map<String, dynamic>`
    Map<String, dynamic> document = jsonDecode(docs.toJsonString());
    File file = File(path);
    await file.parent.create(recursive: true);
    return file.writeAsString(ClientGenerator(document).generate(language));
  }

  /// The OpenAPI config of the app, with [registry] when the app has none.
  /// The config of the app stays as it is.
  OpenApiConfig _docsConfigFor(OpenApiRegistry? registry) {
    OpenApiConfig now = config.openApi;
    if (registry == null || now.registry.operations.isNotEmpty) return now;
    return OpenApiConfig(
      enabled: now.enabled,
      info: now.info,
      servers: now.servers,
      securitySchemes: now.securitySchemes,
      securityByMiddleware: now.securityByMiddleware,
      registry: registry,
      ui: now.ui,
      scalar: now.scalar,
      pageTitle: now.pageTitle,
      include: now.include,
      exclude: now.exclude,
    );
  }

  /// the config that [_registerForDocs] registered the routes of
  AppConfig? _docsConfig;

  /// register the routes, with the ones that a provider adds. A second
  /// call for the same config does nothing, else each route is there twice.
  Future<void> _registerForDocs() async {
    if (identical(_docsConfig, config)) return;
    // a retry after an error finds the providers of the first try
    for (DoxProvider provider in config.providers) {
      if (!doxProviders.contains(provider)) addProvider(provider);
    }
    _addContainerProviders();
    for (DoxProvider provider in doxProviders) {
      await provider.setup();
    }
    _registerRoute();
    // last: set before an error, the retry would find no routes
    _docsConfig = config;
  }

  /// register the routes of the app routers and give them, without a
  /// server and without providers. `dox route:list` uses this.
  /// When `config.openApi` is on, the docs routes are in it too.
  /// Providers do not run, because their `setup()` may connect to a
  /// database or start a worker. So a route that a provider adds in
  /// `setup()` is not in the list.
  ///
  /// It is safe to call more than once. The route list is empty before
  /// and after the call, so a later [startServer] starts clean.
  /// Call it only before [startServer], never in a running app: it
  /// empties `Route()`, so the server would lose its routes.
  /// ```
  /// Dox().initialize(appConfig);
  /// AppRoutes routes = Dox().loadRoutes();
  /// ```
  AppRoutes loadRoutes() {
    _clearRoutes();
    try {
      _registerRoute();
      // like startProviders: the docs routes, when OpenAPI is on
      if (config.openApi.isEnabled) OpenApiDocument(config.openApi).register();
      Route route = Route();
      return AppRoutes(
        routes: List<RouteData>.of(route.routes),
        fallbacks: List<RouteData>.of(route.fallbacks),
        mounts: Map<String, RawRequestHandler>.of(route.mounts),
        mountsWithMiddleware: Set<String>.of(route.mountsWithMiddleware),
        statics: List<StaticFolder>.of(route.statics),
      );
    } finally {
      _clearRoutes();
    }
  }

  /// empty the routes, fallbacks, mounts and static folders
  void _clearRoutes() {
    // the docs routes are gone, so the next docs call registers them again
    _docsConfig = null;
    Route route = Route();
    route.setRoutes(<RouteData>[]);
    route.setFallbacks(<RouteData>[]);
    route.setStatics(<StaticFolder>[]);
    for (String prefix in route.mounts.keys.toList()) {
      Route.unmount(prefix);
    }
  }

  /// ################ end ###########

  /// read the parameter types of every controller once, at start.
  /// a type that is not known stops the server here, not on a request.
  void _resolveControllers() {
    for (RouteData route in Route().routes) {
      route.handler;
    }
    for (RouteData route in Route().fallbacks) {
      route.handler;
    }
  }

  /// add the providers of the container that are not in [doxProviders]
  /// yet. a listed provider of a container type becomes the container
  /// instance, so both are the same object.
  void _addContainerProviders() {
    Set<Type> listed = <Type>{};
    for (DoxProvider provider in doxProviders) {
      listed.add(provider.runtimeType);
      ioc.adopt(provider);
    }
    for (DoxProvider provider in ioc.providers) {
      if (listed.add(provider.runtimeType)) doxProviders.add(provider);
    }
  }

  /// the routers of the app config, then the ones of the container
  List<Router> _routers() {
    List<Router> routers = List<Router>.of(config.routers);
    Set<Type> listed = <Type>{for (Router r in routers) r.runtimeType};
    for (Router router in ioc.routers) {
      if (listed.add(router.runtimeType)) routers.add(router);
    }
    return routers;
  }

  /// register routes assign in app config
  void _registerRoute() {
    for (Router router in _routers()) {
      Route.prefix(router.prefix);
      Route.resetWithNewMiddleware(<dynamic>[
        ...allGlobalMiddleware,
        ...router.middleware,
      ]);
      router.register();
    }
    Route.prefix('');
    Route.resetWithNewMiddleware(<dynamic>[]);
  }
}

/// the routes of the app, from [Dox.loadRoutes]
class AppRoutes {
  const AppRoutes({
    required this.routes,
    required this.fallbacks,
    required this.mounts,
    required this.mountsWithMiddleware,
    this.statics = const <StaticFolder>[],
  });

  /// every route, in the order they were added
  final List<RouteData> routes;

  /// the routes added with `Route.fallback`
  final List<RouteData> fallbacks;

  /// prefix => handler, added with `Route.mount`
  final Map<String, RawRequestHandler> mounts;

  /// the prefixes of the mounts that run the global middleware first
  final Set<String> mountsWithMiddleware;

  /// the folders added with `Route.staticFiles`
  final List<StaticFolder> statics;
}
