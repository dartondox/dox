import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_static_handler.dart';
import 'package:dox_core/router/route_data.dart';

class IsolateSpawnParameter {
  final int isolateId;
  final AppConfig config;
  final List<DoxProvider> providers;
  final List<RouteData> routes;

  /// routes from `Route.fallback`
  final List<RouteData> fallbacks;

  /// folders from `Route.staticFiles`
  final List<StaticFolder> statics;

  /// binders from `Route.bind`
  final Map<String, RouteBinding> bindings;

  /// the isolate sends its own [SendPort] here once it serves requests.
  /// The main isolate sends a stop message to it on shutdown.
  final SendPort? control;

  /// the port of the main isolate that keeps the `RateLimit` counts,
  /// see `RateLimitCounter`
  final SendPort? rateLimitPort;

  /// the port of the main isolate that keeps the sessions of a `memory`
  /// cache store, see `SessionMemoryStore`
  final SendPort? sessionPort;

  /// the port of the main isolate that knows the owner of each resumable
  /// stream, see `StreamDirectory`
  final SendPort? streamsPort;

  /// the hub of the main isolate, see `IsolateBus`
  final SendPort? busPort;

  /// the worker pool of the main isolate, see `Dox().compute`
  final SendPort? computePort;

  /// see `Dox().isolateCount`
  final int isolateCount;

  /// true when the main isolate read `.env` with `CoreFlags.envExpand`.
  /// Statics are not shared between isolates, so the new isolate sets
  /// `Env.flags` from it before it reads `.env`.
  final bool envExpand;

  /// the server of `startServer(server:)`, null for the default one
  final ServerAdapter? server;

  const IsolateSpawnParameter(
    this.isolateId,
    this.config,
    this.providers, {
    this.routes = const <RouteData>[],
    this.fallbacks = const <RouteData>[],
    this.statics = const <StaticFolder>[],
    this.bindings = const <String, RouteBinding>{},
    this.control,
    this.rateLimitPort,
    this.sessionPort,
    this.streamsPort,
    this.busPort,
    this.computePort,
    this.isolateCount = 1,
    this.envExpand = false,
    this.server,
  });
}
