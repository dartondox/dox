---
icon: lucide/server
---

# Native server

`dox_http_native` is the second HTTP server of Dox, written in Rust.

The default server is [`dox_http_server`](http-server.md). Use the native server when your code needs `NativeResponse` or `NativeWebSocket`.

## Setup

Set the environment variable `DOX_SERVER=native`. You do not change your code:

```bash
DOX_SERVER=native ./bin/server
```

The start log then ends with `(NativeHttpServer)`. To select the server in code, see [Select a server](http-server.md#select-a-server).

`dox_core` brings the package, and you do not need Rust. If the library of the server does not load, the app stops at start and the error shows the fix. See [Troubleshooting](../reference/troubleshooting.md#the-native-http-library-did-not-load).

## Differences from the default server {#limits}

Your routes, middleware and controllers are the same on the two servers. The [limits](http-server.md#limits) are also the same, except for the items in this table:

| Item | `dox_http_server` (default) | `dox_http_native` |
| --- | --- | --- |
| Windows | uses all the isolates | uses one isolate |
| `AppConfig.minBodyRate` | has an effect | no effect |
| `AppConfig.tlsHandshakesPerTick` | has an effect | no effect |
| `AppConfig.fileThreads` | no effect | has an effect |
| Request with no `Host`, a bad `Host`, a `\` in the path, or `CONNECT` | 400 | accepted |
| Request line that is too long | 414 | 431 |
| Transfer encoding other than chunked | 400 | 501 |
| Client that does not read its answer | closed after `idleTimeout` | not closed |
| More than 256 MB of request bodies in one isolate | 503 | no limit |
| `NativeResponse` | does not work | works |
| `NativeWebSocket` | does not work | works |

To use the two classes, add the package and import it:

```bash
dart pub add dox_http_native
```

```dart
import 'package:dox_http_native/dox_http_native.dart';
```

## WebSocket

`Route.websocket` and `upgradeWebSocket` operate on each server. Use them when you can. See [WebSocket routes](../the-basic/routing.md#websocket-routes).

`NativeWebSocket.upgrade(request)` operates only on the native server. It gives a `dart:io` `WebSocket`. Your route, middleware and the `Origin` check run first, and a normal answer (like 403) refuses the upgrade:

```dart
if (NativeWebSocket.isUpgradeRequest(request)) {
  WebSocket socket = await NativeWebSocket.upgrade(request,
      protocol: 'chat', maxMessageSize: 64 * 1024);
}
```

A message over `maxMessageSize` (16 MB by default) closes the socket with code 1009.

### Finding lost clients

Set `pingInterval` to find clients that went away with no close, like a phone that lost its network. When the client stays quiet for two intervals, the socket closes with code 1001:

```dart
socket.pingInterval = Duration(seconds: 30);
```

## Checking the response state

Cast the response of the `dart:io` request to `NativeResponse` to read its state. In a Dox handler, the `dart:io` request is `req.httpRequest`:

```dart
NativeResponse res = req.httpRequest.response as NativeResponse;
bool sent = res.headSent;
bool left = res.isGone;
await Future.any(<Future<void>>[res.gone, res.done]);
```

`headSent` is true when the status and the headers went out. `isGone` is true when the client left, and `gone` completes at that time.

`gone` never completes for a response that ends normally, so always race it against `done` or a timeout.

## Building with no access to GitHub {#where-the-library-comes-from}

The build downloads the ready-built library of the server from GitHub. If your build computer has no access to GitHub, set `lib_path`. See [HTTP server](http-server.md#set-the-path-of-the-library).

## Without Dox

`dox_http_native` also works on its own, in any Dart app:

```bash
dart pub add dox_http_native
```

Bind a server and listen for requests, as with the `dart:io` `HttpServer`:

```dart
import 'dart:io';

import 'package:dox_http_native/dox_http_native.dart';

Future<void> main() async {
  NativeHttpServer server = await NativeHttpServer.bind(3000);
  server.listen((HttpRequest req) async {
    req.response.write('Hello World');
    await req.response.close();
  });
}
```

With no address, the server listens on all interfaces. These are the options of `bind`:

```dart
NativeHttpServer.bind(
  3000,
  address: '127.0.0.1',
  maxConnections: 10000, // no limit by default
  maxBodySize: 10 * 1024 * 1024,
  maxMultipartSize: 50 * 1024 * 1024,
  bodyTimeout: Duration(seconds: 120),
  idleTimeout: Duration(seconds: 30),
  http2: true, // see HTTP/2
);
```

### Checking the library

`NativeHttpServer.isAvailable` is true when the native library loads. `loadError` gives the reason when it does not load:

```dart
if (!NativeHttpServer.isAvailable) print(NativeHttpServer.loadError);
```

### Stopping the server

`close()` waits for open requests. `close(force: true)` closes all connections immediately:

```dart
await server.close();
```

## Next steps

- [HTTP server](http-server.md): the default server.
- [HTTP/2](http2.md): turn on HTTP/2.
- [Performance](performance.md): the benchmark numbers.
- [Isolate](isolate.md): one server for each CPU core.
