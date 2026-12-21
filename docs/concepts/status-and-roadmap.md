---
icon: lucide/map
---

# Status and roadmap

This page shows what works in Dox today, what is missing and what is planned.

## Packages

Each package has a state. A stable package has tests and real use. A new package has tests, but less real use.

Each package has its own version, and some packages are in their own repos. See [Contribute](../community/contribute.md#packages-in-other-repos).

| Package | What it does | State | Tests |
| --- | --- | --- | --- |
| `dox_core` | Routes, middleware, controllers, request and response, isolates, config, the IoC container, exception handler, sessions, CSRF, rate limit, security headers, health check, test client | Stable | 528 tests in 61 files. CI runs them on the default server. |
| `dox_orm` | Query builder, models, relations, `whereHas`, scopes, casts, `withCount`, transactions, row locks, many to many writes, polymorphic relations, factories, seeders | Stable | 549 tests in 51 files. CI runs them on Postgres, MariaDB, MySQL 8.4 and SQLite. |
| `dox_validation` | `@Dto` rules, fluent schemas, JSON Schema, Standard Schema | Stable | 149 tests in 8 files |
| `dox_builder` | Code generator for models, DTOs, env classes, the container and OpenAPI | Stable | 86 tests in 5 files |
| `dox_annotation` | Annotations used by the generator | Stable | 6 tests in 1 file. Mostly tested through `dox_builder`. |
| `dox` (CLI) | `dox create`, `dox serve`, `dox build`, `make:*`, `migration:*`, `db:seed`, `queue:*`, `schedule:*`, package commands | Stable | 132 tests in 12 files |
| `dox_migration` | Migrations for Postgres, MySQL, MariaDB and SQLite | Stable | 36 tests in 5 files. CI runs them on each database. |
| `dox_auth` | JWT and session auth guards and middleware, access tokens you can revoke, gates and policies | Stable | 287 tests in 11 files |
| [`dox_permission`](../packages/permission.md) | Roles and permissions in the database, for the gates of `dox_auth` | New | 73 tests in 4 files, with SQLite, Postgres and MySQL in CI |
| `dox_cache` | Memory, file and Redis cache, tags, locks, encryption | Stable | 126 tests in 7 files, with Redis in CI |
| `dox_cache_database` | The database cache store, for `dox_cache` | New | 78 tests in 4 files, with SQLite, Postgres, MariaDB and MySQL in CI |
| `dox_storage` | Local disk, S3 (and S3-compatible) and Azure Blob storage | Stable | 456 tests in 14 files, with MinIO and Azurite in CI |
| `dox_openapi` | OpenAPI 3.1 document and a docs page | Stable | 63 tests in 4 files |
| `dox_socketio` | Socket.IO v4 server with a Redis adapter | Stable | 119 tests in 11 files, with Redis and the real `socket.io-client` in CI |
| `dox_queue` | Queues and jobs, the Redis and sync drivers, chains, batches, workers | New | 46 tests in 7 files. Most queue tests run in `dox_queue_database`, on every store. |
| `dox_queue_database` | The database queue driver, the batch store and `afterCommit` for `dox_queue` | New | 234 tests in 16 files, with SQLite, Postgres, MariaDB and Redis in CI |
| `dox_scheduler` | Run tasks on a schedule | New | 106 tests in 6 files, with Redis in CI |
| [`dox_pdf_lib`](../packages/pdf-lib.md) | Create, load and edit PDFs: pages, text, shapes, SVG paths, images, custom fonts, forms, attachments, metadata, PDF/A and PDF/X. Rust core through `dart:ffi`, on macOS, Linux and Windows. | New | 122 tests in 18 files |
| [`dox_pdf_me`](../packages/pdfme.md) | Make PDFs from pdfme templates and inputs, built on `dox_pdf_lib` | New | 234 tests in 12 files |
| [`dox_mcp`](../packages/mcp.md) | MCP server: tools for AI clients over Streamable HTTP, signed sessions | New | 15 tests in 1 file |
| `dox_view` | [Views](../the-basic/views.md): `.dox.html` templates with layouts and components | New | 40 tests in 2 files |
| [`dox_inertia`](../the-basic/inertia.md) | Inertia.js server side: single page apps with React, Vue or Svelte and Dox controllers | New | 34 tests in 2 files |
| `dox_mailer` | Email with SMTP, Amazon SES, Azure, Resend, Mailgun, Postmark and sendmail, mailables, Markdown mail, notifications | New | 168 tests in 16 files, with a fake SMTP server |
| [`dox_telescope`](../packages/telescope.md) | Debug dashboard for development: requests, queries, exceptions, logs, jobs, scheduled tasks, cache, mail, Redis and more, with a trace view for each request | New | 209 tests in 22 files, with SQLite, Postgres and MySQL in CI |
| [`dox_pulse`](../packages/pulse.md) | Queue dashboard and supervisor for production: pending, completed and failed jobs, retries, metrics, tags, balanced worker processes and long-wait alerts | New | 63 tests in 4 files, with SQLite, Postgres and MySQL |
| `dox_http_server` | HTTP/1.1, HTTP/2 and WebSocket server in Dart, on the thread of the isolate. The default server. See [HTTP server](../digging-deeper/http-server.md). | New | 596 tests in 68 files |
| `dox_http_native` | Native HTTP/1.1 and WebSocket server in Rust, on the isolate's own thread. The server that `DOX_SERVER=native` selects. | New | 65 Dart tests in 4 files, and 32 Rust tests |
| `dox_postgres_native` | Native Postgres client (Rust tokio-postgres), the Postgres driver. Has TLS (`sslmode`, `sslRootCert`). | New | 41 tests in 7 files, plus the `dox_orm` tests |
| `dox_mysql_native` | Native MySQL and MariaDB client (Rust mysql_async), the MySQL driver. Has TLS. | New | 30 tests in 2 files, plus the `dox_orm` tests |

The counts are the `test(` calls in the test folder of each package. A test in a loop counts one time, so `dart test` can show more tests.

## What Dox does not have yet

Some features are not built yet. This is what to do today:

| Feature | Status | What to do today |
| --- | --- | --- |
| Events and listeners | Not there | Model events are there. See [Model events](../database/model/events.md). |
| Password reset | Not there | Make a signed, short-lived token, send it with [Mail](../digging-deeper/mail.md) and check it in a controller. |
| Localization | Partly | Validation messages can follow the request locale (`req.locale`). There is no general translation helper. Keep your own message maps. |

## Planned

These features are planned. They are not built yet:

| Feature | What it will do | What to do today |
| --- | --- | --- |
| Sentry | Send the errors, traces and logs of a Dox app to Sentry. | Send errors from the `report` method of your exception handler. See [Error handling](../the-basic/errors.md#your-own-handler). |
| HTTPS | Serve HTTPS with no reverse proxy. | Put Caddy or nginx in front. See [Deployment](../digging-deeper/deployment.md#https-put-a-proxy-in-front). |
| WebSocket compression | Compress WebSocket messages with permessage-deflate. | Messages are sent with no compression. |
| OpenAPI SDK generation | Make a typed client from the OpenAPI document of your app. | Run an OpenAPI generator on `openapi.json`. See [OpenAPI](../packages/openapi.md#write-the-files). |
| Localization | A general translation helper. | Keep your own message maps. |

Changes that are done but not released are in the Unreleased section of the CHANGELOG of a package.

## How to help

- Try Dox, and open an issue when something breaks or is missing.
- To build an item from this page, open an issue first to discuss the design.

## Next steps

- [Contribute](../community/contribute.md): set up the repo and run the tests.
- [Dox and the other Dart backends](dart-frameworks.md): compare Dox with other frameworks.
