import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/dox_utf8.dart';
import 'package:dox_convert/json_reader.dart';
import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/poller.dart';
import 'package:dox_io/tls.dart';
import 'package:dox_io/waker.dart';

import 'addresses.dart';
import 'answer.dart';
import 'h2/h2.dart';
import 'native.dart';
import 'tls_socket.dart';

part 'engine.dart';
part 'engine_h2.dart';
part 'methods.dart';
part 'multipart.dart';
part 'request.dart';
part 'response.dart';
part 'whole_call.dart';

/// Why a request of a [DoxHttpClient] failed.
enum DoxHttpFailure {
  /// The host name has no address.
  lookupFailed,

  /// No connection to the server. Nothing was sent.
  connectionFailed,

  /// No whole answer within the timeout.
  timeout,

  /// The connection closed before the answer was whole.
  connectionClosed,

  /// The answer is not correct HTTP.
  badResponse,

  /// The answer body is bigger than `maxResponseSize`.
  responseTooBig,

  /// TLS failed. For example the certificate of the server is not
  /// trusted, is expired or is for another host name.
  tlsFailed,

  /// [DoxHttpClient.close] was called before the answer came.
  clientClosed,

  /// The answer was one more redirect after `maxRedirects` of them.
  tooManyRedirects,

  /// The body stream of [DoxHttpClient.sendStreamed] gave more or fewer
  /// bytes than its `contentLength`.
  badRequestBody,

  /// The `abort` future of [DoxHttpClient.sendStreamed] completed before
  /// the end of the answer.
  aborted,
}

/// A request of a [DoxHttpClient] that got no answer.
///
/// An answer with an error status, like 404 or 500, is not an exception:
/// look at [DoxHttpClientResponse.statusCode].
class DoxHttpClientException implements IOException {
  DoxHttpClientException(this.failure, this.url);

  final DoxHttpFailure failure;
  final Uri url;

  @override
  String toString() => 'DoxHttpClientException: ${failure.name}, url = $url';
}

/// An answer of [DoxHttpClient.read] or `readBytes` with a status of 400
/// or more. Like package:http, only those two methods throw for a status.
///
/// Its [failure] is [DoxHttpFailure.badResponse], and [statusCode] is what
/// the server sent.
class DoxHttpStatusException extends DoxHttpClientException {
  DoxHttpStatusException(Uri url, this.statusCode, [this.reasonPhrase])
    : super(DoxHttpFailure.badResponse, url);

  final int statusCode;

  /// The reason phrase of the answer, or null.
  final String? reasonPhrase;

  @override
  String toString() {
    String reason = reasonPhrase == null ? '' : ': $reasonPhrase';
    return 'DoxHttpStatusException: Request to $url failed with status '
        '$statusCode$reason.';
  }
}

/// A request that waits for its answer.
abstract class _Pending {
  _Pending(
    this.url,
    this.method,
    this.headers,
    this.request,
    this.flags,
    this.deadline,
  );

  final Uri url;

  /// What the caller sent, for the `request` of the answer.
  final String method;
  final Map<String, String>? headers;

  /// The HTTP request: head and body.
  final Uint8List request;
  final int flags;

  /// When the request fails with a timeout, in microseconds of
  /// [DoxHttpClient._clock]. 0: never.
  int deadline;

  /// The addresses of the host, and the one in use.
  List<InternetAddress> addresses = const <InternetAddress>[];
  int index = 0;

  /// How many addresses the last connect had.
  int sent = 1;

  /// The place in [addresses] of an address that goes first, or -1. A
  /// request takes it from the lookup when it starts. It is not first
  /// any more when [bestTried].
  int best = -1;
  bool bestTried = false;

  /// The address that won the last connect race, when it was not the
  /// first: it is not kept when its connection fails at once.
  InternetAddress? won;

  /// The whole timeout of a request with a body stream, in microseconds.
  /// 0: none, or not such a request.
  int uploadWait = 0;

  /// The connection that has it, or null.
  _Conn? conn;

  /// The stream that has it, on an HTTP/2 connection.
  _Stream? stream;

  /// It was sent a second time. Never a third time.
  bool retried = false;

  void fail(Object error, StackTrace trace);
}

/// A request that gets its answer when all of it is there.
class _WholePending extends _Pending {
  _WholePending(
    super.url,
    super.method,
    super.headers,
    super.request,
    super.flags,
    super.deadline,
    this.body,
  );

  /// The body of the caller: a `String`, bytes or null.
  final Object? body;

  final Completer<DoxHttpClientResponse> completer =
      Completer<DoxHttpClientResponse>();

  @override
  void fail(Object error, StackTrace trace) {
    // aborted while the lookup ran: that one fails it too
    if (completer.isCompleted) return;
    completer.completeError(error, trace);
  }
}

/// A request of [DoxHttpClient.sendStreamed]: its answer comes in parts,
/// and its body can come in parts.
class _StreamPending extends _Pending {
  _StreamPending(
    this.client,
    super.url,
    super.method,
    super.headers,
    super.request,
    super.flags,
    super.deadline,
    this.upload,
    this.contentLength,
  ) {
    controller = StreamController<Uint8List>(
      sync: true,
      onListen: _onListen,
      onPause: pump,
      onResume: pump,
      onCancel: _onCancel,
    );
  }

  final DoxHttpClient client;

  /// The request body, and its length (null: chunked).
  final Stream<List<int>>? upload;
  final int? contentLength;

  final Completer<DoxHttpClientStreamedResponse> head =
      Completer<DoxHttpClientStreamedResponse>();
  late final StreamController<Uint8List> controller;

  // the answer body
  /// Parts that the listener did not get yet.
  final Queue<Uint8List> queue = Queue<Uint8List>();
  bool gotHead = false;
  bool listened = false;

  /// The end came, or the failure.
  bool streamEnded = false;
  Object? failure;
  StackTrace? failureTrace;

