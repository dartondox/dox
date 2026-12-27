# dox_http_server

An HTTP server in pure Dart. It speaks HTTP/1.1 and HTTP/2 (h2c and TLS). It also speaks WebSocket.

[![pub package](https://img.shields.io/pub/v/dox_http_server.svg)](https://pub.dev/packages/dox_http_server)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/dartondox/dox/blob/main/LICENSE)

Part of [Dox](https://dartondox.dev), a web backend framework for Dart.

## Install

A Dox app has this server already. Add the package to use the server without Dox:

```bash
dart pub add dox_http_server
```

## How it works

- The server reads the sockets with `dart:ffi`: epoll on Linux, kqueue on macOS and WSAPoll on Windows.
- On Linux, the server needs glibc 2.33 or later (for example Debian 12, Ubuntu 22.04 or RHEL 9). Older glibc does not have the `stat` and `fstat` functions that the server calls.
- The socket work runs on the thread of your isolate.
- The server implements the `HttpServer`, `HttpRequest` and `HttpResponse` API of `dart:io`. Code for `dart:io` works with no change.

## Use it with Dox

This is the default server of Dox. You do not have to add the package:

```dart
import 'package:dox_core/dox_core.dart';

await Dox().startServer();
```

To use the native server (`dox_http_native`), set the environment variable `DOX_SERVER=native`.

With `dox_core` 3.2, add the package and use `startServer(server: DoxHttpServer.binder)`.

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

TLS and gzip use a small native library, `libdox_tls`, of the package [`dox_io`](https://pub.dev/packages/dox_io). The build hook of `dox_io` downloads the library. There are builds for macOS (arm64, x64), Linux (x64, arm64) and Windows (x64).

To use your own library, set `lib_path` for `dox_io` in the root `pubspec.yaml` of your app. Refer to the README of `dox_io`.

A server without TLS does not need the library. If the library is not there, a server with TLS gives a `TlsException` at bind, and gzip uses the system libdeflate, zlib or `dart:io`.

The package [`dox_convert`](https://pub.dev/packages/dox_convert) also downloads a small library, for faster UTF-8 and JSON. Without it, Dart code does the same work.

Use `dart run`, `dart test` or `dart build cli`. `dart compile exe` does not run build hooks.

## License

MIT
