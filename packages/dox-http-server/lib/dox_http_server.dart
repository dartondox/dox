/// Pure Dart HTTP server on epoll (Linux), kqueue (macOS) or WSAPoll
/// (Windows), through dart:ffi.
/// It has the `dart:io` [HttpServer] API. Prototype.
library;

import 'dart:io' show HttpServer;

export 'src/file.dart' show DartFile;
export 'src/gzip.dart' show Gzip;
export 'src/headers.dart' show DartHeaders;
export 'src/request.dart' show DartRequest;
export 'src/response.dart' show DartResponse;
export 'src/server.dart' show DartHttpServer;
export 'src/tls.dart' show DartTlsOptions;
export 'src/websocket.dart' show DartWebSocket;
