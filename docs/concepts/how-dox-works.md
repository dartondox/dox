---
icon: lucide/cog
---

# How Dox works

The path of a request, the isolates and the folders of a Dox app.

## The life of a request

Each request takes the same path. The pages in "The basics" follow this order:

<ol class="dox-flow" aria-label="The path of a request" markdown="block">
  <li markdown="span">**[Route](../the-basic/routing.md)**<span>match the URL</span></li>
  <li markdown="span">**[Middleware](../the-basic/middleware.md)**<span>go on or stop</span></li>
  <li markdown="span">**[DTO](../the-basic/dto.md)**<span>check the input</span></li>
  <li markdown="span">**[Controller](../the-basic/controller.md)**<span>your code</span></li>
  <li markdown="span">**[View](../the-basic/views.md)**<span>render a page</span></li>
  <li markdown="span" class="dox-flow__end">**[Response](../the-basic/response.md)**<span>send the answer</span></li>
</ol>

Dox has two parts. The HTTP server (`dox_http_server`) reads the sockets and parses HTTP. Your Dart app runs the routes, middleware, DTOs, controllers and the ORM.

A request goes through these steps:

1. **Route**: the server parses the request, and the router finds the route by the method, the host and the path. A broken request gets 400, a body over the size limit gets 413, and no match gets 404.
2. **Middleware**: Dox runs the middleware in this order: global, router, group, route. A middleware can stop the request and send its own response.
3. **Input**: Dox fills the controller parameters from the path and the body. A path param that does not fit its type gets 404. Bad DTO input gets 422, a body that is not JSON gets 400, and an unknown content type gets 415.
4. **Controller**: your method runs and returns a value.
5. **Response**: Dox makes the response from the value. A string is text, a map or a model is JSON, and a file is a stream.
6. **Errors**: an `IHttpException` from any step gives its own status. Any other error gives 500 and goes to the `report` method of your `ExceptionHandler`.

<div class="dox-seq" style="--lanes:5" role="group" aria-label="The steps of a request, from the client to the controller and back">
  <div class="dox-seq__head"><strong>Client</strong><strong>HTTP server</strong><strong>Dart isolate</strong><strong>Middleware</strong><strong>Controller</strong></div>
  <ol>
    <li style="--a:1;--b:2">TCP connection, HTTP request</li>
    <li style="--a:2" class="dox-seq__self">parse request, check size limits</li>
    <li style="--a:2;--b:3">the request</li>
    <li style="--a:3" class="dox-seq__self">router: method, host, path</li>
    <li style="--a:3" class="dox-seq__self">CORS headers, read body</li>
    <li style="--a:3;--b:4">global, router, group, route middleware</li>
    <li style="--a:3;--b:4" class="dox-seq__back dox-seq__reply">request (go on) or a response</li>
    <li style="--a:3" class="dox-seq__self">path params, DTO check</li>
    <li style="--a:3;--b:5">call with typed parameters</li>
    <li style="--a:3;--b:5" class="dox-seq__back dox-seq__reply">return value</li>
    <li style="--a:3" class="dox-seq__self">response handler, build the response</li>
    <li style="--a:2;--b:3" class="dox-seq__back">the answer</li>
    <li style="--a:1;--b:2" class="dox-seq__back">bytes</li>
  </ol>
</div>

Dox uses no reflection. DTOs come from a generated list, so `dox build` can make a native binary.

### Where things are decided

| Step | Code | What it decides |
| --- | --- | --- |
| Route match | `lib/routes/*.dart`, `Route.get(...)` | which controller runs |
| Middleware | `AppConfig(globalMiddleware:)`, `Router.middleware`, `Route.middleware(...)`, the route list | go on, or answer early |
| Input | a `@Dto` class in `lib/app/dtos/<name>/` | what the controller gets, or 422 |
| Output | the return value, `response(...)`, `responseHandler` | status, headers, body |
| Errors | `IHttpException`, `AppConfig(exceptionHandler:)` | the error response, logging |

## Isolates

An **isolate** is like a thread with its own memory. Dox starts one isolate for each CPU, and each isolate runs the full app. See [Isolate](../digging-deeper/isolate.md).

## Where the database pools live

Each isolate runs `setup()` of the ORM provider, so each isolate asks for a pool. The Postgres and MySQL drivers give isolates with the same settings the same pool:

| Driver | Per isolate | Per process |
| --- | --- | --- |
| Postgres (`dox_postgres_native`) | nothing | one pool of `maxConnectionCount` connections per settings |
| MySQL (`dox_mysql_native`) | nothing | one pool of `maxConnectionCount` connections per settings |
| SQLite | one connection | nothing shared |

So for Postgres and MySQL, the app opens at most `maxConnectionCount` connections for all isolates. An idle connection moves to an isolate that waits for one. Each process has its own pool: each app instance, the queue worker and the scheduler. Keep the total below the max_connections of the database. See [Pool settings](../database/index.md#pool-settings).

## The layout of a Dox app

`dox create my_app` copies the [dox-sample](https://github.com/dartondox/dox-sample) template:

```text
my_app/
├── bin/
│   ├── server.dart          # starts the app
│   ├── migrate.dart         # runs the migrations (dox migration:*)
│   ├── seed.dart            # runs the seeders (dox db:seed)
│   ├── queue.dart           # the queue worker (dox queue:*)
│   └── schedule.dart        # the scheduler (dox schedule:*)
├── db/
│   ├── factories/           # model factories, *.factory.dart
│   ├── migration/           # migrations (.dart with a registry, or .sql)
│   └── seeders/             # seeders, *.seeder.dart
├── lib/
│   ├── app/
│   │   ├── http/
│   │   │   └── controllers/     # *.controller.dart
│   │   ├── jobs/                # queue jobs, *.job.dart
│   │   └── models/              # one folder per model, *.model.dart
│   ├── config/
│   │   ├── app.dart             # AppConfig: port, isolates, middleware
│   │   ├── cache.dart           # cache stores
│   │   ├── cors.dart
│   │   ├── database.dart        # DatabaseConfig: connections
│   │   ├── env.dart             # typed env class (@DoxEnv)
│   │   ├── logger.dart
│   │   ├── queue.dart           # QueueConfig
│   │   ├── schedule.dart        # ScheduleConfig and your tasks
│   │   └── storage.dart         # storage disks
│   ├── routes/
│   │   ├── api.dart             # ApiRouter, prefix `api`
│   │   └── web.dart             # WebRouter
│   ├── providers/               # one DoxProvider per file
│   │   ├── orm_provider.dart        # opens the database
│   │   ├── queue_provider.dart
│   │   ├── schedule_provider.dart
│   │   └── storage_provider.dart
│   └── generated/               # made by build_runner, do not edit
│       ├── container.g.dart     # @Inject classes, routers, providers
│       ├── jobs.g.dart          # the list of queue jobs
│       └── openapi.g.dart       # the OpenAPI docs
├── test/
├── .env                         # local settings, not in git
├── .env.example
├── Dockerfile
├── docker-compose.yml
└── pubspec.yaml
```

The `dox make:*` commands add more folders when you need them, like `lib/app/dtos/`, `lib/app/http/middleware/` and `lib/app/serializers/`. The app makes `storage/` when it first writes files.

| Folder | What goes there |
| --- | --- |
| `bin/` | `server.dart` calls `Dox().initialize(appConfig)`, runs the migrations, then `Dox().startServer()`. The other files are the entry points of the `dox migration:*`, `db:seed`, `queue:*` and `schedule:*` commands. |
| `db/` | Your migrations, factories and seeders. The CLI writes the list of Dart migrations in `db/migration/migrations.dart`. |
| `lib/app/http/` | Controllers and middleware. |
| `lib/app/serializers/` | Serializers. MCP and WebSocket code also use them. |
| `lib/app/dtos/` | One folder per DTO: typed and checked input. |
| `lib/app/jobs/` | Queue jobs. |
| `lib/app/models/` | One folder per model, with its generated file. |
| `lib/config/` | One file per config object. `app.dart` puts them together in `AppConfig`. |
| `lib/routes/` | One `Router` class per file. Dox finds each router. |
| `lib/providers/` | Classes that extend `DoxProvider`. Their `setup()` runs in each isolate. Dox finds each provider. |
| `lib/generated/` | Generated files. Run `dox build_runner:build` to make them again. |
| `storage/` | Files the app writes: uploads, the file cache, SQLite files. |

## Next steps

- [Isolate](../digging-deeper/isolate.md): more on isolates.
- [Providers](../digging-deeper/providers.md): code that runs when the app starts.
- [Build a blog API](../tutorial/index.md): build a full app.
