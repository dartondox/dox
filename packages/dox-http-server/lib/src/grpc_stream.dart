import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';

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
    HttpHeaders headers = _response.headers
      ..removeAll(HttpHeaders.contentLengthHeader)
      ..set(HttpHeaders.contentTypeHeader, 'application/grpc')
      ..set('grpc-accept-encoding', 'identity,gzip');
    if (gzip) headers.set('grpc-encoding', 'gzip');
    _response.statusCode = status;
  }

  @override
  void setOkTrailer() {
    _response.trailers.set('grpc-status', '0');
  }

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
