## 0.0.1-alpha.2

- Fixed: on Windows, a server with TLS gave "no TLS library" also when `dox_tls.dll` was there. Thus TLS did not work on Windows in 0.0.1-alpha.1.
- Fixed: when the download of the TLS library fails (no network, or GitHub does not answer), the next build tries the download again. Before, the build kept the result with no library until the package changed.

## 0.0.1-alpha.1

- First alpha. An HTTP server in pure Dart, with the `dart:io` `HttpServer` API.
- HTTP/1.1, HTTP/2 (h2c and TLS) and WebSocket.
- Linux (epoll), macOS (kqueue) and Windows (WSAPoll).
- TLS and gzip with a ready-built native library (BoringSSL and libdeflate). The build hook downloads it and checks its sha256.
- Shelf runs on `DoxHttpServer` and passes the shelf adapter tests.
