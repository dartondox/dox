import 'dart:io';

import 'package:dox_core/constants/http_request_method.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_cors_handler.dart';
import 'package:dox_core/http/http_error_handler.dart';
import 'package:dox_core/http/http_request_handler.dart';
import 'package:dox_core/http/http_response_handler.dart';
import 'package:dox_core/http/http_static_handler.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/router/route_index.dart';
import 'package:dox_core/utils/utils.dart';

export 'package:dox_core/router/route_index.dart' show RouteMatch;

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
  RouteIndex index = Route().index;
  String? host = index.requestHost(req);
  String path = requestPath(req);
  RouteMatch? match = index.match(path, method ?? req.method, host);

  /// HEAD runs the GET route when there is no HEAD route.
  /// the server sends the status and headers, with no body.
  if (match == null && req.method == 'HEAD') {
    match = index.match(path, 'GET', host);
  }

  if (match == null) {
    /// answer preflight OPTIONS with 204 and cors headers.
    /// use cors setting of the route the browser is asking about.
    if (req.method == HttpRequestMethod.OPTIONS.name) {
      RouteData? target = index
          .match(
            path,
            req.headers.value('access-control-request-method') ?? '',
            host,
          )
          ?.route;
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
  RouteIndex index = Route().index;
  String path = requestPath(req);
  RouteMatch? fallback = index.fallback(req, path, host);
  if (fallback != null) {
    runRoute(req, fallback, body: body);
    return;
  }
  List<String> allow = index.allowedMethods(path, host);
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

/// Whether any method matches, before a method override reads the request body.
bool httpPathHasRoute(HttpRequest req) {
  RouteIndex index = Route().index;
  String? host = index.requestHost(req);
  return index.hasPath(requestPath(req), host);
}
