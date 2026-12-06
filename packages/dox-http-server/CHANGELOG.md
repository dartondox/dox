## Unreleased

- New: `DoxHttpServer.binder` runs the server under Dox: `Dox().startServer(server: DoxHttpServer.binder)`. Dox opens each port with the settings of `AppConfig`. It is a `ServerAdapter` of dox_annotation, so this package does not depend on dox_core. Add this package to the `pubspec.yaml` of the app.
- Added: `HttpResponse.detachSocket()`. Your code gets the raw socket of the connection, also on TLS. Shelf `hijack` and `WebSocketTransformer.upgrade` of `dart:io` now work on `DoxHttpServer`. HTTP/2 has no socket to detach.
- Changed: you can set the status code `101`. The server sends it only in the head that `detachSocket()` writes. A normal answer with `101` goes out as `500`.

## 0.0.1-alpha.2

- Fixed: on Windows, a server with TLS gave "no TLS library" also when `dox_tls.dll` was there. Thus TLS did not work on Windows in 0.0.1-alpha.1.
- Fixed: when the download of the TLS library fails (no network, or GitHub does not answer), the next build tries the download again. Before, the build kept the result with no library until the package changed.

## 0.0.1-alpha.1

- First alpha. An HTTP server in pure Dart, with the `dart:io` `HttpServer` API.
- HTTP/1.1, HTTP/2 (h2c and TLS) and WebSocket.
- Linux (epoll), macOS (kqueue) and Windows (WSAPoll).
- TLS and gzip with a ready-built native library (BoringSSL and libdeflate). The build hook downloads it and checks its sha256.
- Shelf runs on `DoxHttpServer` and passes the shelf adapter tests.
