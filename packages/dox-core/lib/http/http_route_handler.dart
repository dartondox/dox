import 'dart:io';

import 'package:dox_core/constants/http_request_method.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_cors_handler.dart';
import 'package:dox_core/http/http_error_handler.dart';
import 'package:dox_core/http/http_request_handler.dart';
import 'package:dox_core/http/http_response_handler.dart';
import 'package:dox_core/http/http_static_handler.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/utils/utils.dart';

/// the route for a request, and its params (null for a route with none).
/// the params are not put on the shared [RouteData], so no copy of it is
/// made per request.
typedef RouteMatch = ({RouteData route, Map<String, dynamic>? params});

/// [method] is the method to match, when it is not the request method
/// (a `_method` form field, see `MethodOverride`).
///
/// [body] is a body that is already read. A fallback uses it, so it does
/// not read the request body a second time.
RouteMatch? httpRouteHandler(
  HttpRequest req, {
  String? method,
  RequestBody? body,
}) {
  /// read Host once. only domain routes need it.
  _routeIndex();
  String? host = _hasDomain ? req.headers.value(HttpHeaders.hostHeader) : null;
  String path = requestPath(req);
  RouteMatch? match = _getMatchRoute(path, method ?? req.method, host);

  /// HEAD runs the GET route when there is no HEAD route.
  /// the server sends the status and headers, with no body.
  if (match == null && req.method == 'HEAD') {
    match = _getMatchRoute(path, 'GET', host);
  }

  if (match == null) {
    /// answer preflight OPTIONS with 204 and cors headers.
    /// use cors setting of the route the browser is asking about.
    if (req.method == HttpRequestMethod.OPTIONS.name) {
      RouteData? target = _getMatchRoute(
        path,
        req.headers.value('access-control-request-method') ?? '',
        host,
      )?.route;
      httpCorsHandler(target?.corsEnabled, req);
      req.response.statusCode = HttpStatus.noContent;
      responseDataHandler(null, req);
    } else if (Route().statics.isNotEmpty &&
        (req.method == 'GET' || req.method == 'HEAD')) {
      _staticOrNotFound(req, host, method, body);
    } else {
      _notFound(req, host, method, body);
    }
  }
  return match;
}

/// a file of `Route.staticFiles`, else 404. Its own function: the
/// closures here would make a context on every [httpRouteHandler] call.
void _staticOrNotFound(
  HttpRequest req,
  String? host,
  String? method,
  RequestBody? body,
) {
  httpStaticHandler(req, Route().statics).then(
    (bool sent) {
      if (!sent) _notFound(req, host, method, body);
    },
    onError: (Object error, StackTrace stackTrace) {
      httpErrorHandler(req, error, stackTrace);
    },
  );
}

/// same path as a thrown 404, so the app ExceptionHandler and
/// responseHandler can format it. the default body is JSON.
/// when the path has routes for other methods, it is 405.
/// [method] is the `_method` override, when there is one.
void _notFound(
  HttpRequest req,
  String? host,
  String? method,
  RequestBody? body,
) {
  List<RouteData> fallbacks = Route().fallbacks;

  /// a plain fallback takes GET and HEAD only, so other methods skip the
  /// search unless a fallback with `when` is registered
  if (fallbacks.isNotEmpty &&
      (req.method == 'GET' || req.method == 'HEAD' || _anyWhen(fallbacks))) {
    RouteMatch? fallback = _fallbackFor(req, host);
    if (fallback != null) {
      runRoute(req, fallback, body: body);
      return;
    }
  }
  String path = requestPath(req);
  List<String> allow = _allowedMethods(path, host);
  httpErrorHandler(
    req,
    allow.isEmpty
        ? NotFoundHttpException(message: '${req.method} $path not found')
        : MethodNotAllowedHttpException(
            allow,
            message: '${method ?? req.method} is not allowed for $path',
          ),
    StackTrace.empty,
  );
}

List<RouteData>? _whenChecked;
int _whenCount = -1;
bool _whenAny = false;

