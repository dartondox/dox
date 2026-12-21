/// Pure Dart HTTP server on epoll (Linux), kqueue (macOS) or WSAPoll
/// (Windows), through dart:ffi.
/// It has the `dart:io` [HttpServer] API. The default server of Dox.
library;

import 'dart:io' show HttpServer;

export 'src/detached.dart' show DoxDetachedSocket;
export 'src/dox_adapter.dart' show DoxServerAdapter;
export 'src/file.dart' show DoxFile;
export 'src/gzip.dart' show Gzip;
export 'src/headers.dart' show DoxHttpHeaders;
export 'src/request.dart' show DoxHttpRequest;
export 'src/response.dart' show DoxHttpResponse;
export 'src/server.dart' show DoxHttpServer;
export 'src/tls.dart' show DoxTlsOptions;
export 'src/websocket.dart' show DoxWebSocket;
