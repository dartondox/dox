---
date:
  created: 2026-12-09
authors:
  - dox
categories:
  - Releases
tags:
  - release
  - security
  - routing
slug: dox-patch-release-2026-12-09
---

# Dox patch release: 9 December 2026

This release is patch versions only. The Dart server gets memory limits for one server, so many connections together can not fill the memory. The router now runs the most specific route. One route change can need a check in your app.

<!-- more -->

> **Key takeaways**
>
> - **Route matching changed.** `/users/new` now wins over `/users/{id}`, also when you added `/users/{id}` first. See [Read before you update](#read-before-you-update).
> - **Memory limits for one server.** The Dart server has budgets for request bodies, WebSocket message parts and HTTP/2 answers. They are on by default. See [Memory limits](#memory-limits-in-the-dart-server).
> - **Faster parameter routes.** With 128 parameter routes below one prefix, a request for the last route is 48% to 78% faster. See [Faster](#faster).
> - **A limit for form fields.** `AppConfig.maxFormFields` stops a form of many very small fields. See [New](#new).
> - **Results from HttpArena.** This release ran on the HttpArena machine: the benchmark, the protocol tests and 41 attacks. See [Benchmark](#benchmark).
> - **Easy to update.** Run `dart pub upgrade`.

## Versions

| Package | New version |
| --- | --- |
| `dox_core` | 3.2.15 |
| `dox_http_server` | 0.0.5 |

No change: all the other packages and the app template.

## How to update

1. Get the new versions:

    ```bash
    dart pub upgrade
    ```

2. Build or start the app again.

3. Read [Read before you update](#read-before-you-update).

You do not need to run `build_runner` again.

## Read before you update

### The most specific route runs

Before, Dox ran the route that you added first. Now Dox runs the most specific route.

```dart
Route.get('/users/{id}', showUser);
Route.get('/users/new', newUserForm);
```

| Request | Before | This release |
| --- | --- | --- |
| `GET /users/new` | `showUser`, with `id` equal to `new` | `newUserForm` |
| `GET /users/42` | `showUser` | `showUser` |

For the same method and host, the order is:

1. An exact path, for example `/users/new`.
2. A parameter with a matching `where` rule, for example `/users/{id}` with a number rule.
3. A parameter with no rule, for example `/users/{name}`.
4. A parameter for the rest of the path, for example `/users/{rest*}`.

When two routes are equally specific, the route that you added first runs.

**What to check.** Find a route like `/users/new` that you added after a route like `/users/{id}`. It did not run before, and it runs now. It has only its own middleware, not the middleware of `/users/{id}`. Make sure that it has the middleware it needs, for example the auth middleware:

```dart
Route.middleware(<dynamic>[AuthMiddleware()], () {
  Route.get('/users/{id}', showUser);
  Route.get('/users/new', newUserForm);
});
```

If your routes are already in the order from exact to general, nothing changes for you. See [Routing](/latest/the-basic/routing/).

## Memory limits in the Dart server

These changes are in `dox_http_server`, the Dart server (`DOX_SERVER=dox`). The native server did not change.

Before, each connection had its limits. But there was no limit for all the connections of one server together. Thus many clients together could fill the memory and stop the server. This release adds these limits. All of them are on by default.

| Limit | Default | What it limits |
| --- | --- | --- |
| `DoxHttpServer.requestBodyBudget` | 256 MiB | Request bodies of 1 MiB or less that the server reads before the handler runs, and the parts of WebSocket messages that are not complete |
| `DoxHttpServer.http2AnswerBudget` | 128 MiB | HTTP/2 answers that wait for clients that do not read |
| `lingerSlots` | 256 connections | Connections that still send data after an error answer |

Each budget is for one server, thus for one isolate. Set a budget to 0 to stop its limit.

### Request bodies

The server reads an HTTP/1.1 body of 1 MiB or less before the handler runs. While the budget is full, a new request with such a body gets `503`, and the server closes the connection. A request with no body does not use the budget. A larger body that goes to the handler in parts does not use it also.

### WebSocket message parts

A client can send the parts of a message and never send the last part. Each socket can keep 16 MiB of parts by default. Now these parts count in `requestBodyBudget` until the message is complete. When the parts are more than the budget, the server drops the parts of that socket and closes it with the code 1013 (try again later). A message in one frame does not use the budget.

### HTTP/2 answers that wait

A client can set its flow-control window to 0 and open many streams (CVE-2019-9517). The server then makes each answer and keeps it. Now, when the answers are more than the budget, the server resets the answers that waited the longest with `ENHANCE_YOUR_CALM`. The connection stays open. An answer that a client still reads goes after an answer that a client never takes.

### WebSocket pings

A client that sends pings and reads no pongs could make the server keep up to 64 MiB of pongs for each connection. Now, when more than 16 KiB is not sent, the server keeps only the last ping. RFC 6455 permits a pong for only the last ping.

### Data after an error answer

After a `431`, `413` or `400` answer, the server reads and drops the data that the client still sends, for a maximum of 2 seconds. Thus the client sees the answer and not a reset. Now a maximum of 256 connections of one server do this at the same time. More connections close at once.

### How we tested

[HttpArena](https://http-arena.com) has a resilience test. It runs 41 attacks against the server in a container with 4 GiB of memory and 2 CPUs, each with approximately 32,000 connections. It ran this release in [the pull request of the Dox entry](https://github.com/http-arena/HttpArena/pull/1938).

| Run | Dox | Score | Survived | Degraded | Hung | Out of memory |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 8 December | `dox_http_server` 0.0.4 | 23.5 of 41 | 22 | 3 | 1 | 15 |
| 9 December | this release | 36 of 41 | 33 | 6 | 0 | 2 |

"Degraded" means that the server did not answer some health checks during the attack, and then recovered. See [the full report](https://github.com/http-arena/HttpArena/pull/1938#issuecomment-7545000823).

These attacks stopped the server before, and the server survives them now: `large-upload`, `header-bomb`, `header-count-flood`, `decompression-bomb`, `decomp-codec-bypass`, `hashdos`, `continuation-flood`, `hpack-bomb`, `window-stall`, `ws-fragment-bomb` and `ws-deflate-bomb`.

### What is still open

- **`slow-read`.** The server still runs out of memory. Many clients ask for a large answer and read it very slowly. Use a rate limit in front of the app.
- **`json-bignum`.** The result is not stable. The server recovered in one run and ran out of memory in the next run with the same code. We continue to work on it.
- **`hpack-bomb`.** The server survived in the last run. It ran out of memory one time in a run before, with the same code.
- **6 attacks degrade the server.** They are `tiny-chunk-flood`, `pipelining-flood`, `json-nesting-bomb`, `multipart-flood`, `percent-decode-quadratic` and `ws-pong-flood`. The server recovers in 0 to 31 seconds.

## New

### `AppConfig.maxFormFields`

`maxFormFields` is the maximum number of fields in a urlencoded body, and the maximum number of parts in a multipart body. The default is 1000. A body with more gets `413`, and Dox closes the connection.

```dart
AppConfig(
  maxFormFields: 5000,
);
```

A body of many very small fields is slow to read. A urlencoded body of 100,000 fields (0.9 MB) used 16 ms of one core. A multipart body of 50,000 parts stopped the server. To read larger forms, set a higher value. See [Request](/latest/the-basic/request/).

## Faster

### Parameter routes

Dox looks up parameter routes by path segment. A request for `/api/posts/42` skips routes such as `/api/users/{id}` that share only the `/api` prefix. Before, Dox tried these routes one after the other, so a route that you added late was slower than a route that you added early.

We made an app with 128 parameter routes below one prefix, from `/api/r0/{id}` to `/api/r127/{id}`. Each request has a new `id`. The rig is Linux in Docker on an Apple M2 laptop, with 2 server cores and 256 connections (wrk). There are 2 rounds.

| Request | Before (3.2.14) | This release | Change |
| --- | ---: | ---: | ---: |
| The last route, `/api/r127/{id}` | 207K to 285K | 369K to 424K | +48% to +78% |
| The first route, `/api/r0/{id}` | 332K to 364K | 354K to 444K | +7% to +22% |

The numbers are requests a second, as the range of the 2 rounds. The memory of the server is the same, approximately 30 MiB.

- **The position of a route does not change its speed now.** In this release, the last route is as fast as the first route. Before, the last route was 22% to 38% slower.
- **The gain is for apps with many parameter routes below one prefix.** An app with a small number of routes gets no clear change.
- **The gain for the first route is not clear.** The two rounds do not agree (+7% and +22%).

## Benchmark

HttpArena ran this release on its 64-core benchmark machine, in [the pull request of the Dox entry](https://github.com/http-arena/HttpArena/pull/1938). The entry uses `dox_core` 3.2.15 and `dox_http_server` 0.0.5 from pub.dev. See [the full result](https://github.com/http-arena/HttpArena/pull/1938#issuecomment-7544620948).

| Test | Connections | Requests a second | Memory |
| --- | ---: | ---: | ---: |
| `baseline`, HTTP/1.1 | 4,096 | 2,899,735 | 667 MiB |
| `pipelined` | 4,096 | 18,566,694 | 654 MiB |
| `limited-conn` | 4,096 | 2,324,591 | 850 MiB |
| `json-comp` | 4,096 | 756,972 | 791 MiB |
| `json-tls` | 4,096 | 1,384,192 | 743 MiB |
| `async` | 32,000 | 1,704,278 | 1.6 GiB |
| `async-db` | 1,024 | 280,764 | 906 MiB |
| `fortunes` | 1,024 | 56,780 | 1,017 MiB |
| `baseline-h2` | 1,024 | 11,689,249 | 653 MiB |
| `baseline-h2c` | 1,024 | 12,218,079 | 662 MiB |
| `static-h2` | 256 | 600,993 | 1.9 GiB |
| `json-h2c` | 1,024 | 2,129,905 | 1,000 MiB |
| `unary-grpc` | 256 | 6,447,350 | 822 MiB |
| `unary-grpc-tls` | 256 | 6,342,047 | 884 MiB |
| `echo-ws` | 4,096 | 4,260,000 | 700 MiB |
| `echo-ws-pipeline` | 4,096 | 60,723,097 | 673 MiB |
| `connections-1m` | 1,000,000 | 249,956 | 5.8 GiB |

For WebSocket, the number is messages a second. `connections-1m` holds one million open connections at a fixed rate of 250,000 requests a second. Its p99 is 0.67 ms.

### Rank in each family

| Family | Score | Rank |
| --- | ---: | --- |
| HTTP/1.1 | 4,688.4 | 13 of 38 |
| HTTP/2 | 2,192.2 | 12 of 22 |
| gRPC | 1,771.5 | 6 of 14 |
| WebSocket | 2,657.7 | 10 of 26 |
| Database | 915.3 | 4 of 13 |

The ranks are from the default view of the HttpArena board at the time of the run.

### Protocol tests

| Suite | Tool | Result |
| --- | --- | --- |
| HTTP/1.1 | http11probe | 159 of 159 |
| HTTP/2 | h2spec 2.6.0 | 146 of 146 with TLS, 146 of 146 on h2c |
| WebSocket | Autobahn test suite | 244 of 244 |

### What the numbers do not show

- **This is not a before and after.** The table shows this release only. Our own A/B test on a laptop found no clear difference between this release and the previous packages. This release does not change the speed of plain HTTP.
- **The pull request is a draft.** The results are not on the public board of HttpArena yet.
- **This is one machine.** Your numbers will be different.

## Security

We compared this release with the HTTP/2 and WebSocket advisories of 2026. We found no gap:

- **WebSocket messages in parts** (as in CVE-2026-48779 and CVE-2026-62389). The parts of a message can not be more than the message limit. The parts of all sockets now count in `requestBodyBudget`.
- **HTTP/2 DATA frames with compression** (as in CVE-2026-56819). Dox does not decompress request bodies.
- **Upgrade to HTTP/2 with a body** (as in CVE-2026-58055). The Dart server has HTTP/2 over cleartext only with prior knowledge. It has no upgrade from HTTP/1.1.

Full list: the CHANGELOG of each package.