/// true when a fallback has a `when` check. made again when the list
/// changes.
bool _anyWhen(List<RouteData> fallbacks) {
  if (!identical(fallbacks, _whenChecked) || fallbacks.length != _whenCount) {
    _whenChecked = fallbacks;
    _whenCount = fallbacks.length;
    _whenAny = fallbacks.any((RouteData r) => r.fallbackWhen != null);
  }
  return _whenAny;
}

/// the [Route.fallback] for [req]: the one with the longest prefix that
/// its path is under, and whose domain matches. A plain fallback takes
/// GET and HEAD only, one with `when` takes what `when` allows. null when
/// none. a prefix with a param, like `/{tenant}`, gives its params.
RouteMatch? _fallbackFor(HttpRequest req, String? host) {
  String path = sanitizeRoutePath(requestPath(req));
  bool getOrHead = req.method == 'GET' || req.method == 'HEAD';
  String? hostLower = host?.toLowerCase();
  String? hostName = hostLower == null ? null : _withoutPort(hostLower);
  RouteMatch? best;
  for (RouteData route in Route().fallbacks) {
    String want = route.path;
    String? domain = route.domainLower;
    if (domain != null && domain != hostLower && domain != hostName) continue;
    if (best != null && want.length <= best.route.path.length) continue;
    RegExp? pattern = route.pattern;
    Map<String, dynamic>? params;
    if (pattern == null) {
      bool under =
          want == '/' ||
          path == want ||
          (path.startsWith(want) && path.codeUnitAt(want.length) == 0x2F);
      if (!under) continue;
    } else {
      RegExpMatch? match = _prefixPattern(pattern).firstMatch(path);
      if (match == null) continue;
      params = _decodeParams(route, match);
      if (params == null) continue;
    }

    /// user code runs only for a fallback that can match
    FallbackCondition? when = route.fallbackWhen;
    if (when == null ? !getOrHead : !when(req)) continue;
    best = (route: route, params: params);
  }
  return best;
}

/// route regex => the same regex that also matches paths under it:
/// `^/([^/]+)$` gives `^/([^/]+)(?:/|$)`.
final Map<String, RegExp> _prefixPatterns = <String, RegExp>{};

RegExp _prefixPattern(RegExp pattern) {
  String source = pattern.pattern;
  return _prefixPatterns[source] ??= RegExp(
    '${source.substring(0, source.length - 1)}(?:/|\$)',
  );
}

/// true when a route of any method matches the path of [req]. with
/// `MethodOverride`, a POST to a path with no route at all is answered
/// without reading its body.
bool httpPathHasRoute(HttpRequest req) {
  Map<String, _MethodRoutes> index = _routeIndex();
  String? host = _hasDomain ? req.headers.value(HttpHeaders.hostHeader) : null;
  String path = requestPath(req);
  for (String method in index.keys) {
    if (_getMatchRoute(path, method, host) != null) return true;
  }
  return false;
}

/// the methods with a route for [path], eg. `['GET', 'HEAD', 'POST']`.
/// runs only for a request that matched no route.
List<String> _allowedMethods(String path, String? host) {
  List<String> allow = <String>[];
  for (String method in _byMethod.keys) {
    if (_getMatchRoute(path, method, host) != null) allow.add(method);
  }
  if (allow.contains('GET') && !allow.contains('HEAD')) allow.add('HEAD');
  return allow;
}

/// routes grouped by method, rebuilt when the route list changes.
/// keeps the registration order, so the first match still wins.
Map<String, _MethodRoutes> _byMethod = <String, _MethodRoutes>{};
List<RouteData>? _indexedList;
int _indexedLength = -1;
List<RouteData>? _indexedFallbacks;
int _indexedFallbackLength = -1;

/// true when any route or fallback has a domain. else Host is never read.
bool _hasDomain = false;

/// a path a param route matched, and its raw values
class _Seen {
  _Seen(this.route, this.values);

  final RouteData route;
  final List<String> values;
}

/// the routes of one method, plus a map for plain paths (no params).
class _MethodRoutes {
  final List<RouteData> list = <RouteData>[];

