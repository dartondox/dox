import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart';
import 'package:dox_core/middleware/webhook.dart' show WebhookReceiver;
import 'package:dox_core/router/route_path.dart';

class RouteData {
  final String method;
  String _path;
  String get path => _path;
  set path(String value) {
    if (_path == value) return;
    _path = value;
    _template = null;
    _routingRevision++;
  }

  static int _routingRevision = 0;

  /// Changes to a registered template also invalidate compiled indexes.
  static int get routingRevision => _routingRevision;
  final dynamic controllers;

  /// set by `Route.get(...).name('users.show')`, see `Route.url`
  String? name;

  /// middleware from groups and routers (`Route.middleware`, global
  /// middleware). they are also the first items of [controllers].
  List<dynamic> preMiddleware;

  /// request body schema for the OpenAPI docs, from the `body:` option.
  /// any object with `toJsonSchema()`, like a `dox_validation` schema.
  Object? body;

  final String? domain;

  /// true for a route added with `Route.websocket`
  bool isWebSocket = false;

  /// the checks of a route added with `Route.webhook`
  WebhookReceiver? webhook;

  /// renders the errors of this route, see `Route.renderErrorsWith`
  RouteErrorRenderer? errorRenderer;

  /// keep the matched paths of this route, see `Route.rememberPaths`
  bool rememberPaths = false;

  /// for a `Route.fallback` with `when`: runs for any method when it
  /// gives true. null: GET and HEAD only.
  FallbackCondition? fallbackWhen;

  /// [domain] in lower case, made once.
  late final String? domainLower = domain?.toLowerCase();
  final bool? corsEnabled;

  ControllerPlan? _handler;
  bool _handlerRead = false;

  /// How to call the controller (the last function of [controllers]),
  /// read once. Null when the route has no controller function.
  /// Throws a [StateError] when a parameter type is not known.
  ControllerPlan? get handler {
    if (!_handlerRead) {
      Function? fn = action;
      _handler = fn == null ? null : ControllerPlan.of(fn, this);
      _handlerRead = true;
    }
    return _handler;
  }

  bool? _usesNext;

  /// True when a middleware of this route takes a `next`
  /// ([IDoxNextMiddleware] or a [NextMiddlewareFunction]). Read once.
  bool get usesNext {
    return _usesNext ??= _findNext();
  }

  bool _findNext() {
    Object? list = controllers;
    if (list is! List<dynamic>) return false;
    for (int i = 0; i < list.length; i++) {
      Object? item = list[i];
      if (item is IDoxNextMiddleware) return true;
      if (i < list.length - 1 && item is NextMiddlewareFunction) return true;
    }
    return false;
  }

  /// The [PriorityLane] after the [SingleFlight] of this route, or null.
  /// Read once.
  late final PriorityLane? laneOfMerge = _findLaneOfMerge();

  PriorityLane? _findLaneOfMerge() {
    Object? list = controllers;
    if (list is! List<dynamic>) return null;
    int merge = list.indexWhere((dynamic item) => item is SingleFlight);
    if (merge < 0) return null;
    return list.skip(merge).whereType<PriorityLane>().firstOrNull;
  }

  List<IDoxTerminableMiddleware>? _terminable;

  /// The middleware of this route with a `terminate` step
  /// ([IDoxTerminableMiddleware]), in order. Read once. Empty for most
  /// routes.
  List<IDoxTerminableMiddleware> get terminable {
    return _terminable ??= _findTerminable();
  }

  List<IDoxTerminableMiddleware> _findTerminable() {
    Object? list = controllers;
    if (list is! List<dynamic>) return const <IDoxTerminableMiddleware>[];
    List<IDoxTerminableMiddleware> found = <IDoxTerminableMiddleware>[
      for (Object? item in list)
        if (item is IDoxTerminableMiddleware) item,
    ];
    return found.isEmpty ? const <IDoxTerminableMiddleware>[] : found;
  }

  Function? _action;
  bool _actionRead = false;

  /// The function that handles the request, read once: the last function
  /// of [controllers], or the controller method that a
  /// [ControllerAction] (`Route.get<C>(path, (C c) => c.index)`) or a
  /// `(C c) => c.index` function picks. The controller comes from the
  /// container. Null when the route has no controller function.
  Function? get action {
    if (!_actionRead) {
      Object? list = controllers;
      Object? last = list is List<dynamic> && list.isNotEmpty
          ? list.last
          : null;
      String where = '$method $path';
      if (last is ControllerAction) {
        _action = last.resolve(Dox().ioc, where);
      } else if (last is Function) {
        _action = ControllerTypes.select(last, Dox().ioc, where) ?? last;
      }
      _actionRead = true;
    }
    return _action;
  }

  RouteData({
    required this.method,
    required this._path,
    required this.controllers,
    this.corsEnabled,
    this.preMiddleware = const <dynamic>[],
    this.domain,
    this.body,
  });

  RoutePath? _template;
  RoutePath get template => _template ??= RoutePath(path, wheres);

  /// The full-path regex and ordered capture names used by Dox tooling.
  RegExp? get pattern => template.pattern;
  String? get matchPrefix => template.matchPrefix;
  List<String> get paramNames => template.names;
  bool get hasSegments => template.hasSegments;
  List<String>? matchSegments(String path) => template.matchSegments(path);

  Map<String, String>? wheres;

  void where(String param, String regex) {
    (wheres ??= <String, String>{})[param] = _withoutAnchors(regex);
    _template = null;
    _routingRevision++;
  }

  RegExp? whereCheck(String param) => template.whereCheck(param);

  /// `^[0-9]+$` gives `[0-9]+`. An escaped `\$` at the end stays.
  static String _withoutAnchors(String regex) {
    if (regex.startsWith('^')) regex = regex.substring(1);
    if (regex.endsWith(r'$')) {
      int slashes = 0;
      for (int i = regex.length - 2; i >= 0 && regex[i] == r'\'; i--) {
        slashes++;
      }
      if (slashes.isEven) regex = regex.substring(0, regex.length - 1);
    }
    return regex;
  }
}