  /// The stream is closed, or the request is canceled.
  bool finished = false;
  bool _pumping = false;

  /// Bytes that went to the listener, and how many of them the engine knows.
  int consumed = 0;
  int credited = 0;

  /// Bytes that came in [onPart].
  int received = 0;

  // the request body
  StreamSubscription<List<int>>? _sub;
  bool _started = false;

  /// The upload ended, or it was stopped.
  bool uploadOver = false;
  bool _paused = false;

  /// Bytes given to the engine (the head and the body), and bytes that went
  /// out.
  int handed = 0;
  int wrote = 0;

  /// Bytes of the body as the caller gave them.
  int given = 0;

  @override
  void fail(Object error, StackTrace trace) => _end(error, trace, _stopUpload);

  /// The request fails with [error]. [stop] runs code of the user (the source
  /// of the body), and that can close the client: the first error counts.
  void _end(Object error, StackTrace trace, void Function() stop) {
    if (finished || failure != null) return;
    failure = error;
    failureTrace = trace;
    if (!gotHead) {
      finished = true;
      stop();
      head.completeError(error, trace);
      return;
    }
    stop();
    streamEnded = true;
    pump();
  }

  void onHead(int status, Uint8List lines) {
    gotHead = true;
    Stream<Uint8List> body = controller.stream;
    head.complete(
      DoxHttpClientStreamedResponse._(url, status, lines, body)
        .._setSent(url, method, headers, upload == null ? null : _streamed),
    );
    // the server answered before it had the whole request
    if (upload != null && !uploadOver) _abortUpload();
  }

  void onPart(Uint8List data) {
    queue.addLast(data);
  }

  void onEnd() {
    streamEnded = true;
  }

  void _onListen() {
    listened = true;
    pump();
  }

  void _onCancel() {
    client._cancelStream(this);
  }

  /// Gives the parts to the listener while it does not pause, and tells the
  /// engine that it may read on.
  void pump() {
    if (_pumping || finished) return;
    _pumping = true;
    try {
      while (queue.isNotEmpty &&
          controller.hasListener &&
          !controller.isPaused) {
        Uint8List part = queue.removeFirst();
        consumed += part.length;
        controller.add(part);
        if (finished) return;
      }
      if (streamEnded && queue.isEmpty) {
        finished = true;
        Object? error = failure;
        if (error != null) controller.addError(error, failureTrace);
        controller.close();
        return;
      }
      if (!streamEnded && consumed - credited >= DoxHttpClient._creditStep) {
        credited = consumed;
        client._engine.resume(this);
      }
    } finally {
      _pumping = false;
    }
  }

  /// [total] bytes of the request went out.
  void onProgress(int total) {
    if (total > wrote) wrote = total;
    if (upload == null || uploadOver) return;
    if (!_started) {
      _started = true;
      try {
        StreamSubscription<List<int>> sub = upload!.listen(
          _onData,
          onError: _onUploadError,
          onDone: _onUploadDone,
          cancelOnError: true,
        );
        if (uploadOver) {
          // its `onListen` stopped the request
          sub.cancel();
        } else {
          _sub = sub;
        }
      } on Object catch (error, trace) {
        _uploadFailed(error, trace);
      }
    } else if (_paused && handed - wrote <= DoxHttpClient._lowWater) {
      _paused = false;
      _sub?.resume();
    }
  }

  void _onData(List<int> data) {
    int n = data.length;
    if (n == 0) return;
    int? length = contentLength;
    if (length != null && given + n > length) {
      _uploadFailed(
        DoxHttpClientException(DoxHttpFailure.badRequestBody, url),
        StackTrace.current,
      );
      return;
    }
    given += n;
    client._engine.body(
      this,
      data is Uint8List ? data : Uint8List.fromList(data),
    );
    if (!_paused && handed - wrote > DoxHttpClient._highWater) {
      _paused = true;
      _sub?.pause();
    }
  }

  void _onUploadDone() {
    _sub = null;
    int? length = contentLength;
    if (length != null && given != length) {
      _uploadFailed(
        DoxHttpClientException(DoxHttpFailure.badRequestBody, url),
        StackTrace.current,
      );
      return;
    }
    uploadOver = true;
    client._engine.endBody(this, false);
  }

  void _onUploadError(Object error, StackTrace trace) {
    _sub = null;
    _uploadFailed(error, trace);
  }

  /// The request body failed: the request fails with [error].
  void _uploadFailed(Object error, StackTrace trace) {
    _end(error, trace, _forget);
  }

  void _forget() => client._forget(this);

  /// Stops the upload with no word to the engine: the request is over there.
  void _stopUpload() {
    uploadOver = true;
    StreamSubscription<List<int>>? sub = _sub;
    _sub = null;
    sub?.cancel();
    Stream<List<int>>? body = upload;
    if (!_started && body != null) {
      // The body was never read. Cancel it, so its source knows and a
      // `close()` of its sink completes.
      _started = true;
      try {
        body.listen(null).cancel().ignore();
      } on Object {
        // a stream that has a listener, or that can not get one
      }
    }
  }

  /// Stops the upload and tells the engine: the connection is not used
  /// again.
  void _abortUpload() {
    _stopUpload();
    client._engine.endBody(this, true);
  }
}

/// The request that a redirect asks for.
class _Hop {
  _Hop(this.url, this.method, this.headers, this.toGet);

  final Uri url;
  final String method;
  final Map<String, String>? headers;

  /// The method changed to GET: the body goes.
  final bool toGet;
}

/// The headers of a request for a target of a fallback client. Those with
/// [names] (in lower case) are of the target, for example its API key. Like
/// [DoxHttpClient._private], they must not go to a different server after a
/// redirect.
class _TargetHeaders extends MapView<String, String> {
  _TargetHeaders(super.map, this.names);

  final Set<String> names;
}

/// The address of a host that won the connect race.
class _Preferred {
  _Preferred(this.address, this.until);

  final InternetAddress address;

