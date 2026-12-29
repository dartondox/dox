import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/http/http_response_handler.dart';
import 'package:dox_core/http/request/http_request_body.dart';
import 'package:dox_core/http/request/upload_temp_files.dart';
import 'package:dox_validation/dox_validation.dart' as dv;

/// Every error of a request comes here. The `ExceptionHandler` of
/// `AppConfig` reports it and decides the response.
void httpErrorHandler(HttpRequest req, Object error, StackTrace stackTrace) {
  /// the request failed: its upload temp files can go (after the answer)
  if (AfterResponse.enabled) AfterResponse.handlerEnded();
  releaseTempFiles(req);
  try {
    httpResponseHandler(renderError(req, error, stackTrace), req);
  } catch (sendError, sendStack) {
    /// the error answer failed too (eg. a bad header). report it and
    /// send a plain 500, so the client never waits for a timeout.
    try {
      ExceptionHandler.reportVia(
        Dox().config.exceptionHandler,
        sendError,
        sendStack,
      );
    } catch (_) {
      Logger.danger(
        'Sending the error failed: $sendError\n$sendStack',
        null,
        'error',
      );
    }
    _plainError(req.response);
  }
}

/// a bare 500 with none of the headers and cookies set so far. When the
/// head is already sent, it only closes the response.
///
/// The cookies go too: a cookie that the server refuses (eg. a line break
/// in its domain) made the first answer fail, and it would make this one
/// fail the same way. Then the client got no answer at all.
void _plainError(HttpResponse res) {
  if (headSent(res)) {
    _endQuietly(res);
    return;
  }
  try {
    res.headers.clear();
    res.cookies.clear();
    res.statusCode = HttpStatus.internalServerError;
    res.headers.contentType = ContentType.text;
    res.add(_plainErrorBody);
  } catch (_) {
    /// the head is already sent
  }
  _endQuietly(res);
}

/// ends [res]. it may be closed already, or the client gone.
void _endQuietly(HttpResponse res) {
  try {
    endResponse(res);
  } catch (_) {
    /// client already gone
  }
}

final List<int> _plainErrorBody = 'Internal Server Error'.codeUnits;

/// true once any route has a renderer (`Route.renderErrorsWith`, kept in
/// `RequestState.withRenderer`). Until then no error pays for the lookup.
bool _renderersUsed = false;

/// keep [doxReq] so an error of [req] goes to the renderer of its route.
/// Only for a route that has one.
void keepForErrorRenderer(HttpRequest req, DoxRequest doxReq) {
  _renderersUsed = true;
  RequestState.of(req).withRenderer = doxReq;
}

/// true when [req] already has its request kept for the renderer
bool errorRendererReady(HttpRequest req) {
  return _renderersUsed && RequestState.peek(req)?.withRenderer != null;
}

/// Report [error] and give the response for it, from the
/// `ExceptionHandler` of `AppConfig`. It is not sent yet. With [report]
/// false it is not reported: another request did that for the same error.
dynamic renderError(
  HttpRequest req,
  Object error,
  StackTrace stackTrace, {
  bool report = true,
}) {
  return readBadBodyAsEmpty(
    req,
    () => _renderError(req, error, stackTrace, report),
  );
}

dynamic _renderError(
  HttpRequest req,
  Object error,
  StackTrace stackTrace,
  bool report,
) {
  /// `schema.parse()` in a controller: answer 422 like `req.validate()`
  if (error is dv.ValidationException) {
    error = ValidationException(message: error.errors, issues: error.issues);
  }

  if (error is JsonUnsupportedObjectError &&
      RequestState.peek(req)?.hasInfinity == true &&
      _isInfinity(error)) {
    error = _infinityInBody(req);
  }
  ExceptionHandler handler = Dox().config.exceptionHandler;
  dynamic payload = error;
  try {
    /// 4xx answers are the client's fault, only 5xx are reported
    if (report && (error is! IHttpException || error.code >= 500)) {
      ExceptionHandler.reportVia(handler, error, stackTrace, req);
    }

    /// the head is out (a flush or a stream, eg. server-sent events): the
    /// status and headers can not change, and an error text would land
    /// inside the body. the error is reported, and the answer just ends.
    /// the same when the handler took over and started its answer.
    if (responseTakenOver(req)) {
      /// took over, started its answer, then threw. Nothing else ends a
      /// taken over answer, so end it here or the client waits forever.
      if (answerStarted(req.response)) {
        _endQuietly(req.response);
        return null;
      }

      /// took over, then threw before it wrote anything: Dox answers
      releaseTakeOver(req);
    }
    if (headSent(req.response)) return null;

    /// the route renders its own errors (`Route.renderErrorsWith`)
    DoxRequest? doxReq = _renderersUsed
        ? RequestState.peek(req)?.withRenderer
        : null;
    RouteErrorRenderer? renderer = doxReq?.route.errorRenderer;
    if (renderer != null) {
      DoxResponse? custom = renderer(error, doxReq!);
      if (custom != null) return custom;
      if (responseTakenOver(req)) return null;
    }
    payload = handler.render(error, req);
  } catch (handlerError, handlerStack) {
    /// a broken handler must not leave the client waiting.
    /// send the default answer for the first error.
    Logger.danger(
      'ExceptionHandler failed: $handlerError\n$handlerStack',
      null,
      'error',
    );
  }
  if (identical(payload, error)) payload = _htmlPage(req, error, stackTrace);
  return payload;
}

/// The 400 for an answer with a number like `1e309` of the body: `Infinity`
/// has no JSON text, and the client sent it.
///
/// Code of the app can also make an `Infinity`, and Dox can not tell which one
/// is in the answer. A 4xx is not reported, so the log gets a line.
BadRequestException _infinityInBody(HttpRequest req) {
  const String message = 'The body has a number that is too large';
  Logger.warn(
    '${req.method} ${req.uri.path} got 400: $message, and the answer has '
        'Infinity. If your code made this Infinity, it is an error in the app.',
    null,
    'error',
  );
  return BadRequestException(message: message);
}

/// true when `Infinity` made [error]. An object that holds it gives an error
/// around the first one.
bool _isInfinity(JsonUnsupportedObjectError error) {
  Object? cause = error;
  while (cause is JsonUnsupportedObjectError) {
    Object? value = cause.unsupportedObject;
    if (value is double) return value.isInfinite;
    cause = cause.cause;
  }
  return false;
}

/// the HTML error page of `AppConfig.htmlErrors`, or [error] itself (the
/// JSON answer) when it is off, the client wants JSON, or it is a
/// validation error (it keeps its 422 JSON or its redirect).
Object _htmlPage(HttpRequest req, Object error, StackTrace stackTrace) {
  AppConfig config = Dox().config;
  if (!config.htmlErrors || error is ValidationException) return error;
  try {
    if (DoxRequest.expectsJsonFor(req.headers)) return error;
    int status = error is IHttpException
        ? error.code
        : HttpStatus.internalServerError;
    DoxResponse page = response(
      config.errorPage(status, error, stackTrace, showErrors()),
    ).statusCode(status).contentType(ContentType.html);
    if (error is HttpStatusException) page.withHeaders(error.headers);
    return page;
  } catch (pageError, pageStack) {
    /// a repeated header or a broken renderer: send the JSON answer
    Logger.danger(
      'The error page failed: $pageError\n$pageStack',
      null,
      'error',
    );
    return error;
  }
}
