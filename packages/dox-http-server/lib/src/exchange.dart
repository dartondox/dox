import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_http_server/src/response.dart';
import 'package:dox_http_server/src/server.dart';

/// What one request talks to: an HTTP/1.1 connection, or one stream of
/// an HTTP/2 connection. The request and the response only use this.
abstract interface class Exchange implements HttpConnectionInfo {
  DartHttpServer get server;

  /// `100 Continue` for a client that waits for it
  void sendContinue();

  /// The listener took body bytes (or left): read again.
  void bodyTaken();

  /// A whole answer (not streamed).
  void finish(DartResponse res);

  /// The head of a streamed answer, and its first part.
  void startStream(DartResponse res, Uint8List first);
  void streamPart(DartResponse res, List<int> data);
  void endStream(DartResponse res, {required bool ok});

  /// For a file answer: true when it gets gzip (read and sent like a
  /// buffered body). Adds `vary` like a buffered body.
  bool gzipFile(DartResponse res);

  /// The head of [res], then [length] bytes of the open file [fd] from
  /// [start]. Closes [fd]. [sent] completes when all is sent.
  void sendFile(
    DartResponse res,
    int fd,
    String path,
    int start,
    int length,
    Completer<void> sent,
  );

  /// answer bytes not sent yet
  int get unsent;

  /// completes when [unsent] is low again (or the client is gone)
  Future<void> room();
}
