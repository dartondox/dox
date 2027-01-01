## Unreleased

- New: `Route.batch()` and the `BatchRequest` middleware run the controller one time for many requests. Each client sends one request with one `@Dto`. The controller gets a `List` of the DTOs and gives a `List` of answers. Answer `i` goes to request `i`. Use it on a route with much traffic where one call for many items is cheaper, for example a model on a GPU or a bulk insert.
  - Write the controller as `Future<List<Vector>> embed(List<EmbedDto> items)`, and add `.batch(max: 64)` to the route. Call `.batch()` last, after `.idempotent()` and `.lane()`.
  - A batch starts immediately. The requests that arrive while it runs are the next batch, thus there is no fixed wait. To let a batch that is not full wait for more requests, set `wait`.
  - The middleware and the DTO validation run for each request before it waits. A bad request gets its `422` and is not in the list.
  - If an answer in the list is an `Exception`, an `Error`, or an HTTP exception, only that request gets the error. For example, give `HttpStatusException(409)` for one row.
  - If the controller throws an error, all the requests of the batch get the error. Dox reports the error one time. With `retryOneByOne: true`, Dox then runs the controller again for each request alone, thus only the bad request fails. Use this option only when a failed call changes nothing, for example an insert in a transaction. A list with the wrong number of answers is an error for all the requests, and the controller does not run again.
  - Make a new `DoxResponse` for each request. If the list has the same `DoxResponse` object two times, all the requests of the batch get an error.
  - One call of the controller can take a maximum of 5 minutes. After this time, the requests of the batch get `503` with the code `batch_too_long`, and the next batch starts. To change this time, set `maxRun`.
  - A call of the controller runs in the zone of the first request of its batch. A value that a middleware keeps in the zone, for example a transaction, is the value of that request only.
  - A request is not in a batch if its client disconnected, or if its `RequestTimeout` ended while it waited.
  - A maximum of 1000 requests can wait for a batch. More requests get `429` with the code `batch_full`. To change the limit, set `maxWaiting`.
  - The controller can take only the list and `@Inject` classes. It cannot take a `DoxRequest` or a path parameter, because it runs for many requests. It must give a `List`. If the controller or the route is wrong, the server does not start.
  - The `handler` time of `ServerTiming` is the wait for the batch plus the call of the controller.
  - Each isolate makes its own batches and runs one batch of a route at a time.
  - It needs a dox_validation that has `DtoSchema.listOf`.
- New: `resumableStream()` sends server-sent events that continue after a lost connection, for example an AI answer. The client connects again and gets the events after the last event that it received. It gets no event two times, and there is no gap.
  - Return `resumableStream(req, () => events, key: 'answer:$id')` from the controller. The stream gives `ServerSentEvent` objects. Dox gives each event an ID.
  - A browser `EventSource` connects again automatically and sends the `Last-Event-ID` header. A different client must send this header itself.
  - The source of the events continues when the client disconnects. If no client comes back in 5 minutes, Dox cancels the source. Dox also keeps a stream for 5 minutes after its end. To change this time, set `resumeWithin`.
  - Use a different key for each answer or job. A request with the key of a stream that is in memory joins that stream. It does not start a new stream.
  - A key applies to one user only. Dox uses the same rule as `Route.idempotent()`: the ID of `req.auth`, or the login headers of a guest. To identify the user in a different way, set `user`.
  - If the client has all the events of a stream that ended, it gets `204`, and a browser does not connect again. If the stream or the next event is not in memory, the client gets `410`. Then start again with a new key. With the old key, a request without `Last-Event-ID` also gets `410` when the first events are not in memory.
  - Dox keeps the last 1 MB of events for each stream. If a client is slow or away, Dox pauses the source when half of this buffer is not sent. To change the size, set `maxBuffer`.
  - Dox can always continue a stream that is smaller than `maxBuffer`. In a larger stream, a slow client that loses its connection can be too far behind the buffer. It then gets `410`.
  - Each isolate keeps a maximum of 1000 streams. At this limit, Dox removes the stream that ended first and that no client reads. If there is no such stream, a new stream gets `503`. To change the limit, set `maxStreams`.
  - The client can come back to all isolates of the server, also with `CoreFlags.isolateGroups`. The events are in memory. Thus a restart removes them, and a different server does not have them.
- New: `Route.webhook()` adds a `POST` route for the webhooks of a different service, for example a payment service. Dox checks the signature of the body before your handler runs. It also drops an event that came before. The handler gets a `WebhookEvent` with the ID, the bytes of the body, the JSON, and the headers.
  - `HmacWebhookVerifier` checks HMAC-SHA256 signatures in hex or base64. You can set more than one secret, thus you can change a secret and not lose events. For a different type of signature, write a class that implements `WebhookVerifier`.
  - If the sender signs the time of the request, set `timestampHeader` or `timestampPrefix`. Dox then refuses a request with a time difference of more than 5 minutes. To change this limit, set `tolerance`.
  - A bad signature, an old signature, or no signature gives `401`. The answer does not tell the cause.
  - Set `eventIdHeader` or `eventId` to give the ID of the event. If the same event comes again in 24 hours, the sender gets `200` and the handler does not run. To change this time, set `ttl`.
  - If the handler throws an error, or if its answer is not a 2xx, Dox does not keep the ID. When the sender sends the event again, the handler runs again.
  - If the handler continues to run when the same event comes again, the sender gets `409`. If the server stops during the handler, the ID becomes free after 1 minute. If your handler can run for more than 1 minute, increase `claimTtl`.
  - A body of more than 5 MB gives `413`. To change this limit, set `maxBodySize`. `AppConfig.maxBodySize` also applies.
  - `CsrfMiddleware` does not run for the route. All other global middleware runs.
  - With a `memory` cache store and more than one isolate, the server does not start. Use a `file` store, or a Redis store for more than one server. The server also does not start if `HmacWebhookVerifier` has no secret.
- New: `Route.idempotent()` and the `Idempotent` middleware stop a second order or a second payment when a client sends a request again. A second request with the same `Idempotency-Key` header does not run the controller. It gets the stored status, headers, and body of the first request, and the header `Idempotent-Replayed: true`.
  - After `Route.resource()`, `.idempotent()` applies to all the routes of the resource.
  - The default cache store keeps the answer for 24 hours. To change this time, set `ttl`. A `RequestTimeout` does not release the key while the controller runs.
  - When the first request is not complete, the second request gets `409`. If the server stops during the first request, the key becomes free after 1 minute. If your controller can run for more than 1 minute, increase `claimTtl`.
  - When the key is the same but the request is different, the client gets `422`. This includes a different user, thus a user cannot get the answer of a different user.
  - For a request with a login, the ID of `req.auth` identifies the user. The client can then send a new token or a new cookie with the same key. If your app identifies the user in a different way, set `user`.
  - If a user has a login but `req.auth` gives no ID, the client gets `500` and the controller does not run. Set `user` to correct this.
  - For a request with no login, Dox compares the `Authorization`, `Cookie`, and `X-Api-Key` headers. To compare more headers, add their names to `headers`.
  - Dox does not store an error that the controller throws, a 5xx answer, a stream, or a file. The client can then use the key again.
  - If the cache store refuses the answer, for example because it is too large, a second request gets `409` until the end of `ttl`. If the cache store does not operate, the key becomes free after `claimTtl`.
  - If a route has `Idempotent` two times, the server does not start.
  - With a `memory` cache store and more than one isolate, the server does not start. Use a `file` store, or a Redis store for more than one server.
- New: `Route.singleFlight()` and the `SingleFlight` middleware merge identical `GET` requests that arrive at the same time. The first request runs the controller. The other requests wait and get a copy of its answer. Use it for a slow answer that many clients ask for when a cache entry ends.
  - Dox does not keep the answer. After the run ends, the next request runs the controller again. Each isolate merges only its own requests.
  - Two requests are identical when the method, the path, the query, the `Host` header, and the user are the same. Also, the two clients must want JSON, or the two must want a page.
  - A user cannot get the answer of a different user. Dox compares the ID of `req.auth` and the `Authorization`, `Cookie`, and `X-Api-Key` headers. Thus two tokens of one user do not share an answer. If you set `user`, Dox compares only the text from `user`, but for a guest it compares the three headers.
  - If the answer is the same for all users, set `sameForEveryone: true`. Use this only for public data.
  - If the answer changes with a different request header, for example `Accept-Language`, add its name to `headers`. If the answer has a `Vary` header, Dox shares it only with requests that have the same values for those headers. Do not use `.singleFlight()` for an answer that contains session data or a CSRF token.
  - When the controller throws an error or gives a 5xx answer, the requests that wait get the same answer.
  - Dox does not merge Inertia requests or requests with a body.
  - A stream, a file, or an answer that sets a cookie is not shared. The requests that wait then run the controller.
  - All these requests get the same object from `getContent()`. If a middleware changes the answer, it must set a new value with `content(...)`.
  - A maximum of 1000 requests can wait for one run, for a maximum of 30 seconds. After these limits, a request runs the controller. To change the limits, set `maxWaiting` and `maxWait`.
  - If a route is not a `GET` route, or has `SingleFlight` two times, the server does not start.
- New: `Route.lane()` and the `PriorityLane` middleware limit how many requests of a route run at the same time. The other requests wait in a queue. Use it for slow, limited work, for example a call to a model or a GPU.
  - `max` is the limit for each isolate. For a limit of the full server, divide the number by the number of isolates.
  - To share one limit between routes, give the routes the same `name` and the same limits. After `Route.resource()`, all the routes of the resource share the lane.
  - A client can send the header `X-Max-Wait-Ms`. It is the longest time in milliseconds that the client waits for its start. If the header is not a whole number, the client gets `400`.
  - If the expected wait is longer than this time, the client gets `429` immediately. Dox calculates the expected wait from the queue and the average time of the recent runs. If the time ends in the queue, the client also gets `429`. In the two cases, the controller does not run.
  - Each `429` has a `Retry-After` header. The error code is `lane_wait_too_long` or `lane_full`.
  - If there is no header, the time is `defaultWait`. The maximum is `maxWait`, and its default is 1 minute. The time does not stop a request that runs. Use `.timeout()` for that.
  - Set `priority` to a function that gives a number for each request. A higher number goes first. If two numbers are the same, the first request goes first.
  - A request gets 1 more priority for each 10 seconds in the queue. Thus a request with a low priority does not wait for ever. To change this time, set `aging`.
  - A maximum of 1000 requests can wait. The next request gets `429` immediately. To change the limit, set `maxWaiting`.
  - If a client closes its connection in the queue, the controller does not run for it. The default server always sees this. The native server sees only the reset of an HTTP/2 stream, and the `dart:io` server does not see it. On these servers, the controller can run for a client that closed its connection.
  - The next request starts when the controller ends, also after an error. For a stream, it starts when the stream ends or when the client leaves.
  - If the controller gives a `resumableStream()`, set `resumable: true`. The lane then limits the sources of the streams, also after the clients disconnect. The slot of a source becomes free when the source ends, when Dox cancels it, or after `maxRun`.
  - After `maxRun`, a source continues without a slot, and more than `max` sources can run. Set `maxRun` to a longer time than the longest source plus `resumeWithin`.
  - In such a lane, a client that comes back does not wait and gets no `429` from the lane. This also applies to a second client that reads the same stream. Only a request that starts a source waits.
  - Two requests with the same new key can wait in different isolates. The second request then reads the stream when its turn or its deadline comes. A second source does not start.
  - In such a lane, the controller runs immediately for each request. Thus put the slow work in the source. The lane does not limit an answer that is not a `resumableStream()`.
  - In such a lane, a request that gets `429` did run the controller. Dox does not undo the work before `resumableStream()`, for example a new row in the database.
  - On a route with `resumable: true`, `.singleFlight()` has no effect. This also applies to JSON answers.
  - A source keeps its slot while its client is away. To make the slot free sooner, set a shorter `resumeWithin`.
  - Without `resumable: true`, a `resumableStream()` in a lane throws an error, and the source does not start.
  - After a `.timeout()`, the controller continues to run. Thus the next request starts when that controller ends. If a run is longer than 5 minutes, the next request starts and Dox does not stop the run. To change this time, set `maxRun`.
  - Call `.lane()` after `.singleFlight()` or `.idempotent()`.
  - With `.singleFlight()`, each request keeps its own `X-Max-Wait-Ms` until the run starts. The `maxWait` of `.singleFlight()` starts when the request leaves the queue.
  - Requests that `.singleFlight()` merges use the highest `priority` of these requests.
  - With `.idempotent()` or `Route.webhook()`, the `claimTtl` starts again when the request leaves the queue and runs. If a second request took the key during the wait, the first request gets `409` and does not run.
  - If a route has two lanes, or if one name has different limits, the server does not start.
  - If a `RequestTimeout` comes after the lane, the server does not start. Put it before the lane, or use `.timeout()`.
- Fixed: after the `ETag` middleware, `getContent()` of a JSON answer gave an internal object. Now it gives the value that the controller returned. To change the answer, use `content(...)`. Dox does not send a change that you make inside this value.

## 3.3.3

- Security: some paths could go around a middleware that protects routes with `*` in `req.pathIs()`, for example `req.pathIs('admin/*')`. If your app has such a middleware, update `dox_core`. Thanks to Ugur Celik (@ucsurf) for the report.
  - A path with an encoded line break, for example `/admin/%0a`, did not match `admin/*`, but a route such as `/admin/{name}` accepted it. Now `*` also matches a line break, in `req.pathIs()` and in `req.routeIs()`.
  - A path with a bad `%` code, for example `/admin/%ff`, did not match a pattern, but a fallback of a group or a mount accepted it. Now `req.pathIs()` also matches such a path.

## 3.3.2

- Fixed: the OpenAPI docs can read the method names that dartc 0.9.3 prints. Without this, the routes have no OpenAPI docs there.
- Fixed: a route with a handler such as `(UserController c) => c.show` gave `500` with dartc 0.9.3, because dartc prints the type of a function in a different form. Dox now reads the two forms.

## 3.3.1

- Fixed: a part of a `multipart/form-data` body with a disposition type that is not `form-data`, for example `Content-Disposition: attachment; name="file"; filename="a"`, was read as a field or a file. Now the client gets `400`. The letter case of `form-data` has no effect.

## 3.3.0

- Changed: the warning for more isolates than the Dart VM runs at the same time does not tell you to set `DART_VM_OPTIONS`. It tells you to turn on `CoreFlags(isolateGroups: true)` and to run the bundle of `dox build` on Linux.
- Changed: when your code reads a body that is not valid JSON or not a valid form, the client gets `400`. The message is `The body is not valid JSON` or `The form body is not valid`, as with a `@Dto`. Before, `req.all()`, `req.input()` and `req.body` gave no values from such a body, and the route continued.
  - JSON with only white space, or with only a BOM, is not valid. A form is not valid when it has an incorrect `%` code, or a character that is not encoded, for example `é`.
  - An empty body, and a route that does not read the body, do not change.
  - To answer such a body yourself, catch the `BadRequestException` of `req.all()`. `req.requestBody.kind` and `req.requestBody.text` give no error.
  - In `renderErrorsWith` and in `ExceptionHandler.render`, such a body gives no values and no error. `req.all()` then has only the query values.
