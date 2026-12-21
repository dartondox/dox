# dox_http_server

An HTTP server in pure Dart. It speaks HTTP/1.1 and HTTP/2 (h2c and TLS). It also speaks WebSocket.

[![pub package](https://img.shields.io/pub/v/dox_http_server.svg)](https://pub.dev/packages/dox_http_server)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/dartondox/dox/blob/main/LICENSE)

Part of [Dox](https://dartondox.dev), a web backend framework for Dart.

## Install

Add it to use the server with Dox, or without Dox:

```bash
dart pub add dox_http_server
```

## How it works

- The server reads the sockets with `dart:ffi`: epoll on Linux, kqueue on macOS and WSAPoll on Windows.
- On Linux, the server needs glibc 2.33 or later (for example Debian 12, Ubuntu 22.04 or RHEL 9). Older glibc does not have the `stat` and `fstat` functions that the server calls.
- The socket work runs on the thread of your isolate.
- The server implements the `HttpServer`, `HttpRequest` and `HttpResponse` API of `dart:io`. Code for `dart:io` works with no change.

## Use it with Dox

The native server (`dox_http_native`) is the default server of Dox. To use this server:

1. Add the package to your app:

   ```bash
   dart pub add dox_http_server
   ```

2. Give `DoxHttpServer.binder` to `startServer`:

   ```dart
   import 'package:dox_core/dox_core.dart';
   import 'package:dox_http_server/dox_http_server.dart';

   await Dox().startServer(server: DoxHttpServer.binder);
   ```

Dox opens each port with the settings of `AppConfig`: body limits, timeouts, `maxConnections`, `compress`, `http2`, `tls` and the `tls` and `http2` of each port of `AppConfig.ports`.

## Use it without Dox

```dart
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';

Future<void> main() async {
  DoxHttpServer server = await DoxHttpServer.bind(3000);
  await for (HttpRequest request in server) {
    request.response
      ..write('Hello')
      ..close();
  }
}
```

HTTP/2 is off by default. Set `server.http2 = true` to accept h2c (prior knowledge) and, with TLS, ALPN `h2`.

## Use it with shelf

Bind the server, then give it to `shelf_io.serveRequests`. Your shelf handlers and middleware do not change.

```dart
import 'package:dox_http_server/dox_http_server.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  DoxHttpServer server = await DoxHttpServer.bind(3000);
  Handler handler = const Pipeline()
      .addMiddleware(logRequests())
      .addHandler(hello);
  shelf_io.serveRequests(server, handler);
}

Response hello(Request request) {
  return Response.ok('Hello');
}
```

More examples are in the [example](example) folder.

## Take the raw socket

`HttpResponse.detachSocket()` gives the connection to your code. The server then parses no more HTTP on it. Use it for shelf `hijack`, for `WebSocketTransformer.upgrade` of `dart:io`, or for your own protocol.

- The bytes that came after the request head are the first bytes of the socket stream.
- With `writeHeaders: true`, the server sends the status line and your headers first. It adds no length header.
- A TLS connection stays encrypted. Your code reads and writes plain bytes.
- A graceful `close()` of the server does not wait for a detached socket. `close(force: true)` closes it.
- HTTP/2 has no socket to detach. The call throws an `UnsupportedError`.
- `socket.close()` sends the bytes that wait, then closes the full connection. The server drops bytes that the client sends after this.

## The TLS library

TLS, gzip and the fast text functions use a small native library (`libdox_tls`, with BoringSSL, libdeflate and simdutf). A build hook (`hook/build.dart`) gets the library. It tries these sources in this order:

1. A path that you set in the `pubspec.yaml` of your app: `hooks: user_defines: dox_http_server: lib_path: ...`.
2. A local build in `build/tls/` of this package (`tool/build_tls.sh`, or `tool/build_tls.ps1` on Windows).
3. A ready-built library from the GitHub release. The hook checks its sha256. There are builds for macOS (arm64, x64), Linux (x64, arm64) and Windows (x64).

A server without TLS does not need the library. If the library is not there, a server with TLS gives a `TlsException` at bind, and gzip uses the system libdeflate, zlib or `dart:io`. Dox then changes text to UTF-8 with its Dart code.

Use `dart run`, `dart test` or `dart build cli`. `dart compile exe` does not run build hooks.

## License

MIT
