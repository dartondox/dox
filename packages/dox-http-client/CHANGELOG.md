## Unreleased

- New: `package:dox_http_client/fallback.dart` with `DoxHttpFallbackClient`. It sends a call to the next target when a target fails.
  - A target fails when it gives no answer, or when its status is 429 or 500 and higher. `when` changes the statuses.
  - `DoxHttpTarget` has the base URL and the headers of one target. Its `build` function can change the request for this target.
  - After `maxFailures` failures in sequence, the cool-down of a target starts. In this time, it gets a call only when all other targets fail. The defaults are 3 failures and 30 seconds (`coolDown`).
  - When all targets fail, the caller gets the last answer that a target sent. If no target sent an answer, the call fails with the last error.
  - After a redirect to a different server, the client removes the headers of the target from the request.
  - A failed target can complete the work after the client stops the request. Thus more than one target can do the work of one call.
- New: `hedgeAfter` of `DoxHttpFallbackClient`. When a call has no answer after this time, the client also sends it to the next target.
  - The caller gets the first good answer. The client stops the slower request, and counts it as a failure when it started first.
  - The default is off, because this option sends a slow request two times. Both servers can do the work, and you can pay for both.

## 0.1.0

- The client is Dart code now. It contains no Rust. Your code does not change, and the public API stays the same.
- Changed: the native library is new. It only decodes gzip and Brotli bodies.
  - There are builds for the same systems as before. On other systems, the build hook does not run `cargo` any more. Build the library with `tool/build_native.sh`, or with `tool/build_native.ps1` on Windows.
  - If you set `lib_path` for this package, give it the path of the new library (`libdox_client`). A library of an earlier version does not work.
  - `http://` requests work with no library. Before, `DoxHttpClient()` failed with an `UnsupportedError` when there was no library. Now these requests fail with this error: an `https://` request with no `libdox_tls`, and a request with a compressed answer that the client did not ask for, with no `libdox_client`.
- Changed: the TLS code (BoringSSL and the root certificates of Mozilla) is now in the package `dox_io`, with its own library `libdox_tls`. `dox_http_server` uses the same library.
  - If you build the libraries yourself, set `lib_path` for `dox_io` too.
- Changed: when many requests to a new HTTP/2 server start at the same time, they share one connection. Before, each request opened a connection.
  - The other requests wait a maximum of 500 ms for this first connection. Then they open their own connections.
  - When one of these connections has HTTP/2, it takes the requests that did not go out yet. The client closes the other new connections.
- Changed: when an `https://` server has no free stream, the client opens more connections one at a time.
- Changed: `DoxHttpClient` does not implement `Finalizable` of `dart:ffi` any more.
- Changed: these wrong answers fail with `badResponse` now. Before, the client accepted them.
  - An HTTP/2 answer with a `connection`, `keep-alive`, `transfer-encoding` or `upgrade` header.
  - An HTTP/2 answer with a `content-length` that is not a number, or that is not the length of the body.
  - An HTTP/2 answer with a `:status` field after the body.
  - An HTTP/1.1 answer with a `content-length` value on a second, folded line.
