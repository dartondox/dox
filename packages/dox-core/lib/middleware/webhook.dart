import 'dart:async';
import 'dart:convert' show base64, utf8;
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Digest, Hmac, sha256;
import 'package:dox_cache/dox_cache.dart' show MemoryDriver, NullDriver;
import 'package:dox_convert/json_reader.dart';
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart' show isErrorAnswer;
import 'package:dox_core/http/request/http_request_body.dart'
    show BodyErrors, HttpBody;
import 'package:dox_core/http/request_state.dart';
import 'package:dox_core/middleware/same_request.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:dox_core/server/dox_server.dart';

/// A webhook request with a good signature. The controller of a
/// [Route.webhook] gets it as a parameter.
class WebhookEvent {
  WebhookEvent({this.id = '', required this.body, required this.headers});

  /// The id of the event. The same event has the same id in each request.
  /// It is empty while the `eventId` function of the route runs.
  final String id;

  /// the bytes of the body, as the sender signed them
  final Uint8List body;

  final HttpHeaders headers;

  /// The body as a JSON object, read on first use. A body that is not a
  /// JSON object gives a `400`.
  late final Map<String, dynamic> json = _readJson();

  /// The body as a class of the app.
  /// ```
  /// Payment payment = event.read(Payment.fromJson);
  /// ```
  T read<T>(T Function(Map<String, dynamic> json) fromJson) => fromJson(json);

  Map<String, dynamic> _readJson() {
    Object? value;
    JsonFault? fault;
    try {
      (value, fault) = JsonReader.decodeBody(
        body,
        maxDepth: Dox().config.maxJsonDepth,
      );
    } on FormatException {
      throw BadRequestException(message: BodyErrors.json);
    }
    if (fault == JsonFault.tooDeep) {
      throw BadRequestException(message: BodyErrors.tooDeep);
    }
    if (value is Map<String, dynamic>) return value;
    throw BadRequestException(message: 'The body is not a JSON object');
  }
}

/// Gives the id of an event from its body or its headers, or null when it
/// has none. The signature was good when this runs.
typedef WebhookEventId = String? Function(WebhookEvent event);

/// Checks that a webhook request comes from the real sender. Make an own
/// class for a sender that does not sign with HMAC-SHA256.
///
/// Routes are sent to every isolate, so keep only plain values in it.
abstract interface class WebhookVerifier {
  /// True when the signature of [req] is good. [body] has the bytes that
  /// the client sent: check these, not `req.body`. Compare secrets with
  /// [Hash.equals]. An error that it throws is a `500`.
  FutureOr<bool> verify(DoxRequest req, Uint8List body);
}

/// how a signature is written in its header
enum SignatureEncoding { hex, base64 }

/// Checks an HMAC-SHA256 signature, the way most services sign a webhook.
/// The documentation of the service tells the values.
///
/// The header has only the signature of the body, like `sha256=5f2a...`:
/// ```
/// HmacWebhookVerifier(
///   header: 'X-Signature-256',
///   secrets: <String>[Env.get('WEBHOOK_SECRET')],
///   prefix: 'sha256=',
/// );
/// ```
/// One header with the time and the signatures, like
/// `t=1767225600,v1=5f2a...`, that signs `<time>.<body>`:
/// ```
/// HmacWebhookVerifier(
///   header: 'X-Signature',
///   secrets: <String>[Env.get('WEBHOOK_SECRET')],
///   separator: ',',
///   prefix: 'v1=',
///   timestampPrefix: 't=',
/// );
/// ```
/// The id, the time and the signatures (`v1,K5oZ... v1,8dDq...`) in three
/// headers, that signs `<id>.<time>.<body>` with a base64 secret:
/// ```
/// HmacWebhookVerifier(
///   header: 'webhook-signature',
///   secrets: <String>[Env.get('WEBHOOK_SECRET')],
///   base64Secrets: true, // without a prefix like `whsec_`
///   encoding: SignatureEncoding.base64,
///   separator: ' ',
///   prefix: 'v1,',
///   timestampHeader: 'webhook-timestamp',
///   signedPrefix: '{webhook-id}.{timestamp}.',
/// );
/// ```
class HmacWebhookVerifier implements WebhookVerifier {
  HmacWebhookVerifier({
    required this.header,
    required List<String> secrets,
    bool base64Secrets = false,
    this.encoding = SignatureEncoding.hex,
    this.prefix = '',
    this.separator,
    this.timestampHeader,
    this.timestampPrefix,
    this.tolerance = const Duration(minutes: 5),
    String? signedPrefix,
  }) : _keys = <List<int>>[
         for (String secret in secrets)
           if (secret.isNotEmpty)
             base64Secrets ? base64.decode(secret) : utf8.encode(secret),
       ],
       signedPrefix =
           signedPrefix ??
           (timestampHeader == null && timestampPrefix == null
               ? ''
               : '$_timestamp.') {
    if (timestampHeader != null && timestampPrefix != null) {
      throw ArgumentError('Set timestampHeader or timestampPrefix, not both');
    }
    // A time that is not signed stops nothing: anyone can change it.
    if (_hasTimestamp != this.signedPrefix.contains(_timestamp)) {
      throw ArgumentError.value(
        signedPrefix,
        'signedPrefix',
        _hasTimestamp
            ? 'must have $_timestamp, else the time is not signed'
            : '$_timestamp needs timestampHeader or timestampPrefix',
      );
    }
  }

