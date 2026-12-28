import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/isolate/compute_pool.dart';
import 'package:dox_core/isolate/isolate_interfaces.dart';
import 'package:dox_core/isolate/isolate_spawner.dart';
import 'package:dox_core/isolate/stream_directory.dart';
import 'package:dox_core/middleware/rate_limit_counter.dart';
import 'package:dox_core/server/dox_server.dart';
import 'package:dox_core/session/session_memory_store.dart';

/// process middleware and controller and sent data via sentPort
void isolateHandler(IsolateSpawnParameter param) async {
  /// the main isolate stops this isolate with it, also during its start
  RawReceivePort stop = IsolateSpawner.takeStop(param.control);

  /// before `Dox()` reads `.env`: read it like the main isolate
  Env.flags = CoreFlags(envExpand: param.envExpand);

  /// send port of main isolate
  AppConfig appConfig = param.config;
  List<DoxProvider> providers = param.providers;

  /// creating dox in new isolate;
  Dox().isolateId = param.isolateId;
  Dox().isolateCount = param.isolateCount;
  Dox().isPrimary = false;
  Dox().isWebServer = true;

  /// RateLimit counts live in the main isolate
  RateLimitCounter.instance.connect(param.rateLimitPort);

  /// sessions of a memory cache store live in the main isolate
  SessionMemoryStore.instance.connect(param.sessionPort);

  /// the main isolate knows which isolate has which resumable stream
  StreamDirectory.instance.connect(param.streamsPort);
  IsolateBus.instance.connect(param.busPort, param.isolateId);
  ComputePool.instance.connect(param.computePort);
  Dox().initialize(appConfig);
  Dox().addProviders(providers);

  /// register routes
  Route().setRoutes(param.routes);
  Route().setFallbacks(param.fallbacks.toList());
  Route().setStatics(param.statics);
  Route().setBindings(Map<String, RouteBinding>.of(param.bindings));

  /// starting registered providers in new isolate;
  await Dox().startProviders();
  await IsolateSpawner.parkIfEnded();

  /// starting server in new isolate
  DoxServer().setResponseHandler(param.config.responseHandler);

  await DoxServer().listen(
    DoxServer.portFor(appConfig.serverPort),
    address: DoxServer.hostFor(appConfig.host),
    additionalPorts: appConfig.additionalPorts,
    ports: appConfig.ports,
    server: param.server,
  );

  await IsolateSpawner.parkIfEnded();
  stop.keepIsolateAlive = true;
  param.control?.send(true);
}
