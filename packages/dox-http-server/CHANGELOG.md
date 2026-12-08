## Unreleased

- Fixed: many clients that send without end after an error answer (`431`, `413`, `400`) could fill the memory and stop the server. After an error answer, the server reads and drops the data that the client still sends, for a maximum of 2 seconds. Thus the client sees the answer and not a reset. While the server reads, the kernel makes the receive buffer of that connection larger. Now a maximum of 256 connections of one server do this at the same time (`lingerSlots`). More connections close at once. In a test with a memory limit of 1 GiB and 27,000 connections, the HttpArena attacks `header-count-flood`, `header-bomb` and `large-upload` stopped the server before this change. Now the server continues to operate.

## 0.0.4

- Faster: a WebSocket message goes directly to the listener of the socket. There is no `StreamController` between them. A listener that is paused, or that comes late, gets the messages in their order, and then the done event, as before.
- Changed: the listener gets a WebSocket message while the server reads it. Thus, when a message and the close frame of the client come in one read, the answer to the message now goes out before the close. Before, the server dropped it.
- Faster: the server unmasks a WebSocket frame in the read buffer, with no copy. A text message of 32 bytes or less that is all ASCII does not go through the UTF-8 decoder. A binary message is still a copy that the app keeps.
- Faster: `WebSocket.add` encodes a `String` as UTF-8 directly into the out buffer of the connection. There is no encoded copy. This encoder uses one pass. It is approximately 3 times faster than `utf8.encode` and a copy for ASCII text and JSON, and 1.7 to 1.9 times faster for Thai, emoji and mixed text, at all sizes. A text of 65,536 characters or more is encoded in parts, so the out buffer never holds 3 times the size of the text. A lone surrogate becomes U+FFFD, the same as `utf8.encode`.
- On the HttpArena `echo-ws-pipeline` test (2 server cores, 512 connections), Dox goes from 6.36M to 8.9M messages a second. At 4,096 connections, Dox goes from 5.53M to 6.97M. The memory did not change (approximately 20 MiB at 512 connections).

## 0.0.3

- Changed: the default `minBodyRateGrace` of `DoxHttpServer.bind` is now 10 seconds (before: 5 seconds), the same as the new `AppConfig` default of dox_core.

## 0.0.2

