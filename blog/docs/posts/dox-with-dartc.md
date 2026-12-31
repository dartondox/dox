---
title: "Dox with dartc"
date:
  created: 2026-12-31
authors:
  - dox
categories:
  - Performance
tags:
  - dartc
  - deploy
  - performance
  - memory
slug: dox-with-dartc
description: "How to compile and run a Dox app with dartc, a new compiler that makes machine code from Dart: install, build, run, Docker, and what we measured."
---

# Dox with dartc

[dartc](https://github.com/medz/dartc) is a new compiler that makes machine code from Dart. A Dox app now compiles with it, with no change to the app. In our test, a small route did 18% more requests a second, and the server used 43% less memory. JSON was 6% slower with the Dox encoder and 2.1 times faster with the encoder of the Dart SDK.

![Dox with dartc, compared with the Dart SDK: 18% more requests on GET /, 21% more pipelined requests, 43% less memory. JSON: 6% slower with the Dox encoder, 2.1 times faster with the encoder of the Dart SDK.](https://raw.githubusercontent.com/dartondox/assets/main/blogs/dox-with-dartc/cover.webp)

<!-- more -->

> **Key takeaways**
>
> - **Two commands.** Run `build_runner`, then `dartc build bin/server.dart`.
> - **No change to your app.** An app from the Dox template compiles and runs as it is.
> - **More requests, less memory.** `GET /` did 409,000 requests a second, up from 347,000. Memory went from 103 MB to 59 MB.
> - **JSON goes two ways.** With the Dox encoder, dartc was 6% slower. With the encoder of the Dart SDK, dartc was 2.1 times faster.
> - **dartc is experimental.** Do your tests before you use it in production.

## What you need

| | Version |
| --- | --- |
| dartc | 0.9.5 or later |
| `dox_core` | 3.3.2 or later |

You also need the Dart SDK. `build_runner` uses it to make the generated code.

## Install dartc

On macOS and Linux:

```bash
curl -fsSL https://raw.githubusercontent.com/medz/dartc/main/install.sh | sh -s v0.9.5
export PATH="$HOME/.dartc/bin:$PATH"
```

## Build the app

1. Make the generated code. Use the `dart` command for this step, because dartc cannot run `build_runner` at this time.

    ```bash
    dart run build_runner build --delete-conflicting-outputs
    ```

2. Compile the server.

    ```bash
    dartc build bin/server.dart -o build/bin/server
    ```

dartc puts the native libraries of the packages in `lib`, in the same folder as the program:

```text
build/bin/server
build/bin/lib/
```

Keep the program and the `lib` folder together when you copy them to a server.

## Run the app

Start the program. The server does not need the Dart SDK.

```bash
./build/bin/server
```

The config comes from the env, as with a build of the Dart SDK.

## The queue worker and the scheduler

Compile them the same way. Each one is its own program.

```bash
dartc build bin/queue.dart -o build/bin/queue
dartc build bin/schedule.dart -o build/bin/schedule
```

## Docker

This Dockerfile makes an image of approximately 16 MB for an app from the Dox template.

```dockerfile title="Dockerfile"
FROM dart:stable AS build

# dartc
RUN apt-get update && apt-get install -y xz-utils
RUN curl -fsSL https://raw.githubusercontent.com/medz/dartc/main/install.sh | sh -s v0.9.5
ENV PATH="/root/.dartc/bin:$PATH"

WORKDIR /app
COPY pubspec.* ./
RUN dart pub get
COPY . .
RUN dart run build_runner build --delete-conflicting-outputs

# One program for each process. The native libraries go to build/bin/lib.
RUN dartc build bin/server.dart -o build/bin/server
RUN dartc build bin/queue.dart -o build/bin/queue
RUN dartc build bin/schedule.dart -o build/bin/schedule

RUN mkdir -p /out/app/storage/app /out/tmp \
  && chmod 1777 /out/tmp \
  && cp -r build/bin /out/app/

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /out/ /
WORKDIR /app
EXPOSE 3000
CMD ["/app/bin/server"]
```

## What we measured

We compiled the same app with the Dart SDK 3.14.5 and with dartc 0.9.5. The two builds used `dox_core` 3.3.2. The server had 2 CPU cores, and the load had 4096 connections.

| | Dart SDK | dartc | Difference |
| --- | --- | --- | --- |
| `GET /`, requests a second | 347,000 | 409,000 | +18% |
| `GET /`, P99 | 16 ms | 13 ms | |
| Pipelined `GET /`, requests a second | 2,890,000 | 3,510,000 | +21% |
| JSON with gzip, requests a second | 82,700 | 77,700 | -6% |
| Memory | 103 MB | 59 MB | -43% |

Each number is the average of two runs. The test ran on Linux in Docker on a Mac with 8 cores. Your numbers will be different.

## JSON: slower with the Dox encoder, faster with the SDK encoder

The JSON route returns a `@Dto` object with a list of items, and the server compresses the response with gzip.

Dox has two JSON encoders for a response. The Dox encoder is the default: the generated code of the DTO writes the JSON bytes, with no `Map`. `CoreFlags.sdkJsonEncoder` changes to the encoder of the Dart SDK, which makes a `Map` first. We measured the two.

| JSON with gzip, requests a second | Dart SDK | dartc | Difference |
| --- | --- | --- | --- |
| Dox encoder (default) | 82,700 | 77,700 | -6% |
| Encoder of the Dart SDK | 24,300 | 51,400 | +112% |

- **With the encoder of the Dart SDK, dartc was faster.** The dartc build did 2.1 times the requests of the Dart SDK build.
- **With the Dox encoder, dartc was slower.** This is the only test where the Dart SDK build did more requests. We did not find the cause.
- **gzip is not the cause.** The two builds call the same native library, libdeflate. In a separate test, one gzip took 7.4 µs in each build.

Keep the default. The Dox encoder is the fastest one in the two builds.

## Limits

- **dartc is experimental.** A new version of dartc can change how your app compiles. Run the tests of your app with each new version.
- **`dox build` uses the Dart SDK.** For dartc, use the commands of this post.

For a deploy with the Dart SDK, read [Deployment](/latest/digging-deeper/deployment/).
