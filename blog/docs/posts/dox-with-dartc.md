---
title: "Dox with dartc"
date:
  created: 2026-12-31
authors:
  - aj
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

[dartc](https://github.com/medz/dartc) is a new compiler that makes machine code from Dart. A Dox app now compiles with it, with no change to the app. In our test, a small route did 18% more requests a second, and the server used 43% less memory. JSON did 6% fewer requests with the Dox encoder, and 2.1 times as many requests with the encoder of the Dart SDK.

![Dox with dartc, compared with the Dart SDK: 18% more requests on a small route, 21% more pipelined requests, 43% less memory. JSON: 6% fewer requests with the Dox encoder, 112% more requests with the encoder of the Dart SDK.](https://raw.githubusercontent.com/dartondox/assets/main/blogs/dox-with-dartc/cover.webp)

<!-- more -->

> **Key takeaways**
>
> - **Two commands to build.** Run `build_runner`, then `dartc build bin/server.dart`.
> - **No change to your app.** An app from the Dox template compiles and runs as it is.
> - **More requests, less memory.** A small route did 409,000 requests a second, up from 347,000. The average memory of three tests went from 103 MB to 59 MB.
> - **JSON goes two ways.** With the Dox encoder, dartc did 6% fewer requests. With the encoder of the Dart SDK, dartc did 2.1 times as many requests.
> - **dartc is new.** Its version is 0.x. Do your tests before you use it in production.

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

1. Make the generated code. Use the `dart` command for this step, because dartc 0.9.5 cannot run `build_runner`.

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

The app looks for `db` in the folder where you start it. For SQLite, make an empty `db` folder there. For `.sql` migrations, copy `db/migration` into it. Do not copy your local `.sqlite` file.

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

The image has only the files of `/runtime/` from the Dart image, so the Dockerfile also copies `libgcc_s.so.1`. A program from dartc needs this file when an isolate ends.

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

RUN mkdir -p /out/app/storage/app /out/app/db /out/tmp \
  && chmod 1777 /out/tmp \
  && cp -r build/bin /out/app/ \
  && cp -r db/migration /out/app/db/

# dartc stops a thread with pthread_exit, and glibc loads libgcc_s.so.1
# for that. The /runtime/ folder of the Dart image does not have this file.
# Without it, the program can abort when an isolate ends.
RUN lib="$(ldconfig -p | awk '/libgcc_s\.so\.1/ {print $NF; exit}')" \
  && test -n "$lib" \
  && mkdir -p "/out$(dirname "$lib")" \
  && cp -L "$lib" "/out$lib"

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /out/ /
WORKDIR /app
EXPOSE 3000
CMD ["/app/bin/server"]
```

## What we measured

We compiled the same app with the Dart SDK 3.14.5 and with dartc 0.9.5. The two builds used `dox_core` 3.3.2. The server had 2 CPU cores, and the load had 4096 connections from the other 6 cores of the same machine.

| | Dart SDK | dartc | Difference |
| --- | --- | --- | --- |
| Small route, requests a second | 347,000 | 409,000 | +18% |
| Small route, P99 | 16 ms | 12.5 ms | |
| Pipelined `GET`, requests a second | 2,890,000 | 3,510,000 | +21% |
| JSON with gzip, requests a second | 82,700 | 77,700 | -6% |
| JSON with gzip, P99 | 86 ms | 109 ms | |
| Memory | 103 MB | 59 MB | -43% |

The small route gets small `GET` and `POST` requests and adds numbers. Each number is the average of two runs of 5 seconds. Memory is the average of the three tests. The test ran on Linux in Docker on a Mac with 8 cores. Your numbers will be different.

## JSON: slower with the Dox encoder, faster with the SDK encoder

The JSON route returns a `@Dto` object with a list of items, and the server compresses the response with gzip.

Dox has two JSON encoders for a response. The Dox encoder is the default: the generated code of the DTO writes the JSON bytes, with no `Map`. `CoreFlags.sdkJsonEncoder` changes to the encoder of the Dart SDK, which makes a `Map` first. We measured both encoders.

| JSON with gzip, requests a second | Dart SDK | dartc | Difference |
| --- | --- | --- | --- |
| Dox encoder (default) | 82,700 | 77,700 | -6% |
| Encoder of the Dart SDK | 24,300 | 51,400 | +112% |

- **With the encoder of the Dart SDK, dartc was faster.** The dartc build did 2.1 times as many requests as the Dart SDK build.
- **With the Dox encoder, dartc was slower.** This is the only test where the Dart SDK build did more requests. We did not find the cause.
- **gzip is not the cause.** The two builds call the same native library, libdeflate. In a separate test, one gzip of the same data took approximately 7.4 µs in each build.

Keep the default. In each build, the Dox encoder is faster than the encoder of the Dart SDK.

## Limits

- **dartc is new.** Its version is 0.x, and a new version of dartc can change how your app compiles. Run the tests of your app with each new version.
- **`dox build` uses the Dart SDK.** For dartc, use the commands of this post.

For a deploy with the Dart SDK, read [Deployment](/latest/digging-deeper/deployment/).
