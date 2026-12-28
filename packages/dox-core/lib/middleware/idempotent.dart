import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:dox_cache/dox_cache.dart' show MemoryDriver, NullDriver;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart' show isErrorAnswer;
import 'package:dox_core/http/http_response_handler.dart' show answerStarted;
import 'package:dox_core/http/request/http_request_body.dart' show unreadJson;
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/http/response/dox_response.dart'
    show loadResponse, saveResponse;
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';

/// Gives a text that tells who the user of a request is, eg. the user id.
/// Null (or an empty text) for a guest.
typedef IdempotentUser = String? Function(DoxRequest req);

/// Runs the controller one time for each `Idempotency-Key` header. A
/// client that got no answer (eg. a timeout) sends the same request with
/// the same key again, and gets the stored answer of the first one. So a
/// retry makes no second order and no second payment.
///
/// ```
/// Route.post('/orders', controller.store).idempotent();
/// Route.post('/pay', <dynamic>[
///   Idempotent(ttl: Duration(hours: 1)),
///   controller.pay,
/// ]);
/// ```
///
/// What a request with a key gets:
/// - a new key: the controller runs, and its answer is stored for [ttl].
/// - the key of a finished request: the stored status, headers and body,
///   with the header `Idempotent-Replayed: true`.
/// - the key of a request that still runs: `409`.
/// - the key of another request: `422`. Another request is another method,
///   host, path, query or body, another user, or another value in one of
///   [headers]. So a user never gets the answer of another user.
/// - a key that is empty, sent twice or over [maxKeyLength]: `400`.
///
/// The user is the value of [user], or the id of `req.auth`. So a new token
/// or a new cookie of the same user is still a retry. For a guest, the
/// `Authorization`, `Cookie` and `X-Api-Key` headers must be the same. A
/// logged-in user with no id is an error (`500`), and the controller does
/// not run: set [user] then.
///
/// Nothing is stored, and the client can use the key again, when:
/// - the controller throws, also a 4xx like a validation error. To store
///   a 4xx answer, return it.
/// - the answer is a 5xx.
/// - the answer is a stream, a file or a WebSocket, or the controller
///   sends it itself (`DoxRequest.takeOverResponse`).
///
/// Headers and cookies of the `DoxResponse` are stored. Headers that the
/// controller sets on `httpRequest.response` are not. A session change is
/// not either: with the `cookie` session driver, a client that lost the
/// first answer does not get the new session cookie from the replay.
///
/// The body must be JSON, a form, or a small body that the server holds
/// in memory. Any other body can not be compared, so it gets `415`.
///
/// Put it last, just before the controller, like `Route.idempotent` does:
/// - auth and rate limits then run for a retry too, and their answers are
///   not stored.
/// - a `RequestTimeout` before it does not free the key while the
///   controller still runs.
///
/// Where the answers live: in the default cache store, or in [store] or
/// [cacheStore]. All isolates must share it, so the start fails with a
/// `memory` store and more than one isolate. A `file` store is for one
/// server. More servers need Redis. The store holds the whole answer: set
/// `'encrypt': true` on it when the answers are secret.
class Idempotent implements IDoxNextMiddleware {
  Idempotent({
    this.ttl = const Duration(hours: 24),
    this.claimTtl = const Duration(minutes: 1),
    this.required = false,
    this.user,
    this.headers = const <String>[],
    this.store,
    this.cacheStore,
  }) {
    if (ttl.inMilliseconds < 1) {
      throw ArgumentError.value(ttl, 'ttl', 'must be 1 ms or more');
    }
    if (claimTtl.inMilliseconds < 1) {
      throw ArgumentError.value(claimTtl, 'claimTtl', 'must be 1 ms or more');
    }
  }

  /// the longest key a client can send
  static const int maxKeyLength = 255;

  static const String _keyHeader = 'idempotency-key';
  static const String _replayedHeader = 'Idempotent-Replayed';

  /// The headers that can hold a login. They are compared when nothing
  /// else tells who the user is.
  static const List<String> _loginHeaders = <String>[
    HttpHeaders.authorizationHeader,
    HttpHeaders.cookieHeader,
    'x-api-key',
  ];

  /// how long an answer is stored
  final Duration ttl;

  /// How long a key stays taken when the server dies while the controller
  /// runs. Make it longer than the slowest run of the controller: after
  /// this time a retry runs the controller again.
  final Duration claimTtl;

  /// true: a request with no key gets `400`. false: it runs with no
  /// protection.
  final bool required;

  /// Tells who the user is. Default: the id of `req.auth`. Set it when the
  /// app has its own login, or an auth class with no `id()`. Null means a guest, also when `req.auth` is
  /// set. Two users must never get the same text.
  ///
  /// Routes are sent to every isolate, so it must be a top-level or static
  /// function, or a function that captures nothing.
  /// ```
  /// Idempotent(
  ///   user: (DoxRequest req) => req.session.get('user_id')?.toString(),
  /// );
  /// ```
  final IdempotentUser? user;

