# dox_http_client

Fast HTTP client for Dart, with HTTP/1.1 and HTTP/2. It sends requests to other servers, for example when a handler calls an API.

[![pub package](https://img.shields.io/pub/v/dox_http_client.svg)](https://pub.dev/packages/dox_http_client)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/dartondox/dox/blob/main/packages/dox-http-client/LICENSE)

Part of [Dox](https://dartondox.dev), a web backend framework for Dart.
Source code: [github.com/dartondox/dox](https://github.com/dartondox/dox/tree/main/packages/dox-http-client).

The package does not depend on Dox. You can use it in any Dart app.

## Install

```bash
dart pub add dox_http_client
```

## How it works

- The client is Dart code. It uses the sockets of the operating system through `dart:ffi`.
- The socket work runs on the thread of your isolate.
- The package `dox_io` does the TLS work, with its native library `libdox_tls`. This library contains [BoringSSL](https://boringssl.googlesource.com/boringssl).
- A small native library of this package, `libdox_client`, decodes gzip and Brotli bodies. It contains [zlib-ng](https://github.com/zlib-ng/zlib-ng) and [Brotli](https://github.com/google/brotli).
- The client keeps its connections open (keep-alive) and uses them again.
- On `https://`, the client uses HTTP/2 when the server has it. Then the requests to one server share one connection.

## The native libraries

The client uses three native libraries. You do not install them yourself: a build hook gets each one.

| Library | Package | Used for |
|---|---|---|
| `libdox_tls` | `dox_io` | `https://` |
| `libdox_client` | `dox_http_client` | gzip and Brotli bodies |
| `libdox_convert` | `dox_convert` | faster UTF-8 and JSON |

Each hook tries these sources in this order:

1. A path that you set in the `pubspec.yaml` of your app.
2. A local build in the package, for the same OS and CPU: `build/tls` of `dox_io`, `build/native` of `dox_http_client`, or `build/convert` of `dox_convert`.
3. A ready-built library from the GitHub release. The hook checks its sha256.
   There are builds for macOS (arm64, x64), Linux (x64, arm64) and Windows (x64).

You do not need a compiler on the systems of step 3.
Use `dart run`, `dart test` or `dart build cli`. `dart compile exe` does not run build hooks.

Requests to `http://` work without the libraries.

- With no `libdox_tls`, an `https://` request fails with an `UnsupportedError`. The error tells you how to get the library.
- With no `libdox_client`, the client does not ask for compressed bodies.
- With no `libdox_convert`, Dart code does the same work.

To build the libraries yourself, get the source of the packages. The scripts need git, cmake, ninja and a C++ compiler.

- `libdox_tls`: run `tool/build_tls.sh` in `dox_io`, or `tool/build_tls.ps1` on Windows. The Windows script also needs NASM.
- `libdox_client`: run `tool/build_native.sh` in `dox_http_client`, or `tool/build_native.ps1` on Windows.
- `libdox_convert`: run `tool/build_convert.sh` in `dox_convert`, or `tool/build_convert.ps1` on Windows.

Then set the paths of the libraries in the root `pubspec.yaml` of your app:

```yaml
hooks:
  user_defines:
    dox_io:
      lib_path: /path/to/libdox_tls.so
    dox_http_client:
      lib_path: /path/to/libdox_client.so
    dox_convert:
      lib_path: /path/to/libdox_convert.so
```

The names of all functions of `libdox_client` start with `doxc_`. Thus they do not clash with the names in other libraries of the app.

## Use it

Make one client and use it for all requests. The client keeps its connections open and uses them again:

```dart
import 'package:dox_http_client/dox_http_client.dart';

final DoxHttpClient client = DoxHttpClient();

Future<String> rates() async {
  DoxHttpClientResponse res = await client.get(
    Uri.parse('https://api.example.com/rates'),
  );
  return res.body;
}
```

Each isolate must have its own client.

## Send a request

`get`, `head`, `post`, `put`, `patch` and `delete` send a request. Give the body as text with `body`, or as bytes with `bodyBytes`:

```dart
DoxHttpClientResponse res = await client.post(
  Uri.parse('http://127.0.0.1:8080/users'),
  headers: <String, String>{'content-type': 'application/json'},
  body: '{"name":"Dox"}',
);
```

`body` can also be a `List<int>` (bytes) or a `Map<String, String>` (a form):

```dart
await client.post(url, body: <String, String>{'name': 'Dox'});
```

A form goes out as `application/x-www-form-urlencoded`. `encoding` sets the encoding of a text or of a form. The default is UTF-8.

For other methods, use `send`:

```dart
await client.send('OPTIONS', Uri.parse('http://127.0.0.1:8080/users'));
```

The client sets the `host`, `content-length` and `accept-encoding` headers. A text body with no `content-type` header goes out as `text/plain; charset=utf-8`. If the `content-type` header names the charset `iso-8859-1`, the text goes out in that charset.

`read` and `readBytes` send a `GET` request and give only the body:

```dart
String page = await client.read(Uri.parse('https://example.com'));
```

If the status is 400 or more, they fail with a `DoxHttpStatusException`. It is also a `DoxHttpClientException`.

### Send one request with no client

`functions.dart` has the functions `get`, `head`, `post`, `put`, `patch`, `delete`, `read` and `readBytes`. Import it with a prefix, because these names are short:

```dart
import 'package:dox_http_client/functions.dart' as http;

http.DoxHttpClientResponse res = await http.get(url);
```

Each function makes a client with no timeout and closes it after the answer. For more than one request, make one `DoxHttpClient`.

## Read the answer

```dart
res.statusCode; // 200
res.reasonPhrase; // 'OK', or null (HTTP/2 has none)
res.body; // the body as text
res.bodyBytes; // the body as bytes
res.headers; // all headers, names in lower case
res.header('Content-Type'); // one header, or null
res.headersSplitValues['set-cookie']; // each value of a header, as a list
res.url; // the URL that gave this answer
res.request; // the request of this answer
res.contentLength; // the length of the body
res.isRedirect; // true for a redirect, see below
res.persistentConnection; // false when the server sent `connection: close`
```

`res.body` uses the charset of the `content-type` header. If there is no charset, or if Dart does not know the charset, it uses UTF-8.

`res.isRedirect` has the rules of `dart:io`. It is `true` for status 301, 302, 303, 307 and 308 of a `GET` or `HEAD` request. For a `POST` request, it is `true` only for status 303. For other methods, it is `false`.

`res.request` uses your header map and your bytes, not a copy. Do not change them before you read `res.request`.

An answer with an error status, for example 404 or 500, is an answer and not an exception.

## Read JSON

`json()` gives the body as a JSON object:

```dart
DoxHttpClientResponse res = await client.get(
  Uri.parse('https://api.example.com/users/1'),
);
Map<String, dynamic> user = await res.json();
```

The client decodes the bytes of the body directly. It does not make a `String` of the body first.

The future fails with a `FormatException` when one of these conditions is true:

- The body is not correct UTF-8 or not correct JSON.
- The body is JSON, but it is not an object. For example, it is a list.

`json()` does not examine the status. Examine `res.statusCode` before you use the body.

### Read JSON into a class

`jsonAs` gives the body as an object of your class. Give it a function that makes the object from a `Map<String, dynamic>`, for example a `fromJson` constructor:

```dart
UserInfo user = await res.jsonAs(UserInfo.fromJson);
```

The `fromJson` constructors of `json_serializable` and `freezed` also work.

A Dox DTO has the `fromMap` method of its `schema`:

```dart
UserInfo user = await res.jsonAs(UserInfo.schema.fromMap);
```

`fromMap` does not do the checks of the DTO. A wrong type throws a `TypeError`. If you do not trust the server, use `validateMap` of the DTO. It does all the checks and throws a `ValidationException` with the errors:

```dart
UserInfo user = await UserInfo.schema.validateMap(await res.json());
```

## Failures

When no answer comes, the future fails with a `DoxHttpClientException`. Its `failure` gives the cause:

| `DoxHttpFailure` | Cause |
| --- | --- |
| `lookupFailed` | The host name has no address. |
| `connectionFailed` | The server did not accept the connection. Nothing was sent. |
| `timeout` | The full answer did not come in the timeout. The timeout includes the lookup of the host name. |
| `connectionClosed` | The connection closed before the answer was complete. |
| `badResponse` | The answer is not correct HTTP. A `DoxHttpStatusException` of `read` and `readBytes` also has this value. |
| `responseTooBig` | The body is larger than `maxResponseSize`. |
| `tlsFailed` | TLS failed. For example, the certificate is not trusted or is for a different host name. |
| `clientClosed` | `close()` ran before the answer came. |
| `tooManyRedirects` | The request got more redirects than `maxRedirects`. |
| `aborted` | The `abort` future of `sendStreamed`, or the `abortTrigger` of a request, completed before the end of the answer. |
| `badRequestBody` | The body stream of `sendStreamed` gave more or fewer bytes than `contentLength`. |

## Redirects

A redirect is an answer with status 301, 302, 303, 307 or 308 and a `location` header. The client sends the request to the new address and gives you the last answer. `res.url` is the URL that gave this answer.

- A 307 or 308 redirect keeps the method and the body.
- A 303 redirect changes the method to `GET` and removes the body. `GET` and `HEAD` do not change.
- A 301 or 302 redirect changes `POST` to `GET` and removes the body.
- If the new address is a different server, the client does not send the `authorization`, `cookie`, `proxy-authorization` and `host` headers of the request. A different scheme, host name or port is a different server.
- All other headers go to the new address, and a 307 or 308 redirect also sends the body there. If a request has a secret in a different header, set `followRedirects` to `false`.

One request follows a maximum of 5 redirects. Then it fails with `tooManyRedirects`. Change the maximum with `maxRedirects`.

To get the redirect answer, set `followRedirects` to `false` for the client or for one `send` call:

```dart
DoxHttpClient client = DoxHttpClient(followRedirects: false);
await client.send('GET', url, followRedirects: false);
```

## Compressed bodies

The client sends `accept-encoding: gzip, br` with each request. When the answer body is gzip or Brotli, the client decodes it. You get the decoded body in `res.body` and `res.bodyBytes`.

- A decoded answer has no `content-encoding` header and no `content-length` header. These headers are for the compressed body.
- `maxResponseSize` is the limit for the decoded body and for the compressed body. It is off by default. A small compressed body can decode to a very large body. Thus set `maxResponseSize` when you send requests to servers that you do not trust.
- Bytes after the end of a gzip body that are not gzip are ignored.
- A compressed body that is not correct fails the request with `badResponse`.
- A body with a different encoding, for example `zstd`, stays as the server sent it.

A request with a `range` header asks for a part of a body. The client does not send `accept-encoding` with it and does not decode its answer, because a part of a compressed body can not be decoded.

To get the body as the server sent it, set your own `accept-encoding` header:

```dart
await client.get(url, headers: <String, String>{'accept-encoding': 'identity'});
```

## Streamed bodies

`send` keeps the request body and the answer body in memory. For big bodies, use `sendStreamed`. It never holds a whole body in memory. The future completes when the head of the answer is there. The body comes later, in `res.body`.

Download a big file to disk:

```dart
DoxHttpClientStreamedResponse res = await client.sendStreamed(
  'GET',
  Uri.parse('https://example.com/big.iso'),
);
IOSink sink = File('big.iso').openWrite();
await sink.addStream(res.body);
await sink.close();
```

Upload a file. With `contentLength`, the client sends a `content-length` header. Without it, the client sends the body in chunks (HTTP/1.1) or in frames with no length (HTTP/2):

```dart
File file = File('big.iso');
DoxHttpClientStreamedResponse res = await client.sendStreamed(
  'PUT',
  Uri.parse('https://example.com/upload'),
  body: file.openRead(),
  contentLength: await file.length(),
);
print(res.statusCode);
await res.body.drain<void>();
```

The rules:

- `res.body` is a stream with one subscription. You must listen to it or cancel it, also when you do not need the body. A body that nobody uses keeps its connection open until `close()`.
- The client reads a maximum of about 512 KiB ahead. When you pause the subscription, the client stops to read the connection. Thus the memory stays small for a 5 GB download.
- The client listens to the request `body` when the connection to the server works. It pauses that subscription while more than 256 KiB wait to go out.
- When you cancel `res.body` before its end, the client closes the connection. The connection is not used again.
- A failure after the head is an error event on `res.body`, then the stream closes. The causes are a closed connection, a chunk that is not correct, gzip data that is not correct and a body over `maxResponseSize`.
- The client decodes a gzip or brotli body in parts. `maxResponseSize` is the limit for all decoded bytes.
- `timeout` is for the time until the head of the answer is there. After the head, there is no timeout.
- With a `body`, the timeout starts again each time bytes of the body go out. Thus a big body can need more time than the timeout. The request fails when no bytes go out for the timeout.
- A request with no `body` follows redirects like `send`. A request with a `body` never follows redirects, because the stream can not be read again. You get the redirect answer.
- The client sends a request with a `body` only once. It does not send it again when a kept connection was closed.
- If the `body` stream gives more or fewer bytes than `contentLength`, the request fails with `badRequestBody`. If the `body` stream fails with an error, the request fails with that error. In both cases the client closes the connection.
- The server can answer before the whole `body` went out, for example with 401 or 413. The client cancels the `body` subscription and gives you that answer. The connection is not used again. This also applies to an answer with status 200: the client does not send a body and read the answer body at the same time.
- The headers `content-length` and `transfer-encoding` are not allowed. Use `contentLength`.
- `close()` fails open streams with `clientClosed`.

To stop a request, give an `abort` future. When it completes, the client closes the connection of the request:

```dart
Completer<void> abort = Completer<void>();
Future<DoxHttpClientStreamedResponse> pending = client.sendStreamed(
  'GET',
  Uri.parse('https://example.com/events'),
  abort: abort.future,
);
abort.complete();
```

- Before the head of the answer, the request fails with `aborted`.
- After the head, the body gets that failure as an error event. Then the body closes.
- After the end of the body, `abort` does nothing.

The answer can also give you its whole body. `toBytes()` gives the bytes and `bytesToString()` gives the text. `toStringStream()` gives the text in parts.

## Request objects and forms

`DoxHttpRequest`, `DoxHttpStreamedRequest` and `DoxHttpMultipartRequest` have the same members as `Request`, `StreamedRequest` and `MultipartRequest` of `package:http`. Code for `package:http` works when you change only the names. `DoxHttpMultipartFile` is `MultipartFile` and `DoxHttpClientResponse.fromStream` is `Response.fromStream`.

Send a form with a file (`multipart/form-data`):

```dart
DoxHttpMultipartRequest req = DoxHttpMultipartRequest('POST', url)
  ..fields['title'] = 'Cat'
  ..files.add(DoxHttpMultipartFile.fromBytes('image', bytes, filename: name));
DoxHttpClientResponse res = await DoxHttpClientResponse.fromStream(
  await req.send(client: client),
);
```

- `send()` with no `client` makes a `DoxHttpClient` with no timeout for this request only. That client closes when the answer body ends, when you cancel the answer body, or when the request fails. Thus you must read the answer body or cancel it.
- For more than one request, give a `client`. The client keeps its connections open for the next requests.
- The multipart body has the same bytes as the body of `package:http`. The body goes out as a stream, so a big file does not fill the memory.
- `DoxHttpMultipartFile(field, stream, length)` reads a file from a stream. `fromBytes`, `fromString` and `fromPath` are also available.
- `contentType` of a file is a `String`, for example `'image/png'`.
- `bodyFields` of `DoxHttpRequest` sends a form as `application/x-www-form-urlencoded`.
- The text body uses `encoding`: the `charset` of the `content-type` header, or UTF-8. `fromString` uses the `charset` of its `contentType` in the same way.
- `abortTrigger` stops the request when that future completes, like `AbortableRequest`: `DoxHttpRequest('GET', url, abortTrigger: abort.future)`. The failure is `aborted`.
- `timeout` is the time until the head of the answer is there. If you do not set `timeout` or `maxRedirects`, the request uses the value of the client.
- If the client has `followRedirects: false`, no request object follows a redirect.
- `client.sendRequest(req)` is the same as `req.send(client: client)`.
- Only `GET` and `HEAD` requests follow redirects, like `package:http` on `dart:io`. Other methods get the redirect answer.
- `persistentConnection = false` sends `connection: close`.
- `requestHeaders` and `requestListener` also get these requests.

## Wrap a client

To change each request of a client, extend `DoxHttpBaseClient` and write `sendRequest`. `get`, `post`, `send`, `sendStreamed` and the others all call it. The wrapper works where a `DoxHttpClient` is expected:

```dart
class TokenClient extends DoxHttpBaseClient {
  TokenClient(this.inner, this.token);

  final DoxHttpClient inner;
  final String token;

  @override
  Future<DoxHttpClientStreamedResponse> sendRequest(
    DoxHttpBaseRequest request,
  ) {
    request.headers['authorization'] = 'Bearer $token';
    return inner.sendRequest(request);
  }

  @override
  void close() => inner.close();
}
```

Change the request that you get and send it to the inner client, as in the example. Then the timeout and the redirects are the same as with no wrapper.

If you make a new request in `sendRequest`, these rules apply:

- The new request is a request object. For example, a `POST` does not follow redirects.
- `maxRedirects` of the request that you get is 5 when the call gives no value. If you copy it, it replaces the value of the inner client. Set the value that you want.
- Copy `timeout` and `abortTrigger` to the new request. When the call gets a timeout, `abortTrigger` completes. Then the inner client stops the new request and closes its connection.

The timeout of `get`, `post`, `send` and the others has these rules:

- A `timeout` that you give to the call is for the full call. This includes all requests of the wrapper and the full answer.
- If you give no `timeout`, the limit is `timeout` of the wrapper. The default is 30 seconds.
- That default limit is off while the inner client does the request of the call, because the inner client has its own timeout. Then the limit starts again.
- `sendStreamed` and request objects give their timeout to `sendRequest`. The client that sends the request must obey it.

If the wrapper makes new requests and the inner client has a longer timeout, override `timeout`:

```dart
@override
Duration get timeout => inner.timeout;
```

The hooks `requestHeaders` and `requestListener` run one time for each request that goes to the network.

## Send a failed request again

`DoxHttpRetryClient` sends a request again when the answer has status 503. It does this 3 times at most:

```dart
import 'package:dox_http_client/retry.dart';

final DoxHttpClient client = DoxHttpRetryClient(DoxHttpClient());
```

- `when` and `whenError` select the answers and the errors that cause a new try. By default, an error does not cause a new try.
- `delay` and `retryDelay` give the time before a new try. `DoxHttpRetryClient.withDelays` gets a list of times.
- `onRetry` runs before each new try.
- The timeout is for one try. If you wrap the retry client and give a `timeout` to a call of the wrapper, that timeout stops all tries.
- While the client reads a streamed request body, the timeout is for the wait for each part.
- The client reads the whole request body into memory before the first try.
- An abort stops the tries.

CAUTION: A NEW TRY OF A `POST` REQUEST CAN DO THE WORK TWO TIMES ON THE SERVER. USE `when` AND `whenError` TO SELECT ONLY SAFE CASES.

## Test your code with a fake client

`DoxHttpMockClient` gives the answers of your function and sends nothing:

```dart
import 'package:dox_http_client/testing.dart';

Future<DoxHttpClientResponse> answer(DoxHttpRequest request) async {
  return DoxHttpClientResponse(
    '{"id":1}',
    200,
    headers: <String, String>{'content-type': 'application/json'},
  );
}

final DoxHttpClient client = DoxHttpMockClient(answer);
```

- `DoxHttpClientResponse.bytes` makes an answer from bytes. `DoxHttpClientStreamedResponse` makes one from a stream.
- `DoxHttpMockClient.streaming` gets the request body as a stream and gives the answer body as a stream.
- `get`, `post` and `send` fail with `timeout` when your function gives no answer in the timeout. The default is 30 seconds.
- The fake does not use the redirects and the abort future of a request. Your function can use them.

## Differences from package:http

- `res.body` uses UTF-8 when the answer names no charset. `package:http` uses Latin-1 for most types. If the bytes are not correct, `res.body` does not fail.
- A direct call, for example `client.post`, follows redirects also for methods other than `GET` and `HEAD`. A request object does not.
- A text body with a charset that Dart does not know goes out as UTF-8. The same applies to a character that is not in the charset. `package:http` throws an error.
- A direct call with a text body and no `encoding` does not add a charset to your `content-type` header.
- `DoxHttpMockClient` puts the request into an answer that has none. The header names of an answer that you make become lower case.
- `isRedirect` and `contentLength` have the rules of `package:http`. `persistentConnection` is `true` for an HTTP/1.0 answer with no `connection` header.
- `DoxHttpRetryClient` sends a streamed body with a `content-length` header, because it knows the length. An abort stops the wait between two tries immediately.
- `DoxHttpBaseClient` is not a mixin. Use `extends`.

## Use it with package:http

Some packages take a `Client` of [package:http](https://pub.dev/packages/http). `DoxHttpPackageClient` is such a client. It sends each request through a `DoxHttpClient`:

```dart
import 'package:dox_http_client/http.dart';
import 'package:http/http.dart' as http;

final http.Client client = DoxHttpPackageClient();

Future<String> rates() async {
  http.Response res = await client.get(
    Uri.parse('https://api.example.com/rates'),
  );
  return res.body;
}
```

`Request`, `StreamedRequest`, `MultipartRequest` and `AbortableRequest` work. The answer body is a stream, so a large download does not fill the memory.

The adapter makes a `DoxHttpClient` with no timeout, because the default client of `package:http` has none. To set a timeout or other options, give your own `DoxHttpClient`:

```dart
final DoxHttpClient native = DoxHttpClient(
  timeout: const Duration(seconds: 10),
);
final http.Client client = DoxHttpPackageClient(client: native);
```

`close` of the adapter closes the native client only when the adapter made it. Close your own `DoxHttpClient` yourself.

The adapter passes all tests of the Dart team for clients of `package:http` ([http_client_conformance_tests](https://github.com/dart-lang/http/tree/master/pkgs/http_client_conformance_tests)). These things are different from the default client of `package:http`:

- A request with a body does not follow redirects. You get the redirect answer.
- `persistentConnection` of a request has no effect.
- An HTTP/2 answer has no `reasonPhrase`.
- A failure is a `DoxHttpPackageClientException`. It is a `ClientException` of `package:http` and also a `DoxHttpClientException`, so `failure` gives the cause.

The adapter does a small quantity of more work for each request than a direct call. In code where speed is important, call `DoxHttpClient` directly.

## Send a request again

With HTTP/1.1, the client sends a request again one time when a kept connection closed before an answer byte came. It does this only for `GET`, `HEAD`, `PUT`, `DELETE`, `OPTIONS` and `TRACE`, and not for a request with a body stream. The rules for HTTP/2 are in the next section.

## HTTP/2

On an `https://` URL, the client asks the server for HTTP/2 during the TLS handshake (ALPN). If the server has HTTP/2, the client uses it. If not, the client uses HTTP/1.1. You do not change your code: `get`, `send`, `sendStreamed` and the others work the same with the two protocols.

- With HTTP/2, the requests to one server share one connection. Each request is a stream on it. When many requests to a new server start at the same time, the first one opens the connection. The others wait for it. If the server does not have HTTP/2, each of them then uses its own HTTP/1.1 connection.
- A request that fails or gets a timeout stops only its stream. The other requests on the connection continue. If no byte came from the server for a request that got a timeout, the client does not give that connection a new request. The next request opens a new connection.
- If the server permits no more streams on the connection, the client opens more connections. It opens them one at a time. With `maxConnectionsPerHost`, the request waits for a free stream when the limit of connections is reached.
- A connection that takes no new requests does not count for `maxConnectionsPerHost` while it ends its requests. This is a connection that the server closes with a GOAWAY frame, or one that gave no answer in the timeout. Thus, for a short time, there can be more connections than the limit, but not more than two times the limit.
- If the server tells the client that it did not work on a request (a refused stream, or a GOAWAY frame for an earlier stream), the client sends the request again one time. This is safe for each method. It does not apply to a request with a body stream.
- If the connection closes before the head of an answer comes, the client sends the request again one time, and only for `GET`, `HEAD`, `PUT`, `DELETE`, `OPTIONS` and `TRACE`. The server can have received the first one.
- The headers `connection`, `keep-alive`, `proxy-connection`, `transfer-encoding`, `upgrade` and `te` of a request do not go to an HTTP/2 server. They are only for HTTP/1.1.
- An `http://` URL always uses HTTP/1.1.

To use HTTP/1.1 only, set `http2` to `false`:

```dart
DoxHttpClient client = DoxHttpClient(http2: false);
```

## Timeout

A request fails when its full answer does not come in 30 seconds. The timeout includes the redirects. Change this for the client or for one request. `Duration.zero` is no timeout:

```dart
DoxHttpClient client = DoxHttpClient(
  timeout: const Duration(seconds: 5),
);
await client.get(url, timeout: const Duration(minutes: 2));
```

## HTTPS

An `https://` URL uses TLS 1.2 or TLS 1.3. The client trusts the root certificates of Mozilla, which are in `libdox_tls`. Thus HTTPS also works in a `FROM scratch` Docker image.

To trust your own certificate authority or a self-signed certificate, give the certificates as PEM text:

```dart
DoxHttpClient client = DoxHttpClient(
  trustedCertificates: File('ca.pem').readAsStringSync(),
);
```

## Host names

The client finds the addresses of a host name with `InternetAddress.lookup`. It keeps them for some seconds. `lookup` changes this. The client connects only to the addresses that your function gives, in their sequence:

```dart
final DoxHttpClient client = DoxHttpClient(
  lookup: (String host) async {
    List<InternetAddress> found = await InternetAddress.lookup(host);
    if (found.any((InternetAddress a) => a.isLoopback)) {
      throw StateError('refused');
    }
    return found;
  },
);
```

- When the function fails or gives no address, the request fails with `lookupFailed`.
- TLS checks the certificate of the host name, not of the address.
- The client does not call the function when the host of the URL is an IP address. Check such a URL before you send the request.
- A redirect to a different host name calls the function again.

Use this when a user gives the URL. Then a request can not go to an address of your own network.

## Idle connections

A connection with no request for 15 seconds closes. Change this with `idleTimeout`. `Duration.zero` keeps idle connections open:

```dart
DoxHttpClient client = DoxHttpClient(
  idleTimeout: const Duration(minutes: 1),
);
```

## Limits

Each limit is off by default:

- `maxConnectionsPerHost: 20` holds a maximum of 20 connections open to one address. More requests wait for a free connection.
- `maxResponseSize: 10 * 1024 * 1024` makes a request fail when its answer body is larger than 10 MB.

## Close the client

`close()` closes all connections. Open requests fail with `clientClosed`.

Call `close()` when the client is not necessary any more. If you do not, the connections close when Dart collects the client object.

## What the client does not do

- It does not speak HTTP/3.
- It speaks HTTP/2 only on `https://`. An `http://` URL uses HTTP/1.1.
- `send` keeps each request body and each answer body in memory. `sendStreamed` does not.
- It sends a request again one time only, and only in the cases that the sections "Send a request again" and "HTTP/2" give. For more tries, use `DoxHttpRetryClient`.

## Tests

Run the tests in the folder of this package. First build the two native libraries:

```sh
../dox-io/tool/build_tls.sh
tool/build_native.sh
dart test
```

The HTTPS tests make their certificates with `openssl`. OpenSSL 3 or a later version must be on the `PATH`. The tests fail with OpenSSL 1.1.1 and with LibreSSL. On macOS, `/usr/bin/openssl` is LibreSSL. Install OpenSSL 3 with Homebrew, and put its `bin` folder first in the `PATH`:

```sh
brew install openssl@3
export PATH="$(brew --prefix openssl@3)/bin:$PATH"
```

After a change of a library version in `tool/build_native.sh`, make the same change in `tool/build_native.ps1`. Then run `dart run tool/third_party_notices.dart`. CI does a check of `THIRD_PARTY_NOTICES`.

## Fuzz tests

A fuzz target gives many changed inputs to a parser. The targets are in `fuzz/`. CI runs each target for a pull request that changes the code of the targets.

- `answer`: an HTTP/1.1 answer with its head, a chunked body, and a gzip or Brotli body.
- `h2_answer`: the HTTP/2 frames of a server, for a connection with 3 open requests.

A target fails when the parser throws an error. It also fails when an answer in parts gives a different result than the full answer.

To run a target on your computer:

```sh
dart run --enable-vm-service=0 --no-pause-isolates-on-exit fuzz/answer.dart
```

The first argument is the random seed. The second argument is the time of the last part in seconds.

## License

MIT. See [LICENSE](https://github.com/dartondox/dox/blob/main/packages/dox-http-client/LICENSE).

The native library of this package contains code of zlib-ng and Brotli. Their licenses are in [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES). The package `dox_io` has the licenses of the projects in the TLS library.
