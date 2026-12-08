import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/response.dart';
import 'package:dox_http_server/src/server.dart';

/// What one request talks to: an HTTP/1.1 connection, or one stream of
/// an HTTP/2 connection. The request and the response only use this.
abstract interface class Exchange implements HttpConnectionInfo {
  DoxHttpServer get server;

  /// true once the socket of the connection is closed
  bool get socketClosed;

  /// `100 Continue` for a client that waits for it
  void sendContinue();

  /// The listener took body bytes (or left): read again.
  void bodyTaken();

  /// A whole answer (not streamed).
  void finish(DoxHttpResponse res);

  /// The head of a streamed answer, and its first part.
  void startStream(DoxHttpResponse res, Uint8List first);
  void streamPart(DoxHttpResponse res, List<int> data);
  void endStream(DoxHttpResponse res, {required bool ok});

  /// For a file answer: true when it gets gzip (read and sent like a
  /// buffered body). Adds `vary` like a buffered body.
  bool gzipFile(DoxHttpResponse res);

  /// The head of [res], then [length] bytes of the open file [fd] from
  /// [start]. Closes [fd]. [sent] completes when all is sent.
  void sendFile(
    DoxHttpResponse res,
    int fd,
    String path,
    int start,
    int length,
    Completer<void> sent,
  );

  /// The app keeps [n] body bytes in memory: they count in
  /// [DoxHttpServer.buffered] until the answer. False when the server
  /// holds all the bytes it may.
  bool keepBody(int n);

  /// answer bytes not sent yet
  int get unsent;

  /// completes when [unsent] is low again (or the client is gone)
  Future<void> room();
}