  /// More request headers that must be the same in a retry, eg.
  /// `X-Tenant`.
  final List<String> headers;

  /// the name of a cache store from `AppConfig.cache`. Default: the
  /// default store.
  final String? store;

  /// a ready cache store, eg. in tests
  final CacheStore? cacheStore;

  CacheStore get _answers => cacheStore ?? Dox().cache.store(store);

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    List<String>? sent = req.httpHeaders[_keyHeader];
    if (sent == null) {
      if (!required) return next();
      throw _error(
        HttpStatus.badRequest,
        'idempotency_key_missing',
        'The Idempotency-Key header is missing',
      );
    }
    if (sent.length != 1 ||
        sent.first.trim().isEmpty ||
        sent.first.length > maxKeyLength) {
      throw _error(
        HttpStatus.badRequest,
        'idempotency_key_invalid',
        'Send one Idempotency-Key header with 1 to $maxKeyLength characters',
      );
    }

    CacheStore answers = _answers;
    // hashed, so a client can not write to other keys of the cache
    String key = 'idempotency:${Hash.sha256(sent.first)}';
    String print = await _fingerprint(req);
    String owner = CacheLock.randomOwner();
    Map<String, Object?> claim = <String, Object?>{
      'request': print,
      'owner': owner,
    };
    // a second try: the first request can free the key between the `add`
    // and the `get`
    for (int i = 0; i < 2; i++) {
      if (await answers.add(key, claim, claimTtl)) {
        return _run(req, next, answers, key, print, owner);
      }
      Object? found = await answers.get(key);
      if (found is! Map<String, dynamic>) continue;
      if (found['request'] != print) {
        throw _error(
          HttpStatus.unprocessableEntity,
          'idempotency_key_reused',
          'This Idempotency-Key was used for another request',
        );
      }
      Object? answer = found['answer'];
      if (answer is! Map<String, dynamic>) break;
      return loadResponse(answer).header(_replayedHeader, 'true');
    }
    throw _error(
      HttpStatus.conflict,
      'idempotency_key_in_use',
      'A request with this Idempotency-Key still runs',
    );
  }

  /// Run the controller. Then store its answer, or free the key.
  Future<DoxResponse> _run(
    DoxRequest req,
    Next next,
    CacheStore answers,
    String key,
    String print,
    String owner,
  ) async {
    HttpRequest raw = req.httpRequest;
    DoxResponse res;
    Map<String, Object?>? answer;
    try {
      res = await next();
      RequestState? state = RequestState.peek(raw);
      // After a timeout the 503 is out, but [res] is the real answer.
      bool late = state?.timedOut ?? false;
      bool sentByHandler =
          req.responseTakenOver ||
          (state?.started ?? false) ||
          (!late && answerStarted(raw.response));
      if (!sentByHandler && !isErrorAnswer(res)) {
        int status = late ? HttpStatus.ok : raw.response.statusCode;
        answer = saveResponse(res, raw, status);
      }
    } catch (_) {
      // eg. an answer that is not JSON: the client gets a 500
      await _free(req, answers, key, owner);
      rethrow;
    }
    if (answer == null) {
      await _free(req, answers, key, owner);
      return res;
    }
    try {
      await answers.put(key, <String, Object?>{
        'request': print,
        'answer': answer,
      }, ttl);
    } catch (error, stackTrace) {
      // The work is done, so the client gets its answer. When the store
      // works but refuses the value (eg. it is too big), the key stays taken
      // for [ttl] with no answer: a retry gets 409, not a second run. When
      // the store is down, this fails too, and the key is free again after
      // [claimTtl].
      _report(req, error, stackTrace);
      await _ifOwned(req, answers, key, owner, () => answers.touch(key, ttl));
    }
    return res;
  }

  static Future<void> _free(
    DoxRequest req,
    CacheStore answers,
    String key,
    String owner,
  ) => _ifOwned(req, answers, key, owner, () => answers.forget(key));

  /// Run [change] on the claim of [key], but only when this request still
  /// owns it. After [claimTtl] another request can have it.
  static Future<void> _ifOwned(
    DoxRequest req,
    CacheStore answers,
    String key,
    String owner,
    Future<bool> Function() change,
  ) async {
    try {
      Object? found = await answers.get(key);
      if (found is Map && found['owner'] == owner) await change();
    } catch (error, stackTrace) {
      // the claim stays as it is, and ends after [claimTtl]
      _report(req, error, stackTrace);
    }
  }

  static void _report(DoxRequest req, Object error, StackTrace stackTrace) {
    ExceptionHandler.reportVia(
      Dox().config.exceptionHandler,
      error,
      stackTrace,
      req.httpRequest,
    );
  }

  static HttpStatusException _error(int status, String code, String message) {
    return HttpStatusException(status, message: message, errorCode: code);
  }

  /// A hash of all that makes two requests the same. It is keyed with the
  /// `APP_KEY`: a person who can read the cache can not test passwords or
  /// tokens against it.
  Future<String> _fingerprint(DoxRequest req) async {
    _Parts parts = _Parts()
      ..text(req.method)
      ..text(req.httpRequest.uri.toString());
    List<String>? login = _login(req);
    // the count first, so a guest can never look like a user
    parts.text('${login?.length ?? 0}');
    login?.forEach(parts.text);
    for (String name in <String>[
      HttpHeaders.hostHeader,
      if (login == null) ..._loginHeaders,
      ...headers,
    ]) {
      parts.text((req.httpHeaders[name] ?? const <String>[]).join('\n'));
    }
    await _addBody(req, parts);
    List<int> secret = KeyDerivation.forAppKey('dox:idempotency');
    return Hmac(sha256, secret).convert(parts.hashes.toBytes()).toString();
  }

  /// What tells the user of [req], or null for a guest. Throws for a login
  /// with no id.
  List<String>? _login(DoxRequest req) {
    IdempotentUser? user = this.user;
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
        'Set user: on .idempotent() (or on Idempotent), a function that '
        'gives the user id.',
      );
    }
    // the type too: an `Admin` 5 is not the `User` 5 of another guard
    return <String>['${auth.user<Object>().runtimeType}', '$id'];
  }

  static Future<void> _addBody(DoxRequest req, _Parts parts) async {
    RequestBody body = req.requestBody;
    // first: reading `kind` parses the JSON, and then its bytes are gone
    Uint8List? json = unreadJson(body);
    if (json != null) {
      parts
        ..text(BodyKind.json.name)
        ..bytes(json);
      return;
    }
    BodyKind kind = body.kind;
    parts.text(kind == BodyKind.invalidJson ? BodyKind.json.name : kind.name);
    switch (kind) {
      case BodyKind.urlEncoded:
        parts.text(body.text ?? '');
      case BodyKind.multipart:
        // not the raw bytes: a client makes a new boundary for each request
        for (MapEntry<String, Object> part
            in body.parts ?? const <MapEntry<String, Object>>[]) {
          Object value = part.value;
          parts.text(part.key);
          if (value is RequestFile) {
            parts
              ..text('file')
              ..text(value.filename)
              ..text(value.filetype);
            await parts.stream(value.stream());
          } else {
            parts
              ..text(body.isUnselectedFile(part) ? 'no file' : 'text')
              ..text('$value');
          }
        }
      case BodyKind.json || BodyKind.invalidJson:
        // A middleware parsed it before. A big body is not held, so its
        // value counts. JSON that is not valid gives the 400 here.
        parts.bytes(_held(req) ?? JSON.bytes(body.json));
      case BodyKind.none || BodyKind.other:
        Uint8List? held = _held(req);
        if (held == null && _hasBody(req.httpRequest)) {
          throw UnsupportedMediaTypeException(
            message:
                'A request with an Idempotency-Key needs a JSON or a form '
                'body',
          );
        }
        parts.bytes(held ?? const <int>[]);
    }
  }

  static Uint8List? _held(DoxRequest req) =>
      DoxServer.adapter.heldBody(req.httpRequest);

  /// false only when it is sure that [req] has no body
  static bool _hasBody(HttpRequest req) {
    if (req.contentLength >= 0) return req.contentLength > 0;
    // HTTP/2 can send a body with no length
    return req.protocolVersion == '2.0' ||
        req.headers[HttpHeaders.transferEncodingHeader] != null;
  }
}