  /// In microseconds of [DoxHttpClient._clock].
  final int until;
}

/// The addresses of a host name, kept for [DoxHttpClient._lookupTime].
class _Lookup {
  _Lookup(this.until);

  /// The addresses, when the lookup is done.
  List<InternetAddress>? addresses;

  /// The place of the address that won the connect race, by port. -1: no
  /// address won. A port that is not in it is not known yet.
  Map<int, int>? bests;

  /// The lookup, while it runs.
  Future<List<InternetAddress>>? pending;

  /// In microseconds of [DoxHttpClient._clock].
  final int until;
}

/// a function that gets each request of [DoxHttpClient.send] and
/// [DoxHttpClient.sendStreamed], see [DoxHttpClient.requestListener].
/// [response] is null when no answer came.
typedef DoxHttpRequestListener = void Function(
  String method,
  Uri url,
  Map<String, String> headers,
  DoxHttpClientResponseHead? response,
  Duration elapsed,
);

/// a function that may give other headers for a request, see
/// [DoxHttpClient.requestHeaders]. Null keeps [headers].
typedef DoxHttpRequestHeaders = Map<String, String>? Function(
  String method,
  Uri url,
  Map<String, String>? headers,
);

/// A fast HTTP client. It reads and writes the sockets of the system itself,
/// on the thread of the isolate.
///
/// ```dart
/// DoxHttpClient client = DoxHttpClient();
/// DoxHttpClientResponse res = await client.get(
///   Uri.parse('http://127.0.0.1:8080/users'),
/// );
/// print(res.statusCode);
/// print(res.body);
/// ```
///
/// Make one client and use it for all requests: it keeps the connections
/// open (keep-alive) and uses them again. Each isolate needs its own
/// client.
///
/// It speaks HTTP/1.1, and HTTP/2 over `https://` when the server has it.
/// It follows redirects and decodes a gzip or brotli answer body.
class DoxHttpClient with DoxHttpMethods {
  /// Called after each request of [send] (and `get`, `post` and the
  /// others) and of [sendStreamed] of every client, with the method, the
  /// url, the request headers, the answer and the time, eg. for a debug
  /// tool. The answer is null when no answer came. For [sendStreamed] it
  /// is called when the head of the answer is there. It runs in the zone
  /// of the caller. An error in it is dropped. Null by default: then the
  /// cost is one null check.
  static DoxHttpRequestListener? requestListener;

  /// Called before each request of [send] (and `get`, `post` and the
  /// others) and of [sendStreamed] of every client, with the method, the
  /// url and the headers of the caller (null when there are none). It
  /// gives the headers to send instead, eg. to add a header; null keeps
  /// them. Do not change the map of the caller: give a new one. It runs
  /// in the zone of the caller, before [requestListener], which gets the
  /// headers it gave. An error in it is dropped: the request goes with
  /// the headers of the caller. Null by default: then the cost is one
  /// null check.
  static DoxHttpRequestHeaders? requestHeaders;

  static Map<String, String>? _headersOf(
    DoxHttpRequestHeaders hook,
    String method,
    Uri url,
    Map<String, String>? headers,
  ) {
    try {
      Map<String, String>? given = hook(method, url, headers);
      if (given == null) return headers;
      if (headers is! _TargetHeaders) return given;
      return _TargetHeaders(given, headers.names);
    } catch (_) {
      // a hook never fails the request
      return headers;
    }
  }

  /// A request with no whole answer in [timeout] fails. `Duration.zero`
  /// is no timeout.
  ///
  /// With [maxConnectionsPerHost] > 0, the client holds at most that many
  /// connections open to one address. More requests wait for a free one.
  /// An HTTP/2 connection that takes no new requests (the server closes
  /// it, or it gave no answer in the timeout) does not count while it ends
  /// its requests.
  ///
  /// With [maxResponseSize] > 0, a request whose answer body has more
  /// bytes fails.
  ///
  /// For `https://`, the client trusts the root certificates of Mozilla.
  /// [trustedCertificates] adds your own, as PEM text: for example the
  /// certificate authority of your company, or a self-signed certificate.
  ///
  /// A connection with no request for [idleTimeout] closes.
  /// `Duration.zero` keeps idle connections open.
  ///
  /// With [followRedirects], the client goes to the new address of a
  /// redirect (301, 302, 303, 307, 308), at most [maxRedirects] times for
  /// one request.
  ///
  /// With [http2], an `https://` connection uses HTTP/2 when the server
  /// has it: the requests to one server then share one connection. With
  /// `http2: false`, the client speaks HTTP/1.1 only.
  ///
  /// [lookup] gives the addresses of a host name. The default is
  /// `InternetAddress.lookup`. The client connects only to the addresses
  /// that [lookup] gives, in their sequence, and keeps them for some
  /// seconds. TLS still checks the certificate of the host name. When
  /// [lookup] fails or gives no address, the request fails with
  /// [DoxHttpFailure.lookupFailed]. The client does not call [lookup] for a
  /// URL whose host is an IP address. Use it to refuse addresses, for
  /// example those of your own network when a user gives the URL.
  DoxHttpClient({
    this.timeout = const Duration(seconds: 30),
    this.followRedirects = true,
    this.maxRedirects = 5,
    this.http2 = true,
    Duration idleTimeout = const Duration(seconds: 15),
    int maxConnectionsPerHost = 0,
    int maxResponseSize = 0,
    String? trustedCertificates,
    Future<List<InternetAddress>> Function(String host)? lookup,
  }) : _lookup = lookup ?? InternetAddress.lookup {
    Uint8List pem = utf8.encode(trustedCertificates ?? '');
    TlsContext? tls;
    // with no library an https:// request says so
    if (pem.isNotEmpty && Tls.hasLibrary) {
      try {
        tls = TlsSocket.context(pem, http2: http2);
      } on TlsException {
        throw ArgumentError.value(
          trustedCertificates,
          'trustedCertificates',
          'must be certificates as PEM text',
        );
      }
    }
    _engine = _Engine(
      this,
      maxConnectionsPerHost,
      maxResponseSize,
      idleTimeout,
      tls,
    );
  }

