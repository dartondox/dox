import 'dart:async';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart' show isErrorAnswer;
import 'package:dox_core/http/http_response_handler.dart' show answerStarted;
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/http/response/dox_response.dart' show saveResponse;

/// Gives a text that tells who the user of a request is, eg. the user id.
/// Null (or an empty text) for a guest.
typedef RequestUser = String? Function(DoxRequest req);

/// What [Idempotent] and [SingleFlight] share: when two requests are the
/// same, and a copy of an answer for another request. Not exported.
class SameRequest {
  const SameRequest._();

  /// The headers that can hold a login. They are compared when nothing
  /// else tells who the user is.
  static const List<String> _loginHeaders = <String>[
    HttpHeaders.authorizationHeader,
    HttpHeaders.cookieHeader,
    'x-api-key',
  ];

  /// The texts that must be equal in two requests that are the same:
  /// method, path, query, host, user and [headers]. Not the body.
  /// [everyone] leaves the user out. With [compareLogin] the login headers
  /// must be the same for a user of `req.auth` too: two tokens of one user
  /// can have different abilities. [option] is the name of the route
  /// method with the `user:` option, for the error text.
  static List<String> parts(
    DoxRequest req, {
    required RequestUser? user,
    required List<String> headers,
    required String option,
    bool everyone = false,
    bool compareLogin = false,
  }) {
    return <String>[
      req.method,
      req.httpRequest.uri.toString(),
      ...userParts(
        req,
        user: user,
        headers: headers,
        option: option,
        everyone: everyone,
        compareLogin: compareLogin,
      ),
    ];
  }

  /// The [parts] that tell the user: not the method, the path and the query.
  /// `resumableStream` uses it alone.
  static List<String> userParts(
    DoxRequest req, {
    required RequestUser? user,
    required String option,
    List<String> headers = const <String>[],
    bool everyone = false,
    bool compareLogin = false,
  }) {
    List<String>? login = everyone ? null : _login(req, user, option);
    return <String>[
      // the count first, so a guest can never look like a user
      '${login?.length ?? 0}',
      ...?login,
      for (String name in <String>[
        HttpHeaders.hostHeader,
        if (!everyone && (login == null || (compareLogin && user == null)))
          ..._loginHeaders,
        ...headers,
      ])
        (req.httpHeaders[name] ?? const <String>[]).join('\n'),
    ];
  }

  /// What tells the user of [req], or null for a guest. Throws for a login
  /// with no id.
  static List<String>? _login(
    DoxRequest req,
    RequestUser? user,
    String option,
  ) {
    if (user != null) {
      String? id = user(req);
      return id == null || id.isEmpty ? null : <String>[id];
    }
    IAuth? auth = req.auth;
    if (auth == null) return null;
    Object? id = auth.id();
    if (id == null || '$id'.isEmpty) {
      if (!auth.isLoggedIn()) return null;
      // Not a guest: the login can be in a header that is not compared, and
      // then another user would get the answer of this one.
      throw StateError(
        'Route ${req.route.method} ${req.route.path}: Dox can not tell who '
        'the user is, because the id() of ${auth.runtimeType} gives nothing. '
        'Set user: on .$option() (or on its middleware), a function that '
        'gives the user id.',
      );
    }
    // the type too: an `Admin` 5 is not the `User` 5 of another guard
    return <String>['${auth.user<Object>().runtimeType}', '$id'];
  }

  /// Keep the claim of [req] on [key] when it waits in a `PriorityLane`:
  /// [ttl] then starts again with the run. The claim can end in the queue.
  /// When another request has the key by then, [req] must not run too: it
  /// gets the error of [inUse]. [owner] is [claim], or its `owner`.
  static void keepClaim(
    DoxRequest req,
    CacheStore store,
    String key, {
    required Object claim,
    required String owner,
    required Duration ttl,
    required HttpStatusException Function() inUse,
  }) {
    Future<void> renew(bool waited) async {
      if (!waited) return;
      Object? found = await store.get(key);
      bool mine = (found is Map ? found['owner'] : found) == owner;
      if (mine && await store.touch(key, ttl)) return;
      if (!await store.add(key, claim, ttl)) throw inUse();
    }

    (RequestState.of(
      req.httpRequest,
    ).onLaneStart ??= <FutureOr<void> Function(bool waited)>[]).add(renew);
  }

  /// false only when it is sure that [req] has no body
  static bool mayHaveBody(HttpRequest req) {
    if (req.contentLength >= 0) return req.contentLength > 0;
    // HTTP/2 can send a body with no length
    return req.protocolVersion == '2.0' ||
        req.headers[HttpHeaders.transferEncodingHeader] != null;
  }

  /// The answer that the rest of the route gave for [req], as values for
  /// `loadResponse`. Null when it can not be copied: a stream, a file, a
  /// WebSocket, or an answer that the handler sent itself. An error or a
  /// 5xx gives null too, but not with [inMemory] (see `saveResponse`).
  static Map<String, Object?>? copyAnswer(
    DoxRequest req,
    DoxResponse res, {
    bool inMemory = false,
  }) {
    HttpRequest raw = req.httpRequest;
    RequestState? state = RequestState.peek(raw);
    // After a timeout the 503 is out, but [res] is the real answer.
    bool late = state?.timedOut ?? false;
    bool sentByHandler =
        req.responseTakenOver ||
        (state?.started ?? false) ||
        (!late && answerStarted(raw.response));
    if (sentByHandler || (!inMemory && isErrorAnswer(res))) return null;
    int status = late ? HttpStatus.ok : raw.response.statusCode;
    return saveResponse(res, raw, status, inMemory: inMemory);
  }
}