  static const String _timestamp = '{timestamp}';
  static final RegExp _placeholder = RegExp(r'\{([^{}]+)\}');

  /// the header with the signature
  final String header;

  /// The keys of the `secrets`. A signature of any of them is good, so a
  /// secret can be changed with no lost event: set the new one and the old
  /// one until the sender uses the new one. An empty secret is left out.
  final List<List<int>> _keys;

  final SignatureEncoding encoding;

  /// The text before the signature, like `sha256=`. A part of the header
  /// with no such text is not a signature.
  final String prefix;

  /// The text between the parts of the header, when it can have more than
  /// one. Null: the whole header is one signature.
  final String? separator;

  /// The header with the time of the request, in unix seconds.
  final String? timestampHeader;

  /// The time is a part of [header] that starts with this text, like `t=`.
  final String? timestampPrefix;

  /// How old the time of a request can be, or how far in the future. So a
  /// person who copied an old request can not send it again. Used only
  /// with [timestampHeader] or [timestampPrefix].
  final Duration tolerance;

  /// The text that is signed before the body. `{timestamp}` is the time,
  /// and any other `{name}` is the header with this name. Default: nothing,
  /// or `{timestamp}.` when the request has a time.
  final String signedPrefix;

  bool get _hasTimestamp => timestampHeader != null || timestampPrefix != null;

  @override
  bool verify(DoxRequest req, Uint8List body) {
    if (_keys.isEmpty) throw StateError(_noSecret);
    String? separator = this.separator;
    List<String> parts = <String>[
      for (String value in req.httpHeaders[header] ?? const <String>[])
        if (separator == null)
          value.trim()
        else
          for (String part in value.split(separator)) part.trim(),
    ];
    List<String> signatures = <String>[
      for (String part in parts)
        if (part.startsWith(prefix)) part.substring(prefix.length),
    ];
    if (signatures.isEmpty) return false;

    String? time;
    if (_hasTimestamp) {
      time = _timeOf(req, parts);
      if (time == null || !_isRecent(time)) return false;
    }
    Uint8List? signed = _signedBytes(req, body, time);
    if (signed == null) return false;
    bool good = false;
    for (List<int> key in _keys) {
      Digest digest = Hmac(sha256, key).convert(signed);
      String expected = encoding == SignatureEncoding.hex
          ? digest.toString()
          : base64.encode(digest.bytes);
      for (String signature in signatures) {
        String given = encoding == SignatureEncoding.hex
            ? signature.toLowerCase()
            : signature;
        if (Hash.equals(expected, given)) good = true;
      }
    }
    return good;
  }

  static const String _noSecret =
      'HmacWebhookVerifier has no secret. Is the env key of the secret set?';

  String? _timeOf(DoxRequest req, List<String> parts) {
    String? name = timestampHeader;
    if (name != null) return _single(req, name);
    String prefix = timestampPrefix!;
    for (String part in parts) {
      if (part.startsWith(prefix)) return part.substring(prefix.length);
    }
    return null;
  }