  late final _Engine _engine;

  /// The timeout of a request that gives none.
  final Duration timeout;

  /// If the client goes to the new address of a redirect, for a request
  /// that does not say.
  final bool followRedirects;

  /// The most redirects of one request. One more fails the request with
  /// [DoxHttpFailure.tooManyRedirects].
  final int maxRedirects;

  /// If an `https://` connection uses HTTP/2 when the server has it.
  final bool http2;

  /// Gives the addresses of a host name.
  final Future<List<InternetAddress>> Function(String host) _lookup;

  /// The clients with an open request. A client in this set is not
  /// collected, so each of its requests gets its answer.
  static final Set<DoxHttpClient> _busy = <DoxHttpClient>{};

  /// The most host names with kept addresses before the old ones go.
  static const int _maxLookups = 256;

  /// The most bytes of one request (head and body). macOS takes no more in one
  /// send.
  static const int _maxRequest = 0x7FFFFFFF;

  /// Request flags.
  static const int _headOnly = 1;
  static const int _again = 2;
  static const int _tls = 4;
  static const int _decode = 8;
  static const int _stream = 16;
  static const int _upload = 32;
  static const int _chunked = 64;

  /// A request body stream is paused while more than [_highWater] bytes
  /// that it gave did not go out. It goes on at [_lowWater].
  static const int _highWater = 256 * 1024;
  static const int _lowWater = _highWater ~/ 2;

  /// A streamed answer goes on at each step of this many bytes that its
  /// listener used, see [_Engine._high].
  static const int _creditStep = 64 * 1024;

  /// The most bytes of a redirect body that the client reads to keep the
  /// connection. After them it closes the connection.
  static const int _redirectBody = 64 * 1024;

  /// How long the addresses of a host name are kept.
  static const Duration _lookupTime = Duration(seconds: 30);

  /// How long a winner address from the race is tried first.
  static const Duration _preferTime = Duration(minutes: 10);

  /// Methods that are safe to send again (RFC 9110 9.2.2).
  static const Set<String> _idempotent = <String>{
    'GET',
    'HEAD',
    'PUT',
    'DELETE',
    'OPTIONS',
    'TRACE',
  };

  /// The statuses that send the client to a new address.
  static const Set<int> _redirects = <int>{301, 302, 303, 307, 308};

  /// Headers that must not go to a different server after a redirect.
  static const Set<String> _private = <String>{
    'authorization',
    'cookie',
    'host',
    'proxy-authorization',
  };

  /// Headers that describe a body. They go when a redirect drops the body.
  static const Set<String> _aboutBody = <String>{
    'content-encoding',
    'content-language',
    'content-location',
    'content-type',
  };

  static final RegExp _token = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");
  static final RegExp _badValue = RegExp(r'[\r\n\x00]');

  final Stopwatch _clock = Stopwatch()..start();
  bool _closed = false;

  final Map<String, _Lookup> _lookups = <String, _Lookup>{};

  /// The address that connected, when it was not the first one, by host
  /// name. A host with no IPv6 route then does not wait for the race again.
  final Map<String, _Preferred> _preferred = <String, _Preferred>{};