  /// path -> the first route with that exact path, when no route before
  /// it can match the same url (no param route or domain route before it
  /// matches the path). then a map lookup gives the same answer as the
  /// scan.
  /// The value is the match itself: a record made once, not per request.
  final Map<String, RouteMatch> exact = <String, RouteMatch>{};

  /// first path segment -> the routes that can match a url starting with
  /// it, in order. a route whose first segment is a param is in every
  /// list, and in [anyFirst].
  final Map<String, List<RouteData>> byFirst = <String, List<RouteData>>{};

  /// routes whose first segment is a param. used for a url whose first
  /// segment has no list in [byFirst].
  final List<RouteData> anyFirst = <RouteData>[];

  void build() {
    List<RouteData> before = <RouteData>[];
    for (RouteData route in list) {
      String path = route.path.trim();
      if (route.pattern == null && route.domain == null) {
        if (!before.any((RouteData r) => _canMatch(r, path))) {
          exact.putIfAbsent(path, () => (route: route, params: null));
        }
      } else {
        before.add(route);
      }
      String? first = _literalFirst(path);
      if (first != null) byFirst[first] ??= <RouteData>[];
    }
    for (RouteData route in list) {
      String? first = _literalFirst(route.path.trim());
      if (first != null) {
        byFirst[first]!.add(route);
      } else {
        anyFirst.add(route);
        for (List<RouteData> routes in byFirst.values) {
          routes.add(route);
        }
      }
    }
  }

  /// paths a param route matched (no domain routes): the same scan gives
  /// the same route again. Bounded: a client can send any path.
  /// ponytail: cleared when full; an LRU when apps see more than 1024
  /// hot param paths per method.
  final Map<String, _Seen> seen = <String, _Seen>{};

  static const int _seenMax = 1024;

  void remember(String path, RouteData route, List<String> values) {
    if (seen.length >= _seenMax) seen.clear();
    seen[path] = _Seen(route, values);
  }

  /// the routes to scan for [path], in registration order.
  List<RouteData> candidates(String path) {
    return byFirst[_firstSegment(path)] ?? anyFirst;
  }
}

/// true when [route] (a param or domain route) can match [path].
bool _canMatch(RouteData route, String path) {
  RegExp? pattern = route.pattern;
  if (pattern == null) return route.path.trim() == path;
  return pattern.hasMatch(path);
}

/// `/users/{id}` gives `users`. null when the first segment has a param.
String? _literalFirst(String path) {
  String first = _firstSegment(path);
  return first.contains('{') ? null : first;
}

/// `/users/5` gives `users`, `/` gives an empty string.
String _firstSegment(String path) {
  int start = path.startsWith('/') ? 1 : 0;
  int end = path.indexOf('/', start);
  return path.substring(start, end == -1 ? path.length : end);
}

Map<String, _MethodRoutes> _routeIndex() {
  Route router = Route();
  List<RouteData> routes = router.routes;
  List<RouteData> fallbacks = router.fallbacks;
  if (!identical(routes, _indexedList) ||
      routes.length != _indexedLength ||
      !identical(fallbacks, _indexedFallbacks) ||
      fallbacks.length != _indexedFallbackLength) {
    Map<String, _MethodRoutes> index = <String, _MethodRoutes>{};
    bool hasDomain = false;
    for (RouteData route in routes) {
      route.path = sanitizeRoutePath(route.path);
      hasDomain = hasDomain || route.domain != null;
      (index[route.method.toUpperCase()] ??= _MethodRoutes()).list.add(route);
    }
    for (RouteData fallback in fallbacks) {
      hasDomain = hasDomain || fallback.domain != null;
    }
    for (_MethodRoutes group in index.values) {
      group.build();
    }
    _byMethod = index;
    _hasDomain = hasDomain;
    _indexedList = routes;
    _indexedLength = routes.length;
    _indexedFallbacks = fallbacks;
    _indexedFallbackLength = fallbacks.length;
  }
  return _byMethod;
}