- Faster: on HTTP/2, a gRPC call with a small body waits for the end of the read, not for the end of its body. A unary call that came whole in one read gets its body at once, with no stream. A call whose body did not end in that read streams, as before. On the HttpArena gRPC test (2 server cores), Dox goes from 290k to 523k calls a second, together with the other gRPC changes in dox_core and dox_grpc. The memory did not change (approximately 70 MiB).
- Faster: a gRPC answer with the default headers uses one shared head and one shared `grpc-status: 0` trailer. The server encodes them once for each connection. A trailer that the call set before (for example `grpc-message`) is kept.
- Faster: `headers.value()` compares the name in any case with no new lower case string.
- New: `GrpcStream.onGone()` calls a function when the client is gone, with no `Future`. One stream keeps one function: a second call replaces the first.
- Faster: on HTTP/2, each connection now keeps an HPACK table for the answer header fields that most answers repeat: `content-type`, the default response headers and `server`. The first answer sends a field once, and the next answers send it as one byte. Secret fields (`set-cookie`, `cookie`, `authorization`, `proxy-authorization`) never go in the table (RFC 7541 7.1). The server obeys the table size of the client (SETTINGS_HEADER_TABLE_SIZE) and uses a maximum of 4096 bytes. On the HttpArena baseline test, the header bytes of an answer go from 145 to 41, and Dox goes from 2.10M to 2.20M requests a second over TLS. On h2c, the speed did not change. The memory did not change.
- Faster: an HTTP/2 request header block that is byte for byte the same as the last one on the connection is not decoded and checked again. The server uses the result of the last block. A client often sends the same block again, because its header fields are in the HPACK table. The server uses the last result only when the HPACK table did not change after that block. A block that changes the table, a block longer than 256 bytes, and trailers are always decoded. On the HttpArena baseline test (2 server cores), Dox goes from 1.57M to 2.16M requests a second over TLS, and from 1.68M to 2.37M on h2c.
- Faster: an HTTP/1.1 request head that is byte for byte the same as the last one with no body is not parsed again. The server uses the parsed result of the last head. Clients often send the same head again on a keep-alive connection (a poll, a health check, the same `GET`). A head with a body, or longer than 512 bytes, is always parsed. On the HttpArena baseline test (2 server cores), Dox goes from 570k to 596k requests a second.
- Changed: an HTTP/1.1 request with no `Host` header gets `400` (RFC 9112 3.2). An HTTP/1.0 request can still have no `Host`. Before, the server accepted the request, like `dart:io` and the native server.
- Changed: an empty `Host` header gets `400` (RFC 9112 3.2). Before, the server accepted it, and `requestedUri` was `http:///path`.
- Changed: a request target with a byte that is not ASCII gets `400` (RFC 9112 3.2, RFC 3986). A client must send other characters %-escaped, as browsers do. An HTTP/2 `:path` with such a byte gets an error too. Before, the server escaped the bytes.
- Changed: `headers.value()` gives the first value of a header that came on two lines. Before, it threw an `HttpException`, like `dart:io`. Thus a client could cause a `500`, or stop a gzip answer (two `Accept-Encoding` lines), an HTTP/2 connection (two `content-type` fields) or a WebSocket upgrade. `headers[name]` gives all values.
- Changed: the server reads only `Transfer-Encoding: chunked` (in any case). Any other value gets `400`, for example `gzip, chunked`, `chunked, chunked` or an empty value. A second `Transfer-Encoding` line also gets `400`. Before, some of these values got `501`. Thus a proxy in front of the server cannot read the body length in a different way (RFC 9112 6.1).
- Fixed: a chunk extension must be `;` with a token name, and an optional token or quoted value (RFC 9112 7.1.1). A bare `;` or a name that is not a token gets `400`. Before, the server accepted them.
- Fixed: an HTTP/1.0 client that sends `Expect: 100-continue` does not get `100 Continue` (RFC 9110 15.2).
- Fixed: a request head that is longer than the head limit gets the correct status. A method that is too long gets `400`, and a target that is too long gets `414`. Header fields that are too long still get `431`. Before, all of them got `431`.
- Fixed: on a port with HTTP/2, a broken HTTP/2 preface closes the connection with no answer (RFC 9113 3.4). This includes `PRI * HTTP/2.0` with a bad rest, and a first line that is not an HTTP/1 request line (for example, a line with no space or no `HTTP/` version). Before, the server sent an HTTP/1.1 `400`, and an HTTP/2 client read it as a frame.

## 0.0.1

