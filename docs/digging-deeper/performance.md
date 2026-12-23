---
icon: lucide/gauge
---

# Performance

This page shows the results of Dox in HttpArena, a public benchmark, and how to keep your app fast in production.

<!-- Numbers: HttpArena (github.com/MDA2AV/HttpArena), files
     site/data/results/<entry>.json at commit 9d5f33d1a (2026-12-22).
     Entries: dox, bun, actix, axum, fiber, gin, fastify, express, fletch.
     The dox file is from 2026-12-12. Replace all the numbers after a new
     run of the Dox entry. -->

## How HttpArena measures

[HttpArena](https://http-arena.com) is a public benchmark of web frameworks. It runs each entry on the same machine, with the same tests. The code of each entry and all the results are public. Read the [Dox entry](https://github.com/MDA2AV/HttpArena/tree/main/frameworks/dox) and the [Dox results](https://http-arena.com/frameworks/dox/).

| | |
| --- | --- |
| Machine | AMD Ryzen Threadripper PRO 3995WX: 64 cores, 128 CPU threads, 251 GiB of memory. Ubuntu 24.04. |
| Server | A Docker container on 64 CPU threads (32 cores). |
| Load tool | The same machine, on the other 64 CPU threads. |
| Database tests | 32 CPU threads for the server, 32 for the load tool and 64 for Postgres. |
| Tools | gcannon for HTTP/1.1 and WebSocket, wrk for JSON over TLS, zrk for the fixed-rate tests, h2load for HTTP/2 and gRPC. |
| Runs | 3 runs for each test. HttpArena keeps the best run. A throughput run takes 5 seconds. |
| Requests per second | Only the answers with a 2xx status count. |
| Memory | The peak memory of the server container. |

The Dox entry is a normal Dox app with one isolate for each CPU thread. Its queries use Dox ORM models, and `dox_view` renders its HTML. It obeys the standard rules of HttpArena, not the tuned rules.

The tables compare Dox with the HttpArena entries of 8 other frameworks: Bun (`Bun.serve`), Actix Web and Axum (Rust), Fiber and Gin (Go), Fastify and Express (Node.js), and Fletch (Dart). All of them obey the standard rules.

HttpArena has more than 200 entries. Many entries are faster than each framework in these tables, for example the HTTP servers that have no framework. See all the entries on [http-arena.com](https://http-arena.com).

## Results

In these tables, p99 is the time in which 99% of the requests get an answer. A dash shows that HttpArena has no value.

- Dox is the fastest of these entries on short-lived connections and on JSON over TLS.
- Dox is second on the baseline test, 0.2% behind Actix Web.
- Dox is second on JSON with compression, 1.2% or less behind Bun.
- On the async delay test and the database tests, Bun and Actix Web are faster than Dox.
- In the fixed-rate tests, Dox holds the rate. Its p99 is higher than that of Bun, Actix Web and Fiber.
- On HTTP/2, Dox is the fastest on the baseline tests, and Bun is the fastest on JSON and static files.

### Baseline

Each request is a `GET` or a `POST` with two numbers in the query, and the answer is the sum. The load tool keeps 4,096 connections open.

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Actix Web<br>Rust** | **2,905,625** | fastest | 2.46 ms | 384 MiB |
| Dox<br>Dart | 2,899,735 | 0.2% slower | 3.12 ms | 667 MiB |
| Fiber<br>Go | 2,676,194 | 1.09× slower | 3.41 ms | 358 MiB |
| Bun<br>Bun.serve | 2,190,017 | 1.33× slower | 3.44 ms | 1.0 GiB |
| Axum<br>Rust | 1,080,638 | 2.7× slower | 6.68 ms | 192 MiB |
| Fastify<br>Node.js | 737,611 | 3.9× slower | 6.32 ms | 3.0 GiB |
| Fletch<br>Dart | 552,953 | 5.3× slower | 14.50 ms | 3.2 GiB |
| Express<br>Node.js | 525,879 | 5.5× slower | 20.30 ms | 7.8 GiB |
| Gin<br>Go | 523,679 | 5.5× slower | 128.50 ms | 209 MiB |

### Short-lived connections

The requests are the same as in the baseline test, but the load tool closes each connection after 10 requests. It uses 4,096 connections.

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Dox<br>Dart** | **2,324,591** | fastest | 5.53 ms | 850 MiB |
| Fiber<br>Go | 2,106,102 | 1.10× slower | 6.91 ms | 913 MiB |
| Bun<br>Bun.serve | 1,925,489 | 1.21× slower | 7.22 ms | 1.0 GiB |
| Actix Web<br>Rust | 1,144,727 | 2.0× slower | 9.27 ms | 298 MiB |
| Axum<br>Rust | 685,038 | 3.4× slower | 26.40 ms | 287 MiB |
| Fletch<br>Dart | 498,494 | 4.7× slower | 83.60 ms | 3.2 GiB |
| Fastify<br>Node.js | 291,264 | 8.0× slower | 18.80 ms | 5.7 GiB |
| Express<br>Node.js | 273,772 | 8.5× slower | 20.00 ms | 7.1 GiB |
| Gin<br>Go | 177,478 | 13.1× slower | 240.70 ms | 68 MiB |

### JSON over TLS

The server makes a JSON list of up to 50 items for each request and sends it over HTTPS. The load tool keeps 4,096 connections open.

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Dox<br>Dart** | **1,384,192** | fastest | 50.85 ms | 743 MiB |
| Actix Web<br>Rust | 1,346,577 | 1.03× slower | 65.46 ms | 434 MiB |
| Bun<br>Bun.serve | 1,234,660 | 1.12× slower | 7.18 ms | 884 MiB |
| Axum<br>Rust | 967,831 | 1.43× slower | 59.44 ms | 199 MiB |
| Fiber<br>Go | 898,353 | 1.54× slower | 95.18 ms | 726 MiB |
| Fastify<br>Node.js | 571,431 | 2.4× slower | 31.69 ms | 6.5 GiB |
| Express<br>Node.js | 394,866 | 3.5× slower | 38.51 ms | 7.7 GiB |
| Gin<br>Go | 322,414 | 4.3× slower | 1.93 s | 359 MiB |
| Fletch<br>Dart | 232,457 | 6.0× slower | - | 3.8 GiB |

### JSON with compression

The JSON is the same, with no TLS. The server compresses each answer with gzip or brotli. The load tool keeps 4,096 connections open.

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Bun<br>Bun.serve** | **757,085** | fastest | 12.80 ms | 1.2 GiB |
| Dox<br>Dart | 756,972 | 0.01% slower | 12.10 ms | 791 MiB |
| Actix Web<br>Rust | 586,605 | 1.29× slower | 27.20 ms | 619 MiB |
| Fletch<br>Dart | 530,717 | 1.43× slower | 27.90 ms | 3.4 GiB |
| Fiber<br>Go | 292,287 | 2.6× slower | 39.60 ms | 802 MiB |
| Axum<br>Rust | 268,142 | 2.8× slower | 47.70 ms | 299 MiB |
| Gin<br>Go | 176,789 | 4.3× slower | 613.00 ms | 1.2 GiB |
| Express<br>Node.js | 51,498 | 14.7× slower | 252.20 ms | 7.2 GiB |
| Fastify<br>Node.js | 49,030 | 15.4× slower | 200.40 ms | 11.1 GiB |

With 16,384 connections:

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Bun<br>Bun.serve** | **755,811** | fastest | 40.40 ms | 1.2 GiB |
| Dox<br>Dart | 746,985 | 1.01× slower | 44.20 ms | 962 MiB |
| Actix Web<br>Rust | 573,534 | 1.32× slower | 56.50 ms | 1016 MiB |
| Fletch<br>Dart | 511,940 | 1.48× slower | 403.90 ms | 3.9 GiB |
| Fiber<br>Go | 290,499 | 2.6× slower | 93.60 ms | 1.6 GiB |
| Axum<br>Rust | 235,317 | 3.2× slower | 173.50 ms | 894 MiB |
| Gin<br>Go | 183,161 | 4.1× slower | 804.00 ms | 1.8 GiB |
| Express<br>Node.js | 53,352 | 14.2× slower | 1.52 s | 7.6 GiB |
| Fastify<br>Node.js | 49,716 | 15.2× slower | 1.14 s | 11.5 GiB |

### Async delay

Each request waits 10 ms in the handler before the answer. The load tool keeps 32,000 connections open, so 32,000 requests wait at the same time.

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Bun<br>Bun.serve** | **2,206,858** | fastest | 18.70 ms | 1.3 GiB |
| Actix Web<br>Rust | 2,014,158 | 1.10× slower | 16.70 ms | 1.1 GiB |
| Dox<br>Dart | 1,704,278 | 1.29× slower | 27.30 ms | 1.6 GiB |
| Fiber<br>Go | 1,537,734 | 1.44× slower | 30.50 ms | 1.0 GiB |
| Fastify<br>Node.js | 862,256 | 2.6× slower | 35.20 ms | 6.5 GiB |
| Gin<br>Go | 755,744 | 2.9× slower | 119.80 ms | 1.3 GiB |
| Fletch<br>Dart | 518,336 | 4.3× slower | 108.40 ms | 3.5 GiB |
| Express<br>Node.js | 487,281 | 4.5× slower | 76.60 ms | 7.8 GiB |
| Axum<br>Rust | 248,322 | 8.9× slower | 177.40 ms | 1.4 GiB |

### Database

Each request runs one Postgres query and returns up to 50 rows as JSON. The load tool keeps 1,024 connections open. HttpArena has no result for the other entries.

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Actix Web<br>Rust** | **324,684** | fastest | 19.10 ms | 250 MiB |
| Bun<br>Bun.serve | 280,846 | 1.16× slower | 12.60 ms | 744 MiB |
| Dox<br>Dart | 280,764 | 1.16× slower | 12.10 ms | 906 MiB |
| Fiber<br>Go | 164,052 | 1.98× slower | 34.20 ms | 345 MiB |

The fortunes test reads 200 rows, sorts them and renders an HTML page with a template engine:

| Framework | req/s | Against the fastest | p99 | Memory |
| --- | ---: | --- | ---: | ---: |
| **Actix Web<br>Rust** | **184,341** | fastest | 5.82 ms | 272 MiB |
| Bun<br>Bun.serve | 57,408 | 3.2× slower | 26.50 ms | 764 MiB |
| Dox<br>Dart | 56,780 | 3.2× slower | 35.30 ms | 1017 MiB |

### Fixed rate

In these tests, the load tool sends a fixed number of requests per second. The result is the cost of that load: the p99 and the CPU time for each request. Each table has the lowest p99 first.

1,000,000 baseline requests per second on 1,024 connections. Gin, Express and Fletch do not hold this rate:

| Framework | Delivered req/s | p99 | CPU time per request | Memory |
| --- | ---: | ---: | ---: | ---: |
| Actix Web<br>Rust | 998,026 | 187 µs | 25.7 µs | 302 MiB |
| Fiber<br>Go | 998,200 | 245 µs | 37.7 µs | 278 MiB |
| Bun<br>Bun.serve | 998,021 | 259 µs | 29.8 µs | 854 MiB |
| Dox<br>Dart | 997,408 | 928 µs | 29.6 µs | 619 MiB |
| Axum<br>Rust | 997,935 | 2,925 µs | 25.5 µs | 96 MiB |
| Fastify<br>Node.js | 927,151 | 4.27 s | 68.0 µs | 3.3 GiB |
| Express<br>Node.js | 594,467 | 9.75 s | 107.2 µs | 6.0 GiB |
| Gin<br>Go | 465,641 | 10.56 s | 63.8 µs | 131 MiB |
| Fletch<br>Dart | 569,839 | 10.87 s | 111.3 µs | 3.1 GiB |

10,000 baseline requests per second on 1,024 connections:

| Framework | p99 | CPU time per request | Memory |
| --- | ---: | ---: | ---: |
| Axum<br>Rust | 102 µs | 24.1 µs | 82 MiB |
| Fiber<br>Go | 105 µs | 43.4 µs | 283 MiB |
| Actix Web<br>Rust | 107 µs | 27.8 µs | 300 MiB |
| Bun<br>Bun.serve | 119 µs | 35.3 µs | 532 MiB |
| Gin<br>Go | 123 µs | 76.6 µs | 98 MiB |
| Dox<br>Dart | 139 µs | 46.9 µs | 617 MiB |
| Fletch<br>Dart | 205 µs | 101.7 µs | 3.2 GiB |
| Fastify<br>Node.js | 225 µs | 118.9 µs | 2.4 GiB |
| Express<br>Node.js | 310 µs | 192.5 µs | 4.6 GiB |

50,000 requests per second over TLS on 512 connections. Each request sends 10 kB, and the server sends the same 10 kB back:

| Framework | p99 | CPU time per request | Memory |
| --- | ---: | ---: | ---: |
| Actix Web<br>Rust | 120 µs | 48.9 µs | 340 MiB |
| Fiber<br>Go | 141 µs | 66.3 µs | 361 MiB |
| Axum<br>Rust | 146 µs | 54.9 µs | 89 MiB |
| Bun<br>Bun.serve | 162 µs | 72.2 µs | 491 MiB |
| Dox<br>Dart | 200 µs | 82.1 µs | 616 MiB |
| Fastify<br>Node.js | 461 µs | 231.8 µs | 3.9 GiB |
| Express<br>Node.js | 472 µs | 240.0 µs | 4.7 GiB |
| Gin<br>Go | 2,307 µs | 219.1 µs | 86 MiB |
| Fletch<br>Dart | 4,470 µs | 794.1 µs | 3.6 GiB |

1,000,000 open connections, where each connection sends one request every 4 seconds. All four entries hold the 1,000,000 connections. HttpArena has no result for the other entries:

| Framework | p99 | CPU time per request | Memory |
| --- | ---: | ---: | ---: |
| Actix Web<br>Rust | 84 µs | 33.2 µs | 23181.9 MiB |
| Bun<br>Bun.serve | 101 µs | 39.0 µs | 4559.7 MiB |
| Fiber<br>Go | 117 µs | 50.3 µs | 20516.2 MiB |
| Dox<br>Dart | 671 µs | 60.2 µs | 5841.3 MiB |

### HTTP/2, WebSocket and gRPC

Requests, calls or messages per second. The highest number in each row is bold. The gRPC tests have a result for Dox only.

| Test | Connections | Dox | Bun | Actix Web | Fiber |
| --- | ---: | ---: | ---: | ---: | ---: |
| HTTP/2 with TLS, baseline | 256 | **11,402,678** | 8,965,924 | 6,207,410 | - |
| HTTP/2 with TLS, baseline | 1,024 | **11,689,249** | 9,008,280 | 4,722,351 | - |
| HTTP/2 with no TLS, baseline | 256 | **11,888,787** | 9,394,811 | 6,671,590 | - |
| HTTP/2 with no TLS, baseline | 1,024 | **12,218,079** | 9,492,039 | 4,961,422 | - |
| HTTP/2 with no TLS, baseline | 4,096 | **11,290,846** | 9,322,882 | 4,500,687 | - |
| HTTP/2 with no TLS, JSON | 1,024 | 2,129,905 | **2,649,233** | 1,764,965 | - |
| HTTP/2 with no TLS, JSON | 4,096 | 2,059,498 | **2,656,425** | 1,616,163 | - |
| HTTP/2 with TLS, static files | 256 | 600,993 | **695,461** | 422,892 | - |
| HTTP/2 with TLS, static files | 1,024 | 577,653 | **691,005** | 402,279 | - |
| gRPC, one request and one reply | 256 | 6,447,350 | - | - | - |
| gRPC, one request and one reply | 1,024 | 6,388,435 | - | - | - |
| gRPC with TLS | 256 | 6,342,047 | - | - | - |
| gRPC with TLS | 1,024 | 6,280,514 | - | - | - |
| WebSocket echo | 512 | 3,350,726 | - | **3,646,407** | 3,063,294 |
| WebSocket echo | 4,096 | **4,260,000** | - | 3,660,925 | 3,080,574 |
| WebSocket echo | 16,384 | **4,074,588** | - | 3,473,363 | 2,694,857 |
| WebSocket echo, 16 messages in one write | 512 | **49,252,115** | - | 47,190,006 | 34,573,468 |
| WebSocket echo, 16 messages in one write | 4,096 | **60,723,097** | - | 46,405,884 | 34,717,574 |
| WebSocket echo, 16 messages in one write | 16,384 | **57,001,136** | - | 44,938,672 | 30,975,363 |
| WebSocket echo, 10 messages for each connection | 512 | **1,834,238** | - | 1,170,845 | 1,652,855 |
| WebSocket echo, 10 messages for each connection | 4,096 | **2,550,784** | - | 1,145,177 | 1,871,877 |

## Setup

Dox is fast by default. In production, follow these rules:

1. Build with `dox build` and run the AOT binary. See [Deployment](deployment.md#build).
2. Put Caddy or nginx in front, for HTTPS and gzip.
3. Keep the default isolates, one per CPU core.
4. Keep the body limits on.

For the code mistakes that slow an app down, see [Performance mistakes](performance-mistakes.md).

## Bodies, uploads and big responses

Dox keeps big requests and responses out of the memory by default:

- A body over `maxBodySize` or `maxMultipartSize` gets 413 before Dart reads it. Set the same limit in the proxy. See [Size limits](../the-basic/request.md#size-limits).
- An upload over 1 MB streams to a temp file. See [Request](../the-basic/request.md#requestfile).
- A `File` or `Stream` response streams. See [Files and big responses](../the-basic/response.md#files-and-big-responses).

## gzip

A proxy does gzip better than Dart, so gzip in Dart is off by default. With no proxy, turn it on:

```dart
AppConfig(compress: true);
```

Dox gzips only a body over 256 bytes, for a client that accepts gzip. A streamed response is not compressed.

`compressLevel` sets how hard gzip works, from 1 to 12. The default is 1: it is fast, and the body is a little bigger. A higher level takes more CPU for a smaller body:

```dart
AppConfig(compress: true, compressLevel: 6);
```

For a 6.7 kB JSON body:

| Level | Time | Size |
| --- | --- | --- |
| 1 (default) | 13.5 µs | 1,421 bytes |
| 6 | 32.6 µs | 1,270 bytes |

Use a low level when the server CPU is the limit, as for most APIs. Use a higher level when the network is slow and the bodies are big. The client reads every level the same way. Levels 10 to 12 are slow and use 9 MB of memory each. The default server does gzip on the thread of the isolate, so a slow level makes the other answers of that isolate wait.

## Logging

`LogMiddleware` logs one line per request. A new project turns it off when `APP_ENV` is `production` or not set, because the proxy writes access logs.

`Logger` writes its lines every 20 ms in one write. If the process is killed hard, the last 20 ms of logs can be lost.

## Response handler

Leave `responseHandler` unset if you do not need it. With no handler, Dox sends a plain value (text, map, list) with no `DoxResponse`.

## JSON

The type that a controller returns sets how fast Dox writes the JSON. From the fastest to the slowest:

1. A [`@Dto`](../the-basic/dto.md#returning-a-dto) or a [`@Serialize()`](../the-basic/serializer.md#fast-json-with-serialize) class. The generated code writes the fields directly into the bytes of the response.
2. A [model](../database/model/index.md#fast-json-in-a-response). Its generated `writeJson()` also makes no `Map`.
3. A plain `Map`, or a class with only `toJson()`. Dox makes or reads a map for each response.

Run `dart run build_runner build` to get the generated code.

`CoreFlags.sdkJsonEncoder` makes Dox use the slower encoder of the Dart SDK. It is off by default: turn it on only to find out if the Dox encoder causes a wrong response. See [Core flags](../reference/app-config.md#core-flags).

To write the JSON of a class by hand, see [Write the JSON yourself](../the-basic/response.md#write-the-json-yourself).

## Database drivers

One find-by-id query, AOT build (`dart build cli`), database on the same machine (Apple M-series), one isolate:

| Database | One query at a time | Many queries in flight | App CPU time per query |
| --- | --- | --- | --- |
| Postgres 14<br>4 connections | 60 µs | 12.5 µs each<br>64 in flight | |
| MySQL 8.4<br>10 connections | 67 µs | 11 µs each<br>32 in flight | 13.5 µs |
| MariaDB 11<br>10 connections | 63 µs | 9.7 µs each<br>32 in flight | 12.4 µs |

The CPU time counts the Dart thread and the Rust thread. For MySQL, it is about 75,000 queries per second on one core. Many requests at the same time, like in a web server, get the most out of the driver.

## Next steps

- [Performance mistakes](performance-mistakes.md): the code that makes an app slow.
- [Isolate](isolate.md): how Dox uses the CPU cores.
