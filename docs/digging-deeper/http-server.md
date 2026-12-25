---
icon: lucide/server
---

# HTTP server

`dox_http_server` is the HTTP server of each Dox app, with HTTP/1.1, HTTP/2 and WebSocket.

## Setup

`dox_core` brings the server, so you add nothing:

```dart
await Dox().startServer();
```

The start log shows the name of the server:

```text
[server] Server started at http://[::]:3000 with 8 isolate (DoxHttpServer)
```

The server runs on Linux, macOS and Windows. On Linux, it needs glibc 2.33 or later, for example Debian 12, Ubuntu 22.04 or RHEL 9.

A slow handler with no `await` blocks all the requests of its isolate. See [Performance mistakes](performance-mistakes.md).

## Select a server

Dox has two servers. To change the server with no change of your code, set `DOX_SERVER` in the environment or in `.env`:

| `DOX_SERVER` | Server | Start log |
| --- | --- | --- |
| not set, empty or `dox` | `dox_http_server`, the default | `(DoxHttpServer)` |
| `native` | [`dox_http_native`](native-server.md), written in Rust | `(NativeHttpServer)` |

```bash
DOX_SERVER=native ./bin/server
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
| Request line and headers | 16 KB | 431, or 414 when the request line is too long |
| Body | `maxBodySize` (10 MB) | 413 |
| Multipart form | `maxMultipartSize` (100 MB) | 413 |
| No body bytes for | `bodyTimeout` (120 seconds) | 408 |
| Body slower than | `minBodyRate` (240 bytes in each second) | 408 |
| Request head arrives in | `idleTimeout` (30 seconds) | connection closed |
| Keep-alive connection with no request | `idleTimeout` (30 seconds) | connection closed |
| Client does not read its answer for | `idleTimeout` (30 seconds) | connection closed |
| Request bodies in memory, in one isolate | 256 MB | 503 for the next request with a body |
| `Content-Length` together with chunked | - | 400 |
| HTTP/1.1 request with no `Host` header | - | 400 |

The values in parentheses are the defaults of `AppConfig`. You can change them in [App config](../reference/app-config.md).

A health check must send a `Host` header.

## Building with no access to GitHub {#set-the-path-of-the-library}

When you build an app with the released Dox packages, the build downloads three ready-built libraries from GitHub:

- `dox_io` has the library for TLS and gzip.
- `dox_convert` has the library for fast UTF-8. Without it, Dart code does the same work.
- `dox_http_native` has the library that encrypts cookies. It is also the native server.

An app that uses `dox_http_client` gets one more library, `libdox_client`, with the same setting.

If your build computer has no access to GitHub, give the path of each library in the root `pubspec.yaml` of your app:

```yaml
hooks:
  user_defines:
    dox_io:
      lib_path: /path/to/libdox_tls.so
    dox_convert:
      lib_path: /path/to/libdox_convert.so
    dox_http_native:
      lib_path: /path/to/libdox_http_native.so
```

The database drivers have the same setting, under `dox_postgres_native` and `dox_mysql_native`. See [Postgres driver](../database/postgres-native.md#when-the-library-does-not-load) and [MySQL driver](../database/mysql-native.md#when-the-library-does-not-load).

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

- [Native server](native-server.md): the server that `DOX_SERVER=native` selects, and how it is different.
- [HTTP/2](http2.md): turn on HTTP/2.
- [Isolate](isolate.md): one server for each CPU core.
- [Performance](performance.md): the benchmark numbers.
