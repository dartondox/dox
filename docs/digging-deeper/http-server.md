---
icon: lucide/server
---

# HTTP server

Dox runs on the HTTP server of the package `dox_http_server`. The server is written in Dart, and it speaks HTTP/1.1, HTTP/2 and WebSocket.

## Setup

Each Dox app has this server. `dox_core` brings the package, so you add nothing:

```dart
await Dox().startServer();
```

The start log shows the name of the server:

```text
[server] Server started at http://[::]:3000 with 8 isolate (DoxHttpServer)
```

The server runs on Linux, macOS and Windows. On Linux, it needs glibc 2.33 or later, for example Debian 12, Ubuntu 22.04 or RHEL 9.

!!! note "Upgrade from Dox 3.2"
    If the `pubspec.yaml` of your app has the line `dox_http_server: ^0.0.x`, remove the line or change it to `^0.1.0`. If you do not, `dart pub upgrade` keeps the older version of `dox_core`.

## How it works

Each isolate runs its own server, on the thread of the isolate. Thus a request does not wait for a different thread.

1. The server asks the system which sockets are ready. It uses epoll on Linux, kqueue on macOS and WSAPoll on Windows, through `dart:ffi`.
2. The server reads the sockets and parses the requests.
3. Dart runs your handlers.
4. The server writes the answers to the sockets.

When the isolate has no work, a small helper isolate watches the sockets and wakes it.

A slow synchronous handler stops all the sockets of its isolate. An `await` gives the isolate back.

The server has the same API as the `dart:io` `HttpServer`, so code for `dart:io` works with no change.

## Select a server

Dox has two servers. To change the server with no change of your code, set the environment variable `DOX_SERVER`. You can also set it in `.env`:

| `DOX_SERVER` | Server | Start log |
| --- | --- | --- |
| not set, empty or `dox` | `dox_http_server`, the default | `(DoxHttpServer)` |
| `native` | [`dox_http_native`](native-server.md), written in Rust | `(NativeHttpServer)` |

```bash
DOX_SERVER=native ./bin/server
```

A different value stops the start with this error:

```text
Invalid argument (DOX_SERVER): must be dox or native: "nativ"
```

### Select a server in code

A server in `startServer(server:)` has priority over `DOX_SERVER`. Use it when the app must always run on one server:

```dart
await Dox().startServer(server: BuiltInServer.nativeHttpServer);
```

| Value | Server |
| --- | --- |
| `BuiltInServer.doxHttpServer` | `dox_http_server` |
| `BuiltInServer.nativeHttpServer` | `dox_http_native` |
| `BuiltInServer.ioHttpServer` | the `dart:io` server of the Dart SDK. It has no HTTP/2. |

## Limits

These limits stop a bad client before your code runs:

| Limit | Value | Answer |
| --- | --- | --- |
| Request line and headers | 16 KB | 431 |
| Body | `maxBodySize` (10 MB) | 413 |
| Multipart form | `maxMultipartSize` (100 MB) | 413 |
| No body bytes for | `bodyTimeout` (120 seconds) | 408 |
| Body slower than | `minBodyRate` (240 bytes in each second) | 408 |
| Request head arrives in | `idleTimeout` (30 seconds) | connection closed |
| Keep-alive connection with no request | `idleTimeout` (30 seconds) | connection closed |
| Client does not read its answer for | `idleTimeout` (30 seconds) | connection closed |
| Request bodies in memory, in one isolate | 256 MB | 503 for the next request with a body |
| `Content-Length` together with chunked | - | 400 |

The values in parentheses are the defaults of `AppConfig`. You can change them in [App config](../reference/app-config.md).

The server also gives `400` to these requests:

- An HTTP/1.1 request with no `Host` header.
- A `Host` header with incorrect characters.
- A path with `\`.
- A `CONNECT` request.

If your health check does not send a `Host` header, add one.

## The library for TLS and gzip

The server needs no native library for plain HTTP. TLS and gzip use a small native library, `libdox_tls`, of the package `dox_io`. The library contains BoringSSL and libdeflate.

You do not build the library. A build hook gets a ready-built library when you build the app. There are builds for macOS (arm64, x64), Linux (x64, arm64) and Windows (x64).

Build with `dox build` or `dart build cli`. `dart compile exe` does not run build hooks, so the app has no library.

If the library is not there:

- A server with [TLS](deployment.md#https-without-a-proxy) does not start. It gives a `TlsException`.
- gzip uses the libdeflate or the zlib of the system, or `dart:io`.

### Set the path of the library

The build hook gets the library from the GitHub release. If your build computer has no access to GitHub, give the path of the library in the root `pubspec.yaml` of your app:

```yaml
hooks:
  user_defines:
    dox_io:
      lib_path: /path/to/libdox_tls.so
```

The hook uses the first source that it finds:

1. The `lib_path` in `pubspec.yaml`.
2. A local build in `build/tls/` of `dox_io`. To make it, run `tool/build_tls.sh`, or `tool/build_tls.ps1` on Windows.
3. The ready-built library from the GitHub release. The hook checks its sha256.

`dox_convert` has a second small library, `libdox_convert`, for long text. You can set its `lib_path` in the same way. If this library is not there, Dox uses its Dart code.

## Differences between the two servers

Your routes, middleware and controllers are the same on the two servers. These items are different:

| Item | `dox_http_server` (default) | `dox_http_native` |
| --- | --- | --- |
| Language | Dart | Rust |
| TLS library | BoringSSL | rustls |
| Windows | uses all the isolates | uses one isolate |
| `AppConfig.minBodyRate` | has an effect | no effect |
| `AppConfig.tlsHandshakesPerTick` | has an effect | no effect |
| `AppConfig.fileThreads` | no effect | has an effect |
| Request with no `Host`, a bad `Host`, a `\` in the path, or `CONNECT` | 400 | accepted |
| Client that does not read its answer | closed after `idleTimeout` | not closed |
| More than 256 MB of request bodies in one isolate | 503 | no limit |
| `req.response as NativeResponse` | does not work | works |
| `NativeWebSocket.upgrade` | does not work | works |

For a WebSocket, use `Route.websocket` or `upgradeWebSocket`. They operate on each server. See [WebSocket](../the-basic/routing.md#websocket-routes).

To let a client stop a download for a longer time, increase `idleTimeout`.

## Without Dox

`dox_http_server` also works on its own, in any Dart app:

```bash
dart pub add dox_http_server
```

Bind a server and read the requests, as with the `dart:io` `HttpServer`:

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

HTTP/2 is off by default. Set `server.http2 = true` to turn it on.

## Next steps

- [Native server](native-server.md): the server that `DOX_SERVER=native` selects.
- [HTTP/2](http2.md): turn on HTTP/2.
- [Isolate](isolate.md): one server for each CPU core.
- [Performance](performance.md): the benchmark numbers.
