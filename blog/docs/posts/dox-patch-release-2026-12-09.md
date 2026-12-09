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
> - **A limit for form fields.** `AppConfig.maxFormFields` stops a form of many very small fields. See [New](#new).
> - **Speed is the same.** Our A/B test found no clear difference. See [Benchmark](#benchmark).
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

We ran the resilience attacks of HttpArena against the server in a container with a memory limit of 1 GiB or 4 GiB, with approximately 30,000 connections. Before this release, these attacks stopped the server in a few seconds. Now the server continues to operate.

| Attack | Memory limit | Before | This release |
| --- | --- | --- | --- |
| `ws-fragment-bomb` | 4 GiB | Stopped after 4 seconds | Maximum 1.4 GiB |
| `json-bignum`, `json-nesting-bomb`, `hashdos`, `decompression-bomb`, `decomp-codec-bypass` | 4 GiB | Stopped in less than 6 seconds | Maximum 2 GiB |
| `window-stall` | 4 GiB | Stopped after 6 seconds | Approximately 600 MiB |
| `header-count-flood`, `header-bomb`, `large-upload` | 1 GiB | Stopped | Continues to operate |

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

- **Parameter routes.** Dox looks up parameter routes by path segment. A request for `/api/posts/42` skips routes such as `/api/users/{id}` that share only the `/api` prefix. An app with many parameter routes below one prefix gets the most from this.

## Benchmark

We ran the same app on the previous packages from pub.dev and on this release. The previous packages are `dox_core` 3.2.14 and `dox_http_server` 0.0.4. The rig is Linux in Docker on an Apple M2 laptop, with 2 server cores. The load tool has 6 cores. There are 2 rounds.

| Case | Before | This release | Memory |
| --- | ---: | ---: | ---: |
| `baseline`, HTTP/1.1, 512 connections | 430K to 479K | 379K to 469K | 34 → 34-50 MiB |
| Pipelined, 512 connections | 2.91M to 3.21M | 3.04M to 3.54M | 33 → 33 MiB |
| `json-comp`, 512 connections | 49K to 64K | 62K to 71K | 36-37 → 37-38 MiB |
| `baseline-h2c`, 256 connections | 1.89M to 2.54M | 2.16M to 2.48M | 37-41 → 39-40 MiB |
| WebSocket echo, 512 connections | 835K to 839K | 696K to 818K | 34 → 34 MiB |

The second and third columns are requests or messages a second, as the range of the 2 rounds.

### What the numbers do not show

- **There is no clear difference.** In each case, the result of one round is in the range of the other version, or the two rounds do not agree. The rig had other load during the test.
- **The memory is the same.** One round of `baseline` had 50 MiB. The other round had 34 MiB.
- **This is one machine.** Your numbers will be different.

## Security

We compared this release with the HTTP/2 and WebSocket advisories of 2026. We found no gap:

- **WebSocket messages in parts** (as in CVE-2026-48779 and CVE-2026-62389). The parts of a message can not be more than the message limit. The parts of all sockets now count in `requestBodyBudget`.
- **HTTP/2 DATA frames with compression** (as in CVE-2026-56819). Dox does not decompress request bodies.
- **Upgrade to HTTP/2 with a body** (as in CVE-2026-58055). The Dart server has HTTP/2 over cleartext only with prior knowledge. It has no upgrade from HTTP/1.1.

Full list: the CHANGELOG of each package.