  /// Sends a request with any [method], like `OPTIONS`.
  ///
  /// The body is [body] (text) or [bodyBytes], not both. The text goes out
  /// as UTF-8, or as Latin-1 when the `content-type` header names that
  /// charset.
  /// The client sets `host`, `content-length` and `accept-encoding`. A
  /// request with its own `accept-encoding` header or with a `range`
  /// header gets the body as the server sent it. [timeout] is for this
  /// request only: `Duration.zero` is no timeout. It includes the
  /// redirects. [followRedirects] and [maxRedirects] are for this request
  /// only.
  ///
  /// The future fails with a [DoxHttpClientException] when no answer
  /// comes.
  @override
  Future<DoxHttpClientResponse> send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
  }) {
    return _sendWhole(
      method,
      url,
      headers,
      body,
      bodyBytes,
      timeout,
      followRedirects,
      maxRedirects,
      null,
    );
  }

  /// [send], with an [abort] future like that of [sendStreamed]. Null: the
  /// call can not be aborted.
  Future<DoxHttpClientResponse> _sendWhole(
    String method,
    Uri url,
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
    Future<void>? abort,
  ) {
    DoxHttpRequestHeaders? hook = requestHeaders;
    if (hook != null) headers = _headersOf(hook, method, url, headers);
    DoxHttpRequestListener? listener = requestListener;
    if (listener != null) {
      return _told(
        listener,
        method,
        url,
        headers,
        _send(
          method,
          url,
          headers,
          body,
          bodyBytes,
          timeout,
          followRedirects,
          maxRedirects,
          abort,
        ),
      );
    }
    return _send(
      method,
      url,
      headers,
      body,
      bodyBytes,
      timeout,
      followRedirects,
      maxRedirects,
      abort,
    );
  }

  /// Sends a request object and gives the answer when its head is there.
  /// It is the same as `request.send(client: this)`, and like `send` of a
  /// `Client` of package:http. Read the answer body or cancel it.
  ///
  /// `followRedirects`, `maxRedirects` and `timeout` that the request does
  /// not set are those of this client.
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    return request._sendWith(this);
  }

  static Future<R> _told<R extends DoxHttpClientResponseHead>(
    DoxHttpRequestListener listener,
    String method,
    Uri url,
    Map<String, String>? headers,
    Future<R> answer,
  ) async {
    Stopwatch watch = Stopwatch()..start();
    R? res;
    try {
      return res = await answer;
    } finally {
      try {
        listener(
          method,
          url,
          headers ?? const <String, String>{},
          res,
          watch.elapsed,
        );
      } catch (_) {
        // a listener never fails the request
      }
    }
  }

  Future<DoxHttpClientResponse> _send(
    String method,
    Uri url,
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
    Future<void>? abort,
  ) {
    int wait = (timeout ?? this.timeout).inMicroseconds;
    int deadline = wait > 0 ? _clock.elapsedMicroseconds + wait : 0;
    Future<DoxHttpClientResponse> first = _once(
      method,
      url,
      headers,
      body,
      bodyBytes,
      deadline,
      abort,
    );
    if (!(followRedirects ?? this.followRedirects)) return first;
    return _follow(
      first,
      method,
      headers,
      body,
      bodyBytes,
      deadline,
      maxRedirects ?? this.maxRedirects,
      abort,
    );
  }

  /// Sends a request and gives the answer when its head is there. The body
  /// of the answer comes in [DoxHttpClientStreamedResponse.body], and the
  /// request body can be a stream: both are never whole in memory.
  ///
  /// [body] is the request body. [contentLength] is its length: the client
  /// sends it as `content-length`. With no [contentLength], the client
  /// sends the body with `transfer-encoding: chunked`. A [body] that gives
  /// more or fewer bytes than [contentLength] fails the request with
  /// [DoxHttpFailure.badRequestBody]. A [body] that fails with an error
  /// fails the request with that error and closes the connection. Your
  /// headers must not have `content-length` or `transfer-encoding`.
  ///
  /// The client listens to [body] when the connection to the server works.
  /// It pauses the subscription while more than 256 KiB wait to go out, and
  /// so the memory stays small. When the server answers before the whole
  /// body went out (for example 401 or 413), the client cancels the
  /// subscription, gives you that answer and does not use the connection
  /// again.
  ///
  /// You must listen to the answer body or cancel it, also when you do not
  /// need it. A body that nobody uses keeps its connection open until
  /// [close].
  ///
  /// [timeout] is for the time until the head of the answer is there. After
  /// it, there is no timeout: a big body can take long. With a [body], the
  /// timeout starts again each time bytes of the body go out. Thus a big
  /// body can go out, and a server that does not read fails the request.
  ///
  /// With [followRedirects], a request with no [body] goes to the new
  /// address of a redirect like [send], at most [maxRedirects] times. A
  /// request with a [body] never
  /// follows: the stream can not be read again, so you get the redirect
  /// answer. The client sends a request with a [body] only once.
  ///
  /// When [abort] completes, the request stops and the client closes its
  /// connection. Before the head of the answer, the future fails with
  /// [DoxHttpFailure.aborted]. After it, the body gets that failure as an
  /// error event and closes. After the end of the body, [abort] does
  /// nothing. [abort] must not complete with an error.
  ///
  /// The future fails with a [DoxHttpClientException] when no head comes.
  Future<DoxHttpClientStreamedResponse> sendStreamed(
    String method,
    Uri url, {
    Map<String, String>? headers,
    Stream<List<int>>? body,
    int? contentLength,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
    Future<void>? abort,
  }) {
    if (body == null && contentLength != null) {
      throw ArgumentError.value(contentLength, 'contentLength', 'needs a body');
    }
    if (contentLength != null && contentLength < 0) {
      throw ArgumentError.value(contentLength, 'contentLength');
    }
    DoxHttpRequestHeaders? hook = requestHeaders;
    if (hook != null) headers = _headersOf(hook, method, url, headers);
    DoxHttpRequestListener? listener = requestListener;
    if (listener != null) {
      return _told(
        listener,
        method,
        url,
        headers,
        _sendStreamed(
          method,
          url,
          headers,
          body,
          contentLength,
          timeout,
          followRedirects,
          maxRedirects,
          abort,
        ),
      );
    }
    return _sendStreamed(
      method,
      url,
      headers,
      body,
      contentLength,
      timeout,
      followRedirects,
      maxRedirects,
      abort,
    );
  }

  Future<DoxHttpClientStreamedResponse> _sendStreamed(
    String method,
    Uri url,
    Map<String, String>? headers,
    Stream<List<int>>? body,
    int? contentLength,
    Duration? timeout,
    bool? followRedirects,
    int? maxRedirects,
    Future<void>? abort,
  ) {
    int wait = (timeout ?? this.timeout).inMicroseconds;
    int deadline = wait > 0 ? _clock.elapsedMicroseconds + wait : 0;
    Future<DoxHttpClientStreamedResponse> first = _streamOnce(
      method,
      url,
      headers,
      body,
      contentLength,
      deadline,
      wait > 0 ? wait : 0,
      abort,
    );
    if (body != null || !(followRedirects ?? this.followRedirects)) {
      return first;
    }
    return _followStreamed(
      first,
      method,
      headers,
      deadline,
      abort,
      maxRedirects ?? this.maxRedirects,
    );
  }

  /// Gives the answer of [first], or of the address its redirects go to.
  Future<DoxHttpClientResponse> _follow(
    Future<DoxHttpClientResponse> first,
    String method,
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    int deadline,
    int maxRedirects,
    Future<void>? abort,
  ) async {
    DoxHttpClientResponse start = await first;
    DoxHttpClientResponse res = start;
    for (int hop = 0; ; hop++) {
      _Hop? next = _hop(res, method, headers, hop, maxRedirects);
      if (next == null) {
        if (hop > 0) res._copyRequest(start);
        return res;
      }
      method = next.method;
      headers = next.headers;
      if (next.toGet) {
        body = null;
        bodyBytes = null;
      }
      res = await _once(
        method,
        next.url,
        headers,
        body,
        bodyBytes,
        deadline,
        abort,
      );
    }
  }

  /// Like [_follow], for a streamed request with no body.
  Future<DoxHttpClientStreamedResponse> _followStreamed(
    Future<DoxHttpClientStreamedResponse> first,
    String method,
    Map<String, String>? headers,
    int deadline,
    Future<void>? abort,
    int maxRedirects,
  ) async {
    DoxHttpClientStreamedResponse start = await first;
    DoxHttpClientStreamedResponse res = start;
    for (int hop = 0; ; hop++) {
      _Hop? next;
      try {
        next = _hop(res, method, headers, hop, maxRedirects);
      } on Object {
        unawaited(_discard(res, deadline));
        rethrow;
      }
      if (next == null) {
        if (hop > 0) res._copyRequest(start);
        return res;
      }
      method = next.method;
      headers = next.headers;
      await _discard(res, deadline);
      res = await _streamOnce(
        method,
        next.url,
        headers,
        null,
        null,
        deadline,
        0,
        abort,
      );
    }
  }

  /// Reads the body of a redirect that the client follows, so its connection
  /// can be used again. A body that is big or slow is canceled: that closes
  /// the connection. It does not take longer than [deadline].
  Future<void> _discard(DoxHttpClientStreamedResponse res, int deadline) {
    Completer<void> done = Completer<void>();
    int left = _redirectBody;
    late StreamSubscription<Uint8List> sub;
    sub = res.body.listen(
      (Uint8List part) {
        left -= part.length;
        if (left < 0) {
          sub.cancel();
          if (!done.isCompleted) done.complete();
        }
      },
      onError: (Object _) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    Duration wait = const Duration(seconds: 10);
    if (deadline != 0) {
      int us = deadline - _clock.elapsedMicroseconds;
      if (us < wait.inMicroseconds) {
        wait = Duration(microseconds: us > 0 ? us : 0);
      }
    }
    return done.future.timeout(
      wait,
      onTimeout: () {
        sub.cancel();
      },
    );
  }

  /// The request that a redirect asks for, or null when [res] is not a
  /// redirect that the client follows. [hop] counts the redirects so far.
  _Hop? _hop(
    DoxHttpClientResponseHead res,
    String method,
    Map<String, String>? headers,
    int hop,
    int maxRedirects,
  ) {
    // first the status: `header` reads all lines of the answer
    if (!_redirects.contains(res.statusCode)) return null;
    String? location = res.header('location');
    if (location == null || location.isEmpty) return null;
    Uri url = res.url;
    Uri next;
    try {
      next = url.resolve(location);
    } on FormatException {
      return null;
    }
    bool tls = next.scheme == 'https';
    if ((!tls && next.scheme != 'http') || next.host.isEmpty) return null;
    if (hop >= maxRedirects) {
      throw DoxHttpClientException(DoxHttpFailure.tooManyRedirects, next);
    }
    if (_closed) {
      throw DoxHttpClientException(DoxHttpFailure.clientClosed, next);
    }
    // RFC 9110 15.4: a 303 answer is read with GET. For 301 and 302,
    // clients change POST to GET.
    int status = res.statusCode;
    bool toGet =
        (status == 303 && method != 'GET' && method != 'HEAD') ||
        ((status == 301 || status == 302) && method == 'POST');
    bool sameServer =
        next.scheme == url.scheme &&
        next.host == url.host &&
        next.port == url.port;
    if (toGet) method = 'GET';
    if (headers != null && (toGet || !sameServer)) {
      Map<String, String> all = headers;
      Set<String> own = all is _TargetHeaders ? all.names : const <String>{};
      headers = <String, String>{
        for (MapEntry<String, String> header in all.entries)
          if (!(toGet && _aboutBody.contains(header.key.toLowerCase())) &&
              !(!sameServer && _private.contains(header.key.toLowerCase())) &&
              !(!sameServer && own.contains(header.key.toLowerCase())))
            header.key: header.value,
      };
      // the next redirect can go to a different server
      if (own.isNotEmpty) headers = _TargetHeaders(headers, own);
    }
    return _Hop(next, method, headers, toGet);
  }

  /// Sends one request. [deadline] is in microseconds of [_clock], 0 is
  /// none.
  Future<DoxHttpClientResponse> _once(
    String method,
    Uri url,
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    int deadline,
    Future<void>? abort,
  ) {
    if (_closed) throw StateError('the client is closed');
    bool tls = url.scheme == 'https';
    if ((!tls && url.scheme != 'http') || url.host.isEmpty) {
      throw ArgumentError.value(
        url,
        'url',
        'must be an http:// or https:// URL',
      );
    }
    if (body != null && bodyBytes != null) {
      throw ArgumentError('give body or bodyBytes, not both');
    }
    if (!_token.hasMatch(method)) {
      throw ArgumentError.value(method, 'method');
    }
    int flags = _idempotent.contains(method) ? _again : 0;
    if (method == 'HEAD') flags |= _headOnly;
    if (tls) flags |= _tls;
    // The client asks for a coded body, so it decodes it.
    // Not for a part of a body (`range`): a part of a gzip body can not
    // be decoded.
    bool coded =
        !_hasHeader(headers, 'accept-encoding') &&
        !_hasHeader(headers, 'range');
    if (coded) flags |= _decode;
    Uint8List request = _encode(
      method,
      url,
      headers,
      body,
      bodyBytes,
      coded && hasNative,
    );
    if (request.length > _maxRequest) {
      throw ArgumentError('the request is too big (over 2 GiB)');
    }
    _WholePending pending = _WholePending(
      url,
      method,
      headers,
      request,
      flags,
      deadline,
      body ?? bodyBytes,
    );
    _start(pending);
    abort?.then((_) => _abortWhole(pending));
    return pending.completer.future;
  }

  /// Stops a request of [_once]: the engine forgets it and closes its
  /// connection, or its HTTP/2 stream.
  void _abortWhole(_WholePending pending) {
    if (pending.completer.isCompleted) return;
    _engine.cancel(pending);
    _fail(pending, DoxHttpFailure.aborted);
  }

  /// Sends one streamed request, see [sendStreamed].
  Future<DoxHttpClientStreamedResponse> _streamOnce(
    String method,
    Uri url,
    Map<String, String>? headers,
    Stream<List<int>>? body,
    int? contentLength,
    int deadline,
    int wait,
    Future<void>? abort,
  ) {
    if (_closed) throw StateError('the client is closed');
    bool tls = url.scheme == 'https';
    if ((!tls && url.scheme != 'http') || url.host.isEmpty) {
      throw ArgumentError.value(
        url,
        'url',
        'must be an http:// or https:// URL',
      );
    }
    if (!_token.hasMatch(method)) {
      throw ArgumentError.value(method, 'method');
    }
    int flags = _stream;
    // a request with a body stream can not be sent again
    if (body != null) {
      flags |= _upload;
      // no length: HTTP/1.1 sends the body in chunks
      if (contentLength == null) flags |= _chunked;
    } else if (_idempotent.contains(method)) {
      flags |= _again;
    }
    if (method == 'HEAD') flags |= _headOnly;
    if (tls) flags |= _tls;
    // see [_once]
    bool coded =
        !_hasHeader(headers, 'accept-encoding') &&
        !_hasHeader(headers, 'range');
    if (coded) flags |= _decode;
    Uint8List request = _encode(
      method,
      url,
      headers,
      null,
      null,
      coded && hasNative,
      stream: body != null,
      streamLength: contentLength,
    );
    _StreamPending pending = _StreamPending(
      this,
      url,
      method,
      headers,
      request,
      flags,
      deadline,
      body,
      contentLength,
    );
    if (body != null) pending.uploadWait = wait;
    _start(pending);
    // the engine forgets the request and closes its connection
    abort?.then(
      (_) => pending._uploadFailed(
        DoxHttpClientException(DoxHttpFailure.aborted, url),
        StackTrace.current,
      ),
    );
    return pending.head.future;
  }

  /// Looks up the host of [pending] and sends it.
  void _start(_Pending pending) {
    if (pending.flags & _tls != 0 && !Tls.hasLibrary) {
      return pending.fail(noTls(), StackTrace.current);
    }
    InternetAddress? address = InternetAddress.tryParse(pending.url.host);
    if (address != null) {
      pending.addresses = <InternetAddress>[address];
      _submit(pending);
    } else {
      _resolve(pending);
    }
  }

  /// Closes all connections. Requests with no answer yet fail with
  /// [DoxHttpFailure.clientClosed]. The client can not be used after it.
  void close() {
    if (_closed) return;
    _closed = true;
    _engine.close();
  }

  /// The engine forgets the request of [pending].
  void _forget(_StreamPending pending) {
    pending._stopUpload();
    _engine.cancel(pending);
  }

  /// The listener canceled the answer body, or nobody could listen to it.
  void _cancelStream(_StreamPending pending) {
    if (pending.finished) return;
    pending.finished = true;
    pending.queue.clear();
    _forget(pending);
  }

  static bool _hasHeader(Map<String, String>? headers, String name) {
    if (headers == null) return false;
    return headers.keys.any((String key) => key.toLowerCase() == name);
  }

  /// The request line, the headers and the body as bytes.
  static Uint8List _encode(
    String method,
    Uri url,
    Map<String, String>? headers,
    String? body,
    Uint8List? bodyBytes,
    bool coded, {
    bool stream = false,
    int? streamLength,
  }) {
    String target = url.path.isEmpty ? '/' : url.path;
    if (url.hasQuery) target = '$target?${url.query}';
    StringBuffer head = StringBuffer('$method $target HTTP/1.1\r\n');
    bool hasHost = false;
    String? type;
    if (headers != null) {
      for (MapEntry<String, String> header in headers.entries) {
        String name = header.key.toLowerCase();
        if (!_token.hasMatch(name) || _badValue.hasMatch(header.value)) {
          throw ArgumentError.value(header.key, 'headers', 'bad header');
        }
        if (name == 'content-length' || name == 'transfer-encoding') {
          throw ArgumentError.value(
            header.key,
            'headers',
            'the client sets this header',
          );
        }
        if (name == 'host') hasHost = true;
        if (name == 'content-type') type = header.value;
        head.write('$name: ${header.value}\r\n');
      }
    }
    if (!hasHost) {
      String host = url.host.contains(':') ? '[${url.host}]' : url.host;
      int normal = url.scheme == 'https' ? 443 : 80;
      if (url.port != normal) host = '$host:${url.port}';
      head.write('host: $host\r\n');
    }
    if (coded) head.write('accept-encoding: gzip, br\r\n');
    Uint8List? payload = bodyBytes;
    if (body != null) {
      payload = _encodeText(body, type);
      if (type == null) {
        head.write('content-type: text/plain; charset=utf-8\r\n');
      }
    }
    if (stream) {
      // the body goes later
      head.write(
        streamLength == null
            ? 'transfer-encoding: chunked\r\n'
            : 'content-length: $streamLength\r\n',
      );
    } else {
      bool hasBody =
          payload != null ||
          method == 'POST' ||
          method == 'PUT' ||
          method == 'PATCH';
      if (hasBody) head.write('content-length: ${payload?.length ?? 0}\r\n');
    }
    head.write('\r\n');
    Uint8List start = DoxUtf8.encode(head.toString());
    if (payload == null || payload.isEmpty) return start;
    return Uint8List(start.length + payload.length)
      ..setRange(0, start.length, start)
      ..setRange(start.length, start.length + payload.length, payload);
  }

  /// Finds the addresses of the host of [pending], then sends it. One
  /// lookup serves all requests of the next [_lookupTime].
  void _resolve(_Pending pending) {
    String host = pending.url.host;
    int now = _clock.elapsedMicroseconds;
    _Lookup? known = _lookups[host];
    if (known == null || known.until <= now) {
      if (_lookups.length >= _maxLookups) {
        _lookups.removeWhere((String _, _Lookup old) => old.until <= now);
        // all are in use: the oldest one goes
        if (_lookups.length >= _maxLookups) {
          _lookups.remove(_lookups.keys.first);
        }
      }
      _Lookup fresh = _Lookup(now + _lookupTime.inMicroseconds);
      // sync: a lookup that throws is a failed lookup too
      fresh.pending = Future<List<InternetAddress>>.sync(() => _lookup(host))
          .then((List<InternetAddress> addresses) {
            List<InternetAddress> sorted = interleaveAddresses(addresses);
            fresh.addresses = sorted;
            fresh.pending = null;
            return sorted;
          });
      _lookups[host] = known = fresh;
    }
    List<InternetAddress>? addresses = known.addresses;
    if (addresses != null) {
      _take(pending, known, addresses);
      return _submit(pending);
    }
    _Lookup entry = known;
    Future<List<InternetAddress>> lookup = entry.pending!;
    if (pending.deadline != 0) {
      // the timeout of the request also holds for the lookup
      int left = pending.deadline - now;
      lookup = lookup.timeout(Duration(microseconds: left < 1 ? 1 : left));
    }
    lookup.then(
      (List<InternetAddress> addresses) {
        if (_closed) return _fail(pending, DoxHttpFailure.clientClosed);
        _take(pending, entry, addresses);
        _submit(pending);
      },
      onError: (Object error) {
        if (error is TimeoutException) {
          return _fail(pending, DoxHttpFailure.timeout);
        }
        if (identical(_lookups[host], entry)) _lookups.remove(host);
        _fail(pending, DoxHttpFailure.lookupFailed);
      },
    );
  }

  /// Gives [pending] the addresses of [lookup] and the one that won before
  /// for its host and port.
  void _take(_Pending pending, _Lookup lookup, List<InternetAddress> found) {
    pending.addresses = found;
    pending.best = -1;
    if (found.length < 2) return;
    int port = pending.url.port;
    int? best = lookup.bests?[port];
    if (best == null) {
      // the first request of this port since the lookup
      best = -1;
      if (_preferred.isNotEmpty) {
        _Preferred? kept = _preferred['${pending.url.host}:$port'];
        if (kept != null && kept.until > _clock.elapsedMicroseconds) {
          best = found.indexOf(kept.address);
        }
      }
      (lookup.bests ??= <int, int>{})[port] = best;
    }
    pending.best = best;
  }

  void _fail(_Pending pending, DoxHttpFailure failure) {
    pending.fail(
      DoxHttpClientException(failure, pending.url),
      StackTrace.current,
    );
  }

  /// Gives [pending] to the engine.
  void _submit(_Pending pending) {
    // aborted while the lookup ran
    if (pending is _StreamPending && pending.finished) return;
    if (pending is _WholePending && pending.completer.isCompleted) return;
    if (pending.index >= pending.addresses.length) {
      return _fail(pending, DoxHttpFailure.lookupFailed);
    }
    // a lookup or an address with no server took a part of the timeout
    if (pending.deadline != 0 &&
        pending.deadline <= _clock.elapsedMicroseconds) {
      return _fail(pending, DoxHttpFailure.timeout);
    }
    _engine.submit(pending);
  }

  /// A connect that was not the first address won: try that address first
  /// for [_preferTime], also after a new lookup. [place] is its place in
  /// the race of [pending].
  void _won(_Pending? pending, int place) {
    if (pending == null) return;
    int slot = dialSlot(pending.index, pending.best, pending.bestTried, place);
    InternetAddress winner = pending.addresses[slot];
    pending.won = winner;
    String host = pending.url.host;
    int port = pending.url.port;
    String key = '$host:$port';
    int now = _clock.elapsedMicroseconds;
    if (_preferred.length >= _maxLookups && !_preferred.containsKey(key)) {
      _preferred.removeWhere((String _, _Preferred old) => old.until <= now);
      if (_preferred.length >= _maxLookups) {
        _preferred.remove(_preferred.keys.first);
      }
    }
    _preferred[key] = _Preferred(winner, now + _preferTime.inMicroseconds);
    _Lookup? known = _lookups[host];
    if (known != null) (known.bests ??= <int, int>{})[port] = slot;
  }

  /// A winner whose connection failed before its first use is not kept.
  void _dropWinner(_Pending pending) {
    InternetAddress? winner = pending.won;
    if (winner == null) return;
    pending.won = null;
    String host = pending.url.host;
    int port = pending.url.port;
    if (_preferred['$host:$port']?.address == winner) {
      _preferred.remove('$host:$port');
    }
    Map<int, int>? bests = _lookups[host]?.bests;
    if (bests != null) bests[port] = -1;
  }

  /// [pending] failed with [error], an `_e` number of the engine. For
  /// [_eConnect], the bits from 8 on say how many addresses were tried.
  void _failed(_Pending pending, int error) {
    int tried = error >> 8;
    error &= 0xff;
    if (error == _eConnect) {
      // Nothing was sent. Only the addresses that were not tried are left
      // (0: all of them were).
      _dropWinner(pending);
      if (tried == 0 || tried > pending.sent) tried = pending.sent;
      bool head = pending.best > pending.index && !pending.bestTried;
      pending.index = dialAdvance(
        pending.index,
        pending.best,
        pending.bestTried,
        tried,
      );
      if (head) pending.bestTried = true;
      if (dialCount(
            pending.addresses.length,
            pending.index,
            pending.best,
            pending.bestTried,
          ) >
          0) {
        return _submit(pending);
      }
      _lookups.remove(pending.url.host);
      return _fail(pending, DoxHttpFailure.connectionFailed);
    }
    if (error == _eCoded) {
      return pending.fail(
        noNative('a gzip or Brotli answer'),
        StackTrace.current,
      );
    }
    _fail(pending, switch (error) {
      _eTimeout => DoxHttpFailure.timeout,
      _eClosed => DoxHttpFailure.connectionClosed,
      _eTooBig => DoxHttpFailure.responseTooBig,
      _eTls => DoxHttpFailure.tlsFailed,
      _ => DoxHttpFailure.badResponse,
    });
  }
}
