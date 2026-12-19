---
date:
  created: 2026-12-19
authors:
  - dox
categories:
  - Performance
tags:
  - performance
  - json
  - release
slug: faster-json-responses
---

# JSON responses in Dox are up to 34% faster

An API server turns objects into JSON all day. For a list, this work can use more CPU than all the other steps of the request. In this release, Dox does it with much less CPU. You do not change your code.

<!-- more -->

> **Key takeaways**
>
> - **32% more requests a second** for a list of 50 DTOs, on the same 2 cores.
> - **Serializers get it too.** A `@Serialize()` serializer answers 34% more requests a second.
> - **No code changes.** Update two packages and run `build_runner` again.
> - **The JSON is the same**, byte for byte.

## Versions

| Package | New version |
| --- | --- |
| `dox_core` | 3.2.19 |
| `dox_builder` | 3.2.6 |
| `dox_http_server` | 0.0.7 |

## How to update

1. Get the new versions:

    ```bash
    dart pub upgrade
    ```

2. Make the generated code again:

    ```bash
    dart run build_runner build
    ```

Step 2 is important. The largest gain is in the generated code. The old generated code continues to work, but it is slower.

## The results

| Response | Before | After | Change |
| --- | ---: | ---: | ---: |
| 50 items, `@Serialize()` serializer | 121,900 | 163,800 | **+34%** |
| 50 items, `@Dto` | 119,800 | 157,600 | **+32%** |
| 50 items, `@Dto`, gzip | 58,300 | 66,400 | **+14%** |
| 50 items, plain `Map` | 36,500 | 37,500 | +3% |
| 1 item, all three types | | | no clear change |

The numbers are requests a second, as the mean of 2 rounds. "Before" is `dox_core` 3.2.18, `dox_builder` 3.2.5 and `dox_http_server` 0.0.6. The two versions ran the same app, with the packages from pub.dev.

The server ran in Docker on 2 CPU cores, with 512 connections. The load tool used 6 other cores. There were no failed requests. With 50 items, the server used 55 to 63 MB of memory before and after the change.

The second round was slower than the first round for both versions. But the new version won in both rounds: by 29% and 35% for the DTO, and by 29% and 40% for the serializer.

**Look at the `Map` line too.** The serializer and the `Map` send the same JSON, but the serializer answers more than 4 times as many requests. If a route returns a large list of maps, change it to a `@Dto` or a serializer. That gain is larger than the gain of this release.

## Where the time went

We profiled a response with a list of 50 items, approximately 8 KB of JSON. More than half of the CPU time went to the JSON encoder. The router, the middleware and the HTTP server together used less.

So we looked at what the encoder does for one small DTO:

```dart
@Dto()
class Item {
  final int id;
  final String name;

  const Item({required this.id, required this.name});
}
```

`build_runner` already makes a writer for this class, so Dox needs no `Map` in between. But for each key and each value, the writer called the encoder. Each call did the same small steps: read the position in the buffer, make sure that there is room, write, and store the new position. One call is cheap. A list of 50 items with 10 fields makes more than a thousand of these calls.

## What we changed

### The position stays in a local variable

The generated code now asks for room one time, for many fields. Then it keeps the position in a local variable, which the CPU holds in a register. It stores the position only at the end.

### Keys are numbers

The text `{"id":` is always the same, so the generator knows its bytes. The new code writes them as one 8-byte number:

```dart
int at = writer.begin();
writer.word(at, 0x3a226469227b); // {"id":
at += 6;
at = writer.putInt(at, dto.id);
```

One write replaces six.

### Short texts and small numbers have a fast path

Most values in an API are short: a name, a status, a count. Dox now writes plain text 8 characters at a time, with one test for all 8 characters that need an escape. A number below 1,000 comes from a small table.

### Compressed answers share their headers

An answer that can be compressed has the header `vary: Accept-Encoding`. Before, the server copied all the default headers to add it. Now these answers share one copy.

## Safe by design

A faster writer must not write outside its buffer. We tested a version with raw memory, and it was faster. We did not use it, because a mistake there can damage the memory of the process. The new code writes keys and texts with the normal Dart bounds checks.

We also compared the output of the new writer with the output of the Dart SDK encoder, for tens of thousands of values: escapes, emoji, very large numbers, and texts that end at each place near the end of the buffer. There was no difference.

## What does not get faster

- **A response with one small object** shows no clear change. The JSON is only a small part of that request.
- **A plain `Map`** gets almost nothing. It has no generated code.
- **A DTO with a `Maybe` field** keeps the old code. Such a field can be missing, so the position of the next comma is not fixed.
- **A handler that waits for a database** gets a smaller gain. The JSON is only one part of that request.
- **Reading JSON** does not change in this release. It is the next part that we work on.

Full list: the CHANGELOG of each package.