  bool _isRecent(String time) {
    int? seconds = int.tryParse(time, radix: 10);
    if (seconds == null) return false;
    int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return (now - seconds).abs() <= tolerance.inSeconds;
  }

  /// [signedPrefix] and [body], or null when a header of it is missing
  Uint8List? _signedBytes(DoxRequest req, Uint8List body, String? time) {
    if (signedPrefix.isEmpty) return body;
    bool missing = false;
    String before = signedPrefix.replaceAllMapped(_placeholder, (Match match) {
      if (match[0] == _timestamp) return time!;
      String? value = _single(req, match[1]!);
      if (value == null) missing = true;
      return value ?? '';
    });
    if (missing) return null;
    BytesBuilder signed = BytesBuilder(copy: false)
      ..add(utf8.encode(before))
      ..add(body);
    return signed.takeBytes();
  }
}

/// the value of the header [name], or null when it is not there one time
String? _single(DoxRequest req, String name) {
  List<String>? values = req.httpHeaders[name];
  return values == null || values.length != 1 ? null : values.first.trim();
}

/// The checks of a [Route.webhook], just before its controller. Not
/// exported.
class WebhookReceiver implements IDoxNextMiddleware {
  WebhookReceiver({
    required this.verifier,
    required this.eventIdHeader,
    required this.eventId,
    required this.ttl,
    required this.claimTtl,
    required this.maxBodySize,
    required this.store,
    required this.cacheStore,
  }) {
    if ((eventIdHeader == null) == (eventId == null)) {
      throw ArgumentError(
        'Route.webhook() needs eventIdHeader or eventId (one of them), to '
        'find an event that came before.',
      );
    }
    if (ttl.inMilliseconds < 1) {
      throw ArgumentError.value(ttl, 'ttl', 'must be 1 ms or more');
    }
    if (claimTtl.inMilliseconds < 1) {
      throw ArgumentError.value(claimTtl, 'claimTtl', 'must be 1 ms or more');
    }
    if (maxBodySize < 1) {
      throw ArgumentError.value(
        maxBodySize,
        'maxBodySize',
        'must be 1 or more',
      );
    }
  }

  /// The event in `DoxRequest.boundValues`. No route param has this name.
  static const String boundName = '{webhook}';

  /// the value of the key of an event that is done
  static const String _done = 'done';

  final WebhookVerifier verifier;
  final String? eventIdHeader;
  final WebhookEventId? eventId;
  final Duration ttl;
  final Duration claimTtl;
  final int maxBodySize;
  final String? store;
  final CacheStore? cacheStore;

  CacheStore get _events => cacheStore ?? Dox().cache.store(store);

  @override
  Future<DoxResponse> handle(DoxRequest req, Next next) async {
    Uint8List body = await _rawBody(req.httpRequest);
    if (!await verifier.verify(req, body)) {
      // the same answer for each reason, so it helps no attacker
      throw HttpStatusException(
        HttpStatus.unauthorized,
        message: 'Invalid signature',
        errorCode: 'webhook_signature_invalid',
      );
    }
    String? id = eventIdHeader != null
        ? _single(req, eventIdHeader!)
        : eventId!(WebhookEvent(body: body, headers: req.httpHeaders));
    if (id == null || id.isEmpty) {
      throw HttpStatusException(
        HttpStatus.badRequest,
        message: 'The event has no id',
        errorCode: 'webhook_id_missing',
      );
    }
    req.boundValues[boundName] = WebhookEvent(
      id: id,
      body: body,
      headers: req.httpHeaders,
    );

    CacheStore events = _events;
    String key = _keyOf(req, id);
    String owner = CacheLock.randomOwner();
    // a second try: the first request can free the key between the `add`
    // and the `get`
    for (int i = 0; i < 2; i++) {
      if (await events.add(key, owner, claimTtl)) {
        SameRequest.keepClaim(
          req,
          events,
          key,
          claim: owner,
          owner: owner,
          ttl: claimTtl,
          inUse: _inUse,
        );
        return _run(req, next, events, key, owner);
      }
      Object? found = await events.get(key);
      if (found == null) continue;
      if (found == _done) return DoxResponse(null);
      break;
    }
    throw _inUse();
  }

