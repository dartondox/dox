---
icon: lucide/package
---

# Packages and repos

Every Dox package, what it does and the repo that holds its code.

## The Dox repo

These packages are in [dartondox/dox](https://github.com/dartondox/dox):

| Package | What it does |
| --- | --- |
| `dox_core` | the framework: routes, requests, responses, middleware and config |
| `dox_annotation` | the annotations that you put on your classes, like `@Inject()` and `@Serialize()` |
| `dox_builder` | the code generator that `build_runner` runs |
| `dox_cache` | the [cache](../digging-deeper/cache.md) with memory, file and Redis drivers |
| `dox_http_server` | the [HTTP server](../digging-deeper/http-server.md) |
| `dox_http_client` | an HTTP client for calls to other services |
| `dox_convert` | the JSON and UTF-8 code that the other packages share |
| `dox_io` | the socket code that the other packages share |

## Command line

| Package | What it does | Repo |
| --- | --- | --- |
| `dox` | the [CLI](cli.md): create, serve and build an app | [dox-cli](https://github.com/dartondox/dox-cli) |
| `dox_audit` | [security checks](../packages/audit.md) for your app | [dox-audit](https://github.com/dartondox/dox-audit) |

## Database

| Package | What it does | Repo |
| --- | --- | --- |
| `dox_orm` | the [models](../database/model/index.md) and the [query builder](../database/query-builder.md) | [dox-orm](https://github.com/dartondox/dox-orm) |
| `dox_migration` | [migrations](../database/migration.md) | [dox-orm](https://github.com/dartondox/dox-orm) |
| `dox_cache_database` | a cache driver that keeps the cache in a database table | [dox-orm](https://github.com/dartondox/dox-orm) |
| `dox_postgres_native` | the [Postgres driver](../database/postgres-native.md) | [dox-postgres-native](https://github.com/dartondox/dox-postgres-native) |
| `dox_mysql_native` | the [MySQL and MariaDB driver](../database/mysql-native.md) | [dox-mysql-native](https://github.com/dartondox/dox-mysql-native) |
| `dox_mongo` | [MongoDB](../packages/mongodb.md) models, with the builder `dox_mongo_builder`, the driver `dox_mongo_driver`, the queue driver `dox_mongo_queue` and the cache store `dox_mongo_cache` | [dox-mongo](https://github.com/dartondox/dox-mongo) |
| `ioredis` | the Redis client | [ioredis](https://github.com/dartondox/ioredis) |

## Security

| Package | What it does | Repo |
| --- | --- | --- |
| `dox_auth` | [authentication](../security/authentication.md) with JWT, sessions and access tokens | [dox-auth](https://github.com/dartondox/dox-auth) |
| `dox_permission` | [roles and permissions](../packages/permission.md) | [dox-auth](https://github.com/dartondox/dox-auth) |
| `dox_validation` | `@Dto()` classes and [schemas](../packages/validation.md) with typed results | [dox-validation](https://github.com/dartondox/dox-validation) |

## APIs and real time

| Package | What it does | Repo |
| --- | --- | --- |
| `dox_openapi` | [OpenAPI docs](../packages/openapi.md) from your routes and DTOs | [dox-openapi](https://github.com/dartondox/dox-openapi) |
| `dox_graphql` | a [GraphQL](../packages/graphql.md) server | [dox-graphql](https://github.com/dartondox/dox-graphql) |
| `dox_graphql_builder` | the code generator for `dox_graphql` | [dox-graphql](https://github.com/dartondox/dox-graphql) |
| `dox_graphql_orm` | the link between `dox_graphql` and `dox_orm` | [dox-graphql](https://github.com/dartondox/dox-graphql) |
| `dox_grpc` | a [gRPC](../digging-deeper/grpc.md) server | [dox-grpc](https://github.com/dartondox/dox-grpc) |
| `dox_socketio` | a [Socket.IO](../packages/socketio.md) server | [dox-socketio](https://github.com/dartondox/dox-socketio) |
| `dox_mcp` | an [MCP](../packages/mcp.md) server for AI clients | [dox-mcp](https://github.com/dartondox/dox-mcp) |

## Views

| Package | What it does | Repo |
| --- | --- | --- |
| `dox_view` | [views](../the-basic/views.md) made on the server | [dox-view](https://github.com/dartondox/dox-view) |
| `dox_inertia` | [Inertia](../the-basic/inertia.md) for React, Vue and Svelte apps | [dox-inertia](https://github.com/dartondox/dox-inertia) |

## Background work and files

| Package | What it does | Repo |
| --- | --- | --- |
| `dox_queue` | [queues](../digging-deeper/queue.md) with Redis and sync drivers | [dox-queue](https://github.com/dartondox/dox-queue) |
| `dox_queue_database` | a queue driver that keeps the jobs in a database table | [dox-queue](https://github.com/dartondox/dox-queue) |
| `dox_scheduler` | the [scheduler](../digging-deeper/scheduler.md) for jobs that run on a timer | [dox-scheduler](https://github.com/dartondox/dox-scheduler) |
| `dox_mailer` | [mail](../digging-deeper/mail.md) | [dox-mailer](https://github.com/dartondox/dox-mailer) |
| `dox_notification` | [notifications](../packages/notification.md) by SMS, Slack, push and more | [pub.dev](https://pub.dev/packages/dox_notification) |
| `dox_storage` | [file storage](../digging-deeper/file-storage.md) on local disk, S3 and Azure | [dox-storage](https://github.com/dartondox/dox-storage) |
| `dox_pdf_lib` | [create and edit PDF files](../packages/pdf-lib.md) | [dox-pdf-lib](https://github.com/dartondox/dox-pdf-lib) |
| `dox_pdf_me` | [PDF files from templates](../packages/pdfme.md) | [dox-pdf-lib](https://github.com/dartondox/dox-pdf-lib) |

## Monitoring

| Package | What it does | Repo |
| --- | --- | --- |
| `dox_telescope` | the [debug dashboard](../packages/telescope.md) | [dox-telescope](https://github.com/dartondox/dox-telescope) |
| `dox_pulse` | the [queue dashboard](../packages/pulse.md) | [pub.dev](https://pub.dev/packages/dox_pulse) |
| `dox_otel` | [OpenTelemetry](../packages/opentelemetry.md) traces | [dox-otel](https://github.com/dartondox/dox-otel) |
| `dox_sentry` | [Sentry](../packages/sentry.md) errors, logs and traces | [dox-sentry](https://github.com/dartondox/dox-sentry) |

## Other repos

| Repo | What it holds |
| --- | --- |
| [dox-sample](https://github.com/dartondox/dox-sample) | the starter app that `dox create` copies |
| [dox-http-native](https://github.com/dartondox/dox-http-native) | `dox_http_native`, the [native server](../digging-deeper/native-server.md) |
| [dox-test](https://github.com/dartondox/dox-test) | the tests that run a full app with the packages together |

## Next steps

- [Contribute](../community/contribute.md): how to work on a package.
- [Changelog](changelog.md): what changed in `dox_core`.
