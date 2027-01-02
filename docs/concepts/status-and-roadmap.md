---
icon: lucide/map
---

# Status and roadmap

What works in Dox today, what is missing and what is planned.

## Packages

Each package has a state. A stable package has tests and real use. A new package has tests, but less real use. A new package can still change its API.

Each package has its own version, and some packages are in their own repos. See [Contribute](../community/contribute.md#packages-in-other-repos).

| Package | What it does | State |
| --- | --- | --- |
| `dox_core` | Routes, middleware, controllers, request and response, isolates, config, the IoC container, exception handler, sessions, CSRF, rate limit, security headers, health check, test client | Stable |
| `dox_orm` | Query builder, models, relations, `whereHas`, scopes, casts, `withCount`, transactions, row locks, many to many writes, polymorphic relations, factories, seeders | Stable |
| `dox_validation` | `@Dto` rules, fluent schemas, JSON Schema, Standard Schema | Stable |
| `dox_builder` | Code generator for models, DTOs, env classes, the container and OpenAPI | Stable |
| `dox_annotation` | Annotations used by the generator | Stable |
| `dox` (CLI) | `dox create`, `dox serve`, `dox build`, `make:*`, `migration:*`, `db:seed`, `queue:*`, `schedule:*`, package commands | Stable |
| `dox_migration` | Migrations for Postgres, MySQL, MariaDB and SQLite | Stable |
| `dox_auth` | JWT and session auth guards and middleware, access tokens you can revoke, gates and policies | Stable |
| [`dox_permission`](../packages/permission.md) | Roles and permissions in the database, for the gates of `dox_auth` | New |
| `dox_cache` | Memory, file and Redis cache, tags, locks, encryption | Stable |
| `dox_cache_database` | The database cache store, for `dox_cache` | New |
| `dox_storage` | Local disk, S3 (and S3-compatible) and Azure Blob storage | Stable |
| `dox_openapi` | OpenAPI 3.1 document and a docs page | Stable |
| `dox_socketio` | Socket.IO v4 server with a Redis adapter | Stable |
| `dox_queue` | Queues and jobs, the Redis and sync drivers, chains, batches, workers | New |
| `dox_queue_database` | The database queue driver, the batch store and `afterCommit` for `dox_queue` | New |
| `dox_scheduler` | Run tasks on a schedule | New |
| [`dox_pdf_lib`](../packages/pdf-lib.md) | Create, load and edit PDFs: pages, text, shapes, SVG paths, images, custom fonts, forms, attachments, metadata, PDF/A and PDF/X. It works on macOS, Linux and Windows. | New |
| [`dox_pdf_me`](../packages/pdfme.md) | Make PDFs from pdfme templates and inputs, built on `dox_pdf_lib` | New |
| [`dox_mcp`](../packages/mcp.md) | MCP server: tools for AI clients over Streamable HTTP, signed sessions | New |
| `dox_view` | [Views](../the-basic/views.md): `.dox.html` templates with layouts and components | New |
| [`dox_inertia`](../the-basic/inertia.md) | Inertia.js server side: single page apps with React, Vue or Svelte and Dox controllers | New |
| `dox_mailer` | Email with SMTP, Amazon SES, Azure, Resend, Mailgun, Postmark and sendmail, mailables, Markdown mail, notifications | New |
| [`dox_telescope`](../packages/telescope.md) | Debug dashboard for development: requests, queries, exceptions, logs, jobs, scheduled tasks, cache, mail, Redis and more, with a trace view for each request | New |
| [`dox_pulse`](../packages/pulse.md) | Queue dashboard and supervisor for production: pending, completed and failed jobs, retries, metrics, tags, balanced worker processes and long-wait alerts | New |
| `dox_http_server` | The default HTTP server: HTTP/1.1, HTTP/2 and WebSocket. See [HTTP server](../digging-deeper/http-server.md). | New |
| `dox_http_native` | The HTTP/1.1 and WebSocket server that `DOX_SERVER=native` selects. See [Native server](../digging-deeper/native-server.md). | New |
| `dox_postgres_native` | The Postgres driver, written in Dart. Has TLS (`sslmode`, `sslRootCert`). | New |
| `dox_mysql_native` | The MySQL and MariaDB driver, written in Dart. Has TLS. | New |
| [`dox_mongo`](../packages/mongodb.md) | MongoDB models with typed queries, embedded documents, indexes, soft deletes, pagination and transactions | New |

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
| WebSocket compression | Compress WebSocket messages with permessage-deflate. | Messages are sent with no compression. |
| Localization | A general translation helper. | Keep your own message maps. |

Changes that are done but not released are in the Unreleased section of the CHANGELOG of a package.

## How to help

- Try Dox, and open an issue when something breaks or is missing.
- To build an item from this page, open an issue first to discuss the design.

## Next steps

- [Contribute](../community/contribute.md): set up the repo and run the tests.
- [Dox and the other Dart backends](dart-frameworks.md): compare Dox with other frameworks.
