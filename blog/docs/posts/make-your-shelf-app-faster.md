---
title: "Make your Shelf app faster: change the server, keep the code"
date:
  created: 2026-12-31
authors:
  - aj
categories:
  - Performance
tags:
  - shelf
  - performance
  - http
  - server
slug: make-your-shelf-app-faster
description: "Run your Shelf app on dox_http_server in place of dart:io. Your handlers, routes and middleware stay the same. A small route did 3.1 times as many requests."
---

# Make your Shelf app faster: change the server, keep the code

Shelf does not open the port itself. `shelf_io` uses the `HttpServer` of `dart:io` for that, and you can replace it with [`dox_http_server`](https://pub.dev/packages/dox_http_server). In our test, a small Shelf route then did 3.1 times as many requests a second. The handlers, the routes and the middleware did not change.

<!-- more -->

| Shelf route | `dart:io` | `dox_http_server` | Difference |
| --- | ---: | ---: | ---: |
| `GET`, small text | 64,100 req/s | 197,900 req/s | 3.1× |
| `POST`, 1 KB body | 44,700 req/s | 102,000 req/s | 2.3× |
| `GET`, JSON list of 20 items | 32,500 req/s | 57,400 req/s | 1.8× |
| `GET`, waits 10 ms | 19,300 req/s | 18,900 req/s | same |

You do not need the Dox framework for this. The package works in any Dart app.

## 1. Add the package

You need Dart 3.13 or later. On Linux, you also need glibc 2.33 or later, for example Debian 12 or Ubuntu 22.04.

```bash
dart pub add dox_http_server
```

## 2. Change the server

Before:

```dart title="bin/server.dart"
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  Handler handler = const Pipeline()
      .addMiddleware(logRequests())
      .addHandler(hello);

  await shelf_io.serve(handler, '0.0.0.0', 3000);
}

Response hello(Request request) => Response.ok('Hello');
```

After:

```dart title="bin/server.dart" hl_lines="1 10 11"
import 'package:dox_http_server/dox_http_server.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  Handler handler = const Pipeline()
      .addMiddleware(logRequests())
      .addHandler(hello);

  DoxHttpServer server = await DoxHttpServer.bind(3000, address: '0.0.0.0');
  shelf_io.serveRequests(server, handler);
}

Response hello(Request request) => Response.ok('Hello');
```

`shelf_router` and `shelf_web_socket` work with no change.

## 3. Change the build command

`dart compile exe` stops with an error, because the package has build hooks. Use `dart build cli`:

```bash
dart build cli -t bin/server.dart -o build
./build/bundle/bin/server
```

The bundle has a `bin` folder and a `lib` folder. Copy the full bundle to your server or Docker image:

```dockerfile title="Dockerfile"
FROM dart:stable AS build
WORKDIR /app
COPY pubspec.* ./
RUN dart pub get
COPY . .
RUN dart build cli -t bin/server.dart -o /out

FROM debian:trixie-slim
COPY --from=build /out/bundle /app
EXPOSE 3000
CMD ["/app/bin/server"]
```

## 4. Check your limits

`dox_http_server` has limits that `dart:io` does not have. If your app gets large uploads, set `maxBodySize`:

```dart
DoxHttpServer server = await DoxHttpServer.bind(
  3000,
  maxBodySize: 500 * 1024 * 1024,
  idleTimeout: const Duration(seconds: 60),
);
```

| Option | Default | What occurs at the limit |
| --- | --- | --- |
| `maxBodySize` | 100 MB | The client gets a 413 |
| `idleTimeout` | 30 seconds | The server closes the quiet connection. `dart:io` waits 120 seconds. |

## Use all your CPU cores

One isolate uses one core. Start more isolates on the same port. You do not need `shared: true`:

```dart
import 'dart:io';
import 'dart:isolate';

Future<void> main() async {
  for (int i = 1; i < Platform.numberOfProcessors; i++) {
    await Isolate.spawn(startServer, i);
  }
  await startServer(0);
}

Future<void> startServer(int id) async {
  DoxHttpServer server = await DoxHttpServer.bind(3000);
  shelf_io.serveRequests(server, handler);
}
```

Each isolate has its own memory, so make the `handler` a top-level value or build it in `startServer`.

## HTTPS, HTTP/2 and gzip

`dart:io` has no HTTP/2 server. Here it is one line:

```dart
DoxHttpServer server = await DoxHttpServer.bind(
  443,
  tls: const DoxTlsOptions(
    certificatePath: 'fullchain.pem',
    keyPath: 'privkey.pem',
  ),
);
server.http2 = true;
server.autoCompress = true;
shelf_io.serveRequests(server, handler);
```

`tls` replaces the `securityContext` of `shelf_io.serve`.

## When it does not help

The server makes the HTTP work faster. It does not make your handler faster.

- **Handlers that wait.** The 10 ms route did the same number of requests on the two servers. If your routes mostly wait for a database, expect a small difference.
- **Handlers that do much work.** The JSON route got less than the small route, because `jsonEncode` takes the same time on each server.

## How we measured

One Shelf app with `shelf_router` ran on both servers: `shelf` 1.4.3, `dox_http_server` 0.1.0 and Dart 3.14.5. The server had 2 cores and 2 isolates, and `wrk` sent requests on 256 connections from the other 6 cores. The test ran on Linux in Docker on a Mac laptop.

| | `dart:io` | `dox_http_server` |
| --- | ---: | ---: |
| P99, small `GET` | 7.9 ms | 2.6 ms |
| P99, `POST` | 8.3 ms | 5.2 ms |
| P99, JSON | 10.4 ms | 9.1 ms |
| Memory, average of all routes | 42 MB | 41 MB |

Each number is the median of 2 runs of 12 seconds, or 3 runs for `POST`. Your numbers will be different, so measure your own app.

To know how the server works, read [Why we rewrote the Dox HTTP server in Dart](why-a-dart-http-server.md). If something in your Shelf app does not work with it, open a [GitHub issue](https://github.com/dartondox/dox/issues).