- Changed: the status line and the headers of an HTTP/1.1 answer can have a maximum of 64 KB together. A longer head fails with `badResponse`.
- Fix: some HTTP/2 servers permit only a small header table (`SETTINGS_HEADER_TABLE_SIZE` below 4096). These servers closed the connection at the next request. The client now tells the server that it uses no table.
- Fix: when the body of a redirect was slow, `sendStreamed` could take 10 seconds longer than its timeout. The timeout now includes this body.
- Fix: the source of a request body can close the client in its `onListen` or `onCancel` function. Before, this could cause an uncaught `Future already completed` error, or the client did not cancel the body.
- The source code of this package is now in the repo [dartondox/dox](https://github.com/dartondox/dox). The native libraries come from the GitHub releases of that repo.
- Faster: `json()`, `jsonAs()`, `body`, `bytesToString()` and the text bodies of requests use the JSON and UTF-8 code of `dox_core`. This code is now in the package `dox_convert`. The results do not change.
- Fix: on Windows, the client could use a connection before its connect was complete. This occurred when other requests ran at the same time. The request then failed with `connectionFailed` or `connectionClosed`, also when the server was good.

## 0.0.10

- New: request objects with the same members as those of `package:http`. Code for `package:http` works when you change only the names. `DoxHttpRequest` (`body`, `bodyBytes`, `bodyFields`), `DoxHttpStreamedRequest` (`sink`), `DoxHttpMultipartRequest` (`fields`, `files`) and `DoxHttpMultipartFile` (`fromBytes`, `fromString`, `fromPath`) are new. `DoxHttpBaseRequest` is their base class. `send({client})` gives a `DoxHttpClientStreamedResponse`.
- A multipart body has the same bytes as the body of `MultipartRequest` of `package:http`.
- `send()` with no client makes a client for one request. That client closes when the answer body ends, when you cancel the answer body, or when the request fails.
- New: `DoxHttpClientResponse.fromStream(response)` reads the whole body of a `DoxHttpClientStreamedResponse`.
- Like `package:http`: the text body and `fromString` use the `charset` of the `content-type` (`encoding`), only `GET` and `HEAD` follow redirects, and `persistentConnection = false` sends `connection: close`. A streamed request with `contentLength = 0` that gets bytes fails with `badRequestBody`.
- New: `package:dox_http_client/testing.dart` with `DoxHttpMockClient`, a client for tests like `MockClient`. A function gives the answers.
- New: public constructors for answers: `DoxHttpClientResponse(body, statusCode)`, `DoxHttpClientResponse.bytes` and `DoxHttpClientStreamedResponse(stream, statusCode)`.
- New: `DoxHttpBaseClient`, a base class for a client that wraps another client, like `BaseClient`. A subclass writes only `sendRequest`. A `timeout` of a call is for the full call. With none, the limit is `timeout` of the wrapper (30 seconds). `DoxHttpClient.sendRequest(request)` sends a request object.
- New: `package:dox_http_client/retry.dart` with `DoxHttpRetryClient`, like `RetryClient`. It sends a failed request again.
- New: `package:dox_http_client/functions.dart` with `get`, `head`, `post`, `put`, `patch`, `delete`, `read` and `readBytes` for one request with no client.
- New: `abortTrigger` and `timeout` of the request objects. A request object that does not set `timeout` or `maxRedirects` uses the value of the client. If the client has `followRedirects: false`, no request object follows a redirect.
- New: `body` of `post`, `put`, `patch` and `delete` can be a `String`, a `List<int>` or a `Map<String, String>` (a form). `encoding` sets its encoding.
- New: `read` and `readBytes` of the client. A status of 400 or more fails with a `DoxHttpStatusException`.
- New: `request`, `contentLength`, `isRedirect`, `persistentConnection` and `headersSplitValues` of an answer.
- New: `toBytes()`, `bytesToString()` and `toStringStream()` of a `DoxHttpClientStreamedResponse`.
- Changed: `res.body` uses the charset of the `content-type` header. With no charset, or with a charset that Dart does not know, it uses UTF-8 as before.
- Fix: a text body whose `content-type` header names `iso-8859-1` went out as UTF-8. It goes out in that charset now.
- These classes in your code need a change:
  - A class with `implements DoxHttpClient` must have the new methods. Extend `DoxHttpBaseClient` to get them.
  - A class with `extends DoxHttpClient` or `implements DoxHttpClient` that has its own `post`, `put`, `patch` or `delete` must use `Object? body` and must have `Encoding? encoding`.
  - A class with `implements DoxHttpClientResponse` or `implements DoxHttpClientStreamedResponse` must have the new getters and methods.

## 0.0.9

- Fix: a request to a host with an IPv6 address and an IPv4 address timed out when the machine has no IPv6 route. The client now tries all addresses of the host, as RFC 8305 (Happy Eyeballs) says. It puts the addresses of the two families in turn, so a host with many IPv6 addresses does not hide its IPv4 addresses. If an address has not connected after 250 ms, the next address starts too. The first address that connects wins. An address that fails lets the next address start at once. The client remembers an address that won after the first address, for 10 minutes, and tries it first for the next connections to the host. The request timeout is the same as before.
- The native library has ABI 5. A request sends more data to the library now, so a library of an earlier version does not load and the client tells why.

## 0.0.8

- New: `DoxHttpClient.requestHeaders`, a function that gets the method, the url and the headers of each request of `send` (and of `get`, `post` and the others) and of `sendStreamed`, and may give other headers to send, eg. with one more header. `requestListener` gets the headers it gave. Null by default: then the cost is one null check.

## 0.0.7

- New: `DoxHttpClient.requestListener`, a function that gets the method, the url, the request headers, the answer (null when no answer came) and the time of each request of `send` (and of `get`, `post` and the others) and of `sendStreamed`. Null by default: then the cost is one null check.

## 0.0.6

- `DoxHttpClientResponse.json()` gives the body as a JSON object (`Future<Map<String, dynamic>>`). It decodes the bytes of the body directly, with no `String` of the body between. A body that is not a JSON object fails with a `FormatException`.
- `DoxHttpClientResponse.jsonAs<T>(fromJson)` gives the body as a `T`. Give it a function that makes a `T` from a `Map<String, dynamic>`, for example `UserInfo.fromJson` or `UserInfo.schema.fromMap` of a Dox DTO.

## 0.0.5

- Fix (security): a chunked answer with a lone `\n` or `\r`, or another control byte, in a chunk size line or in a trailer line was accepted. Each of these lines must end with `\r\n` now. A proxy that ends a line at a lone `\n` sees another end of the body, so the next answer on the same connection could come from bytes of this body. Now such an answer fails with `badResponse`. A tab is permitted.

## 0.0.4

- `DoxHttpPackageClient` now passes all tests of the Dart team for clients of `package:http` (`http_client_conformance_tests`), with each optional group on. The tests run in the CI of this package.
- `DoxHttpClientResponse.reasonPhrase` and `DoxHttpClientStreamedResponse.reasonPhrase`: the reason phrase of the status line, like `OK`. It is null for an HTTP/2 answer. The adapter gives it as `reasonPhrase` of the response.
- `maxRedirects` for one request: `send(..., maxRedirects: 2)` and `sendStreamed(..., maxRedirects: 2)`. The adapter uses `maxRedirects` of the request.
- The client reads a header value that goes over more than one line (obs-fold). It gives the value as one line. Before, such an answer failed with `badResponse`.
- Fix: a request body stream that the client did not start to read was not canceled when the request failed or was aborted. A `close()` of its sink did not complete.
- Fix in `DoxHttpPackageClient`:
  - A `StreamedRequest` with no bytes, for example a `GET`, went out with `transfer-encoding: chunked`. It goes out with no body now.
  - A request after `close()` failed with a `StateError`. It fails with a `ClientException` now.
  - The message of a request with too many redirects is `Redirect limit exceeded`, like the default client of `package:http`.
- The ABI version of the native library does not change.

## 0.0.3

- `DoxHttpClient.sendStreamed(abort: ...)` stops a request when the `abort` future completes. The client closes the connection of the request.
  - Before the head of the answer, the request fails with the new `DoxHttpFailure.aborted`. After it, the body gets that failure as an error event.
- Fix: `DoxHttpPackageClient` did not close the connection when the `abortTrigger` of a request completed before the head of the answer. The connection stayed open until the server answered. It closes now.

## 0.0.2

- `DoxHttpClient(lookup: ...)` gives the addresses of a host name to the client. The client connects only to these addresses. Use it to refuse addresses, for example those of your own network when a user gives the URL.
- New library `package:dox_http_client/http.dart` with `DoxHttpPackageClient`. It is a `Client` of [package:http](https://pub.dev/packages/http) that sends its requests through a `DoxHttpClient`. Give it to a package that takes an `http.Client`.
  - `Request`, `StreamedRequest`, `MultipartRequest` and `AbortableRequest` work. The answer body is a stream.
  - A failure is a `DoxHttpPackageClientException`: a `ClientException` of `package:http` that is also a `DoxHttpClientException`.
  - A request with a body does not follow redirects. `maxRedirects` and `persistentConnection` of a request have no effect.
  - The package has a new dependency: `http`. An app that does not import the new library does not get its code.
- HTTP/2. On an `https://` URL, the client asks for HTTP/2 during the TLS handshake (ALPN) and uses it when the server has it. If not, it uses HTTP/1.1.
  - The requests to one HTTP/2 server share one connection. A request that fails or gets a timeout stops only its stream. Requests that start at the same time to a new server can open more than one connection.
  - `send`, `sendStreamed` and the other methods do not change. Streamed bodies use the flow control of HTTP/2: when the listener pauses, the server stops to send.
  - A request that the server did not work on (a refused stream, or a GOAWAY frame for an earlier stream) is sent again one time, for each method. When the connection closes before the head of an answer, only `GET`, `HEAD`, `PUT`, `DELETE`, `OPTIONS` and `TRACE` are sent again. A request with a body stream is never sent again.
  - `DoxHttpClient(http2: false)` uses HTTP/1.1 only.
  - The native library does the chunked framing of a request body stream now. The ABI version of the native library is 4.
  - The fuzz target also gives random bytes to the HTTP/2 connection and to the HPACK decoder.
- `DoxHttpClient.sendStreamed` sends a request with a body stream and gives the answer body as a stream. The memory stays small for bodies of many GB.
  - The answer body is `DoxHttpClientStreamedResponse.body`. The new base class `DoxHttpClientResponseHead` has `url`, `statusCode`, `headers` and `header(name)`.
  - The client reads a maximum of about 512 KiB ahead. When the listener pauses, the client stops to read the connection. When you cancel the body, the client closes the connection.
  - The request `body` is a `Stream<List<int>>`. `contentLength` sets the `content-length` header. Without it, the client sends the body chunked. The client pauses the stream while more than 256 KiB wait to go out.
  - `timeout` is for the time until the head of the answer is there. With a body stream, the timeout starts again each time bytes of the body go out.
  - A gzip or brotli body is decoded in parts. `maxResponseSize` is the limit for the decoded bytes.
  - A failure after the head is an error event on the body stream.
  - A request with no body follows redirects. A request with a body stream does not follow them and is sent only once.
  - If the server answers before the whole body went out, the client cancels the upload and does not use the connection again.
  - New `DoxHttpFailure.badRequestBody`: the body stream gave more or fewer bytes than `contentLength`.
  - The records between Dart and the native library have a kind, so the answers of requests that are not streamed are as cheap as before.
- The client follows redirects (status 301, 302, 303, 307 and 308). One request follows a maximum of 5 redirects, then it fails with the new `DoxHttpFailure.tooManyRedirects`.
  - `followRedirects` (for the client or for one `send` call) and `maxRedirects` change this.
  - A 303 redirect changes the method to `GET`. A 301 or 302 redirect changes `POST` to `GET`. A 307 or 308 redirect keeps the method and the body.
  - The `authorization`, `cookie`, `proxy-authorization` and `host` headers do not go to a different server.
  - The timeout of a request includes its redirects.
- `DoxHttpClientResponse.url` is the URL that gave the answer.
- The client sends `accept-encoding: gzip, br` and decodes a gzip or brotli answer body in Rust.
  - A decoded answer has no `content-encoding` header and no `content-length` header.
  - `maxResponseSize` is the limit for the decoded body.
  - A request with its own `accept-encoding` header or with a `range` header gets the body as the server sent it.
  - The native library has two more crates: [flate2](https://github.com/rust-lang/flate2-rs) and [brotli-decompressor](https://github.com/dropbox/rust-brotli-decompressor).

## 0.0.1

- First version. `DoxHttpClient` is an HTTP client for calls to other servers. Rust owns the sockets and reads the answers on the thread of the isolate.
  - `get`, `head`, `post`, `put`, `patch`, `delete` and `send` return a `DoxHttpClientResponse` with `statusCode`, `body`, `bodyBytes`, `headers` and `header(name)`.
  - HTTP/1.1 with keep-alive: the client keeps its connections open and uses them again. Chunked answers, answers that end with the connection, IPv4, IPv6 and host names are supported. When the first address of a host name does not accept the connection, the client tries the next address.
  - HTTPS with TLS 1.2 and TLS 1.3 ([rustls](https://github.com/rustls/rustls)). The client trusts the root certificates of Mozilla, which are in the library. `trustedCertificates` adds your own certificates as PEM text.
  - A request fails with a `DoxHttpClientException` when no answer comes. `failure` gives the cause as a `DoxHttpFailure`.
  - The default timeout of a request is 30 seconds. Set `timeout` for the client or for one request. `Duration.zero` is no timeout.
  - A connection with no request for `idleTimeout` (default 15 seconds) closes. `Duration.zero` keeps idle connections open.
  - `maxConnectionsPerHost` and `maxResponseSize` are off by default.
  - Before a kept connection gets the next request, the client reads it. If the server closed it or sent bytes that nobody asked for, the client closes it and uses a different connection.
  - The client does not do these things: HTTP/2, redirects, compressed bodies and streamed bodies.
  - The package has its own native library. Its functions start with `dox_client_`, so an app can load it together with the library of `dox_http_native`.
  - A build from source needs a C compiler, because the TLS library compiles C code and assembly code. The ready-built libraries from the GitHub release do not need one.
  - Fuzz target `client_response` for the answer parser.
  - `THIRD_PARTY_NOTICES` lists the licenses of the code and data in the native library. Each release also has it next to the libraries.
