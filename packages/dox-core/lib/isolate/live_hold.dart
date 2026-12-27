import 'dart:async';
import 'dart:io';

import 'package:dox_core/http/request/trusted_proxy.dart';
import 'package:dox_core/isolate/isolate_bus.dart';

/// Lets new requests wait while `dox serve` puts a change live, so the new
/// code answers them.
///
/// Internal, and only for `dox serve`. Production never uses it.
class LiveHold {
  /// True under `dox serve`. A test can change it.
  static bool enabled = Platform.environment['DOX_SERVE'] == '1';

  /// The old code answers after this time, for example when the new code
  /// needs long to start.
  static Duration limit = const Duration(seconds: 5);

  static const String _channel = 'dox:live:hold';

  /// A request from the old code has this header. The new code answers it at
  /// once, also when a newer save made it wait: the old code can not stop
  /// before it has the answer, and the newer code starts only after that.
  static const String _forwarded = 'x-dox-serve-forwarded';

  static Completer<bool>? _waiting;
  static Timer? _timer;
  static bool _moved = false;
  static bool _listens = false;

  /// The isolates of this app that can still have an open port.
  static int _open = 0;

  /// In each server isolate, before it serves.
  static void listen() {
    if (!enabled || _listens) return;
    _listens = true;
    IsolateBus.instance.on(_channel).listen((Object? m) => _apply('$m'));
  }

  /// In the main isolate of the app: tells all its isolates.
  static void tell(String command) {
    _apply(command);
    IsolateBus.instance.publish(_channel, command);
  }

  static void _apply(String command) {
    if (_moved && command != 'closed') return;
    if (command == 'hold') {
      _waiting ??= Completer<bool>();
      _timer?.cancel();
      _timer = Timer(limit, () => _end(false));
    } else if (command == 'release') {
      _end(false);
    } else if (command == 'moved') {
      _moved = true;
      _open = IsolateBus.instance.size;
      // the requests wait until all isolates closed their ports
      _waiting ??= Completer<bool>();
      _timer?.cancel();
    } else if (command == 'closed') {
      _oneClosed();
    }
  }

  /// The ports of this isolate are closed. When those of all isolates are,
  /// only the new code gets new connections. Before that, the system can
  /// give a connection to an isolate that closes its port now.
  static void portsClosed() {
    if (!_moved) return _end(false);
    IsolateBus.instance.publish(_channel, 'closed');
    // an isolate that hangs, or that just ended, does not tell it
    _timer = Timer(const Duration(milliseconds: 500), () => _end(true));
    _oneClosed();
  }

  static void _oneClosed() {
    if (--_open <= 0) _end(true);
  }

  static void _end(bool moved) {
    _timer?.cancel();
    Completer<bool>? waiting = _waiting;
    _waiting = null;
    waiting?.complete(moved);
  }

  /// The [handler] of the [server], with the wait in front of it.
  ///
  /// A WebSocket and a gRPC call do not wait. The old code closes them when
  /// it stops, and their clients connect again.
  static void Function(HttpRequest) wrap(
    HttpServer server,
    Function handler,
    bool Function(HttpRequest) isUpgrade,
  ) {
    InternetAddress address = server.address;
    bool any =
        address == InternetAddress.anyIPv4 ||
        address == InternetAddress.anyIPv6;
    String host = any ? '127.0.0.1' : address.address;
    return (HttpRequest request) {
      Completer<bool>? waiting = _waiting;
      if ((waiting == null && !_moved) ||
          isUpgrade(request) ||
          _isGrpc(request) ||
          (!_moved && request.headers.value(_forwarded) != null)) {
        handler(request);
        return;
      }
      _wait(waiting, request, handler, host);
    };
  }

  static Future<void> _wait(
    Completer<bool>? waiting,
    HttpRequest request,
    Function handler,
    String host,
  ) async {
    // Its own limit: each save makes the time of the hold longer
    bool moved =
        waiting == null ||
        await waiting.future.timeout(
          limit,
          onTimeout: () => _moved ? waiting.future : false,
        );
    if (!moved) {
      handler(request);
      return;
    }
    await _forward(request, host, handler);
  }

  static const Set<String> _hop = <String>{
    'connection', 'keep-alive', 'proxy-connection', 'transfer-encoding',
    'upgrade', 'te', 'trailer', //
  };

  /// Sends [request] to the new code, on the same port.
  static Future<void> _forward(
    HttpRequest request,
    String host,
    Function handler,
  ) async {
    HttpClient client = HttpClient()
      // not over the `HTTP_PROXY` of the computer
      ..findProxy = null
      ..autoUncompress = false
      ..badCertificateCallback = _anyCertificate;
    try {
      HttpClientRequest next;
      try {
        next = await client.openUrl(
          request.method,
          Uri(
            scheme: TrustedProxy.directSchemeOf(request),
            host: host,
            port: request.connectionInfo!.localPort,
            path: request.uri.path,
            query: request.uri.hasQuery ? request.uri.query : null,
          ),
        );
      } on IOException {
        // the new code has another port or host, or no TLS any more. When it
        // has TLS now, this connects, and the client gets the 502 below
        handler(request);
        return;
      }
      next
        ..followRedirects = false
        ..persistentConnection = false;
      next.headers.removeAll('user-agent');
      next.headers.removeAll('accept-encoding');
      _copy(request.headers, next.headers);
      next.headers.set(_forwarded, '1');
      next.contentLength = _hasNoBody(request) ? 0 : request.contentLength;
      await next.addStream(request);
      HttpClientResponse answer = await next.close();
      HttpResponse response = request.response
        // each part of an event stream goes out at once
        ..bufferOutput = false
        ..statusCode = answer.statusCode
        ..reasonPhrase = answer.reasonPhrase
        ..contentLength = answer.contentLength;
      response.headers.clear();
      _copy(answer.headers, response.headers);
      response.contentLength = answer.contentLength;
      await response.addStream(answer);
      await response.close();
    } on Object catch (error) {
      stderr.writeln(
        '[dox serve] a request that waited for the new code failed: $error',
      );
      try {
        request.response.statusCode = 502;
        await request.response.close();
      } on Object {
        // the client is gone, or it has a part of the answer
      }
    } finally {
      client.close();
    }
  }

  /// The certificate is the one of this app, for another name than [host].
  static bool _anyCertificate(X509Certificate cert, String host, int port) {
    return true;
  }

  /// Without this, the new code gets `transfer-encoding: chunked` for a
  /// request that has no body.
  static bool _hasNoBody(HttpRequest request) {
    if (request.contentLength >= 0) return false;
    // an HTTP/2 request can have a body with no header for it, also a GET
    return request.protocolVersion.startsWith('1') &&
        request.headers.value('transfer-encoding') == null;
  }

  static bool _isGrpc(HttpRequest request) {
    String? type = request.headers.value('content-type');
    return type != null && type.startsWith('application/grpc');
  }

  static void _copy(HttpHeaders from, HttpHeaders to) {
    from.forEach((String name, List<String> values) {
      if (_hop.contains(name) || name == 'content-length') return;
      to.removeAll(name);
      for (String value in values) {
        to.add(name, value);
      }
    });
  }
}
