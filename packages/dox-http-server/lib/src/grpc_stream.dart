import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';

import 'headers.dart';
import 'request.dart';
import 'response.dart';

/// [GrpcStream] of [DoxHttpRequest]: an HTTP/2 request with
/// `content-type: application/grpc*` streams its body to the handler.
final class DoxGrpcStream extends GrpcStream {
  DoxGrpcStream(DoxHttpRequest request)
    : _request = request,
      _response = request.response;

  final DoxHttpRequest _request;
  final DoxHttpResponse _response;

  @override
  bool get isHttp2 => _request.protocolVersion == '2.0';

  @override
  HttpHeaders get requestHeaders => _request.headers;

  @override
  InternetAddress? get remoteAddress => _request.connectionInfo?.remoteAddress;

  /// The server gives the stream window back only after the listener took
  /// the part.
  @override
  Stream<Uint8List> get body => _request;

  @override
  Uint8List? get wholeBody => _request.fullBody;

  @override
  Future<void> get gone => _response.gone;

  /// one callback slot: a second call replaces the first
  @override
  void onGone(void Function() callback) {
    if (_response.isGone) {
      scheduleMicrotask(callback);
    } else {
      _response.onGone = callback;
    }
  }

  @override
  bool get headSent => _response.headSent;

  @override
  void setHeader(String name, String value) {
    _response.headers.set(name, value);
  }

  @override
  void setTrailer(String name, String value) {
    _response.trailers.set(name, value);
  }

  @override
  void start(int status, {bool gzip = false}) {
    _response.statusCode = status;
    DoxHttpHeaders own = _response.headers;
    if (!gzip && own.shared) {
      // the defaults as they are: one shared head for every call
      own.shareFrom(_headOf(own.lines));
      return;
    }
    HttpHeaders headers = own
      ..removeAll(HttpHeaders.contentLengthHeader)
      ..set(HttpHeaders.contentTypeHeader, 'application/grpc')
      ..set('grpc-accept-encoding', 'identity,gzip');
    if (gzip) headers.set('grpc-encoding', 'gzip');
  }

  static Map<String, List<String>>? _headFor;
  static DoxHttpHeaders _head = DoxHttpHeaders.empty();

  /// the default lines [defaults] with the gRPC head: made again when the
  /// defaults change (a change makes a new map)
  static DoxHttpHeaders _headOf(Map<String, List<String>> defaults) {
    if (identical(defaults, _headFor)) return _head;
    DoxHttpHeaders head = DoxHttpHeaders.empty();
    for (String name in defaults.keys) {
      head.set(name, defaults[name]!);
    }
    head
      ..set(HttpHeaders.contentTypeHeader, 'application/grpc')
      ..set('grpc-accept-encoding', 'identity,gzip');
    _headFor = defaults;
    return _head = head;
  }

  static final DoxHttpHeaders _ok = DoxHttpHeaders.empty()
    ..set('grpc-status', '0');

  @override
  void setOkTrailer() => _response.setTrailer('grpc-status', '0', _ok);

  @override
  void add(List<int> bytes) => _response.add(bytes);

  @override
  bool get hasRoom => _response.hasRoom;

  @override
  Future<void> flush() => _response.flush();

  @override
  void end() => _response.end();

  @override
  void reject(int status, String text) {
    _response
      ..statusCode = status
      ..headers.contentType = ContentType.text
      ..write(text)
      ..end();
  }
}
