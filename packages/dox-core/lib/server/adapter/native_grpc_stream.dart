import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_annotation/server.dart';
import 'package:dox_http_native/dox_http_native.dart';

/// [GrpcStream] of dox_http_native.
///
/// The native server gives an HTTP/2 request with `content-type:
/// application/grpc*` as a stream of body parts ([NativeRequest.isStreamed]).
/// A request that ends on its HEADERS is a normal request with an empty
/// body. Both are read the same way: listen to the request.
final class NativeGrpcStream extends GrpcStream {
  NativeGrpcStream(NativeRequest request)
    : _request = request,
      _response = request.response;

  final NativeRequest _request;
  final NativeResponse _response;

  @override
  bool get isHttp2 => _request.protocolVersion == '2.0';

  @override
  HttpHeaders get requestHeaders => _request.headers;

  @override
  InternetAddress? get remoteAddress => _request.connectionInfo.remoteAddress;

  /// The native server acks a part only after the listener took it.
  @override
  Stream<Uint8List> get body => _request;

  @override
  Uint8List? get wholeBody => _request.isStreamed ? null : _request.body;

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

  /// the gRPC head and the OK trailer, encoded once: each call sends them
  static final HeaderLines _head = HeaderLines(const <String, String>{
    HttpHeaders.contentTypeHeader: 'application/grpc',
    'grpc-accept-encoding': 'identity,gzip',
  });
  static final HeaderLines _gzipHead = HeaderLines(const <String, String>{
    HttpHeaders.contentTypeHeader: 'application/grpc',
    'grpc-accept-encoding': 'identity,gzip',
    'grpc-encoding': 'gzip',
  });
  static final HeaderLines _ok = HeaderLines(const <String, String>{
    'grpc-status': '0',
  });

  @override
  void start(int status, {bool gzip = false}) {
    _response.statusCode = status;
    // the server presets text/plain: the lines replace it
    _response.headers.removeAll(HttpHeaders.contentLengthHeader);
    _response.headerLines = gzip ? _gzipHead : _head;
  }

  @override
  void setOkTrailer() {
    _response.trailerLines = _ok;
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
