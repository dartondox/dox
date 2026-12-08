---
date:
  created: 2026-12-08
authors:
  - dox
categories:
  - Performance
tags:
  - performance
  - http
  - server
slug: why-a-dart-http-server
---

# Why we rewrote the Dox HTTP server in Dart

Until now, the Dox HTTP server was written in Rust. It was fast, and we were proud of it. Now we have a new server, `dox_http_server`, written in pure Dart. In the next minor release it becomes the default server of Dox. The Rust server stays as a fallback.

This post explains why we moved, what we got, and what we lost.

<!-- more -->

> **Key takeaways**
>
> - **The cost was at the border.** The Rust server was fast on its own. The cost was in moving every request and every body from Rust to Dart.
> - **Async handlers are 2× faster.** 242k req/s, up from 124k, on the same 2 cores.
> - **Static files are 35% faster.** 114k req/s, up from 84k.
> - **One language.** You can read, debug and fix the whole stack in Dart.
> - **Not a win everywhere.** Pipelined, plain HTTP/2 and TLS JSON are 8% to 15% slower than the Rust server.

## How the Rust server worked

`dox_http_native` ran the sockets in Rust. It parsed HTTP/1.1 and HTTP/2, handled TLS, and then sent each request to Dart through `dart:ffi`. Dart ran your handler and sent the answer back to Rust.

On a simple `GET /`, this design was very fast. The Rust side did almost nothing wrong. But every request crossed the border two times, and real apps do more than `GET /`.

## The problem: the border

### Request bodies

The first problem that made us start this work was request bodies.

A body comes in from the socket in parts. In the Rust server, each part had to be copied into Dart memory, and the handler then joined the parts into one list. When we turned on body streaming, a 100 KB POST became 9× slower. We fixed it in Rust with external memory and bigger buffers. But the fix showed us the real issue: each time we changed how bodies work, we had to change two languages, an ABI and the glue between them.

In the Dart server, the bytes go from the socket into Dart memory one time. There is nothing to hand over.

### Async handlers

Most real handlers `await` something: a database, a cache, another service. In the Rust server, the Rust thread and the Dart isolate had to pass work and wake each other up. When many requests wait at the same time, that cost adds up.

The Dart server runs the socket loop on the isolate's own thread. It uses epoll on Linux, kqueue on macOS and WSAPoll on Windows, through `dart:ffi`. When a handler awaits, the same loop takes the next socket event. Nothing has to wake a second thread.

## The results

All numbers: Linux in Docker, server on 2 cores, load on 6 other cores, median of 3 rounds.

| Test | Rust server | Dart server | Change |
| --- | ---: | ---: | ---: |
| Async handler (`/delay/10`, 32,000 connections) | 124k req/s | 242k req/s | +95% |
| Static files | 84k req/s | 114k req/s | +35% |
| 100 KB POST echo | 12.8k req/s | 14.2k req/s | +11% |

### HttpArena

[HttpArena](https://http-arena.com) runs every framework on the same 64-core machine. These are the changes from the Rust server to the Dart server in its tests:

| Test | Rust server | Dart server | Change |
| --- | ---: | ---: | ---: |
| Async handler (32,000 connections) | 1.25M req/s | 1.69M req/s | +36% |
| Static files over HTTP/2 (256 connections) | 366k req/s | 610k req/s | +67% |
| Fortunes (database + HTML template) | 43.8k req/s | 56.0k req/s | +28% |
| Async database (1,024 connections) | 280k req/s | 283k req/s | +1% |
| `GET /` (4,096 connections) | 2.83M req/s | 2.85M req/s | +1% |

## One language

This was not only about speed.

- **You can read all of it.** A stack trace goes from your handler down to the socket, all in Dart.
- **More people can help.** A Dart developer can fix a bug in the server. Before, they had to know Rust, `dart:ffi` and our ABI.
- **It speaks `dart:io`.** The server implements the `HttpServer`, `HttpRequest` and `HttpResponse` API of `dart:io`. See the next section.
- **Fewer moving parts.** No Rust toolchain, no ABI version to keep in step, no handover code to test on both sides.

The server is not 100% Dart. TLS uses BoringSSL and gzip uses libdeflate, both through `dart:ffi`. These are libraries that do one job well, so we use them. But the HTTP code, the HTTP/2 code, WebSocket and the socket loop are all Dart.

## Use it without Dox: shelf and `dart:io`

`dox_http_server` is not only for Dox. It is a drop-in replacement for the `HttpServer` of `dart:io`. If your app uses `HttpServer.bind`, change one line:

```dart
import 'dart:io';

import 'package:dox_http_server/dox_http_server.dart';

Future<void> main() async {
  // Before: HttpServer server = await HttpServer.bind('0.0.0.0', 3000);
  DoxHttpServer server = await DoxHttpServer.bind(3000);
  await for (HttpRequest request in server) {
    request.response
      ..write('Hello')
      ..close();
  }
}
```

### shelf

Bind the server, then give it to `shelf_io.serveRequests`. Your shelf handlers and middleware do not change:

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

Shelf `hijack` works too, through `HttpResponse.detachSocket()`, and so does `WebSocketTransformer.upgrade` of `dart:io`.

You also get HTTP/2 (h2c and TLS) with `server.http2 = true`, which the `HttpServer` of `dart:io` does not have, and faster gzip through libdeflate.

## What we lost

We want to be honest about this.

- **Pipelined requests.** 17.2M → 15.9M req/s (−7.7%), 4,096 connections, 16 requests in flight on each.
- **Plain HTTP/2.** `GET /` over HTTP/2 is 8% to 10% slower, with and without TLS.
- **JSON over TLS and h2c.** 10% to 15% slower.

These tests do very little work per request, so the cost of the Dart runtime shows most: bounds checks, garbage collection and type checks. Our parser and writer are already tuned. We keep working on it.

## What happens to the Rust server

It stays. `dox_http_native` keeps getting fixes, and you can switch back to it if the Dart server does not fit your app.
<!-- TODO: add the exact switch-back code once the next minor release fixes it. -->

## Try it

```bash
dart pub add dox_http_server
```

```dart
import 'package:dox_core/dox_core.dart';
import 'package:dox_http_server/dox_http_server.dart';

await Dox().startServer(server: DoxHttpServer.binder);
```

If you find a case where it is slower than the Rust server, open an issue. We want to know.
