---
icon: lucide/settings
---

# App config

`AppConfig` holds the settings of the server and of the framework.

Set it in `lib/config/app.dart`. Only `appKey` is necessary:

```dart title="lib/config/app.dart"
AppConfig appConfig = AppConfig(
  appKey: env.appKey,
  serverPort: env.appPort,
  totalIsolate: env.appTotalIsolate,
  globalMiddleware: <dynamic>[LogMiddleware()],
  container: registerContainer,
  cache: cache,
  cors: cors,
  logger: logger,
);
```

`appConfig.isDevelopment` is true when `APP_ENV` is development.

## Keys

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `appKey` | `String` | required | The key that encrypts cookies. It must have 32 characters. Make one with `dox key:generate`. |
| `previousKeys` | `List<String>` | none | Old keys that can still read old cookies. See [Rotating the key](../security/encryption.md#change-the-key-key-rotation). |

## Ports and host

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `serverPort` | `int` | 3000 | The port to listen on. |
| `host` | `String?` | all interfaces | The network interface to listen on, like 127.0.0.1. |
| `additionalPorts` | `List<int>` | none | More ports for the same app, like `[8082]`. |
| `ports` | `List<PortConfig>` | none | More ports, each with its own `http2` and `tls`. See [Plain HTTP and HTTPS together](../digging-deeper/deployment.md#plain-http-and-https-together). |

## Isolates

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `totalIsolate` | `int?` | one for each CPU | The number of isolates that serve HTTP. |
| `computeWorkers` | `int` | 4 | The number of worker isolates for `Dox().compute`. See [Heavy CPU work](../digging-deeper/isolate.md#heavy-cpu-work). |

## Request limits and timeouts

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `maxBodySize` | `int` | 10 MB | The biggest JSON or urlencoded body in bytes, and the most a multipart body keeps in memory. A bigger body gets 413. |
| `maxMultipartSize` | `int` | 100 MB | The biggest multipart body in bytes, for file uploads. A bigger body gets 413. |
| `maxFormFields` | `int` | 1000 | The most fields of a urlencoded body, and the most parts of a multipart body. A body with more gets 413, and the connection closes. |
| `maxJsonDepth` | `int` | 512 | The most levels of lists and objects in each other in a JSON body. A deeper body gets 400. The least value is 1, and there is no value for no limit. `JSON.parse()` has no such limit. |
| `bodyTimeout` | `Duration` | 120 seconds | A client that sends no body bytes for this time gets 408. |
| `minBodyRate` | `int` | 240 | The minimum average speed of a request body, in bytes in each second. A slower body gets 408. `0` stops the check. The native server ignores it. |
| `minBodyRateGrace` | `Duration` | 10 seconds | The time at the start of a body that `minBodyRate` does not check. |
| `idleTimeout` | `Duration` | 30 seconds | Dox closes a keep-alive connection with no new request for this time. The default server also closes a connection when the client does not read its answer for this time. See [Behind a load balancer](../digging-deeper/deployment.md#behind-a-load-balancer). |
| `maxConnections` | `int?` | no limit | The most open connections for each isolate and each port. At the limit, the server accepts no new connection until one closes. Set it when the app port is open to the internet. See [Production checklist](production-checklist.md#http-and-network). |
| `shutdownTimeout` | `Duration` | 8 seconds | The time that open requests get to finish when the server stops. See [Graceful shutdown](../digging-deeper/deployment.md#graceful-shutdown). |

## HTTPS and HTTP/2

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `tls` | `TlsOptions?` | none | The certificate file and the key file for HTTPS. See [HTTPS without a proxy](../digging-deeper/deployment.md#https-without-a-proxy). |
| `http2` | `bool` | false | Accept HTTP/2 on the same port. See [HTTP/2](../digging-deeper/http2.md). |
| `maxConcurrentStreams` | `int` | 250 | The most open requests on one HTTP/2 connection. |
| `tlsHandshakesPerTick` | `int` | 8 | The maximum number of costly TLS handshake steps in one turn of the event loop of each isolate. Thus many new TLS clients do not stop the connected clients. The native server ignores it. |

## Behind a proxy

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `trustedProxies` | `List<String>` | none | The IPs or CIDR ranges of your proxies. Dox reads `X-Forwarded-For` and `X-Forwarded-Proto` only from them. See [Trusting the proxy](../digging-deeper/deployment.md#trusting-the-proxy). |

## Responses

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `compress` | `bool` | false | gzip the responses. See [gzip](../digging-deeper/performance.md#gzip). |
| `compressLevel` | `int` | 1 | The gzip level, from 1 (fast) to 12 (small). |
| `fileThreads` | `int` | 4 | The most threads that read static files from the disk, from 1 to 64. It has an effect only with `DOX_SERVER=native`. See [Static files](../guides/static-files.md). |
| `responseHandler` | `ResponseHandlerInterface?` | none | A class that can change each response before Dox sends it. See [Custom errors](../guides/custom-errors.md). |

## Routing and requests

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `container` | `void Function(IocContainer)?` | none | Pass `registerContainer` from `lib/generated/container.g.dart`. See [Dependency injection](../the-basic/dependency-injection.md). |
| `routers` | `List<Router>` | none | Routers to register first. See [Routers and providers](../the-basic/dependency-injection.md#routers-and-providers). |
| `providers` | `List<DoxProvider>` | none | Providers to run first. See [Routers and providers](../the-basic/dependency-injection.md#routers-and-providers). |
| `globalMiddleware` | `List<dynamic>` | none | Middleware that runs on every route. See [Global middleware](../the-basic/middleware.md#global-middleware). |
| `dtos` | `List<DtoSchema<Object>>` | none | Pass `dtos` from `lib/generated/dtos.g.dart`. See [Validation](../the-basic/validation.md). |
| `validationMessages` | `MessageResolver?` | English | The messages for validation errors. See [Messages in other languages](../the-basic/validation.md#messages-in-other-languages). |
| `webSocketAllowedOrigins` | `List<String>?` | no check | The sites that can open a WebSocket. An empty list allows only the same host. See [WebSocket routes](../the-basic/routing.md#websocket-routes). |

## Errors

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `exceptionHandler` | `ExceptionHandler` | `ExceptionHandler()` | Reports each error and makes the response. See [Your own handler](../the-basic/errors.md#your-own-handler). |
| `htmlErrors` | `bool` | false | Send an HTML error page to a request that does not want JSON. See [An HTML error page](../the-basic/errors.md#an-html-error-page). |
| `errorPage` | `ErrorPageRenderer` | `defaultErrorPage` | The function that makes the HTML error page. See [Your own error page](../the-basic/errors.md#your-own-error-page). |

## Features

Each of these options takes one config class.

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `flags` | `CoreFlags` | all off | Opt-in behaviors. See [Core flags](#core-flags). |
| `cors` | `CORSConfig` | `CORSConfig()` | The CORS headers. See [CORS](#cors). |
| `logger` | `LoggerConfig` | off | The output of `Logger`. See [Logger](#logger). |
| `cache` | `CacheConfig` | a file store and a memory store | The stores for `Cache()`. See [Cache](#cache). |
| `session` | `SessionConfig` | cookie driver | The session settings. See [Session](../the-basic/session.md#configuration). |
| `openApi` | `OpenApiConfig` | `OpenApiConfig()` | The API docs page. See [OpenAPI](#openapi). |
| `strict` | `StrictConfig` | off | Warnings for code that blocks the server. See [Strict mode](#strict-mode). |

## Core flags

`CoreFlags` turns on opt-in behaviors. Each flag is off by default:

```dart title="lib/config/app.dart"
AppConfig appConfig = AppConfig(
  appKey: env.appKey,
  flags: const CoreFlags(onlyPresent: true, cookieDefaults: true),
);
```

`CoreFlags.all()` turns on every flag but `isolateGroups` and `sdkJsonEncoder`.

| Flag | When it is on |
| --- | --- |
| `laravelErrors` | A 422 body is `{"message": "...", "errors": {"field": ["..."]}}`. See [Validation](../the-basic/validation.md). |
| `onlyPresent` | `req.only()` leaves out the keys that are not in the input. |
| `cookieDefaults` | A cookie with no `path` gets `Path=/`. A cookie with no `sameSite` gets `SameSite=Lax`. |
| `hasKeyOnly` | `req.has()` is true when the key is there, with any value. |
| `htmlStrings` | Dox sends a string from a controller as HTML, so escape user input in it. See [Response](../the-basic/response.md). |
| `replaceHeaders` | `res.header()` replaces a value that was set before. See [Setting headers](../the-basic/response.md#setting-headers). |
| `decryptServerError` | A decrypt error gives a reported 500. See [Encryption](../security/encryption.md). |
| `cacheCopies` | `Cache().store()`, `.tag()` and `.tags()` give a new `Cache` object. |
| `envExpand` | A `.env` value can use `${OTHER}`. See [Use one value in another](../digging-deeper/env.md#use-one-value-in-another). |
| `rateLimitIpv6Prefix` | `RateLimit` counts an IPv6 client by its /64 prefix. See [IPv6 clients](../security/rate-limiting.md#ipv6-clients). |
| `isolateGroups` | Each server isolate has its own memory. See [Servers with more than 8 cores](../digging-deeper/deployment.md#give-each-isolate-its-own-memory). |
| `sdkJsonEncoder` | Dox encodes JSON with the slower encoder of the Dart SDK. See [JSON](../digging-deeper/performance.md#json). |

## CORS

`CORSConfig` sets the CORS headers. See [CORS](../security/cors.md).

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `enabled` | `bool` | true | Send the CORS headers on every route. |
| `origin` | `dynamic` | none | The value of `Access-Control-Allow-Origin`: one origin, a list of origins, or `'*'`. |
| `methods` | `dynamic` | none | The value of `Access-Control-Allow-Methods`: a list or a text. |
| `headers` | `dynamic` | none | The value of `Access-Control-Allow-Headers`: a list or a text. |
| `exposeHeaders` | `dynamic` | none | The value of `Access-Control-Expose-Headers`: a list or a text. |
| `credentials` | `bool?` | none | True sends `Access-Control-Allow-Credentials`. Do not use it with origin `'*'`. |
| `maxAge` | `num?` | none | The value of `Access-Control-Max-Age` in seconds. |

## Logger

`LoggerConfig` sets the output of `Logger`.

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `name` | `String` | empty | The name of the app in each JSON log line. |
| `enabled` | `bool` | false | Turn on `Logger` and `LogMiddleware`. |
| `prettyPrint` | `bool` | false | True prints colored text. False prints one JSON object for each line. |
| `level` | `String` | info | The lowest level to print: debug, info, warn or error. |

Each line has a source tag, like request, server or app. To use your own tag, pass it as the third argument:

```dart
Logger.info('invoice sent', null, 'billing');
```

## Cache

`CacheConfig` sets the stores of `Cache()`. See [Cache](../digging-deeper/cache.md).

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `defaultStore` | `String` | required | The store that `Cache()` uses when you give no store name. |
| `stores` | `Map<String, Map<String, dynamic>>` | required | The options of each store, by store name. |
| `flags` | `CacheFlags` | all off | Opt-in behaviors. `CacheFlags.all()` turns on every flag. |
| `encrypter` | `CacheEncrypter?` | none | Dox sets it. See [Encryption without Dox](../digging-deeper/cache.md#encryption-without-dox). |

### Cache flags

| Flag | When it is on |
| --- | --- |
| `lockThrows` | `lock.block(timeout)` throws `LockTimeoutException` when it does not get the lock in time. |

### Store options

| Driver | Option | Type | Default | Description |
| --- | --- | --- | --- | --- |
| all | `driver` | `String` | required | file, memory, redis, database or null. |
| all | `prefix` | `String` | `dox_cache:` | The text in front of each key. On Redis the default is `<app name>_cache:`. |
| file, redis, database | `encrypt` | `bool` | false | Encrypt the values with the app key. |
| file | `path` | `String` | `storage/cache` | The folder of the cache files. |
| file | `prune_every` | `int` | 0 | Remove expired files after this many writes. See [Pruning the file store](../digging-deeper/cache.md#pruning-the-file-store). |
| file | `fsync` | `bool` | true | Sync each write to the disk. See [Faster writes](../digging-deeper/cache.md#faster-writes). |
| memory | `max_size` | `int` | no limit | The most items in the store. |
| redis | `host` | `String` | 127.0.0.1 | The Redis host. |
| redis | `port` | `int` | 6379 | The Redis port. |
| redis | `username` | `String` | none | The Redis user. |
| redis | `password` | `String` | none | The Redis password. |
| redis | `db` | `int` | 0 | The Redis database number. |
| redis | `tls` | `bool` | false | Use TLS. |
| redis | `pool_size` | `int` | 10 | The most connections for each store. |
| redis | `max_value_bytes` | `int` | no limit | The biggest value in bytes. |
| redis | `options` | `RedisOptions` | none | All client options. See [Redis options](../digging-deeper/cache.md#redis-options). |
| database | `table`, `connection`, `prune_interval` | | | See [Database store](../digging-deeper/cache.md#database-store). |

## OpenAPI

`OpenApiConfig` sets the API docs page. See [OpenAPI](../packages/openapi.md).

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `enabled` | `bool?` | none | Serve the docs routes. With no value, they are on only when `APP_ENV` is development or local. |
| `info` | `Info` | `Info(title: 'Dox API', version: '1.0.0')` | The title and the version of the API. |
| `servers` | `List<Server>` | none | The base URLs of the API. |
| `securitySchemes` | `Map<String, SecurityScheme>` | none | The login schemes. See [Login schemes](../packages/openapi.md#login-schemes). |
| `securityByMiddleware` | `Map<String, List<Map<String, List<String>>>>` | none | The login schemes of the routes that use a middleware class. |
| `registry` | `OpenApiRegistry` | empty | Pass `openApiRegistry` from `lib/generated/openapi.g.dart`. |
| `ui` | `DocsUi` | `DocsUi.scalar` | The docs page: `DocsUi.scalar` or `DocsUi.swagger`. |
| `scalar` | `ScalarOptions` | `ScalarOptions()` | The options of the Scalar page. |
| `pageTitle` | `String?` | the title of `info` | The title of the docs page. |
| `include` | `List<String>` | all routes | Only routes with these paths go in the docs, like `['/api/*']`. |
| `exclude` | `List<String>` | none | Routes with these paths stay out of the docs. |

### Scalar options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `theme` | `ScalarTheme` | `ScalarTheme.default_` | The color theme. See [Changing the docs page](../packages/openapi.md#changing-the-docs-page). |
| `darkMode` | `bool` | false | Start in dark mode. |
| `showDownloadButton` | `bool` | true | Show the button that downloads the OpenAPI document. |
| `proxyUrl` | `String?` | none | Send the test requests of the page through this proxy. |

## Strict mode

`StrictConfig` turns on warnings for code that blocks the server. See [Let Dox warn you](../digging-deeper/performance-mistakes.md#let-dox-warn-you).

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `enabled` | `bool` | false | Turn on the warnings. |
| `blockLimit` | `Duration` | 50 ms | Dox warns when code blocks an isolate for longer than this. |

## Other config

These settings have their own config class, not a field of `AppConfig`:

- [Database](../database/index.md#configuration): `DatabaseConfig`.
- [Authentication](../security/authentication.md#4-add-the-auth-config): `AuthConfig`.
- [File storage](../digging-deeper/file-storage.md#configuration): `StorageConfig`.
- [Socket.IO](../packages/socketio.md#3-the-config): `SocketIoConfig`.

## Next steps

- [Environment variables](env.md): the env keys that fill the config.
- [Deployment](../digging-deeper/deployment.md): the server settings in production.
- [Production checklist](production-checklist.md): the settings to check before you go live.
