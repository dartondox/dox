---
icon: lucide/history
---

# Changelog

What changed in `dox_core`, newest first. Each version lists the changes you may notice in your app. The full list, with every detail, is in [`CHANGELOG.md`](https://github.com/dartondox/dox/blob/main/packages/dox-core/CHANGELOG.md).

<!-- 3.3.0: write this entry at the release, from the package changelogs. -->

## 3.2.8

### New

- `AppConfig(ports: [PortConfig(8443, http2: true, tls: TlsOptions(...))])` adds ports that have their own `http2` and `tls`. One process can serve plain HTTP and HTTPS at the same time. See [Plain HTTP and HTTPS together](../digging-deeper/deployment.md#plain-http-and-https-together).

### Changed

- `req.scheme()` and `req.isSecure()` come from the port of the request. For an app with no `ports`, the result is the same as before.
- `Dox().server.reloadCertificate()` also reads the certificate files of each port of `ports` that has `tls`.

## 3.2.7

Fast JSON also needs `dox_builder` 3.2.3, `dox_annotation` 3.2.1 and `dox_orm` 3.2.5. Run `dart run build_runner build` after the upgrade.

### New

- A controller can return a `@Dto` object or a list of them. Dox writes the fields as JSON, with the keys that the DTO reads. See [Returning a DTO](../the-basic/dto.md#returning-a-dto).
- `@Serialize()` on a serializer or on a plain class makes the generator write its JSON code, with no map. See [Serializer](../the-basic/serializer.md#fast-json-with-serialize).
- `JsonWritable` and `JsonWriter`: a class writes its own JSON in `writeJson()`. See [Response](../the-basic/response.md#write-the-json-yourself).
- `DoxResponse.contentBytes(bytes)` sets a text body that is already UTF-8 bytes. `DoxResponse.getContentBytes()` gives a text body as bytes.
- `ETag.ofUtf8(bytes)` gives the tag of UTF-8 bytes with no decode.
- `AppConfig(additionalPorts: [8082])` makes the same process also listen on more ports, with the same routes and settings.
- `AppConfig(compressLevel:)` sets the gzip level, from 1 (fast) to 12 (small). The default is 1.
- `CoreFlags.sdkJsonEncoder` makes Dox use the JSON encoder of the Dart SDK. Off by default.

### Changed

- With `dox_http_native`, gzip uses libdeflate at level 1. It is faster, and the body is a little bigger. Set `compressLevel: 6` to get about the same size as before.
- `DoxRequest.uri` is a getter and a setter, and it is made on first use. A read or a write works as before.

### Fixed

- A query with an escape that is not UTF-8, like `?a=%ff`, gave a 500. Now it gives a 400.
- A cookie that the native server refuses made the request get no answer. Now the client gets a 500.

### Performance

- Dox encodes JSON with its own encoder. A list of 40 rows (6.7 kB) goes from 41 µs to 16.5 µs. The bytes of the response do not change.
- A model in a response makes no `Map`. A list of 40 rows with two dates each goes from 44 µs to 8 µs.
- A list of `@Dto` objects encodes in 2.8 µs.
- A request makes fewer objects: the router reads the path with no `Uri`, and a plain query is split with no decode.

## 3.2.6

### New

- `AppConfig.tls` serves HTTPS with no proxy. Give it a `TlsOptions` with the certificate file and the key file. With `http2: true`, the client selects HTTP/2 or HTTP/1.1 in the handshake. It needs `dox_http_native` 3.2.6 or later.
- `Dox().server.reloadCertificate()` reads the certificate and key files again, without a restart.
- With `AppConfig.tls`, `req.isSecure()` is true, cookies get `Secure`, and `DoxTestClient` speaks HTTPS.
- `CoreFlags.isolateGroups` starts each server isolate in its own isolate group, so a GC pause in one isolate does not stop the others. Off by default.
- `Dox().isPrimary` is true in the first isolate only.
- A warning at the start when the app has more isolates than the Dart VM runs at the same time (8 by default). It gives the `DART_VM_OPTIONS` value to use.

### Fixed

- A multipart body that is not valid made the request wait with no answer, or gave a 500. Now it gets a 400.
- A bracket key with an index that is not plain digits, like `k[01]=z`, lost its value. Now it is a map key and keeps its value.

## 3.2.5

### Fixed

- A route part can have text and params together, like `/v{id}/{name}` and `/{a}-{b}`. Each param has its own name and value. Two rare routes change: `/v{id}` now matches `/v5`, and `/{a}-{b}` matches `/x-y` but not `/x`.

### Performance

- A route with params like `/users/{id}` is matched without a regex. The match goes from 142 ns to 16 ns.
- Needs `dox_http_native` 3.2.3 or later. It has lower tail latency when the server has idle CPU cores.

## 3.2.4

### New

- `AppConfig.http2` lets the same port also speak HTTP/2 over plain TCP (h2c). `AppConfig.maxConcurrentStreams` (default 250) sets the open requests of one connection. `req.protocolVersion` gives the version. Off by default.
- `req.takeOverResponse()` says that the handler sends the response itself. Dox then sends nothing more for the request.
- `Route.fallback(controller, when: check)` tries the fallback for any method, and answers only when the check gives true.
- `.withoutMiddleware<T>()` on a route takes out every middleware of type `T`, also the global ones.
- `.renderErrorsWith(renderer)` on a route sends its errors to the renderer, not to `ExceptionHandler.render`.
- `IAuthMiddleware` is an interface for a middleware that logs a user in. `asOptional()` gives a copy that lets guests through.
- `showErrors()` is public. It is true when `APP_ENV` is `development` or `local`.

### Changed

- The OpenAPI spec no longer lists the middleware class names of a route (`x-dox-middleware`).

### Fixed

- The OpenAPI docs showed a route path with a `:`, like `/books:search`, as `/books{search}`. Now the path is shown as it is.

## 3.2.3

### Fixed

- In a Linux container with a CPU limit, Dox started one isolate for each CPU of the host. Now the default `totalIsolate` is the number of CPUs that the container allows.
- With `OpenApiConfig.include` or `exclude`, the docs listed every schema. Now they list only the schemas that the shown routes use.

## 3.2.2

### New

- `Dox().compute(task)` runs heavy CPU work (a PDF, an image, a big JSON file) on a worker isolate. The server keeps answering other requests in the meantime. `AppConfig.computeWorkers` sets the number of workers (default 4).
- Strict mode for development: `AppConfig(strict: StrictConfig(enabled: true))`. It warns when a route blocks the isolate too long, or when `Hash.make` runs in the web server. Off by default.
- Log lines have a tag that says where they come from: `[request]`, `[server]`, `[error]` or `[app]`. Pass your own tag as the third argument: `Logger.info('done', null, 'billing')`.
- `CoreFlags.rateLimitIpv6Prefix` counts an IPv6 client by its /64 prefix. Off by default.

### Changed

- `Hash.makeAsync` and `Hash.verifyAsync` use the `Dox().compute` workers. Before, each call started a new isolate.
- The stderr warnings use the same tags. `dox: warning:` and `[dox]` are now `[server]` or `[request]`.

### Fixed

- Sessions with the `cache` driver on a `memory` store were kept per isolate, so users were logged out at random. They are now shared by all isolates.
- A slow handler could lose its upload temp file when the client left early.
- An error after a stream started (like server-sent events) wrote `Internal Server Error` into the stream. Now the stream just ends.
- A cut multipart upload kept the request open for ever. Now it gets 400.
- `AfterResponse` work could start before the handler ended, or never run after a sync throw.

### Security

- The `RateLimit` counter without Redis now keeps at most 100,000 clients, so many fake IPs can not fill the memory.

### Performance

- Faster and lighter requests: lazy request body, lazy cookie session, fewer header reads, a smaller JSON buffer, faster route matching and `RateLimit` on Redis in one round trip.

## 3.2.1

### New

- `AppConfig.isDevelopment` is true when `APP_ENV` is `development`.
- `Env.appEnv` gives `APP_ENV` in lower case.

### Fixed

- `Env.get` as the first env read of the app did not see `.env`. Now every env read loads `.env` first.
- In `.env`, `KEY=#value` was read as empty. Now it keeps `#value`.
- A value with only spaces now gives the default.

### Security

- An env error no longer prints the bad value, because it may be a secret.
- The `APP_KEY` check refuses more public sample keys. If your key is one of them, run `dox key:generate`.

## 3.2.0

### Breaking

- The JSON lines of `Logger` and `LogMiddleware` use standard log field names (Datadog). `level` is now `status`. `LogMiddleware` also renames `source_ip` to `network.client.ip` and `request_id` to `http.request_id`.
- `Command`, `MigrationFile` and `DoxProvider` moved to `dox_annotation`. `dox_core` still exports them. Upgrade `dox_builder` together with `dox_core`.

### New

- `CoreFlags`: opt-in behaviors, all off by default. Pass them as `AppConfig(flags: ...)`. `CoreFlags.all()` turns on every flag. See [App config](app-config.md).
- `CoreFlags.envExpand` lets `.env` values use `${OTHER}`. `export KEY=value` lines now work too.
- `RateLimit(sliding: true)` uses a sliding window.
- `AppConfig(htmlErrors: true)` sends an HTML error page to browsers. Errors stay JSON by default.
- Providers get a `boot()` step that runs after every `setup()`.
- `Dox().addGlobalMiddleware()` lets a provider add global middleware.
- `Dox().isWebServer` is true only in the web server process.
- `Dox().loadRoutes()` gives the app routes without a server. `dox route:list` uses it.
- `Route.resource(..., parameter: 'photo')` names the item param.
- `route()` and `Route.url()` take `absolute: true`, and put unknown params in the query string.
- A cache store with `'encrypt': true` encrypts its values with `APP_KEY`.
- `ServerTiming` middleware adds a `Server-Timing` header.
- `AfterResponse.run(work)` runs work after the response is sent.
- `session.regenerate(keepToken: true)` keeps the CSRF token.
- `dox_core` exports the `JSON` helper.
- An AI agent skill (`dox-core-guide`). Install it with `dart run skills@ get`.

### Changed

- `Logger` writes lines in batches, not one `print()` per line. Warnings and errors are written at once.
- `LogMiddleware` writes through `Logger` and follows `LoggerConfig`.

### Fixed

- `Route.group` and the other route scopes now restore their state when the callback throws.
- `Dox().stop()` could keep the process alive.

## 3.1.3

### New

- `IsolateBus` sends a message to all isolates of the app, with no Redis.
- `Dox().isolateCount` gives the number of running isolates.

## 3.1.2

### Changed

- Uses `dox_validation` 3.1.2, so `@Describe('...')` works on DTO fields.

## 3.1.1

### New

- `Hash.sha256(value)`, to store API keys and tokens as a hash. Not for passwords.
- `ValidationException.issues` keeps every issue, so you can build your own 422 body.
- `Cache().flexible` takes a null `stale`.
- `RequestBody` and `BodyKind` are exported, to tell invalid JSON from no body.

## 3.1.0

### Breaking

- Without Redis, `RateLimit` counts are shared by all isolates. Before, the real limit was `max` times the number of isolates. Raise `max` if you relied on that.
- When two `Route.mount` prefixes match, the longest one wins. Before, the first one won.
- Removed the unused `middlewareAndControllerHandler` and `getDoxRequest` helpers.

### New

- Routes: `Route.match`, `Route.any`, `Route.redirect`, `Route.permanentRedirect`, `Route.fallback` and `.where(param, regex)`.
- `Route.staticFiles(prefix, folder)` serves CSS, JS and images, with `ETag`, `304` and Range support.
- `MethodOverride` middleware, so an HTML form can send PUT, PATCH and DELETE.
- Request helpers: `input` with dot keys and a default, `filled`, `exists`, `missing`, `except`, `boolean`, `integer`, `file`, `hasFile`, `bearerToken`, `path`, `fullUrl`, `pathIs` and `routeIs`.
- `Crypt.encryptString` and `Crypt.decryptString`, with the `APP_KEY`.
- `Hash.check`, the same as `Hash.verify`.
- `Cache().many` and `Cache().putMany`.
- `Route.mount(..., middleware: true)` runs the global middleware before the raw handler.
- `SessionMiddleware().fromCookie(value)` loads a session with no request, for a Socket.IO login.
- `package:dox_core/command.dart` lets a package add its own `dox` commands.
- `AppConfig.idleTimeout` and `AppConfig.maxConnections`.
- `Route.websocket(maxMessageSize:)`.
- A warning in development when a middleware returns `null`.

### Fixed

- `res.withHeaders` dropped the headers set before it.
- `res.header` added a second value instead of replacing one.
- A mounted handler that threw left the client hanging.
- `Route.mount('/admin')` also matched `/administrator`.
- Static files added before `startServer()` worked only in one isolate.
- Many smaller router, OpenAPI and session fixes.

### Security

- `.where` now checks a param again after `%` decoding. Before, `%2F` could slip `../` past it.
- `req.pathIs()` now cleans the path like the router does, so `/admin//` can not skip a guard.
- `back()` only follows a `Referer` of the same host. It was an open redirect.
- WebSocket routes can check the `Origin` header: `Route.websocket(allowedOrigins: [...])`.

## 3.0.2

### Changed

- A Redis cache store with no `prefix` uses `<app name>_cache:`. Your old cache keys are not found once after the update. Set `'prefix': 'dox_cache:'` to keep them.

### New

- Middleware: `RequestId`, `ETag`, `ValidateSignature` and `RequestTimeout`.
- Signed urls: `Route.signedUrl(...)`.
- `IDoxTerminableMiddleware` runs a step after the response is sent.
- `Cache()` has `flexible` and `touch`.

## 3.0.1

### New

- A path with routes, but not for the request method, gives `405` with an `Allow` header. Before, it gave `404`.
- `abort(code, [message, headers])` for any status.
- Bracket keys nest: `tags[]=a&tags[]=b` gives a list.
- `AppConfig(previousKeys: [...])` reads cookies made with an old `APP_KEY`, so a new key does not log users out.

### Fixed

- Path params are now URL-decoded.
- 5xx HTTP exceptions now reach `ExceptionHandler.report`.
- `req.method` said `GET` for a HEAD request.

### Performance

- Encrypted cookies and sessions are about 100 times faster (AES-GCM in Rust).

## 3.0.0

The first stable release.