- Changed: with `MethodOverride`, a `POST` with a form that is not valid gets `400`, because Dox cannot find its `_method`.
- Changed: for a body that is not valid, `LogMiddleware` writes only the query values. It does not give the `400`.
- Changed: a `@Dto` and `req.all()` agree on a form with a bad value that has no name, for example `a=1&=%zz`. The two give `400`.
- Fixed: a small JSON body with thousands of lists or objects in each other gave `500`. Now a JSON body can have 512 levels, and a deeper body gets `400`. To change the limit, set `AppConfig.maxJsonDepth`. `JSON.parse` has no such limit.
- Faster: `req.body` for a JSON body of 1 MB to 16 MB. In a test with lists of rows of 1.5 MB to 10 MB, it used 35% to 65% of the time. It also used less memory for these rows, but it can use more for a list of very short texts or empty lists. The result does not change. A body of more than 16 MB, or with more than 64 levels, does not get faster.
- Faster: a small JSON body that starts with a BOM.
- Faster: whole numbers of 19 digits in a JSON body, for example the IDs of Discord. In a test with a body of 2 KB with such IDs, a `@Dto` used approximately one tenth of the time, and `req.body` one quarter.
- Faster: numbers in `JSON.parse` and in a JSON body that is not a DTO (`req.body`, `req.input()`). In a test with lists of numbers, IDs of 19 digits and numbers with 8 or 16 decimals used approximately 40% less time. Timestamps used 20% to 30% less time. Numbers of 1 to 7 digits used approximately 25% less time, and numbers with an exponent 20% less. A list with only numbers of one digit used the same time. A list of usual rows with an ID, a time, a name, a price and a bool used approximately 15% less time. Bodies with mostly text used the same time or up to 8% less. The result does not change.
- Fixed: a JSON body with a number that is too large for a `double`, for example `1e309`, gave `500` when the app sent the value back. Now the client gets `400`, and the log gets a warning with the path. If the body has such a number, an `Infinity` that your code made also gives `400`, not `500`. The warning shows you this case.
- Fixed: `AppConfig.strict` gave a warning for the first request after a start, also when the handler did no work. Now, with `dart run` and `dox serve`, the first call of each route has a limit of 1 second. A compiled app does not change.
- Fixed: the OpenAPI document could give a path parameter the type of a different parameter. A controller argument now finds its parameter in the document as it does in the server.
- New: `AppRoutes.statics` has the folders of `Route.staticFiles`. `dox route:list` and `dox describe` use it.
- Changed: `dox_http_server`, the server in Dart, is now the default server. You do not have to change your code or your deployment. To go back to the native server (`dox_http_native`), set the environment variable `DOX_SERVER=native`. A server in `startServer(server:)` always has priority.
- If the `pubspec.yaml` of your app contains `dox_http_server: ^0.0.x`, remove that line or change it to `^0.1.0`. If you do not, `dart pub upgrade` keeps the older version of `dox_core`.
- Changed: with the new default server, on Windows, the app uses all its isolates. With the native server, it uses one.
- Changed: `AppConfig.minBodyRate` and `tlsHandshakesPerTick` now have an effect by default, because the native server ignores them. A client that sends a request body at an average of less than 240 bytes in each second gets `408`. The check starts after the first 10 seconds. To stop the check, set `minBodyRate: 0`.
- Changed: `AppConfig.fileThreads` has an effect only with `DOX_SERVER=native`.
- Changed: the new default server refuses more incorrect requests with `400`, before your code runs. These are an HTTP/1.1 request with no `Host` header, a `Host` with incorrect characters, a path with `\`, and a `CONNECT` request. If your health check does not send a `Host` header, add one.
- Changed: the new default server closes a connection when the client does not read its answer for the time in `idleTimeout` (30 seconds by default). To let a client stop a download for a longer time, increase `idleTimeout`.
- Changed: when the request bodies in memory use more than 256 MB in one isolate, the new default server gives `503` to the next request with a body.
- Changed: a route that casts `req.response` to `NativeResponse`, or uses `NativeWebSocket.upgrade`, needs `DOX_SERVER=native`. For a WebSocket, use `Route.websocket` or `upgradeWebSocket`, which operate on each server.
- If your build computer has no access to GitHub and your app uses `AppConfig.tls`, set `lib_path` for `dox_io` too. Refer to the README of `dox_io`.
- New: a typed API client for Flutter, Dart and TypeScript. `dox client:generate ../app/lib/api.dart` writes one file with a function for each route, for example `api.posts.show(1)`. The requests and the answers have types. In your code, use `Dox().writeClient(ClientLanguage.dart, path)`. The command needs the `dox` CLI 3.3.0 or later.
- New: `Dox().writeOpenApi()` has a `registry` argument. Dox uses it when the config of the app has no registry.
- Fixed: when a provider gave an error in `writeOpenApi()`, a second call wrote a document with no routes.
- Changed: the OpenAPI document shows the content of a file answer as binary data.
- New: `req.requestBody.isUnselectedFile(part)` tells if a part of a multipart body is a file input with no file (`filename=""`). Before, you could not tell such a part from an empty text field. The value of the part does not change. It is a text, and usually it is empty.
- New: `BuiltInServer.doxHttpServer`.
- New: with a dox CLI later than 3.2.5, `dox serve` shows a saved change with no restart of the server. The new code starts next to the old code, on the same port. Then the old code completes its open requests and stops. Windows continues to use a restart.
  - A request that comes during the change waits, and the new code answers it. It waits for a maximum of 5 seconds, then the old code answers it. A WebSocket and a gRPC call do not wait. In the new code, `req.ip()` of such a request is `127.0.0.1`. Production does not change.
- Changed: with `dox serve`, an app that does not set its number of isolates uses one isolate. To use more, set `totalIsolate` in `AppConfig`. In the starter app, set `APP_TOTAL_ISOLATE`. Production does not change.
- Fixed: with `dox_http_server`, `req.ip()` gave `unknown` when the first call came after the connection closed, for example in `terminate`.
- Fixed: a multipart request waited for ever when the end mark of the body came immediately after the headers of a part. It now gets `400`.
- Fixed: a multipart request waited for ever when the end mark had a space or a tab before the last `--` and more text came after it. Dox now reads this mark as the end of the body.
- Fixed: when `Dox().stop()` ran while the server still started, a port could open after the stop. Clients of this port could get no answer. Now `startServer()` ends after such a stop, and no port stays open. With `dox serve`, this occurred when you saved a file during a start.
- Fixed: when a server isolate ended with an error, and the app called `Dox().stop()` and `startServer()` in the next second, an extra isolate started. The next stop did not close its port.
- Fixed: a second `startServer()` in the same process added the providers of the config again. Each provider then started two times.
- New dependency: `dox_http_server`.
- Faster: Dox reads a JSON request body into a `@Dto` in less time. In a test with a list of 50 DTOs (7.7 KB), a server handled approximately two times the requests. The gain is largest when the keys are in the order of the DTO fields. One space after `:` and `,` does not make it slower. To get this, update dox_builder and run `dart run build_runner build` again. The code from an older dox_builder continues to work.
- Faster: the JSON encoder. In a test with a list of 50 DTOs, it used approximately 40% less time. The output does not change. You do not have to run build_runner for this.
- Faster: `JSON.stringify` uses the Dox encoder. In a test, it used approximately one third of the time for plain text, and 40% less time for text with many non-ASCII characters. The output does not change. With `CoreFlags.sdkJsonEncoder`, it uses the encoder of the Dart SDK.
- Faster: Dox makes the UTF-8 bytes of a text response in less time. In a test, plain text of 1 KB used approximately one fifth of the time, and Chinese or Japanese text used half the time. The output does not change.
- Faster: Dox reads the text of a urlencoded form, of a multipart field and of `JSON.stringify` in less time. In a test, text of 1 KB used one half to one fifth of the time. Text of less than 32 bytes uses the decoder of the Dart SDK, as before. The text and the errors do not change.
- Faster: a urlencoded form. Dox reads the bytes of the form in one pass. In a test with a form of 1 KB, a server handled approximately 2.5 times the requests. The result does not change. A form of more than 1 MB, or with an error, uses the same code as before.
- Faster: a small multipart form that is in memory already. In a test with one text field, a server handled approximately 5 times the requests and used less memory. The result does not change. A larger body, and a body with an unusual form, uses the same code as before.
- Faster: long text that is not ASCII. The new package `dox_convert` has a native library with vector functions. In a test with text of 1,000 characters, Russian text used approximately one quarter of the time for the encode and one third for the decode. Japanese text and text with accents used one half or less. ASCII text of 1 KB or more used approximately 40% less time for the decode. Text of less than 64 characters (encode) or 256 bytes (decode) does not change. The output and the errors do not change.
- Faster: the encode of text of 512 characters or more that is ASCII or has only a few accents, with all servers. In a test with ASCII text of 5,000 characters, it used approximately 15% less time. The output does not change.
- Changed: each isolate also keeps one native buffer for these texts and one for urlencoded forms. A text that needs a buffer of more than 1 MB uses the code of the Dart SDK. The data of the last text stays in memory until the next text replaces it.
- Faster: `JSON.parse` of UTF-8 bytes, a JSON request body that is not a DTO (`req.body`, `req.input()`), and a `Map` or `dynamic` field of a `@Dto`. Objects with the same keys in the same order, like the rows of a list, get the largest gain. In a test with a list of 50 objects, it used less than half the time. The result does not change: each object is a usual Dart `Map`. An object with only one key, which is different each time, can take a few nanoseconds more. `JSON.parse` of more than 1 MB of bytes does not change.
- Faster: the JSON of a `Map` and of a list, for example rows from a database. In a test, a list of 50 maps used approximately one third less time, and one small map used 40% less time. The output and the errors do not change.
- Changed: each isolate keeps the names of the keys from JSON objects, and their order, for the next objects. It keeps no values. The limit is 4,096 keys for `JSON.parse` and 4,096 keys for the output, with 64 characters or less in each key.
- Faster: numbers with many digits, like `0.30000000000000004`, and numbers with an exponent, in `JSON.parse` of bytes and in a `@Dto` body. In a test with a list of 1000 long numbers, `JSON.parse` used less than half the time. The result does not change.
- Changed: each isolate keeps one native buffer for the JSON body and one for the JSON output, and uses them again. Dox does not keep a body buffer of more than 1 MB. The data of the last body stays in memory until the next body replaces it.
- New: more methods in `JsonBodyReader` and `JsonKeys` for the generated code. Do not use them in an app.
- New dependencies: `ffi` and `dox_convert`. The JSON and UTF-8 code is now in `dox_convert`. The API of `dox_core` does not change.
- Changed: `JSON.parse` of a `String` uses the Dox decoder. The values and the errors do not change.
- Fixed: a stop of the server kept some temporary files of uploads on the disk. Now the stop deletes them, also the files of a handler that did not end.
- New: when the server starts, it deletes `dox-upload-*.tmp` files that are more than 24 hours old. A process that was killed can leave these files. The start waits until this is complete.

## 3.2.20

- Faster: Dox reads a JSON request body directly into a `@Dto`, with no map. In a test with a list of 50 DTOs (7.7 KB), this used approximately one third of the time. The checks, the error messages and the rules for unknown fields do not change. To get this, update dox_builder and run `dart run build_runner build` again. The code from an older dox_builder continues to work.
- If a body is not correct, Dox reads it again as a map to make the error. Thus a `422` or a `400` answer for a DTO uses more time than before: 1.5 microseconds more for a small body.
- Changed: Dox parses a JSON body at the first read of `req.body`, `req.input()` or `req.requestBody`, not before the middleware. If no code reads the body, Dox does not parse it. If a middleware reads `req.body`, the DTO uses that map, and it gets the changes of the middleware.
- New: `JsonBodyReader`, `JsonObjectReader` and `JsonKeys`, the classes that the generated code uses. Do not use them in an app.

## 3.2.19

- Faster: the JSON of a `@Dto` in a response, of a `@Serialize()` class and of a `@Serialize()` serializer. In a test with a list of 50 DTOs, the encoder used approximately half the time. The output does not change. To get the full gain, update dox_builder and run `dart run build_runner build` again. The code from an older dox_builder continues to work.
- New: `JsonBlockWriter`, the interface that the generated code uses. Do not use it in an app.

## 3.2.18

- New: `Logger.addContext(provider)` adds the fields of a function to each log line, for example the trace ID of the request. The function runs in the zone of the code that logs. In JSON output, the fields go at the top level, after the standard fields and before the fields of `data`. In pretty output, a `trace_id` field shows as its first 8 characters after the tag. If the function gives null or throws an error, the line does not change. `Logger.removeContext(provider)` stops it. With no function, the cost is one check of an empty list.

## 3.2.17

- New: `DoxRequest.around`, a function that wraps the handling of each request with a route: it gets the request and a function that runs the middleware and the controller and sends the answer. When that function completes, `req.httpRequest.response.statusCode` is the final status. A wrapper that only calls the function keeps a sync request sync. Null by default: then the cost is one null check.

## 3.2.16

- New: `Dox().onServerStarted(callback)` runs a function when the web server listens, after the "Server started at ..." line. The function gets the address of that line. It runs one time, in the isolate that starts the server. A package can use it to show its own address, for example a dashboard. With no function, the cost is one check of an empty list.
- New: `ExceptionHandler.listen(listener)` runs a function for each error that is reported: through `report()` or `reportFor()` (also when a package calls them), and each error that Dox reports while it serves requests (not a 4xx): errors of a controller or a middleware, a streamed body, a `terminate` step, `AfterResponse` work and uncaught async errors. It runs before `report()`. For an error of a controller, a middleware, a health check or `AfterResponse` work, it runs in the zone of the request. An error of a streamed body, a `terminate` step or an uncaught async error comes outside the zone of the request. Each error is told once. With no listener, the cost is one check of an empty list.
- New: `Logger.listen(listener)` runs a function for each line that `Logger.log()` gets, also when the logger is off. With no listener, the cost is one check of an empty list.

## 3.2.15

- New: `AppConfig.maxFormFields` (default 1000). It is the maximum number of fields in a urlencoded body, and the maximum number of parts in a multipart body. A body with more gets `413`, and Dox closes the connection. A body of many very small fields is slow to read: a urlencoded body of 100,000 fields (0.9 MB) used 16 ms of one core, and a multipart body of 50,000 parts stopped the server (HttpArena attacks `hashdos` and `multipart-flood`). To read larger forms, set a higher value.

- Behavior change: `GET /users/new` now runs the `/users/new` handler even if `/users/{id}` was added first. For the same method and host, `/users/{id}` with a matching `where` rule wins over `/users/{name}`, and `/users/{name}` wins over `/users/{rest*}`. Registration order breaks ties. Before, the route that was added first ran. If `/users/new` was added after `/users/{id}`, it did not run before and it runs now. It has only its own middleware, not the middleware of `/users/{id}`. Make sure that such a route has the middleware it needs.
- Faster: Dox looks up parameter routes by path segment. A request for `/api/posts/42` skips sibling routes such as `/api/users/{id}` that share only the `/api` prefix.

## 3.2.14

- Changed: the default `AppConfig.minBodyRateGrace` is now 10 seconds (before: 5 seconds). A slow client, for example a phone on a bad network, gets more time to start its upload before the `minBodyRate` check. A body that is too slow still gets `408`, but after 10 seconds. To keep the old value, set `minBodyRateGrace: Duration(seconds: 5)`.

## 3.2.13

- Fix: `req.ip()` behind a trusted proxy reads all `X-Forwarded-For` lines. A proxy like HAProxy adds its hop as a new line. dox_http_native 3.2.12 and dox_http_server 0.0.2 give the first line of a repeated header for `value()`, so `req.ip()` could give the value that the client sent.
- New: `Route.rememberPaths()` keeps the paths that matched a param route, with their param values. The same path again finds its route with no scan of the routes. Use it only for a route with few different paths, for example `/{service}/{method}` of gRPC. Do not use it for ids in the path. Dox keeps a maximum of 1024 paths of up to 256 characters for each method. A route without it works as before.
- Faster: Dox keeps the state of a request in one slot on the request (`ServerAdapter.stateOf`), not in three `Expando` lookups. dox_http_server gives a field on its request. The other servers use one `Expando`.
- Faster: Dox finds the kind of the request body (JSON, urlencoded, form data) once for each `Content-Type` and keeps it. Before, Dox made lower case strings of the type on each request. A type that is two kinds (for example `application/json-form-data`) is now only the first kind: JSON, then urlencoded, then form data.
- Faster: `req.integer()` reads a value of 1 to 15 digits with no call to `num.tryParse`. Other values (with a sign, a point or spaces) give the same result as before.
- Faster: `req.input()` and the other input helpers do one map lookup for a key that has a value, not two.

## 3.2.12

- New: `AppConfig.minBodyRate` (default 240 bytes a second) and `AppConfig.minBodyRateGrace` (default 5 seconds). When the grace time is over, a request body that came slower on average gets `408`. Thus a client cannot hold a connection with one byte each few seconds. Set `minBodyRate` to 0 to stop the check. `DoxHttpServer.binder` (dox_http_server) only: the native server ignores it.
- New: `Dox().startServer(server:)` lets the app run on a different HTTP server. Give a `ServerAdapter` (from `package:dox_annotation/server.dart`, exported by dox_core). Dox opens each port with it, with the settings of `AppConfig`. With no `server`, Dox uses the native server, as before.
- New: to use dox_http_server, add it to the `pubspec.yaml` of the app, then use `startServer(server: DoxHttpServer.binder)`. dox_core does not depend on dox_http_server.
- New: `BuiltInServer.nativeHttpServer` is the adapter of the native server, the default.
- New: `BuiltInServer.ioHttpServer` runs the `dart:io` `HttpServer` of the Dart SDK. There is no package to add. It uses `AppConfig.tls`, `compress` and `idleTimeout`. Dox checks `maxBodySize` and `maxMultipartSize` when it reads a body. `dart:io` has no HTTP/2, so `http2` stops the start. `reloadCertificate()` throws, because a running `dart:io` server keeps its certificate.
- New: `CustomServer(binder)` runs any server with the `dart:io` `HttpServer` API. The binder is a function `Future<HttpServer> Function(int port, Object? address)`. Dox calls it in each server isolate, for the main port and for each other port. Dox treats the server as plain HTTP. A WebSocket on it has no `maxMessageSize`.
- New: `ServerAdapter.grpcStream()` and `ServerAdapter.trailers()`. The native server gives both. dox_grpc gets its call from `grpcStream()`, so gRPC also runs on dox_http_server. dox_socketio upgrades its WebSocket with `DoxServer.adapter`, so Socket.IO also runs on each server.
- New: with a `CustomServer`, `AppConfig.tls`, `AppConfig.http2` and the `tls` and `http2` of `AppConfig.ports` stop the start with an `ArgumentError`. Set TLS and HTTP/2 on the server in the binder.
- Fixed: on a plain `dart:io` server, a stop now waits for the open requests. Before, `dart:io` closed them at once.
- Fixed: on a plain `dart:io` server, a file from a controller that Dox cannot read now gives a 500. Before, the client got no answer.
- New: `AppConfig.tlsHandshakesPerTick` (default 8) is the maximum number of costly TLS handshake steps (a signature or a decrypt with the certificate key) in one turn of the event loop of each isolate. A usual TLS 1.3 handshake has one costly step, and a handshake with a HelloRetryRequest or TLS 1.2 has two. The other handshakes wait for the next turns. `DoxHttpServer.parkedHandshakes` counts the handshake steps that waited. Thus a wave of new TLS clients does not stop the clients that are already connected. On the HttpArena `json-tls` test (4096 new connections, 2 server cores), the p99 latency goes from approximately 800 ms to approximately 60 ms. A lower value gives a shorter wait to the connected clients, and the new clients connect more slowly. The server does not start with a value less than 1. `DoxHttpServer.binder` (dox_http_server) only: the native server ignores it.

## 3.2.11

- Security: Dox now starts the native server with `streamBodies: true`. Thus a request body of more than 1 MiB streams, and the route runs before the server reads the body. Before, the server kept the full body in memory before routing (up to `maxMultipartSize` for a multipart body to any path). Dox reads a streamed JSON or urlencoded body with `NativeRequest.readBody`, which puts the parts into one buffer of native memory. Thus a big body makes no big list on the Dart heap. Dox reads a streamed multipart body from the stream. `NativeRequest.body` is empty for such a body. Now a JSON, urlencoded or multipart body of any size gives the same input as before. `maxBodySize` and `maxMultipartSize` give 413 as before. This needs dox_http_native 3.2.10 (the new floor).
- Security: a multipart body now keeps a maximum of `maxBodySize` in memory. This limit applies to all the text fields and small files of the body together. Before, a multipart body to any route could keep up to `maxMultipartSize` in memory before the middleware ran. Now a file that goes over the limit goes to a temp file, and text fields that go over the limit get 413.
- Fixed: a request body that stops part way (the client went away, or the native server already answered 413 or 408) now gives a 400 `BadRequestException`. Before, it was an `HttpException`, which the exception handler reported as an app error.
- Docs: the nginx example in Deployment no longer sets `proxy_request_buffering off` and `client_max_body_size 100m` on `location /`. It keeps a small limit on `/` and a big limit only on an upload location.

## 3.2.10

- Faster: a route with a `.` in a text part (for example the gRPC route `/pkg.Service/{method}`) now finds its params with no regex. A `.` in a route is a regex mark: it matches one character, but not a line end. The new match obeys the same rule, and a URL that it does not match goes to the regex. Thus the routes match the same URLs as before.

## 3.2.9

- Security: on Windows, `Route.staticFiles` refuses a path segment with `~` or `:`. Before, `/ENV~1` (the 8.3 short name of `.env`) could send a dot file of the folder, and `a:b` could read an alternate data stream. Other systems do not change.
- Faster, less memory: a file response (`Route.staticFiles`, and a `File` that a controller returns) is read and sent by the native server. No file byte goes through Dart. The server reads a part of the file only when the connection can take it. On the HttpArena static test (20 files, 256 HTTP/2 connections with 32 requests each, 2 server cores), the peak memory goes from approximately 1.5 GiB to 128 MiB. `Range`, `ETag`, `304` and the bytes of a response with a file do not change. A file of a controller that is there but can not be read still gives a 500 and a report. A file of a controller in a folder that the app can not open now also gives a 500 (before: 404). The native server opens each file one time, with `NativeFile.open`, and sends that open file with `NativeResponse.addOpened`. The open gives the size and the change time, so Dart does no stat call. A file of a maximum of 64 KiB is read with the open, also for HEAD and conditional requests. A file that the OS does not have in memory is opened and read by the file pool of the native server. Thus a slow disk does not stop the other requests. This needs `NativeFile` and `addOpened`, which come in the next dox_http_native release.
- Faster: on the dart:io server, `Route.staticFiles` asks the disk with direct calls (`statSync`), not with the async calls of dart:io. An async call goes to another thread and back, and three of them were most of the time of a small file.
- New: `AppConfig.fileThreads` (1 to 64, default 4) is the maximum number of threads that read the files of one static folder from the disk. All files of controllers are one more folder. All isolates share these threads. The server does not start with a value out of this range. Native server only.
- New: `Route.staticFiles(prefix, folder, precompressed: true)` sends a file that your build already compressed. For a request for `app.js`, Dox looks for `app.js.br` (brotli) and `app.js.gz` (gzip) in the same folder. If the client accepts one of these codings in `Accept-Encoding`, Dox sends that file with `Content-Encoding`. The coding with the higher `q` wins, and brotli wins when the two are equal. Each file of the folder gets `Vary: Accept-Encoding`. The `ETag` and `Last-Modified` come from the file that is sent. `304` and `Range` work on that file. The default is false, so a folder that does not set it works as before.

## 3.2.8

- New: `AppConfig(ports: [PortConfig(8443, http2: true, tls: TlsOptions(...))])` adds ports that have their own `http2` and `tls`. One process can now serve plain HTTP and HTTPS at the same time, for example HTTPS for the public and a plain port for a health check. Each isolate listens on these ports, with the same routes. `AppConfig.http2` and `AppConfig.tls` are not used for these ports. The limits (`maxConnections`, `idleTimeout` and the others) are those of the app. The default is no such ports, so an app that does not set it works as before. A port that is in the list two times, or that is also `serverPort` or one of `additionalPorts`, stops the start with an `ArgumentError`, before an isolate starts. The test client does not listen on these ports.
- Changed: `req.scheme()` and `req.isSecure()` now come from the port of the request. A request on a port with `tls` is `https`, and a request on a plain port is `http`. A trusted proxy with `X-Forwarded-Proto` wins, as before. For an app with no `ports`, the result is the same as before.
- Changed: `Dox().server.reloadCertificate()` also reads the certificate files of each port of `AppConfig.ports` that has `tls`. It checks all the files first, so a bad file changes no port. If a file changes between the check and the reload, the reload can stop before the last port. Then call it again. It throws a `StateError` only if no port has `tls`. The start also checks these files before the isolates start, and a bad file throws a `TlsException`.

## 3.2.7

- New: `AppConfig(additionalPorts: [8082])` makes each isolate also listen on these ports, with the same routes and the same settings. One process serves all of the ports, so an app that needs two ports does not need a second process. With `http2: true`, each port takes HTTP/1.1 and HTTP/2. `PORT` in the env changes `serverPort` only. The test client does not listen on these ports. The default is no additional ports, so an app that does not set it works as before. If an additional port is in use, the start fails and the ports that were opened close again. `maxConnections` is a limit for each port: an isolate holds up to `maxConnections` connections on each of its ports.
- Less memory, faster: a request makes fewer objects. The common path of the router and the handler makes no closure context. A route with no params gives the same match record each time. `req.input()`, `req.integer()` and the other input reads make no record for a key that is in the input as it is, and make no empty body map for a request with no body. On the native server, the query of a plain target is read with no `Uri`. The input values, the query and the answers do not change. On the HttpArena tests (2 server cores), Dart allocates 1,024 bytes for each pipelined request (before: 1,297) and 3,916 bytes for each baseline request (before: 4,404). The pipelined test also needs the new dox_http_native release.
- Changed: `DoxRequest.uri` is now a getter and a setter, not a `late` field. A read or a write works as before.
- Faster: the router reads the path of a request with no `Uri`. Before, each request made a `Uri` for its path, and the router read the path up to three times. On the HttpArena pipelined test (2 server cores), Dox does approximately 4% to 5% more requests a second. The path, the route and the 404 message do not change. This needs `NativeRequest.path`, which comes in the next dox_http_native release.
- Faster: `DoxRequest.uri` is made on first use, not for each request. The `uri` parameter of the `DoxRequest` constructor is now optional. If you give it, the request uses it, as before.
- Faster: a `String` body is sent before the checks for the other body types. The route path check reads the code units directly and does not use `String.contains`.
- New: fast JSON for `@Serialize()` classes. Run `dart run build_runner build` with the new dox_builder and set `AppConfig(container: registerContainer)`. A `@Serialize()` serializer writes its JSON with no map. A plain `@Serialize()` class can be returned from a controller. The JSON is the same with and without `CoreFlags.sdkJsonEncoder`. On the HttpArena item data (1 and 50 items), a `@Serialize()` serializer takes 0.22 µs and 5.9 µs, a plain `@Serialize()` class takes 0.19 µs and 6.3 µs, and a `@Dto` takes 0.19 µs and 6.2 µs. On the same data and machine, `JSON.stringify` of Bun takes 0.17 µs and 11.4 µs (with the UTF-8 bytes).
- New: `IocContainer.jsonWriter()` and `IocContainer.jsonWriterOf()` keep the JSON writers of `@Serialize()` classes. `Serializer.listOf()`, `Serializer.hasItem()` and `Serializer.itemOf()` give the data of a serializer to the generated code.
- Faster: a `Serializer` makes no list for one item. The JSON of `toJson()` does not change.
- Faster: the JSON encoder keeps the writer that it found for each class (a DTO, a `@Serialize()` class, or none, like for `DateTime`), so each class costs one look-up.
- New: `DoxResponse.contentBytes(bytes)` sets a body of UTF-8 text that is already encoded. Dox sends the bytes as they are, with no second encode. It gets the same content type as a `String` body. `getContent()` gives the text. It decodes the bytes the first time that you call it. `content()` replaces the bytes. dox_view uses this for `view()`.
- New: `DoxResponse.getContentBytes()` gives the body as UTF-8 bytes. For a `contentBytes()` body, it gives those bytes. For a `String` body, it encodes the text. For all other bodies, it gives null.
- New: `ETag.ofUtf8(bytes)` gives the same tag as `ETag.of` of the text in the bytes, with no decode. The `ETag` middleware uses it for a `contentBytes()` body, so a page has the same tag as before. Exception: a page with a lone surrogate (half of a UTF-16 pair) gets a new tag one time, because its bytes have U+FFFD at that position. The bytes of the page do not change.
- Fix: a query with an escape that is not UTF-8 (for example `?a=%ff`) gave a 500. Now `req.query` and a `@Dto` that reads the query give a 400. `ValidateSignature` gives a 403, because Dox never signs a URL like this.
- Faster: the JSON encoder inlines `string()`, `integer()` and `run()` into the generated code, and three writers do not check bounds. Each of these three makes room for all its bytes first, in the same method. On the HttpArena data, a `@Dto` list encodes in 2.8 µs, not 3.4 µs. On the same data and machine, `JSON.stringify` of Bun takes 3.3 µs.
- Faster: the JSON encoder writes a whole number two digits at a time, and it writes a `JsonRun` 8 bytes at a time. With the new dox_builder, the code of a `@Dto` and of a `@Serialize()` class uses it, and a `@Dto` in a response is 2.2 times faster to encode. Run `dart run build_runner build` to get the new code.
- Faster: a query with no `%`, `+` or `[` (for example `?page=2&sort=name`) is split with no decoding. The map is the same as `Uri.queryParameters`. `input()`, `integer()` and the other readers of one key look in the body, then in the query, and make no merged map. The body still wins over the query. On the HttpArena json-h2c test (2 cores), this gives 3% more requests a second.
- Fix: a cookie that the native server refuses (for example a line break in its domain) made the request get no answer. The first answer failed because of the cookie, and the plain 500 that Dox then sends kept the cookie and failed the same way. The plain 500 now also removes the cookies, so the client gets the 500.
- New: `CoreFlags.sdkJsonEncoder` (off by default). Dox then encodes JSON with `JsonUtf8Encoder` of the Dart SDK, as it did before it had its own encoder. The JSON is the same, but it is slower. Turn it on only if you think that the Dox encoder gives a wrong response. A class that only has `writeJson()` then also needs a `toJson()`. `CoreFlags.all()` does not turn it on.
- New: `AppConfig(compressLevel:)`, the gzip level of `compress`, from 1 (fast) to 12 (small). The default is 1. With dox_http_native, gzip now uses libdeflate: for a 6.7 kB JSON body, it goes from 35.7 µs to 13.5 µs, and the body is 1,421 bytes, not 1,271 bytes. Set `compressLevel: 6` to get about the same size as before. The server does not start with a level that is not 1 to 12.
- New: a controller can return a `@Dto` object or a list of them. Dox writes the fields as JSON, with the keys that the DTO reads (`product_name` for `productName`). A `DateTime` becomes ISO 8601 text, an enum becomes its name, and a `Maybe` field with no value is left out. The DTO must be in `AppConfig(dtos: dtos)`. `JSON.bytes()` and `JSON.stringify()` take a DTO too. Before, a DTO in a response was an error unless the class had a `toJson()`. A DTO class with its own `toJson()` keeps it. Run `dart run build_runner build` with the new dox_builder: the schema of each DTO gets a `writeObject()` that writes the fields directly into the bytes of the response, with no `Map` in between.
- New: `JsonWritable` and `JsonWriter` (from dox_annotation). A class that implements `JsonWritable` writes its own JSON in `writeJson(JsonWriter writer)`, directly into the bytes of the response. Dox calls `writeJson()`, and not `toJson()`, for a response and for `JSON.bytes()`. `JSON.stringify()` still calls `toJson()`.
- Faster: a model in a JSON response makes no `Map`. With the new dox_builder and dox_orm, a model gets a `writeJson()` that writes its columns, relations and computed values directly into the bytes of the response. A date is written with no `String` in between. For a list of 40 rows with two dates each (6.3 kB), the encode time goes from 44 µs to 8 µs. With no dates, it goes from 14 µs to 7 µs. The JSON does not change. Run `dart run build_runner build` to get the new code.
- Faster: Dox encodes a JSON response with its own encoder, not with `JsonUtf8Encoder` of the Dart SDK. For a list of 40 rows (6.7 kB), the encode time goes from 41 µs to 16.5 µs. For a list of 10 long texts (6.9 kB), it goes from 31 µs to 6 µs. For a small body, it is 2.5 to 3 times faster. Measured on 2 server cores, a route that returns 40 items does 42% more requests a second, and 37% more with gzip. The bytes of the response do not change. `JSON.bytes` uses the same encoder. A JSON response of the native server also does not copy the encoded bytes before the server takes them. Until the server copied them, every other JSON encode (for example in the `toString()` of a cookie) writes into a new buffer, so it can not change them. With this change, the same route does 4% to 6% more requests a second (3% with gzip), and each response makes less garbage. One error detail changes: if a map has a key that is not a `String` and also a value that is not JSON, the error can name the value and not the map.

## 3.2.6

- New: `CoreFlags.isolateGroups` (off by default) starts each server isolate in its own isolate group, so each one has its own heap and its own garbage collector. A GC pause in one isolate no longer stops the others. Each isolate runs `main()` again, so `main()` must be safe to run more than once (the migrations of `Migrator` are), the app key must be the same in each run (set it in `.env`), and the app reads its settings from the environment, not from the command line. It needs a `dart build cli` bundle (Linux), a `<executable>.aot` file from `dart compile aot-snapshot`, or `dart run`. When none is found, Dox logs one warning and runs as before. `Dox().compute` has one pool in each isolate. The warning about the 8 isolate limit of the VM is not shown in this mode. `CoreFlags.all()` does not turn it on.
- New: `Dox().isPrimary` is true in the first isolate and false in the isolates it starts. `Dox().isolateId` is right from the first line of `main()` in an isolate group.
- Fix: a multipart body (`multipart/form-data`) that is not valid made the request wait with no answer. The server then also did not stop on shutdown. Three kinds of body did this: a part header that is not valid (a space in the header name, a line with no `:`, bytes that are not UTF-8), text on the line of the first boundary, and a body with no parts and bytes after the end mark (`--boundary--`). Now the first two get a 400, and the third is an empty body. The fuzz tests found this.
- Fix: a multipart part with a `Content-Disposition` that is not valid (a param with no name or no value, a quote that does not end, text after the params) gave a 500. A multipart body that stops in the part headers gave a 500 too. Now they get a 400, and the `ExceptionHandler` does not report them.
- New: `AppConfig.tls` (off by default) serves HTTPS with no proxy. Give it a `TlsOptions` with the certificate file and the key file (PEM). The port then accepts only TLS 1.2 and TLS 1.3. With `http2: true`, the client selects HTTP/2 or HTTP/1.1 in the handshake (ALPN), so browsers and gRPC clients use HTTP/2 with no proxy. `dox_core` exports `TlsOptions`. This needs `dox_http_native` 3.2.6 or later.
- New: `Dox().server.reloadCertificate()` reads the certificate and key files again, without a restart. One call is sufficient for all isolates. If a file is bad, it throws a `TlsException` and the server keeps the old certificate.
- New: `DoxTestClient.start` speaks HTTPS when the config has `tls`. The client accepts only the certificate of the config, so a self-signed test certificate works.
- New: with `AppConfig.tls`, `req.scheme()` is `https` and `req.isSecure()` is true. Thus cookies with no `secure` value (also the session cookie) get `Secure`, `SecurityHeaders` sends HSTS, and `req.fullUrl()` starts with `https://`. The start log shows `https://`. Without `tls`, nothing changes.
- Fix: a bracket key with an index that is not plain digits lost its value. `k[01]=z`, `k[+1]=z`, `k[0x10]=z` and `k[%201]=z` gave `{k: [null]}` in `req.body`, `req.query` and a DTO, and `k[01]=a&k[1]=b` gave `{k: [b, b]}`. Now only plain digits like `3` are a list index. Any other key is a map key and keeps its value: `k[01]=z` gives `{k: {01: z}}`. A key like `k[+5000]` was refused with 422 as an index past the limit. Now it is a map key too. The fuzz tests found this.
- New: a warning at the start when the app has more isolates than the Dart VM runs at the same time. The VM runs 8 by default, so a server with more than 8 CPU cores used only about 8 of them. The warning gives the `DART_VM_OPTIONS` value that lets every isolate run. It also names `CoreFlags.isolateGroups`, which has no such limit. See the Deployment page.

## 3.2.5

- Fix: a route part can have text and params together, like `/v{id}/{name}`, `/v{id}` and `/{a}-{b}`. Before, `/v{id}/{name}` gave the value of `id` for `req.param['name']`, `/v{id}` matched only the text `/v{id}`, and `/{a}-{b}` was one param with the name `a}-{b`. Now each param has its own name and value. This changes the match of two rare routes: `/v{id}` now matches `/v5`, and `/{a}-{b}` matches `/x-y` but not `/x`. `Route.url` also fills the params of such a route.
- Needs `dox_http_native` 3.2.3 or later. It has lower tail latency when the server has idle CPU cores.
- Faster: a route with params like `/users/{id}` is matched without a regex, when each part of its path is plain text or one whole param. The match goes from 142 ns to 16 ns. Measured on 2 server cores, `GET /user/{id}` does 2% to 4% more requests a second. Routes with `{id?}`, `{path*}` or `Route.where` use the regex, as before. The matched routes and the param values do not change.

## 3.2.4

- New: `IAuthMiddleware` is an interface for a middleware that logs a user in. `asOptional()` gives a copy that lets guests through with `req.auth` null. A package like GraphQL can use it to read the user without needing the auth package.
- New: `AppConfig.http2` (off by default) lets the same port also speak HTTP/2 over plain TCP (h2c), and `AppConfig.maxConcurrentStreams` (default 250) sets the open requests of one connection. HTTP/1.1 keeps working on the port. Add `req.protocolVersion` (`1.0`, `1.1` or `2.0`). This needs a dox_http_native with HTTP/2.
- Fix: a `:` in a route path, like `/books:search`, is a literal char in Dox. The OpenAPI docs read it as a param and showed `/books{search}`. Now the path is shown as it is: `/books:search`.
- New: `req.takeOverResponse()` says that the handler sends the response itself. Then Dox sends nothing more for the request: not the returned value, not a change of a `next` middleware (like `ETag`), not the `responseHandler`, and not an error answer. Errors are still reported. If the handler starts its response and then throws, Dox ends the response, so the client does not wait for ever.
- New: `Route.fallback(controller, when: check)`. With `when`, the fallback is tried for any method and answers only when the check gives true. Without it, a fallback is GET and HEAD only, as before.
- New: `.withoutMiddleware<T>()` on a route takes out every middleware of type `T` (or a subtype), also global, router and group middleware, and in the OpenAPI docs too. For example, a long stream can skip a global `RequestTimeout`.
- New: `.renderErrorsWith(renderer)` on a route sends its errors (also the errors of its middleware and a body that fails to read) to the renderer, not to `ExceptionHandler.render`. The error is still reported. A null result gives the normal answer.
- New: `showErrors()` is public. It is true when `APP_ENV` is `development` or `local`, the rule Dox uses to send error text.
- Change: the OpenAPI spec no longer lists the middleware class names of a route (`x-dox-middleware`). The names were internal details. Security and error answers still come from the middleware, as before.

## 3.2.3

- Fix: the default `totalIsolate` was `Platform.numberOfProcessors`. In a Linux container with `--cpuset-cpus` or a CPU quota (`--cpus`, Kubernetes limits), Dart still reports all CPUs of the host. Dox then started too many isolates, and the OS paused them, so some requests waited longer. Now the default is `Processors.available`. It uses the CPUs the container allows (cpuset and CPU quota, cgroup v1 and v2). Outside Linux it is still `Platform.numberOfProcessors`.
- Fix: with `OpenApiConfig.include` or `exclude`, the docs still listed every schema of the registry, also the ones used only by hidden routes. Now they list only the schemas that the shown routes use, and the schemas used inside those. With no `include` and no `exclude`, all schemas are listed as before.

## 3.2.2

- Fix: the temp files of big uploads were deleted when `response.done` completed. A newer native server completes `done` also when the client leaves, so a slow handler (an S3 upload, image work) could lose its file while it read it. Now the files are deleted when the request is handled (after the middleware and the controller, also on an error) and the response is done. A request with no big upload pays nothing.
- Fix: when a handler had already sent the head (a flush or a stream, eg. server-sent events) and then threw, Dox cleared the headers, set status 500 and wrote `Internal Server Error` into the middle of the stream. Now the error is reported and the response just ends. This needs a dox-http-native with `NativeResponse.headSent` (dox-http-native#25).
- Fix: a multipart body that ended with no closing boundary (a cut upload) kept the request open for ever, with its temp file. Now it gives 400 and the temp file is deleted.
- Fix: a sync throw in a handler, or a raw `Route.mount` handler (no `middleware: true`), never marked the handler as ended. `AfterResponse` work then never ran and the upload temp files stayed on disk. Now every path ends the handler.
- Fix: a multipart body with an epilogue after the closing boundary was rejected when the epilogue was longer than about 256 bytes. Any epilogue is fine now.
- Fix: after a `RequestTimeout` the late handler lost its upload temp files. They now stay until it ends (a handler that never ends keeps them for ever). `AfterResponse` work that never ends does the same.
- Fix: `AfterResponse` work could start while the handler still ran, when the client left early. Now it starts after the handler ended and the response is done.

- Perf: every request with no body (most GETs) made a new empty body map. Now the map is made on the first use of `req.body` (or `req.requestBody.map`, `req.all()`, `req.input()`, `req.add()`). A request that never reads its body makes no map. Each request still has its own map, so writes never leak between requests. `DoxRequest(body:)` is now optional.
- Fix: sessions with the `cache` driver on a `memory` store were kept in each isolate on its own. The server runs one isolate per CPU core, so a session saved by one isolate was missing when the next request came to another one. Users were logged out at random. Now these sessions live in the memory store of the main isolate, and the other isolates read and write them there (one message per session read, one per changed session). Expired sessions are removed by the memory store as before. A server with one isolate, the `cookie` driver and the other stores work as before.
- Security: the `RateLimit` counts in the main isolate (no Redis) had no limit on the number of clients. A client with many ips (an IPv6 /64 has 2^64) could grow the memory with no end. Now the counter keeps at most 100,000 clients (`RateLimitCounter.defaultMaxKeys`, about 15 MB). This cap is on by default. When it is full, the counter first drops the expired counts, then the oldest ones. A dropped client starts again at 0. New clients are never turned away, so a flood of fake clients can not lock out real users.
- Security: new opt-in flag `CoreFlags.rateLimitIpv6Prefix` (off by default). With it, the default `RateLimit` key counts an IPv6 client by its /64 prefix, so a client can not get a new count by changing its address inside its /64. Clients in one /64 then share a count. `RateLimit.ipBucket(ip)` gives this key for your own `key` function.
- Perf: `RateLimit` on a Redis store sent its commands one after the other: 2 round trips per request (3 with `sliding`). Now they go out in one write, so it is one round trip. The commands, the counts and the errors are the same. If the count is made before its time limit is set (or setting the limit fails), Dox sets the limit after (it tries twice), so a client is not blocked for ever. Other stores work as before.
- Perf: `AfterResponse` made a list and waited for each response, also when no work was added. Now this happens on the first `AfterResponse.run` of a request. A request that adds no work pays only for its zone. Apps with the queue package have `AfterResponse` on.
- Perf: the `cookie` session driver decrypted the session cookie on every request. Now it decrypts on the first use of `req.session`. The `cache` driver still reads the store before the controller, because the session API is not async.
- Perf: a `String` body was encoded with `utf8.encode`, which first makes a list 3 times the text length, then copies the used part. Now an ASCII text is written straight into a list of the right size (new `utf8Bytes`). A text with other characters still uses `utf8.encode`. The bytes are the same.
- Perf: the `Content-Type` of a request with a body was parsed on every request. Now the parsed type is kept per header text (at most 64 texts, a multipart boundary is not kept), so a repeated type is parsed once. New `HttpBody.contentTypeOf(headers)`.
- Perf: a route with params ran its regex for every url with the same first segment. Now the router first checks the plain text before the first param (new `RouteData.matchPrefix`, eg. `/api/users` for `/api/users/{id}`), and skips the regex when the url does not start with it. A route with regex marks (like `.`) in that text runs the regex as before. The matched routes are the same.
- Perf: `SecurityHeaders` and `RequestId` use lower case header names, so the server makes no lower case copy per header. `RequestId.make()` builds the id with one list, not 9 strings. The id is still 32 hex characters.
- Perf: a worker isolate made one timer per rate limited request for the 5 second timeout to the main isolate. Now one timer checks all waiting requests, and it only runs while a request waits.

- The AI agent skill (dox-core-guide) has a Performance section and `references/performance.md`: the common mistakes that block the isolate, the right code for each, and strict mode.
- New: `Dox().compute(task)` runs heavy CPU work (a PDF, an image, a big JSON file) on a worker isolate and gives the result. The server can answer other requests in the meantime. There is one small pool of workers for the whole process, shared by every server isolate. The workers start on the first task. More tasks than workers wait in line, first come first served. An error of the task is thrown to the caller, with its stack trace. A worker that dies is replaced, and its task fails with a clear error. The pool stops with the server and never keeps a command or a test running. The task runs in another isolate, so it can only use values that can be sent between isolates, not the IoC container or a database pool.
- New: `AppConfig.computeWorkers` sets the number of workers. Default `AppConfig.defaultComputeWorkers` (4).
- Change: `Hash.makeAsync` and `Hash.verifyAsync` run on the worker pool of `Dox().compute`. Before, each call started a new isolate, so 500 logins at once started 500 isolates. The results are the same. They still work without a server.
- New: strict mode for development: `AppConfig(strict: StrictConfig(enabled: true))`. Off by default, and then it costs one bool check per request. When on, it writes a `[strict]` warning to stderr when a route blocks the isolate longer than `StrictConfig.blockLimit` (default 50 ms, once per route), when the event loop was blocked that long after an `await` (at most once in 10 seconds), and when `Hash.make`, `Hash.verify` or `Hash.check` runs in the web server (once per place in the code). Each warning says what to use instead.
- Memory: each response called `close()` and did not use its Future. On the native server that Future and its microtask kept the request and its batch of bytes alive a bit longer, so under load the heap grew. Now Dox calls `NativeResponse.end()`, which makes no Future. A `dart:io` response still calls `close()`. Needs the next dox_http_native.
- Perf: CORS read the `Origin` header on every request, even with the default config that sets no CORS value. With the content type read, that was a second header lookup, and the native server then parsed all headers. Now `Origin` is read only when `origin` is a list, and a config with no values returns at once. The headers sent stay the same.
- Memory: `DoxResponse` made a map, a set and a list for every response, also when nothing was set. Now they are made on first use. `headers` still gives a map you can change.
- New: every pretty log line starts with a dim tag that says where it comes from, like `[request] GET /users => {...}`. Request lines get `[request]`. Server start, stop and startup warnings get `[server]`. Error reports get `[error]`. Your own lines get `[app]`. Pass your own tag as the third argument: `Logger.info('done', null, 'billing')`. `Logger.log`, `info`, `warn`, `success` and `danger` all take it. In JSON mode the tag is the `source` field, added at the end of the line. When the data map has its own `source` key, that value is kept and the tag is not added. An empty tag counts as no tag.
- Change: the plain warnings on stderr use the same tags. `dox: warning:` and `[dox]` are now `[server]` (isolate, server, WebSocket and CORS warnings) or `[request]` (a middleware returned null).
- Perf: a JSON response made a new 8 KB buffer, even for a small body. This made small JSON bodies about 2x slower to encode. The buffer is 1 KB now. Big bodies are about the same speed.

## 3.2.1

- Fix: `Env.get` read as the first env read of the app saw only the shell, because nothing had loaded `.env` yet. Now every env read (`Env.get`, `Env.appEnv`, `Env().env`) loads `.env` once when it is not loaded. After that it is a plain map read, also when there is no `.env` file. Setting `Env().env` in a test counts as loaded, so the file is not put on top. When the `.env` file can not be read (like bad UTF-8), every read throws again; it never looks like an empty file.
- New: `AppConfig.isDevelopment`. It is true when the env `APP_ENV` is `development` (not `local`). Not set means production, so false. It reads the env on each call, so it works before the server starts and in every isolate. Use it for config like a database `debug` flag, in place of a computed getter in the env class: every env getter is an env key.
- New: `Env.appEnv` gives `APP_ENV` in lower case. It loads `.env` first when nothing did yet, so it gives the same answer when it is the first env read. `Dox().checkAppKey()`, `HealthCheck`, `OpenApiConfig.isEnabled` and the null middleware warning use it now. `showErrors()` keeps its own read, so its per-request cache stays the same.
- Security: an env error printed the bad value, like `DB_PORT must be an int, not "..."`. A value may be a secret, and the error goes to the startup log and to CI output. Now `EnvException` and the `Env.get` cast error name only the key and the expected type.
- Security: more public sample keys are refused by the `APP_KEY` check at startup: the keys from the docs, the dox_core test fixture and the sample app. They get the same rule as the old sample keys: an error outside development, local, test and testing, and a warning in those. If your `APP_KEY` is one of them, run `dox key:generate`.
- Fix: in `.env`, an unquoted value that starts with `#` was read as empty. So `DB_PASSWORD=#Secret1` used the default. Now `KEY=#fff` keeps `#fff`, as the docs say. `KEY= #x` and `KEY=a #x` are still comments.
- Fix: `Env.get` read a value with only spaces as text, so `Env.get<int>('MAIL_PORT', 587)` threw for `MAIL_PORT="  "`. Now only spaces counts as empty and gives the default, the same as `EnvReader`.
- Fix: `EnvReader.list` of only commas (`,`) gave an empty list. Now it counts as missing, so the default is used.
- Fix: a `Duration` too big for an int (`99999999999999999999s`) threw a `FormatException` right away, and a big one (`9223372036854775807d`) gave a wrong value. Now both are bad values, listed by `check()` with the others.

## 3.2.0

- New: `Dox().isWebServer`. It is true only in the web server process (`startServer()` and its isolates). It is false in `bin/queue.dart`, the scheduler and tests. A provider can use it to skip work that only a web server needs, like a startup warning.
- New: after `setup()` of every provider (and the routes), the app runs `boot()` of every provider (see `DoxProvider.boot()` of dox_annotation).
- Changed: `Command`, `MigrationFile` and `DoxProvider` now live in dox_annotation. `package:dox_core/command.dart` and `package:dox_core/dox_core.dart` still export them. dox_core needs the dox_builder release that finds providers from dox_annotation, so upgrade dox_builder together with dox_core.
- New: `RateLimit(sliding: true)` uses a sliding window. A client can no longer send 2 x `max` requests around the edge of a window. The count is the count of this window plus a part of the count of the window before. That part gets smaller as the window goes on. `Retry-After` is the time until one more request fits. Off by default: the fixed window works as before.
- New: `CoreFlags.envExpand`. `.env` values can use `${OTHER}`, unquoted or in `"..."` (not in `'...'`). It reads a real environment variable first, then a key above it (`.env.testing` also sees the keys of `.env`). An unknown name stays as it is. In a `"..."` value, `\n`, `\t`, `\"`, `\\` and `\$` become a new line, a tab, `"`, `\` and `$`. Off by default: values are read as before. The `.env` file is read before `AppConfig` exists, so also set `Env.flags = flags` at the top of `main()`. The server isolates read `.env` the same way as the main isolate. `Dox().initialize` warns when the flag is on in `AppConfig` but `.env` was read without it.
- New: `export KEY=value` lines in `.env` are read like `KEY=value`.
- New: `AppConfig(htmlErrors: true)` sends a small HTML error page to a request that does not want JSON (see `DoxRequest.expectsJson`). Off by default, so errors stay JSON. In `development` or `local` the page also shows the error text and the stack trace. JSON clients, validation errors and answers from `ExceptionHandler.render` do not change. `AppConfig(errorPage: ...)` replaces the page; `defaultErrorPage` is the default.
- New: `DoxRequest.expectsJsonFor(headers)` is `expectsJson()` for the headers of a raw `HttpRequest`.
- New: `Route.resource(..., parameter: 'photo')` names the param of one item `{photo}` instead of `{id}`, so `Route.bind` and model binding work on resource routes. The default is still `{id}`.
- New: `route()` and `Route.url()` put a param that is not in the path into the query string. Before, it threw an `ArgumentError`. When `params` and `query` have the same key, `query` wins.
- New: `route(..., absolute: true)` and `Route.url(..., absolute: true)` give the full url, with `APP_URL` (or `baseUrl:`) in front, like `Route.signedUrl`.
- New: a cache store with `'encrypt': true` encrypts its values with the `APP_KEY` (`Crypt`). Old keys in `previousKeys` can still read old entries. No setup is needed: `CryptCacheEncrypter` is the default. Set `CacheConfig(encrypter: ...)` to use your own. `CacheEncrypter` is exported from dox_core. `CryptCacheEncrypter.encrypt` throws a `StateError` when `APP_KEY` is empty.
- New: `Dox().addGlobalMiddleware(middleware)`. A provider calls it in `setup()` to add global middleware. They run on every route (and on mounts), before the app's `globalMiddleware`. The same middleware added twice runs once. `Dox().allGlobalMiddleware` gives the full list.
- Ships an AI agent skill (dox-core-guide). Install it in your app with `dart run skills@ get`.
- New: `Dox().loadRoutes()` registers the routes of the app routers and gives them as `AppRoutes` (routes, fallbacks and mounts), without a server and without providers. When OpenAPI is on, the docs routes (`/docs`, `/openapi.json`, `/openapi.yaml`) are in it too. It is safe to call more than once: the route list is empty before and after the call, so a later `startServer()` starts clean. `dox route:list` uses it.
- New: `RouteData.isWebSocket` is true for a route added with `Route.websocket`.
- Fix: `Route.group`, `Route.domain`, `Route.middleware`, `Route.enabledCors` and `Route.disabledCors` restore the prefix, name prefix, domain, middleware and CORS setting also when the callback throws. Before, the next routes got the wrong path, name or middleware.
- New: `CoreFlags`, opt-in behaviors that work like Laravel, as `AppConfig(flags: ...)`. All are off by default, so nothing changes until you turn one on. `CoreFlags.all()` turns on every flag. `Dox().flags` gives the flags of the current isolate.
- New: `CoreFlags.laravelErrors` sends a `422` as `{"message": "...", "errors": {"field": ["..."]}}`. The OpenAPI `ValidationError` schema follows it.
- New: `CoreFlags.onlyPresent` makes `req.only([...])` leave out keys that are not in the input.
- New: `CoreFlags.cookieDefaults` sends `Path=/` and `SameSite=Lax` for a `DoxCookie` with no `path` or `sameSite`.
- New: `CoreFlags.hasKeyOnly` makes `req.has('x')` only check that the key is there, like `req.exists('x')`.
- New: `CoreFlags.htmlStrings` sends a string from a controller as `text/html`. A content type set by the app wins.
- New: `res.header(k, v, replace: true)` replaces a value that a middleware put on the response. `CoreFlags.replaceHeaders` makes it the default. `Vary` and `Set-Cookie` still get one more value with the flag.
- New: `session.regenerate(keepToken: true)` keeps the CSRF token, so forms open in other tabs keep working. The default is still a new token. Do not use it at login: a token from before the login would stay valid.
- New: `CoreFlags.decryptServerError` makes a `DecryptException` a reported `500`.
- New: `CoreFlags.cacheCopies` makes `Cache().store('x')`, `.tag()` and `.tags()` give a new `Cache`.
- New: `dox_core` exports `CacheFlags` and `LockTimeoutException` of `dox_cache`. `Cache.withAppPrefix` keeps the `flags` of the `CacheConfig`.
- Fix: `HealthCheck.cache('name')` uses the result of `Cache().store('name')`, so it checks the named store with `CoreFlags.cacheCopies` too.
- Change: `DecryptException.toString()` gives `DecryptException: The encrypted value is not valid`, so a log line says what failed.
- BREAKING: the JSON line of `Logger` uses the standard names of log services (Datadog). `level` is now `status` (lower case). `name` is now `logger.name` (left out when empty). A `Map` in the data goes to the top level, other data goes under `payload`. The standard fields can not be replaced by a data key. Pretty mode is the same.
- BREAKING: the JSON line of `LogMiddleware` has new field names. `level` is now `status`. `source_ip` is now `network.client.ip`. `request_id` is now `http.request_id`. New: `http.method` and `http.url`. `payload.request` and `payload.headers` stay. The `filter` gets the new map. It can not change `timestamp` or `logger`. A `logger` key in the data is always ignored.
- Change: `LogMiddleware` now writes through `Logger`. It follows `LoggerConfig` (`enabled`, `level`, `prettyPrint`). With `prettyPrint` it prints the colored text line. `enabled` is now optional: not set follows the logger, `false` turns only the request logs off.
- Change: `Logger` collects lines and writes them in one write every 20 ms (or 64 KB), not one `print()` per line. A `warn`, `warning`, `danger` or `error` line is written at once, after the lines before it. The buffer is written when the app stops.
- Fix: pretty `Logger` lines for `debug`, `warning` and `error` have a color. Before, they printed `null` in the color code.
- New: `dox_core` exports the `JSON` helper. `JSON.stringify` gives a String. `JSON.bytes` gives UTF-8 bytes in one pass. `JSON.parse` reads a String or UTF-8 bytes. Use bytes for sockets, files, queues and HTTP client bodies. Do not return `JSON.bytes` from a controller.
- OpenAPI: a route with the `Can` middleware gets a `401` and a `403` answer in the docs. A route with `GuestMiddleware` or `ValidateSignature` gets a `403`. They are found by class name. A `@Response` with the same status wins.
- OpenAPI: the `ValidationError` schema is in the docs whenever a route has the automatic `422` answer, also when it comes from a `req.validateSchema(...)` call.
- New: `ServerTiming` middleware. It adds a `Server-Timing` header with the `handler` and `total` time of the request. It is off unless you add it, because it shows timing to clients. Use it in development or for trusted clients.
- New: `ServerTiming.add(name, duration)` and `ServerTiming.measure(name, fn)` add your own timing to the current request, with no request passed. The same name is summed and counted. Without the middleware they do nothing. The names `total` and `handler` are kept for the built-in times: your own ones are sent as `app_total` and `app_handler`. A `Server-Timing` header that the app sets itself is kept, and the times are added after it.
- New: `AfterResponse.run(work)` runs work after the answer of the current request is sent. Any code can call it, with no request passed. It is off until `AfterResponse.enable()` (for example in the `setup()` of a provider). Errors in the work are reported and never stop the server.
- Fix: `Dox().stop()` closes the `IsolateBus` again after the providers shut down. Before, a provider that used the bus during its shutdown joined it again, and the open port could keep the process alive.
- Docs: `IsolateBus.publish` throws for a value that can not be sent, before any isolate gets it. In the main isolate it throws only when another isolate listens on the bus.

## 3.1.3

- New: `IsolateBus` sends a message from one isolate to all the other isolates of the app, with no Redis. `publish(channel, message)` sends, `on(channel)` gets the messages of one channel, `size` counts the isolates that listen. The main isolate keeps the hub, like the `RateLimit` counts.
- New: `Dox().isolateCount` is the number of isolates that really run, in every isolate. It also counts `Dox().totalIsolate(n)` and the one isolate on Windows.

## 3.1.2

- Uses dox_validation 3.1.2, so `@Describe('...')` can be used on DTO fields.

## 3.1.1

- `Cache().flexible` takes a null `stale`: keep the last good value until a refresh replaces it.
- New: `Hash.sha256(value)` gives the SHA-256 hex of a value, to store API keys and access tokens as a hash (not for passwords).
- New: `ValidationException.issues` keeps every issue of a failed DTO or schema check (path, rule code, message, params). An `ExceptionHandler` can use it for another 422 shape, like `[{field, message, rule}]`.
- New: `RequestBody` and `BodyKind` are exported, so `req.requestBody.kind` can tell invalid JSON (`BodyKind.invalidJson`) from no body, without importing a file of `lib/http`.

## 3.1.0

- Behavior change: without Redis, `RateLimit` counts are now shared by all isolates. Before, each isolate counted alone, so the real limit was `max` times the number of isolates. Now `max` holds for the whole server. An app with more than one isolate gets a lower real limit than before. Raise `max` if you relied on the old number.
- Security: new check of the `Origin` header on a WebSocket upgrade. Use `Route.websocket(allowedOrigins: [...])` for one route, or `AppConfig.webSocketAllowedOrigins` for all of them. It is off by default, so apps do not change. A WebSocket route with no check prints one warning on stderr at start.
- Security fix: `back()` only follows a `Referer` of the same host. A referer of another site goes to the fallback. Before, it was an open redirect.
- Fix: a multipart body with no boundary or no `Content-Disposition` gets 400, not 500.
- Fix: the headers of `abort()` are kept on routes that have a next middleware.
- Fix: a mounted handler that throws now gives 500. Before, the client could hang.
- Fix: a download name with quotes or non-ASCII letters now gets a safe `Content-Disposition`.
- New: one warning on stderr when CORS has origin `*` together with `credentials: true`.
- New: `Crypt.encryptString` / `Crypt.decryptString` (and `Crypt.encrypt` / `Crypt.decrypt` for JSON values) use the `APP_KEY` of the app. Old keys in `previousKeys` still decrypt.
- New: `Hash.check`, the same as `Hash.verify`, with the Laravel name.
- New: `Cache().many(keys)` and `Cache().putMany(values, duration:)` on the facade. The store already had them.
- New: `MethodOverride(header: true)` also reads the `X-HTTP-Method-Override` header on a POST. It is off by default, so apps do not change.
- Fix: `Route().setStatics(Route().statics)` emptied the static folders. It cleared the list before it copied it.
- Fix: after `%` decoding, the `.where` check now lets `.` match a new line. Before, `.where('page', '.*')` did not match `/docs/a%0Ab` any more.
- `req.pathIs(pattern)` cleans each pattern once, not on every call.
- Docs: `Route.view` is the WebDAV `VIEW` method. It does not render a template like Laravel `Route::view`. `Route.where` says the value is checked again after decoding.
- Security fix: `.where` now checks the param again after `%` decoding. Before, it checked only the text as it is in the URL. So `.where('name', '[^/]+')` let `/nos/..%2F..%2Fetc%2Fpasswd` through, and the controller got `../../etc/passwd`. Now a decoded value that does not match the regex makes the route not match, like any other miss (the next route, the fallback or 404). Params with no `%` and routes without `.where` do not change.
- Security fix: `req.pathIs()` now cleans the path like the router does. Before, it only dropped the `/` at the start. So `/admin/` and `/admin//` reached the `/admin` route, but `pathIs('admin')` was false, and a middleware guard on it was skipped. Now `//` counts as one `/`, and a `/` at the end does not matter, in the path and in the pattern. A path that matched before still matches.
- Fix: with more than one isolate, `Route.staticFiles` added before `startServer()` and outside a `Router` worked only in the main isolate. A file like `/app.css` got a 404 at random. Now the static folders go to every isolate, like routes and fallbacks.
- Fix: a route with an optional param, like `/greet/{name?}`, now shows in the OpenAPI docs as both `/greet` and `/greet/{name}`. Before, only `/greet/{name}` was there, because the `?` was removed before `dox_openapi` could see it.
- Fix: `req.session.reflash()` now keeps the flash data when it is the first use of the session in a request. Before, it kept nothing, because the old flash keys were read before the session was loaded.
- Docs: `has` does not read dot keys (only `input`, `filled`, `exists`, `missing`, `boolean` and `integer` do). `Route.redirect` does not fill `{id}` in the target and drops the query string. A GET to a POST-only path gets the fallback if a fallback covers the path, else 405. A fallback added after `startServer()` does not reach the other isolates.
- With `MethodOverride`, a POST to a path with no route for any method gets 404 at once. Before, Dox read the whole body first.
- Fix: with `MethodOverride`, a POST with `_method=PUT` to a path with no PUT route now says "PUT is not allowed" in the 405 message. Before, it said "POST is not allowed".
- The router calls `Route()` once per route lookup, not twice.
- The warning for a middleware that returns `null` reads `APP_ENV` once, not on every such request.
- Fix: `Crypt.decrypt` of a value made with `Crypt.encryptString` (text that is not JSON) gave a 500 error with a `FormatException`. Now it throws `DecryptException`, a 400 error.
- Fix: in the OpenAPI docs, the short path of an optional route, like `/greet` for `/greet/{name?}`, listed a 404 "Not found" answer. It has no param, so no record can be missing. Now only `/greet/{name}` lists the 404.
- Fix: a `Route.fallback` in a group with a param in its prefix, like `{tenant}`, now matches, and `req.param` gives the param. Before, the prefix was compared as plain text, so the fallback never ran.
- Fix: `.where('id', '^[0-9]+$')` now matches. A leading `^` and a trailing `$` are dropped. Before, they ended up inside the route regex, so the route never matched.
- `req.pathIs()` and `req.routeIs()` build the regex of a pattern once, not on every call.
- Fix: `req.pathIs()` gives false for a path with a bare `%` or a bad code like `%zz`. Before, it threw an error and the client got 500.
- `req.boolean()` no longer makes a new set of true words on every call.
- New: `Route.match(methods, path, handler)` adds one route for each method in the list. `Route.any(path, handler)` adds one for GET, POST, PUT, PATCH and DELETE. OPTIONS is left out, so the CORS preflight answer still works.
- New: `Route.redirect(from, to, status:)` and `Route.permanentRedirect(from, to)`. 302 and 301.
- New: `.where(param, regex)` on a route. The route matches only when the param text matches the regex. Else the next route is tried. Routes without it match the same as before.
- New: `Route.fallback(handler)` answers a GET or HEAD request that matches no route and no static file. It runs its middleware, so in a router the global middleware runs too. It follows the group prefix and domain. The built-in 404 and 405 do not change.
- New: in development (`APP_ENV` is `development` or `local`), Dox prints a warning to stderr when a middleware returns `null`. That ends the request with an empty 200, and the controller does not run. Nothing else changes.
- New request helpers on `DoxRequest`:
  - `input(key, defaultValue)` takes a default. A dot key like `user.name` or `items.0.id` reads inside maps and lists. A key that is in the input as it is still wins, so old code works the same.
  - `filled(key)`: the key is there and not empty. `exists(key)`: the key is there, with any value. `missing(key)`: the key is not there. `has` does not change.
  - `except(keys)`, `boolean(key)`, `integer(key, defaultValue)`.
  - `file(key)` and `hasFile(key)` for uploads.
  - `bearerToken()` reads the token of an `Authorization: Bearer` header.
  - `path()`, `fullUrl()`, `pathIs(pattern)` and `routeIs(pattern)`. A `*` in the pattern matches any text. It is `pathIs`, not `is`, because `is` is a Dart keyword.
- Docs: the `abort` example now uses `req.auth?.id()`. `req.auth?.id` does not exist.
- New: `MethodOverride` middleware. Add it to `AppConfig.globalMiddleware`, and a POST request with a `_method` field of `PUT`, `PATCH` or `DELETE` goes to the route of that method. So a plain HTML form can reach `Route.put`, `Route.patch`, `Route.delete` and `Route.resource` routes. `req.method` gives the new method. `CsrfMiddleware` still checks the request. Other `_method` values and other request methods are ignored. It is off when the middleware is not there.
- Fix: `res.header(name, value)` now replaces a header with the same name in any case, like `withHeaders` does. Before, `header('Cache-Control', ..)` after `cache()` sent two `Cache-Control` values.
- Break: removed the unused `middlewareAndControllerHandler` and `getDoxRequest` helpers.
- Fix: `res.withHeaders(map)` now adds the headers to the ones set before it. Before, it dropped them all, also the `Content-Disposition` of a download. A key in the map replaces the header with the same name, in any case (`cache-control` and `Cache-Control` are one header).
- New: `SessionMiddleware().fromCookie(value)` loads a session from its cookie value, with no request. Use it for a Socket.IO login. Give the value as the browser sent it (still encrypted). It runs the same checks as the middleware: a changed cookie, a cookie of another name, a cookie made with another APP_KEY, an expired session or an unknown session id gives an empty session. Changes to it are not saved.
- New: `DoxCookie.decrypt(name, value)` decrypts a cookie value like `req.cookie(name)` does. `req.cookie` now uses it, with no change in what it accepts.
- New: `package:dox_core/command.dart` with the `Command` base class. A package or an app adds its own `dox` commands with it. Name a library with a top-level `commands` list in the `dox: commands:` key of pubspec.yaml, and the `dox` CLI finds it. It is a separate library, so it does not clash with other `Command` classes (like the one of `package:args`).
- New: `MigrationFile` in `package:dox_core/command.dart`. A command writes a migration into `db/migration` with it, with the same file name as `dox make:migration`. It does not write a second migration with the same name.
- Fix: `Route.mount` matches whole path parts only. A mount at `/admin` now gets `/admin`, `/admin/` and `/admin/...`, but no longer `/administrator` or `/admin-login`. Only requests that went to the wrong handler change. A prefix that ends in `/` (like Socket.IO's `/socket.io/`) works as before.
- Fix: `//` counts as one `/` when a path is matched to a mount prefix. So `/admin//secure/x` goes to a mount at `/admin/secure`. The handler still gets the path as it came.
- Behavior change: when two mount prefixes match, the longest one wins. Before, the first one added won. Apps with one mount, or with mounts that do not overlap, do not change.
- New: `Route.mount(prefix, handler, middleware: true)` runs `AppConfig.globalMiddleware` (security headers, CSRF, rate limit) before the raw handler. A middleware that gives a response stops the request. `RequestTimeout` does not run for a mount. When two mount prefixes match, the longest one wins. `terminate` steps run once the answer is sent. The global CORS config does not apply to a mount. The default is still no middleware, so Socket.IO does not change.
- `RequestFile.head` now keeps the first 128 KB of a big upload (on disk), and all bytes of a small upload (in memory, no copy). Before, it kept 32 bytes. A JPEG keeps its image size after the photo metadata, so `@Dimensions` and `v.file().dimensions()` need these bytes.
- New: `Route.staticFiles(prefix, folder, maxAge:)` serves a folder (CSS, JS, images) for GET and HEAD requests that match no route. Routes always win. `..`, dot files and folders get 404. Files get `Last-Modified`, `304`, Range support, the global CORS headers and an optional `Cache-Control`. The prefix follows `Route.group`, the router prefix and `Route.domain`.
- New: `Route.staticFiles` sends a weak `ETag` (from the file size and change time). A matching `If-None-Match` gets `304` with no body. `If-None-Match` wins over `If-Modified-Since`.
- New: `Route.staticFiles` sends files in a `.well-known` folder at the top of the folder (ACME challenges, `security.txt`). Every other dot name, also inside `.well-known`, still gets `404`.
- Fix: a file response with `If-Range` now uses the `Range` only when `If-Range` is the file's `Last-Modified` date or its strong `ETag`. Else it sends the whole file with `200`, so a resumed download does not mix two versions of a file.
- Fix: a `Range`, `If-Modified-Since` or `If-None-Match` header sent on two lines no longer gives `500`.
- Fix: a static file `304` has the file's content type, not `text/plain`.
- New: `AppConfig.idleTimeout`. A keep-alive connection with no new request for this long is closed. Default 30 seconds, as before. Behind a load balancer, set it longer than the balancer's idle timeout (eg. 65 seconds for AWS ALB). Needs dox_http_native 3.0.3.
- New: `AppConfig.maxConnections`. The most connections one isolate holds open at once. Must be 1 or more (0 or less throws an `ArgumentError` when the server starts). When it is full, new clients wait in the OS listen queue until a connection closes. WebSocket connections and connections that are still closing count too. The queue holds up to 1024 clients, and the OS can make it smaller (`somaxconn`; 128 by default on macOS). When the queue is full, new clients wait and then time out. On Linux each new client goes to one isolate (`SO_REUSEPORT`), so it can wait for a full isolate even when others have room. Default no limit, as before. Needs dox_http_native 3.0.3.
- New: `Route.websocket(maxMessageSize:)`. A bigger message closes the socket with 1009. Default 16 MB, as before.

## 3.0.2

- Change: a Redis cache store with no `prefix` gets `<app name>_cache:` from `APP_NAME` (like `my_shop_cache:`), so two apps on one Redis do not share keys or flush each other's cache. Existing Redis cache keys are not found once after the update. Rate limit counters, cache locks and `cache` driver sessions start fresh, so users with a `cache` driver session log in again. Set `'prefix': 'dox_cache:'` on the store to keep the old keys.
- New: the `Cache()` facade has `flexible` and `touch`, and `remember` / `rememberForever` take `decode` and `lock`.
- Perf: the route binder does not load a value again when a middleware already bound it, like `Can(param: 'post')` of dox_auth.
- New: `RequestId` middleware. Each request gets an id in the `X-Request-Id` header and in `req.requestId`. A safe id from the client is kept. `LogMiddleware` lines have `request_id`, and `ExceptionHandler.report` can read `ExceptionHandler.requestId`.
- New: `ETag` middleware. GET and HEAD answers with a body in memory get a weak `ETag`. A matching `If-None-Match` gets `304 Not Modified` with no body.
- New: signed urls. `Route.signedUrl(name, params:, query:, expires:, absolute:, baseUrl:)` adds a `signature` (HMAC-SHA256 with the `dox:signed-url` key) and an optional `expires`. The `ValidateSignature` middleware answers `403` for a bad or expired url. Old keys from `AppConfig.previousKeys` still work.
- New: `RequestTimeout(Duration)` middleware and `Route.get(...).timeout(Duration)`. A slow route answers `503` with the code `request_timeout`. The late result is dropped.
- New: `IDoxTerminableMiddleware`. Its `terminate(req, res)` runs after the answer is sent. An error in it is reported, and never changes the answer. Routes without one do not pay for it.
- Fix: a middleware item with no `handle` step at the start of a route list ended the request with an empty answer. It is now skipped.

## 3.0.1

- Perf: `AESEncryptor` (encrypted cookies, the cookie session, CSRF) now runs AES-GCM in Rust (`AesGcm` of dox_http_native 3.0.2), with the AES instructions of the CPU. One session cookie took about 116 µs to encrypt and 95 µs to decrypt, now about 1.7 µs and 0.9 µs. The output is the same, so cookies made before still open.
- Removed the `pointycastle` dependency. HKDF now uses HMAC-SHA256 of `package:crypto` (from the Dart team). The keys are the same.
- New: a path that has routes, but not for the request method, answers `405 Method Not Allowed` with an `Allow` header (like `Allow: GET, POST, HEAD`). Before, it was `404`.
- New: `abort(code, [message, headers])` and `HttpStatusException(code)` for any status. Common codes get a default `errorCode` and `message`. The `headers` are sent with the answer.
- New: `ForbiddenHttpException` (403) and `MethodNotAllowedHttpException` (405).
- New: bracket keys in form bodies and query strings nest, like in Laravel. `tags[]=a&tags[]=b` gives `req.input('tags') == ['a', 'b']`, and `address[city]=x` gives a map. A repeated key with no brackets still keeps its last value.
- New: `AppConfig(previousKeys: [...])`. Encrypted cookies and cookie sessions made with an old `APP_KEY` can still be read, so a new key does not log out every user. `AESEncryptor.decode` has a new `previousSecrets` option.
- Fix: path params are now URL-decoded. `/users/a%20b` gives `'a b'`, not `'a%20b'`. A URL from `Route.url()` now gives back the same value. A param that is not valid UTF-8 (like `%ff`) gives 404.
- Fix: 5xx HTTP exceptions (like `InternalErrorException` and `QueryException`) are now sent to `ExceptionHandler.report`. Before, every `IHttpException` was skipped, so real server errors never reached the logs or Sentry. 4xx exceptions are still not reported.
- Fix: `req.headers` joins repeated header values with `, `. Before, two `Accept` values became one string with no separator.
- Fix: a `Range` header with a number too big for an int gave 200 with an empty body. A start that is too big now gives 416, and a suffix that is too big gives the whole file.
- Fix: `req.method` is now the request method. A HEAD request on a GET route said `GET`.
- Fix: on a route with no params, a write to `req.param` stayed for the next requests to that route. Each request now has its own map.

## 3.0.0

- The first stable release.

## 3.0.0-rc.1

- Breaking: Dox no longer uses `APP_KEY` as it is. It makes one key per purpose from it with HKDF-SHA256 (RFC 5869): `dox:cookie` for cookies and the cookie session, `dox:encrypt` for `AESEncryptor`, and more. See the new `KeyDerivation` class. Existing encrypted cookies, sessions and tokens become invalid after this version. Users must log in again.
- `AESEncryptor.encode` and `decode` take a `purpose` label. The default is `dox:encrypt`. The secret can now have any length.
- Fix: `Hash.make` and `Hash.makeAsync` with a password over 72 bytes threw the bcrypt error, and its text held the password. So the password could end up in the logs. Dox now throws its own `ArgumentError` with no password in the text.
- New: `Hash.equals(a, b)` compares two secrets in constant time. `CsrfMiddleware` uses it.
- Fix: the `cookie` session driver did not check the save time in the cookie. A copied cookie stayed valid until `APP_KEY` changed. A session older than `lifetime` is now a new empty session.
- Breaking: `req.auth` is now its own field on the request, not a value in the input. Before, a query or body field `dox_authentication_instance` made `req.auth` throw a 500. `AUTH_REQUEST_KEY` is removed. Use `Auth().setUser(req, user)` or set `req.auth`.
- Fix: `APP_ENV=testing` stopped the app on a bad `APP_KEY`. It is now treated like `test`: only a warning.
- `Logger` is now exported from `package:dox_core/dox_core.dart`.
- The HTTP exceptions (`NotFoundHttpException` and the others) take a `dynamic message`, like `IHttpException`. A map message is sent as JSON as it is, like `NotFoundHttpException(message: {'error': 'not_found'})`.
- Security: the server now sends `X-XSS-Protection: 0`, not `1; mode=block`. OWASP says the old browser filter should be off. `SecurityHeaders` has a new `xssProtection` option. A `null` option (or a `null` value in `extra`) now removes the header, also a server default like `X-Frame-Options`.
- Security: `CsrfMiddleware` no longer reads `_token` from the query string. It reads only the body and the `X-CSRF-TOKEN` / `X-XSRF-TOKEN` headers.
- Doc comments: fixed the examples of `Cache.remember`, `Route.domain`, `Route.middleware` and `Route.disabledCors`.

## 3.0.0-alpha.17

- Version bump only, to match the other packages.

## 3.0.0-alpha.16

- Version bump only, to match the other packages.

## 3.0.0-alpha.15

- Change: the startup hook is `DoxProvider`. Write `class X extends DoxProvider`. `setup()` runs once in every isolate at start. `shutdown()` is optional and runs once in every isolate when the app stops. List providers in `AppConfig.providers`, or add them with `Dox().addProvider()` and `Dox().addProviders()`. The container method is `c.provider<T>()`.

## 3.0.0-alpha.14

- Fix: `AUTH_REQUEST_KEY` is now only in `dox_core`, so importing `dox_core` and `dox_auth` together no longer gives an "ambiguous import" error.
- Fix: `response(x).header('Content-Type', 'image/svg+xml')` failed with "More than one value for header content-type". The default `text/plain` stayed next to the new type. Now `header()` replaces the content type, the same as `contentType()`. The name can be in any case.
- Fix: when sending the error answer failed too, the client got no answer and waited until the timeout. Now Dox reports the error and sends a plain 500. When the head is already sent, it closes the response.
- New: `.env.testing`. When the app runs its tests (`dart test`, or a real `APP_ENV=testing`), Dox reads `.env.testing` on top of `.env`. Its keys win over `.env`. A real environment variable still wins over both. It works for `Env.get()` and the typed `AppEnv.load()`. Use it for a test database: `DB_NAME=my_app_test`. New `Env.isTesting`, and `Env().load(testing: true)`.
- New: `DoxTestClient.withSession()` gives a test client that works like a browser. It keeps the cookies of every response, removes deleted or expired ones, and sends the `XSRF-TOKEN` cookie back in `X-XSRF-TOKEN` on `POST`, `PUT`, `PATCH` and `DELETE`. It does not follow redirects. `client.cookies` gives the kept cookies. The normal client does not change.
- Fix: `OpenApiConfig(enabled: null)` now treats an empty `APP_ENV` as `development`, the same default as `appEnv` of the typed env. Before, `/docs` was off when `APP_ENV` was not set (for example in CI). Set `APP_ENV=production` in production.
- Change: an empty `APP_ENV` means production everywhere in Dox: `/docs` is off, the 500 error text is hidden and a bad `APP_KEY` stops the app. Set `APP_ENV=development` in your `.env` and in CI. The `appEnv` default of the typed env in the docs and examples is now `production` too (was `development`).
- New: `@Security` on a middleware class sets the login scheme of its routes in the OpenAPI docs. `OpenApiConfig.securityByMiddleware` still wins over it.
- Change: a middleware class name that ends with `AuthMiddleware` (and has no `@Security`) now gets a `bearerAuth` scheme with no `bearerFormat`. Before, the docs called every such token a JWT.

## 3.0.0-alpha.13

- New: `OpenApiConfig(include: ['/api/*'], exclude: ['/api/internal/*'])` picks which routes go in the OpenAPI docs by path. A `*` at the end matches the rest of the path.

## 3.0.0-alpha.12

- Breaking: `dox_core` no longer depends on `dox_storage` and `dox_socketio`. Add the package you use to your app.
  - Storage: `Storage()`, `StorageConfig` and `StorageDiskFactory` moved to `dox_storage`. `AppConfig.storage` is removed: extend `StorageService` from `dox_storage` (`class AppStorageService extends StorageService { AppStorageService() : super(storageConfig); }`). `Route.files()` is now `Storage.route()`. `Dox().storage` is now `Storage.manager`. `RequestFile.store()` needs `import 'package:dox_storage/dox_storage.dart'`.
  - Socket.IO: `SocketIoConfig` moved to `dox_socketio`. `AppConfig.socketIo` is removed: extend `SocketIoService` from `dox_socketio`. `Dox().socketIo` is now `SocketIoService.server`.
  - `dox_core` no longer exports `Disk`, `DriveManager`, `FileNotFoundException` and `StorageException`. Import them from `dox_storage`.
  - `StreamFile` and `DownloadableFile` stay in `dox_core`.
- Fix: the OpenAPI docs could give a route the docs of another controller with the same method name. The docs now pass the controller class of `(C c) => c.method` and `Route.get<C>` routes to the registry.
- New: `ControllerAction.controller` gives the controller class.

## 3.0.0-alpha.11

- New: middleware that runs after the controller. Implement `IDoxNextMiddleware` (`handle(DoxRequest req, Next next)`), or use a function `(DoxRequest req, Next next)`. `await next()` runs the rest of the middleware and the controller and gives a `DoxResponse`, so the code after it can change the status, headers and cookies. A thrown error comes back as its error response, so the after part still runs. Before-only middleware work as before. A route with no `next` middleware takes the same fast path as before.
- New: `DoxResponse.status` and `DoxResponse.headers` getters.
- New: `redirect(url, status: 302)` and `back(req, fallback: '/')` helpers.
- New: sessions. `SessionMiddleware` gives each request `req.session` with `get`, `put`, `has`, `forget`, `all`, `flush`, `pull`, `flash`, `reflash`, `keep`, `regenerate`, `invalidate` and `token`. `AppConfig(session: SessionConfig(...))` picks the `cookie` driver (all data in a cookie, encrypted with AES-GCM, 4 KB limit) or the `cache` driver (a random id in the cookie, the data in a `dox_cache` store like `redis`). The cookie is `HttpOnly` and `SameSite=Lax` by default. The cookie driver reads the session on first use. The session is saved, and the cookie sent, only when it changed.
- New: `CsrfMiddleware`. `POST`, `PUT`, `PATCH` and `DELETE` requests must send the session token in `_token`, `X-CSRF-TOKEN` or `X-XSRF-TOKEN`, else `419` (`TokenMismatchException`). It sets an `XSRF-TOKEN` cookie that axios and Inertia send back for you. `except:` skips paths like `/api/*`.
- New: a validation error on a request with a session that does not want JSON (a form post, an Inertia request) flashes `errors` and the old input (never password fields), and redirects back. JSON requests still get `422`. Read them with `req.session.errors` and `req.session.old('email')`. `req.session.flashErrors(...)` does the same by hand. New `req.expectsJson()` and `req.hasSession`.
- New: `DoxCookie(sameSite: SameSite.lax)`.
- New: `TestResponse.cookies` and `DoxTestClient.withCookies(...)`, to go on with a session in tests.

## 3.0.0-alpha.10

- Version bump only, to match the other packages.

## 3.0.0-alpha.9

- New: a real IoC container. `IocContainer` (`Dox().ioc`) has `get<T>()`, `has<T>()`, `singleton<T>()`, `factory<T>()`, `instance<T>()`, `override<T>()` and `clearOverrides()`. Each isolate has its own container: a singleton is one instance per isolate, made on first use.
- New: `AppConfig(container: registerContainer)` with the function from `lib/container.g.dart` (made by `dox_builder`). Every isolate runs it. The routers and services it finds are registered for you, so `AppConfig.routers` and `AppConfig.services` can stay empty. The ones you list there still work and come first.
- New: typed routes. `Route.get<UserController>('users', (UserController c) => c.index)` (also post, put, patch, delete and the others). The controller comes from the container, once per isolate, at start. `(UserController c) => c.index` without `<UserController>` works too. `Route.resource('users', UserController)` takes a controller class.
- New: a controller parameter whose type is in the container gets it from the container.
- New: route model binding for `@DoxModel` classes. A controller parameter of type `User` gets the `User` of the `{user}` param (or the next param), found by its primary key. No row answers 404. `Route.bind` still wins.
- Breaking: the old `IocContainer` methods `register`, `registerByName`, `registerSingleton` and `getByName` are removed. Use `factory`, `singleton` and `get`.
- New: named routes. `Route.get('/users/{id}', c).name('users.show')`, then `route('users.show', params: {'id': 5})` gives `/users/5`. `query:` adds a query string. `Route.group(..., name: 'admin.')` puts a prefix in front of the names inside. Resource routes are named `blogs.index` ... `blogs.destroy`; `Route.resource(..., name:)` picks another base name. A name used twice stops the app at start. An unknown name, a missing param or an extra param throws an `ArgumentError`.
- New: route model binding without `dart:mirrors`. `Route.bind<User>('user', (String id) => User().find(id))` runs before the controller of every route with a `{user}` param. The controller gets it as a `User user` parameter, or with `req.bound<User>('user')`. A binder that gives `null` answers 404.
- New: `ExceptionHandler`, the one place that turns an error into a response. Extend it and set `AppConfig(exceptionHandler: ...)`. `report(error, stackTrace)` logs, `render(error, req)` picks the response. The default answers are the same as before. A URL with no route goes through it too.
- Breaking: `AppConfig.errorHandler` and `defaultErrorHandler` are removed. Override `ExceptionHandler.report` instead. It gets the same errors: every error that is not an `IHttpException`, also errors outside a request. A thrown value that is not an `Exception` or `Error` (like a `String`) is now reported too.
- `responseHandler` still works and still runs after `render`.
- New: `RateLimit` middleware. `RateLimit(max: 60, per: Duration(minutes: 1), key: (DoxRequest req) => req.ip())`. One request too many gets `429` with `Retry-After`. Every answer has `X-RateLimit-Limit` and `X-RateLimit-Remaining`. The counts live in Redis when the default cache store is Redis (shared by all isolates and servers), else in memory. Fixed window. New `TooManyRequestsException`.
- New: `SecurityHeaders` middleware. It adds `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `Permissions-Policy` and `Cross-Origin-Opener-Policy`, and `Strict-Transport-Security` on https requests only. Each one can be changed or turned off with `null`. `Content-Security-Policy` is off by default.
- New: `Route.health('/health', checks: {...})`. It answers 200 `{"status": "ok"}`, or 503 when a check throws, returns `false` or times out. `HealthCheck.cache()` checks the cache. The error text is in the answer only in `development` and `local`.
- New: `package:dox_core/testing.dart` with `DoxTestClient`. `DoxTestClient.start(appConfig)` runs the app in the test on a free port. `get`, `post`, `put`, `patch`, `delete`, `send`, `withHeaders` and `withToken`. `TestResponse` has `status`, `body`, `json`, `headers` and `expectStatus`, `expectJson`, `expectBody`, `expectHeader`.
- dox_core now depends on `matcher` (for the `expect` methods of `TestResponse`).

## 3.0.0-alpha.8

- Uses dox_http_native 3.0.0-alpha.8: pipelined requests are about 2.8 times faster (1 core: 172k to 480k req/s). Normal requests are as fast as before.
- Security: every file response (`File`, `Storage().stream()`, `Storage().download()`, `Route.files`) sends `X-Content-Type-Options: nosniff`. Before, a `File` response and a raw download did not.
- New: `Route.files(path, download: true)` sends every file as a download (`Content-Disposition: attachment`). Use it for user uploads. html, svg, xml and javascript files are still always sent as a download in a sandbox.
- Fix: a trusted proxy `X-Forwarded-For` hop with a port (`1.2.3.4:5678`, `[::1]:5678`) is now read without the port. Before, it was not a valid ip, so `req.ip()` could be wrong. A bare IPv6 like `::1` still works.

## 3.0.0-alpha.7

- Breaking: `dox_websocket` is gone. Use `dox_socketio` for realtime. `Dox().websocket` and `Dox().setWebsocket()` are removed.
- Breaking: `Route.websocket(path, handler)` is now a raw WebSocket route. `handler` gets the open `WebSocket` and the `DoxRequest`. Middleware runs first. A request that is not a WebSocket upgrade gets 400.
- `dox_http_native` now lives in its own repo (dartondox/dox-http-native). Dox uses it from pub.dev (`^3.0.0-alpha.7`). Its build hook downloads a ready-built library, so you do not need Rust.
- Perf: faster route matching. A plain route is found with one map lookup, also when a param route was added before it (as long as that param route can not match the same path). Param routes are grouped by their first path segment, so a request only tries the routes that can match. The first matching route still wins.
- Perf: the request handler reads `Host` and `Content-Type` once per request. `Host` is read only when the app has a `Route.domain()` route. `HttpBody.read()` takes an optional `contentType`.
- Perf: on the native server, a JSON or form body is used as it is, with no stream in between. The size limit is still checked.
- Perf: JSON responses are encoded in 8 KB chunks, not 256 bytes.
- Perf: fewer objects per request. `RouteData.params`, `DoxRequest.param` and `DoxRequest.method` are made on first use. `RouteData.domainLower` is made once. CORS header lists are joined once.
- Perf: one Future less per async request (`then(onError:)` instead of `then().onError()`).
- Perf: multipart parsing makes its regexes once, and no longer builds a `Future.any` per chunk.
- Perf: `LogMiddleware` lowercases the `redact` words once, not per key.
- Perf: an error response reads `APP_ENV` and lowercases it only when the value changed.
- Perf: `IocContainer` calls `T.toString()` once per call.
- Breaking: the `dart:io` server is gone. Every app runs on the native server (`dox_http_native`), also an app with WebSocket or Socket.IO routes. `AppConfig.server`, the `ServerBackend` enum and the `DOX_SERVER` env var are removed. `DoxServer.usesNative()` and the `isolateId` option of `DoxServer.listen()` are removed.
- Breaking: when the native library does not load, Dox stops at start with an error. It says why (eg. an ABI mismatch) and how to fix it (install Rust so the build hook can build it, or rebuild your `lib_path` library). Before, Dox logged a warning and used `dart:io`.
- On a graceful stop (SIGTERM, `Dox().stop()`), open WebSockets get close code 1001.
- Perf: `AESEncryptor` keeps the key bytes of the last secret and writes the output into one buffer. Decode reads the nonce and text without copies. The output format is the same.
- New: `Hash.makeAsync()` and `Hash.verifyAsync()`. They run bcrypt in another isolate, so a request does not block the server.
- New: `Hash.rounds` (default 10) sets the bcrypt cost. `Hash.make()` also takes `rounds:`.
- Security: the app does not start when `APP_KEY` is empty, not exactly 32 characters, or one of the old public sample keys from `.env.example`. With such a key anyone can sign tokens and cookies. In `APP_ENV` `development`, `local` or `test` Dox only logs a warning. A longer key (eg. 48 or 64 characters) is refused too, because AES needs a key of 16, 24 or 32 bytes and every encrypted cookie failed with it. Before, only an empty key in `production` stopped the app. Run `dox key:generate` for a new key.
- Security: a multipart part header with many backslashes (`name="\\\\...`) no longer blocks a server isolate for hours (ReDoS in the quoted string regex).
- Security: a `StreamFile` response (`Storage().stream()`, `Route.files()`) with an html, xml, svg or javascript type is sent with `Content-Disposition: attachment` and `Content-Security-Policy: sandbox`. Every `StreamFile` gets `X-Content-Type-Options: nosniff`. Before, an uploaded `x.html` or `x.svg` was shown inline, and its script ran on the app origin (stored XSS).
- Security: a `Route.domain()` route only matches when the `Host` header matches. Before, a request with no `Host` matched every domain route. A `Host` with a port (`admin.app.com:8080`) now matches `Route.domain('admin.app.com')`.
- Security: an encrypted cookie is bound to its name (AES-GCM associated data). A value made for `locale` gives `null` when it is sent as `user_id`. `AESEncryptor.encode()`/`decode()` take a new `associatedData` option. Encrypted cookies made by older versions no longer decrypt, so `req.cookie()` gives `null` for them once. Users may need to log in again.
- Security: `DoxCookie` is `HttpOnly` by default. `secure` is `null` by default, which sets `Secure` when the request came over https (`req.scheme()`, see `trustedProxies`). Set `httpOnly: false` or `secure: false` to change it.
- Security: the native server checks `maxBodySize` and `maxMultipartSize` on their own. Before, Rust let any body up to the bigger limit (100 MB) through, so a JSON body could take 100 MB of RAM before Dart said 413.
- New `AppConfig.bodyTimeout` (default 120 seconds). On the native server, a client that does not send the whole body in this time gets 408. It stops slow clients that hold memory and connections.

## 3.0.0-alpha.6

- Security: `Storage().putRequestFile()` and `RequestFile.store()` no longer trust the client file name when the bytes are a known format that does not match it. Before, a valid png sent as `a.html` passed `@Image`/`@Mimes` and was saved as `.html`, so `Route.files()` served it as `text/html` on the app origin (stored XSS). Now it is saved with the extension of the bytes (`.png`).
- Security: new upload file names use a random uuid (v4), not a time-based one (v1). A v1 name shows the upload time and the server, and the next name is easy to guess.
- Security: `trustedProxies: ['*']` trusts the direct peer only. `req.ip()` is the right-most `X-Forwarded-For` hop, the one the proxy added. Before, `*` also trusted every hop in the header, so `req.ip()` was the left-most value, which the client sets (`X-Forwarded-For: 6.6.6.6`). That broke IP rate limits and allow lists, also behind the Fly.io proxy of the deploy guide.
- Security: `LogMiddleware` writes `[REDACTED]` for body fields and headers whose name has `password`, `passwd`, `secret`, `token`, `authorization`, `cookie`, `api_key`, `api-key` or `apikey` in it (upper or lower case). Before, the login body (with the password) and, with `withHeader: true`, the `Authorization` header went to the log as plain text. Change the list with `LogMiddleware(redact: [...])`.
- Security: an error that is not an `IHttpException` answers `500` with `{"code": "server_error", "message": "Server Error"}`. The error text is sent only when `APP_ENV` is `development` or `local`. Before, the client always got `error.toString()`, which can hold SQL, table names, file paths or database hosts. `errorHandler` still gets the full error.
- Graceful shutdown closes the cache stores of `Cache()` (eg. Redis), in every isolate, after the `DoxShutdown` services. Your app needs no extra code.
- The `ORMService` of a new project implements `DoxShutdown` and calls `SqlQueryBuilder.close()`, so the database connections close on shutdown too. In an older project, add this to `lib/services/orm_service.dart`:
  ```dart
  class ORMService implements DoxService, DoxShutdown {
    // setup() as before

    @override
    Future<void> shutdown() async {
      await SqlQueryBuilder.close();
    }
  }
  ```

## 3.0.0-alpha.5

- Fix: CORS `origin` can be a list. Dox compares the request `Origin` with the list and sends back only the origin that matches, or no header. Before, it joined the list with commas, and browsers rejected it. A list also sends `Vary: Origin`.
- Breaking: `AESEncryptor` now uses AES-GCM with a random nonce for each message. Before, it used AES-CTR with an all-zero nonce and no message check. Old encrypted cookies and values can not be read.
- Breaking: `AESEncryptor.decode` throws `DecryptException` (400) when the text was changed or the key is wrong. Before, it printed an error and returned `''`.
- `req.cookie()` returns `null` for an encrypted cookie that can not be decrypted.
- Fix: `Hash.verify` returns `false` for a malformed hash. Before, it threw.
- `AESEncryptor` and `DecryptException` are now exported from `package:dox_core/dox_core.dart`.
- Fix: in `.env`, `KEY=value # note` gave the value `value # note`. A `#` after a space now starts a comment. A `#` inside quotes, or with no space before it, is kept.
- Fix: the `.env` parser removed every quote character inside a value. Now only the quotes around the value are removed.
- Fix: `HEAD` requests got 404, also `HEAD /docs`. A `HEAD` request now runs the `GET` route of the same path. The answer has the status and headers of `GET`, with no body.
- New: Dox listens on `PORT` when `APP_PORT` is not set. Cloud Run, Fly, Render and Heroku set `PORT`. `APP_PORT` still wins.
- New: `AppConfig.host` and the env var `APP_HOST` pick the network interface to listen on, like `127.0.0.1`. The default is the same as before: all interfaces (`::`, IPv6 and IPv4).
- Fix: the start log always said `http://127.0.0.1:<port>`. It now shows the real host and port, like `http://[::]:3000`.
- Removed the unused `sprintf` dependency.
- New: graceful shutdown. On `SIGTERM` or `SIGINT` every isolate stops taking new connections and lets open requests finish, up to `AppConfig.shutdownTimeout` (default 8 seconds). Then Dox runs `DoxShutdown` services and exits with code 0. Before, open requests were cut. A second signal stops at once.
- New: `DoxShutdown`. A service that also implements it gets `shutdown()` in every isolate on stop, to close connections.
- New: `await Dox().stop()` stops the server gracefully in every isolate, without exit.
- Fix: an `s3` storage disk without `bucket`, `key` or `secret` failed with `Null is not a subtype of String`. Now it fails with a clear message that names the missing setting.
- Fix: a URL with no route now answers like a thrown `NotFoundHttpException`. The body is JSON (`{"code": "not_found", "message": "GET /x not found"}`), and the app `responseHandler` runs for it, so apps can format it.
- Fix: the error answer of an `IHttpException` now has its `errorCode`. A text message gives `{"code": "<errorCode>", "message": "<text>"}` as JSON. Before, the body was plain text and `errorCode` was never sent. A `Map` message (like validation errors) is still sent as it is.
- Fix: the `Logger` now reads `LoggerConfig.level`. Lines below that level are not printed. Levels from low to high: `debug`, `info` (and `success`), `warn`, `error` (and `danger`).
- Fix: `Route.group('blogs')` with `Route.get('all')` made `/blogsall`. Path parts now join with one `/`. This also works for nested groups, `Route.prefix` and `Route.resource`.
- Fix: `Route.resource` hid every error from the controller. Now it only skips methods the controller does not have.

## 3.0.0-alpha.4

- Version bump only, to match the other packages.

## 3.0.0-alpha.3

- New: `Cache().getRaw(key)` gives the cached value as JSON text, with no decode. Send it as a JSON response with no extra encode step.
- New Redis cache option `pool_size` (see `dox_cache`).

## 3.0.0-alpha.2

- New default server: `dox_http_native` (Rust hyper parses HTTP, your code stays in Dart). Hello world goes from about 41k to about 144k req/s on one isolate. Set `server: ServerBackend.dartIo` in `AppConfig` (or `DOX_SERVER=dartio`) to use `dart:io`. Dox uses `dart:io` by itself, with one warning line, when the native library does not load, and for apps with WebSocket or Socket.IO routes.
- Faster requests: a simple `GET` hello world went from about 31k to about 40k req/s on one isolate (plain `dart:io` is about 46k). A request with no body and sync middleware and controller now runs with no `Future`. `req.ip()`, the query, `req.all()` and cookies are read on first use only. Reading the client ip was the biggest cost, because it asks the socket. Clean paths skip the two regex calls, and plain routes are found with a map lookup.
- Fix: a `@Dto` body with a `RequestFile` field shows as `multipart/form-data` in the OpenAPI docs.
- Fix: `req.ip()` gave `::ffff:127.0.0.1` for IPv4 clients. Now it gives `127.0.0.1`. The same goes for `X-Forwarded-For` hops.
- Needs Dart 3.13 or newer.
- All dependencies updated to their latest versions.
- Removed the `encrypt` package (not maintained, and it blocked `pointycastle` 4). AES for cookies and the file cache now uses `pointycastle` 4. The output is the same, so old cookies and cache files still decode.
- Fix: `Env.get()` of a missing key with no default gave the text `"null"`. A missing `APP_KEY` became the key `"null"`, which anyone can guess. Now `String` gives `''`, `String?` gives `null`, and `int`/`num`/`double`/`bool` throw a clear error. New: `Env.get<bool>()`.
- Startup stops with an error when `APP_KEY` is empty and `APP_ENV=production`. Other environments log a warning.
- New: typed input with DTOs. A controller asks for a `@Dto` class by type: `store(CreateUser body)`. Dox reads the body (or the query for `GET`), checks it, and answers `422` with `{"items.1.quantity": "..."}` when it is wrong. `await req.validate<T>()` does the same inside a method. See the Validation guide.
- New: `AppConfig(dtos: dtos)` (from `lib/dtos.g.dart`) and `AppConfig(validationMessages:)` for other languages. `req.locale` is the first `Accept-Language`.
- New: typed controller parameters. `DoxRequest` anywhere, one `@Dto`, and `String`, `int`, `double`, `num`, `bool` path params by position. A path param that does not fit its type answers `404`. The types are read once at start; an unknown type stops the server with a clear error.
- New: optional path params `{id?}`.
- New: query strings and form data with repeated keys (`tags=a&tags=b`) and bracket keys (`address[city]`, `items[0][name]`) for DTOs.
- A DTO answers `400` for a body that is not valid JSON, and `415` for a body type it can not read.
- `RequestFile` implements `FileInput` and keeps its first bytes, so `@Mimes` and `@Image` check the real file type.
- Breaking: removed `req.validate(Map)`, `req.validateAsync()`, `FormRequest`, `AppConfig(formRequests:)`, `DoxValidator`, `IocContainer.registerRequest()` and `processInputMapper()`. Use a DTO. `req.validateSchema(schema)` stays for input you only know at runtime.
- Breaking: a controller with more path params than the route has `{...}` params stops the start. Before, the extra ones got `''`.
- Fix: a typed path param like `int id` gave a 500 (it was always a `String`).
- A `ValidationException` from `dox_validation` (for example `schema.parse()` in a controller) answers 422.
- `dox_core` exports `dox_validation` (not its `ValidationException`), with the DTO annotations. `dox_orm` also has `Schema`, and `package:uuid` has `Uuid`: use `hide` or a prefix in a file that needs both.
- Breaking: `Cache()` runs on `dox_cache`. `AppConfig.cache` is a `dox_cache` `CacheConfig(defaultStore:, stores:)` with option maps. `CacheDriverInterface` and `FileCacheDriver` are removed. Values must be JSON types. `put` without a duration keeps the value forever (was 1 hour). New: `add`, `pull`, `increment`, `decrement`, `remember`, `rememberForever`, `lock`, `tags`.
- Breaking: `Storage()` runs on `dox_storage`. `AppConfig.fileStorage` is now `AppConfig.storage` (`StorageConfig(defaultDisk:, disks:)` with option maps for `local`, `s3`, `memory`). `StorageDriverInterface` and `LocalStorageDriver` are removed. An unknown disk name throws.
- `Storage().stream()` and `download()` stream from any disk (S3 too), with `Content-Length`. New: `url`, `signedUrl`, `use()` for the full `Disk`.
- New `Route.files('files')` serves local signed URLs (403 for a bad signature). New catch-all route param `{path*}`.
- OpenAPI: `AppConfig(openApi: OpenApiConfig(...))` adds `/docs`, `/openapi.json` and `/openapi.yaml`. On by default only when `APP_ENV` is development or local. Bodies come from the route `body:` option or a DTO. `Dox().writeOpenApi(dir)` writes the files.
- `RouteData.preMiddleware` now holds the group and router middleware.
- Socket.IO: `AppConfig(socketIo: SocketIoConfig(enabled: true, ...))` serves `/socket.io/` on the app port, before the router. `Route.mount(prefix, handler)` is the raw hook. Off by default.
- No extra work per request when OpenAPI or Socket.IO is off.
- OpenAPI docs are automatic. `dart run build_runner build` writes `lib/openapi.g.dart`. Pass it as `OpenApiConfig(registry: openApiRegistry)`. Each route then gets its summary and description (from the `///` comment), tags, `Class.method` operation id, typed path params, request (a `@Dto` class) and answer schema (from the return type), plus `401`, `404`, `422` and `500`.
- A middleware whose class name ends with `AuthMiddleware` adds `bearerAuth` to the docs, with no config.
- A `GET` or `DELETE` request class becomes query params in the docs.
- `dox_core` exports `OpenApi`, `OpenApiRegistry`, `OpenApiOperation`, `OpenApiRouteBinding` and `ResponseDoc` of `dox_openapi`.
- The OpenAPI JSON and YAML are encoded once and kept, not on each request.
- New `EnvReader` and `EnvException` for the typed env class (`@DoxEnv()`). The real environment wins over `.env`, the same as `Env.get()`. `Env.get()` stays for dynamic keys.
- OpenAPI: `/docs` uses Scalar by default. `OpenApiConfig(ui: DocsUi.swagger)` gives Swagger UI. New `OpenApiConfig` options: `scalar: ScalarOptions(...)` (theme, dark mode, download button, proxy) and `pageTitle`.

## 3.0.0-alpha.1

- Version 3 of Dox. All Dox packages now share one version.
- Needs Dart 3.6 or newer.
- See the [release notes](https://github.com/dartondox/dox/pull/112) for all main changes.
- Faster: streamed bodies, all CPU cores, faster router.
- `uuid` 4 and `mime` 2.

# version 2.0.0

- Change validation {attribute} to {field}
- Restructure response handler and middleware
- Restructure app configuration
- Extract websocket as separate package `dox-websocket`
- Type improvement on usage of auth package
- Bug fix on multithread with services
- Support storage class for file storage
- Add more unit/integration test coverage
- Fix bug for websocket running on multiple isolates
- Update cache config setting on app config
- Added support for multi-thread http server which is 10x faster on concurrency request
- Added support for services (i.e database, redis) to run on each isolate/multi-thread
- Added cache class that run file driver as default 
- Added support for custom cache drivers, i.e redis, memcached
- Added `JSON.stringify()` and `JSON.parse()` that support DateTime to encode
- Added support for DateTime object on http response/return data
- Added support of size and bytes information on uploaded `RequestFile`
- Bug fixed on multipart form data file store
- Removed database config option in app config.
- Moved ioc container from `Global.ioc` to `Dox().ioc`
- Improvement on routes
- Rename Handler interface to ResponseHandlerInterface

# version 1.0.6

- Remove third party dot env package and replace with own `Env` class

# version 1.0.5

- Modify request auth getter to function to support type injection

# version 1.0.4

- Added interfaces/classes for authentication
- Bug fixed on router prefix
- Bug fixed on cookie return type `String?`

# version 1.0.3

- Ignore error on missing method of resource route
- Added single quote rule in linter

# version 1.0.2

- Bug fixed method not found on resource route

# version 1.0.1

- Added missing types on functions and arguments
- Added linter rules

# version 1.0.0

- First stable release

# version 1.0.0-alpha.2

- Support domain routing
- Improvement group routing
- Support middleware routing
- Added app level middleware support 
- Added function's self documentation
- Websocket improvement and support multiple path
- Support serializer

# version 1.0.0-alpha.1

- Added support for validation
- Added support for form data for file uploading
- Improve error handling

# version 1.0.0-alpha.0

- Refactor the code
- Added test cases
- Added support for global middleware
- Added support to throw error exception in response and add support to handle via response handler
- Rename BaseHttpException to HttpException
- Bug fixed on cookie response

# version 0.0.17

- Separate Query builder from core

# version 0.0.16

- Replace with dox query builder
- Added feature to auto encode List<Model> response
- Added resource routes
- Added `req.input()` in DoxRequest
- Added support CORS
- Added More Response options on DoxResponse
- Added `Hash.make('password')` for password encryption
- Added Support websocket