- Fixed: on HTTP/1.1, an answer that started before the request body was read stopped the read of the body. The handler waited for ever. This hit a handler that sends its answer while it reads the body, for example a progress stream or an echo. Now the server reads the whole body, then closes the connection, as before.
- New: the server stops a request body that comes too slowly. `DoxHttpServer.bind` has `minBodyRate` (default 240 bytes a second) and `minBodyRateGrace` (default 5 seconds). When the grace time is over, a body that came slower on average gets `408`. Before, a client could send one byte each few seconds and hold the connection for ever, because `bodyTimeout` starts again on each byte. The time when the server does not read the body does not count: the handler pauses it, the answer waits for the client, or the client waits for `100 Continue`. HTTP/2 streams have the same check. gRPC streams do not have the check. Set `minBodyRate` to 0 to stop the check. On a test with 100 KB bodies over TLS, the speed did not change.
- Changed: the server now reads a request body of 1 MB or less before the handler runs (before, 64 KB). The body is one list of its exact size, so the handler gets it with no extra copy. A body over 64 KB gets its list when a quarter of the body came. Thus a request head with a big `Content-Length` and no body takes no memory, and a client must send 256 KB to make the server hold 1 MB. A bigger body streams, as before. HTTP/2 keeps the limit of 64 KB. This is the same limit as the native server. On a test with 100 KB bodies over TLS, the server answers 37% more requests each second.
- Changed: the default `backlog` of `DoxHttpServer.bind` is now 2048 (before, 1024). The backlog is the queue of new clients that the server did not accept yet. With 32,000 clients that connect at the same time, the queue of 1024 dropped many clients, and some waited more than 5 seconds for their TCP retry. The system cuts the value to its own limit (`net.core.somaxconn` on Linux).
- Changed: under Dox, the server keeps a static file of 128 KB or less in memory. For each request, one `stat` makes sure that the file did not change (device, size, inode, change time and modify time). There is no open, read or close of the file. The server does not keep a file that changed in the last 2 seconds. The limit is 16 MB for each isolate. When the memory is full, the server clears it and starts again. Windows does not use this memory. On a static file test with 2 cores, the server answers 23% more requests each second.
- New: `DoxFile.openCached()` gives a file from memory, and `DoxFile.bytes` holds its data. `DoxFile.open()` does not keep files in memory.
- Changed: `DoxFile.open()` keeps for 1 second which of its paths it found. Thus a `.br` or `.gz` file that you add shows after a maximum of 1 second.
- Fixed: on macOS x64, the server read the file data of `fstat` in the wrong layout. Thus most static files gave `404`. Now the server calls `fstat$INODE64`.
- Changed: the README tells that Linux needs glibc 2.33 or later.
- New: `DoxHttpServer.binder` runs the server under Dox: `Dox().startServer(server: DoxHttpServer.binder)`. Dox opens each port with the settings of `AppConfig`. It is a `ServerAdapter` of dox_annotation, so this package does not depend on dox_core. Add this package to the `pubspec.yaml` of the app.
- Added: `HttpResponse.detachSocket()`. Your code gets the raw socket of the connection, also on TLS. Shelf `hijack` and `WebSocketTransformer.upgrade` of `dart:io` now work on `DoxHttpServer`. HTTP/2 has no socket to detach.
- Changed: you can set the status code `101`. The server sends it only in the head that `detachSocket()` writes. A normal answer with `101` goes out as `500`.
- New: the adapter gives `grpcStream()` and `trailers()`. Thus dox_grpc and the trailers of a response work under Dox.
- Fixed: on HTTP/2, many `cookie` fields reached the app as many headers. Now they are one `cookie` header, joined with `; ` (RFC 9113 8.2.3). Before, `req.cookies` threw "More than one value for header cookie".
- Fixed: on HTTP/2, a body over `maxBodySize` that streamed to the handler closed its stream with no answer. Now, while the head of the answer is not sent, the server answers `413` (or `408` for the body timeout), the same as on HTTP/1.1 and in dox_http_native.
- Changed: a reset flood on HTTP/2 first gets `GOAWAY NO_ERROR`. The open streams still get their answers, and new streams are refused. When the flood continues, the connection gets `ENHANCE_YOUR_CALM`. Before, the first `GOAWAY` was `ENHANCE_YOUR_CALM`, and the open streams of other users behind a proxy were lost. Resets of streams that already have their answer: up to one burst a second cost nothing, and past that each costs a token, the same as in dox_http_native. Before, they never cost a token, so a flood on a fast route was never stopped. A request that a client sent before it saw the drain `GOAWAY` is dropped. Before, its DATA closed the connection.
- Changed: on HTTP/2, bodies that no handler reads do not hold the connection window any more. When they pass 16 MiB on one connection, the streams that hold the most are reset with `ENHANCE_YOUR_CALM`. The other streams continue. Before, 16 such bodies stopped all the streams of the connection.

## 0.0.1-alpha.2

- Fixed: on Windows, a server with TLS gave "no TLS library" also when `dox_tls.dll` was there. Thus TLS did not work on Windows in 0.0.1-alpha.1.
- Fixed: when the download of the TLS library fails (no network, or GitHub does not answer), the next build tries the download again. Before, the build kept the result with no library until the package changed.

## 0.0.1-alpha.1

- First alpha. An HTTP server in pure Dart, with the `dart:io` `HttpServer` API.
- HTTP/1.1, HTTP/2 (h2c and TLS) and WebSocket.
- Linux (epoll), macOS (kqueue) and Windows (WSAPoll).
- TLS and gzip with a ready-built native library (BoringSSL and libdeflate). The build hook downloads it and checks its sha256.
- Shelf runs on `DoxHttpServer` and passes the shelf adapter tests.
