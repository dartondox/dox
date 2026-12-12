import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';

/// a function that gets each reported error, see [ExceptionHandler.listen]
typedef ErrorListener = void Function(Object error, StackTrace stackTrace);

/// The one place that turns a thrown error into a response.
///
/// Extend it and set it in `AppConfig(exceptionHandler: ...)`.
/// ```
/// class AppExceptionHandler extends ExceptionHandler {
///   @override
///   void report(Object error, StackTrace stackTrace) {
///     sentry.captureException(error, stackTrace: stackTrace);
///   }
///
///   @override
///   dynamic render(Object error, HttpRequest req) {
///     if (error is PaymentRequiredException) {
///       return response({'message': 'Please pay'}).statusCode(402);
///     }
///     return super.render(error, req);
///   }
/// }
/// ```
class ExceptionHandler {
  const ExceptionHandler();

  static final List<ErrorListener> _listeners = <ErrorListener>[];

  /// Run [listener] for every error that Dox reports while it serves
  /// requests (the same errors as [report]: not a 4xx `IHttpException`),
  /// eg. for a debug tool: errors of a controller or a middleware, of a
  /// streamed body, of a `terminate` step, of `AfterResponse` work and
  /// async errors that nobody caught. It runs before [report]. For an
  /// error of a controller, a middleware, a health check or
  /// `AfterResponse` work it runs in the zone of the request. An error of
  /// a streamed body, of a `terminate` step or an async error that nobody
  /// caught comes after the request, outside its zone. An error in
  /// [listener] is dropped: it never changes the answer.
  /// ```
  /// ExceptionHandler.listen(onError);
  /// void onError(Object error, StackTrace stack) => print(error);
  /// ```
  static void listen(ErrorListener listener) => _listeners.add(listener);

  /// stop calling [listener]. False when it was not listening.
  static bool removeListener(ErrorListener listener) =>
      _listeners.remove(listener);

  /// Tell the listeners of [listen] about [error]. Not for app code:
  /// Dox calls it through [reportVia].
  static void notifyListeners(Object error, StackTrace stackTrace) {
    if (_listeners.isEmpty) return;
    // a copy: a listener may remove itself
    for (ErrorListener listener in List<ErrorListener>.of(_listeners)) {
      try {
        listener(error, stackTrace);
      } catch (_) {
        // a listener never changes the answer
      }
    }
  }

  /// Dox reports an error through this: it tells the listeners, then
  /// calls [report] (or [reportFor] with [req]). The default [report]
  /// and [reportFor] then do not tell them again. Not for app code.
  static void reportVia(
    ExceptionHandler handler,
    Object error,
    StackTrace stackTrace, [
    HttpRequest? req,
  ]) {
    if (_listeners.isEmpty) {
      req == null
          ? handler.report(error, stackTrace)
          : handler.reportFor(req, error, stackTrace);
      return;
    }
    notifyListeners(error, stackTrace);
    // the mark rides in a zone, so it also holds after an await in an
    // async override of report(). The zone is made only with listeners.
    runZoned(
      () => req == null
          ? handler.report(error, stackTrace)
          : handler.reportFor(req, error, stackTrace),
      zoneValues: <Object, Object>{_toldKey: error},
    );
  }

  /// zone key of the error that the report of this zone told already
  static final Object _toldKey = Object();

  /// tell the listeners unless the report of this zone told them
  static void _tellOnce(Object error, StackTrace stackTrace) {
    if (_listeners.isEmpty || identical(error, Zone.current[_toldKey])) return;
    notifyListeners(error, stackTrace);
  }

  /// The `X-Request-Id` of the request whose error is being reported
  /// (see `RequestId`). It is set only while [report] runs for an error
  /// of a request. Read it at the start of [report], before any `await`.
  /// ```
  /// sentry.captureException(error, hint: ExceptionHandler.requestId);
  /// ```
  static String? get requestId => _requestId;
  static String? _requestId;

  /// Log the error. Dox calls it for every error, except an
  /// `IHttpException` with a 4xx code (those are normal answers like 404
  /// or 422). It is also called for errors outside a request, like a
  /// future that nobody awaited.
  /// The default prints the error and the stack with the logger, and the
  /// [requestId] when there is one.
  ///
  /// The default also tells the listeners of [listen], for code that
  /// calls [report] or [reportFor] itself (a package, a GraphQL
  /// resolver). Dox tells them before it calls [report], so an
  /// override that does not call `super.report` still has them.
  void report(Object error, StackTrace stackTrace) {
    _tellOnce(error, stackTrace);
    String? id = _requestId;
    Logger.warn(id == null ? error : '[request $id] $error', null, 'error');
    Logger.danger(stackTrace.toString(), null, 'error');
  }

  /// [report] for an error of [req], with [requestId] set while it runs.
  void reportFor(HttpRequest req, Object error, StackTrace stackTrace) {
    _requestId = req.response.headers.value(RequestId.header);
    if (_listeners.isEmpty || identical(error, Zone.current[_toldKey])) {
      try {
        report(error, stackTrace);
      } finally {
        _requestId = null;
      }
      return;
    }
    // told here once, also when an override of report() does not call
    // super.report()
    notifyListeners(error, stackTrace);
    try {
      runZoned(
        () => report(error, stackTrace),
        zoneValues: <Object, Object>{_toldKey: error},
      );
    } finally {
      _requestId = null;
    }
  }

  /// What to send for [error]. Return anything a controller can return:
  /// a `DoxResponse`, a map, a string. Return [error] itself (the
  /// default) for the default answer:
  ///
  /// - an `IHttpException` gets its own status and
  ///   `{"code": ..., "message": ...}`. Validation errors get 422.
  /// - a validation error on a request with a session
  ///   (`SessionMiddleware`) that does not want JSON (a form post, an
  ///   Inertia request) flashes the `errors` and the old input, and
  ///   redirects back. See `Session.flashErrors`.
  /// - any other error gets 500 with
  ///   `{"code": "server_error", "message": "Server Error"}`. When
  ///   `APP_ENV` is `development` or `local`, the error text is sent
  ///   instead.
  ///
  /// The `responseHandler` of `AppConfig` still runs after it.
  dynamic render(Object error, HttpRequest req) {
    if (error is ValidationException) {
      DoxRequest? doxReq = SessionMiddleware.requestOf(req);
      if (doxReq != null && !doxReq.expectsJson()) {
        doxReq.session.flashErrors(error.message, input: doxReq.all());
        return back(doxReq);
      }
    }
    return error;
  }
}