  /// Not a 2xx: the first request can still fail, and then the sender must
  /// send the event again.
  static HttpStatusException _inUse() => HttpStatusException(
    HttpStatus.conflict,
    message: 'This event still runs',
    errorCode: 'webhook_event_in_use',
  );

  /// Run the controller. Then keep the id of the event, or free it.
  Future<DoxResponse> _run(
    DoxRequest req,
    Next next,
    CacheStore events,
    String key,
    String owner,
  ) async {
    DoxResponse res = await next();
    try {
      if (_isSuccess(req, res)) {
        await events.put(key, _done, ttl);
      } else if (await events.get(key) == owner) {
        // after [claimTtl] another request can have the key
        await events.forget(key);
      }
    } catch (error, stackTrace) {
      // The controller is done, so its answer goes out. The key is free
      // again after [claimTtl].
      ExceptionHandler.reportVia(
        Dox().config.exceptionHandler,
        error,
        stackTrace,
        req.httpRequest,
      );
    }
    return res;
  }

  /// True when the sender gets a 2xx for [res]. For any other answer it
  /// sends the event again, and then the controller must run.
  static bool _isSuccess(DoxRequest req, DoxResponse res) {
    Object? content = res.getContent();
    if (isErrorAnswer(res) || content is Exception || content is Error) {
      return false;
    }
    // After a timeout the 503 is out, but [res] is the real answer.
    bool late = RequestState.peek(req.httpRequest)?.timedOut ?? false;
    int status =
        res.status ??
        (late ? HttpStatus.ok : req.httpRequest.response.statusCode);
    return status >= 200 && status < 300;
  }

  /// The cache key of the event [id]. The route and its params are in it,
  /// so two senders can use the same id. Hashed, so a sender can not write
  /// to other keys of the cache.
  static String _keyOf(DoxRequest req, String id) {
    RouteData route = req.route;
    List<Object?> parts = <Object?>[
      route.domain,
      route.path,
      for (String name in route.paramNames) '${req.param[name]}',
      id,
    ];
    return 'webhook:${Hash.sha256(JSON.stringify(parts))}';
  }

  Future<Uint8List> _rawBody(HttpRequest req) async {
    // a body that came in parts, read before the middleware
    Uint8List? body = RequestState.peek(req)?.rawBody;
    if (body == null) {
      Uint8List? held = DoxServer.adapter.heldBody(req);
      // a copy: the controller can keep the event after the answer, and
      // the server uses its buffer again
      if (held != null && held.length <= maxBodySize) {
        return Uint8List.fromList(held);
      }
      // a body with a type that Dox does not read, or one that is too big
      body =
          held ??
          await HttpBody.readBytes(
            req,
            min(maxBodySize, Dox().config.maxBodySize),
          );
    }
    if (body.length > maxBodySize) throw PayloadTooLargeException();
    return body;
  }
}

/// Stops the start when a [Route.webhook] of [routes] can not work: its
/// checks were taken out, it has no secret, or its cache store can not find
/// an event that came before. Not exported.
void checkWebhooks(Iterable<RouteData> routes) {
  for (RouteData route in routes) {
    WebhookReceiver? receiver = route.webhook;
    if (receiver == null) continue;
    String where = 'Route ${route.method} ${route.path}';
    if (!(route.controllers as List<dynamic>).contains(receiver)) {
      throw StateError(
        '$where: withoutMiddleware() took out the signature check of '
        'Route.webhook. Give it the type of the one middleware to leave out.',
      );
    }
    WebhookVerifier verifier = receiver.verifier;
    if (verifier is HmacWebhookVerifier && verifier._keys.isEmpty) {
      throw StateError('$where: ${HmacWebhookVerifier._noSecret}');
    }
    Object driver = receiver._events.driver;
    String? problem = driver is NullDriver
        ? 'a cache store that keeps nothing (the null driver)'
        : driver is MemoryDriver && Dox().isolateCount > 1
        ? 'a memory cache store, but the app runs ${Dox().isolateCount} '
              'isolates and each one has its own memory'
        : null;
    if (problem == null) continue;
    throw StateError(
      '$where: Route.webhook uses $problem. It would not find an event that '
      "came before. Use a file or a Redis store, eg. store: 'file'.",
    );
  }
}