/// get matched route from the list
/// method, domain, path
RouteMatch? _getMatchRoute(String inputRoute, String method, String? domain) {
  Map<String, _MethodRoutes> index = _routeIndex();

  /// methods are almost always upper case already
  _MethodRoutes? group = index[method] ?? index[method.toUpperCase()];
  if (group == null) return null;

  inputRoute = sanitizeRoutePath(inputRoute).trim();
  RouteMatch? exact = group.exact[inputRoute];
  if (exact != null) return exact;
  // a path seen before: its route and values, with no scan. Each request
  // still gets its own params map.
  _Seen? seen = group.seen.isEmpty ? null : group.seen[inputRoute];
  if (seen != null) {
    Map<String, dynamic>? params = _paramsOf(seen.route, seen.values);
    if (params != null) return (route: seen.route, params: params);
  }
  String? host = domain?.toLowerCase();
  String? hostName = host == null ? null : _withoutPort(host);

  for (RouteData route in group.candidates(inputRoute)) {
    /// a domain route needs a matching Host. no Host means no match.
    /// the route domain may have a port (`localhost:3000`) or not.
    String? want = route.domainLower;
    if (want != null) {
      if (host == null || (want != host && want != hostName)) continue;
    }

    /// route without params, eg. /api/example
    RegExp? pattern = route.pattern;
    if (pattern == null) {
      if (route.path.trim() == inputRoute) {
        return (route: route, params: null);
      }
      continue;
    }

    /// when route have params
    /// eg. /api/admin/{adminId}. a url without the plain text before the
    /// first param can not match, so the regex is skipped.
    String? prefix = route.matchPrefix;
    if (prefix != null && !inputRoute.startsWith(prefix)) continue;

    /// a route of plain parts and whole params needs no regex
    if (route.hasSegments) {
      List<String>? values = route.matchSegments(inputRoute);
      if (values == null) continue;
      Map<String, dynamic>? params = _paramsOf(route, values);
      if (params == null) continue;
      if (route.rememberPaths && !_hasDomain && inputRoute.length <= 256) {
        group.remember(inputRoute, route, values);
      }
      return (route: route, params: params);
    }
    RegExpMatch? match = pattern.firstMatch(inputRoute);
    if (match != null) {
      Map<String, dynamic>? params = _decodeParams(route, match);
      if (params == null) continue;
      return (route: route, params: params);
    }
  }
  return null;
}

/// the params of [match], URL-decoded: `/users/a%20b` gives `'a b'`.
/// null when a param can not be decoded (eg. `%ff` is not UTF-8),
/// so the route does not match and the client gets 404.
/// Also null when a decoded param no longer matches its `Route.where`
/// regex (eg. `[^/]+` and `..%2F..` gives `../..`).
Map<String, dynamic>? _decodeParams(RouteData route, RegExpMatch match) {
  int count = route.paramNames.length;
  return _paramsOf(route, <String?>[
    for (int i = 1; i <= count; i++) match.group(i),
  ]);
}

/// like [_decodeParams], for the param [values] in the order of the names.
Map<String, dynamic>? _paramsOf(RouteData route, List<String?> values) {
  List<String> names = route.paramNames;
  Map<String, dynamic> params = <String, dynamic>{};
  for (int i = 0; i < names.length; i++) {
    String? value = values[i];
    if (value != null && value.contains('%')) {
      try {
        value = Uri.decodeComponent(value);
      } on ArgumentError {
        return null;
      } on FormatException {
        /// valid `%` codes, but not UTF-8, eg. `%ff`
        return null;
      }
      RegExp? check = route.whereCheck(names[i]);
      if (check != null && !check.hasMatch(value)) return null;
    }
    params[names[i]] = value;
  }
  return params;
}

/// `example.com:3000` gives `example.com`, `[::1]:3000` gives `[::1]`.
String _withoutPort(String host) {
  int end = host.startsWith('[') ? host.indexOf(']') + 1 : 0;
  int colon = host.indexOf(':', end);
  return colon == -1 ? host : host.substring(0, colon);
}