/// The hashes of the parts of a request. Each hash has the same length, so
/// text can not move from one part to the next with the same result.
class _Parts {
  final BytesBuilder hashes = BytesBuilder();

  void bytes(List<int> part) => hashes.add(sha256.convert(part).bytes);

  void text(String part) => bytes(utf8.encode(part));

  Future<void> stream(Stream<List<int>> part) async =>
      hashes.add((await sha256.bind(part).first).bytes);
}

/// Stops the start when an [Idempotent] of [routes] can not work: with its
/// cache store, or because the route has two. Not exported.
void checkIdempotentStores(Iterable<RouteData> routes) {
  for (RouteData route in routes) {
    Object? items = route.controllers;
    if (items is! List<dynamic>) continue;
    List<Idempotent> found = items.whereType<Idempotent>().toList();
    if (found.length > 1) {
      // the second one would find the claim of the first: always 409
      throw StateError(
        'Route ${route.method} ${route.path} has Idempotent '
        '${found.length} times. Keep one: remove it from the global, router '
        'or group middleware, or from the route.',
      );
    }
    for (Idempotent item in found) {
      Object driver = item._answers.driver;
      String? problem = driver is NullDriver
          ? 'a cache store that keeps nothing (the null driver)'
          : driver is MemoryDriver && Dox().isolateCount > 1
          ? 'a memory cache store, but the app runs ${Dox().isolateCount} '
                'isolates and each one has its own memory'
          : null;
      if (problem == null) continue;
      throw StateError(
        'Route ${route.method} ${route.path}: Idempotent uses $problem. A '
        'retry would not find the first request. Use a file or a Redis '
        "store, eg. idempotent(store: 'file').",
      );
    }
  }
}
